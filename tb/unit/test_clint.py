import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

OFF_MTIMECMP_LO = 0x4000
OFF_MTIMECMP_HI = 0x4004
OFF_MTIME_LO    = 0xBFF8
OFF_MTIME_HI    = 0xBFFC


async def reset_dut(dut):
    dut.rst_n.value = 0
    dut.ren_i.value = 0
    dut.raddr_i.value = 0
    dut.wen_i.value = 0
    dut.wstrb_i.value = 0
    dut.waddr_i.value = 0
    dut.wdata_i.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst_n.value = 1
    await Timer(1, unit="ns")


async def clint_write(dut, off: int, val: int, strb: int = 0xF):
    dut.wen_i.value = 1
    dut.wstrb_i.value = strb
    dut.waddr_i.value = off
    dut.wdata_i.value = val & 0xFFFFFFFF
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.wen_i.value = 0


async def clint_read(dut, off: int) -> int:
    dut.ren_i.value = 1
    dut.raddr_i.value = off
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.ren_i.value = 0
    return int(dut.rdata_o.value)


async def safe_write_mtimecmp(dut, new_cmp: int, assert_no_glitch: bool = False):
    """RISC-V safe 64-bit mtimecmp update: hi=all-1s, then lo, then real hi."""
    lo = new_cmp & 0xFFFFFFFF
    hi = (new_cmp >> 32) & 0xFFFFFFFF

    for off, val in [
        (OFF_MTIMECMP_HI, 0xFFFFFFFF),
        (OFF_MTIMECMP_LO, lo),
        (OFF_MTIMECMP_HI, hi),
    ]:
        await clint_write(dut, off, val)
        if assert_no_glitch:
            assert int(dut.timer_irq_o.value) == 0, (
                f"Spurious MTIP glitch during safe write (off=0x{off:04x}, val=0x{val:08x})"
            )


@cocotb.test()
async def test_clint_reset_and_basic_irq(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # 1. Reset state: mtimecmp is all ones and timer_irq_o is 0
    assert int(dut.timer_irq_o.value) == 0, "IRQ fired immediately out of reset!"
    assert await clint_read(dut, OFF_MTIMECMP_LO) == 0xFFFFFFFF
    assert await clint_read(dut, OFF_MTIMECMP_HI) == 0xFFFFFFFF
    assert await clint_read(dut, 0x0000) == 0x00000000  # unmapped offset -> 0

    # Verify mtime is advancing every clock
    t0 = await clint_read(dut, OFF_MTIME_LO)
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    t1 = await clint_read(dut, OFF_MTIME_LO)
    assert t1 > t0, f"mtime did not increment: t0={t0}, t1={t1}"

    # 2. Set mtimecmp 10 cycles ahead and verify exact firing cycle
    await clint_write(dut, OFF_MTIME_HI, 0)
    await clint_write(dut, OFF_MTIME_LO, 100)
    await safe_write_mtimecmp(dut, 110, assert_no_glitch=True)

    # Run until mtime reaches 109 (IRQ must remain 0)
    while int(dut.mtime_q.value) < 109:
        assert int(dut.timer_irq_o.value) == 0, (
            f"IRQ fired early at mtime={int(dut.mtime_q.value)}"
        )
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")

    assert int(dut.timer_irq_o.value) == 0
    # Next clock: mtime hits 110 == mtimecmp -> IRQ must assert
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert int(dut.mtime_q.value) == 110
    assert int(dut.timer_irq_o.value) == 1, "IRQ did not assert when mtime == mtimecmp"

    # Must stay asserted while mtime > mtimecmp
    for _ in range(5):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        assert int(dut.timer_irq_o.value) == 1, "IRQ dropped prematurely"

    # Re-arm with larger mtimecmp -> IRQ must clear cleanly
    await safe_write_mtimecmp(dut, 200)
    assert int(dut.timer_irq_o.value) == 0, "IRQ did not clear after writing larger mtimecmp"

    dut._log.info("Passed CLINT reset, free-running mtime, and IRQ assert/clear checks.")


@cocotb.test()
async def test_clint_carry_boundary_64bit(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # Set mtime just below 32-bit rollover (0x0000_0000_FFFF_FFFB)
    # and mtimecmp just above rollover (0x0000_0001_0000_0002)
    await safe_write_mtimecmp(dut, 0x00000001_00000002, assert_no_glitch=True)
    await clint_write(dut, OFF_MTIME_HI, 0x00000000)
    await clint_write(dut, OFF_MTIME_LO, 0xFFFFFFFB)

    # Step across 0x0_FFFFFFFF -> 0x1_00000000 -> 0x1_00000001 -> 0x1_00000002
    for expected_mtime in [
        0x00000000_FFFFFFFC,
        0x00000000_FFFFFFFD,
        0x00000000_FFFFFFFE,
        0x00000000_FFFFFFFF,
        0x00000001_00000000,
        0x00000001_00000001,
        0x00000001_00000002,
    ]:
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        got_mtime = int(dut.mtime_q.value)
        got_irq = int(dut.timer_irq_o.value)
        exp_irq = int(expected_mtime >= 0x00000001_00000002)
        assert got_mtime == expected_mtime, (
            f"64-bit carry mismatch: exp=0x{expected_mtime:016x}, got=0x{got_mtime:016x}"
        )
        assert got_irq == exp_irq, (
            f"IRQ mismatch at mtime=0x{got_mtime:016x}: exp={exp_irq}, got={got_irq}"
        )

    # Verify both 32-bit halves read back accurately after rollover
    hi = await clint_read(dut, OFF_MTIME_HI)
    assert hi == 0x00000001, f"mtime_hi readback mismatch: 0x{hi:08x}"

    dut._log.info("Passed 64-bit low-word carry rollover and comparison check.")


@cocotb.test()
async def test_clint_safe_order_no_glitch_sweep(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # Start mtime at 0x0000_0001_0000_0050 with mtimecmp ahead at 0x0000_0001_0000_0100
    await safe_write_mtimecmp(dut, 0x00000001_00000100, assert_no_glitch=True)
    await clint_write(dut, OFF_MTIME_HI, 0x00000001)
    await clint_write(dut, OFF_MTIME_LO, 0x00000050)

    # Repeatedly advance mtimecmp to targets whose LOW word is smaller than current mtime_lo
    # (an unsafe lo-first write would glitch MTIP high, but safe order must never glitch!)
    targets = [
        0x00000002_00000010,  # lo=0x10 < current lo (~0x50)
        0x00000003_00000005,  # lo=0x05 < current lo
        0x00000004_00000000,  # lo=0x00
        0x00000005_00000020,
        0x00000006_00000001,
    ]

    for tgt in targets:
        await safe_write_mtimecmp(dut, tgt, assert_no_glitch=True)
        for _ in range(5):
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")
            assert int(dut.timer_irq_o.value) == 0, (
                f"Spurious MTIP glitch after safe update to 0x{tgt:016x}"
            )

    dut._log.info("Passed safe-order 64-bit mtimecmp update sweep with zero glitches.")
