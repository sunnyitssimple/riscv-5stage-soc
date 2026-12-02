import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


async def reset_dut(dut):
    dut.rst_n.value = 0
    dut.wen_i.value = 0
    dut.waddr_i.value = 0
    dut.wdata_i.value = 0
    dut.rs1_addr_i.value = 0
    dut.rs2_addr_i.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await Timer(1, unit="ns")


@cocotb.test()
async def test_regfile_directed(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # 1. All 32 registers must read 0 out of reset
    for r in range(32):
        dut.rs1_addr_i.value = r
        dut.rs2_addr_i.value = r
        await Timer(1, unit="ns")
        assert int(dut.rs1_data_o.value) == 0, f"x{r} not zero after reset (rs1)"
        assert int(dut.rs2_data_o.value) == 0, f"x{r} not zero after reset (rs2)"

    # 2. Write unique values to x0..x31
    for r in range(32):
        val = 0xA5000000 | (r << 8) | (r ^ 0x5A)
        dut.wen_i.value = 1
        dut.waddr_i.value = r
        dut.wdata_i.value = val
        # Check same-cycle bypass during write (x0 must STILL stay 0!)
        dut.rs1_addr_i.value = r
        dut.rs2_addr_i.value = r
        await Timer(1, unit="ns")
        exp_bypass = 0 if r == 0 else val
        assert int(dut.rs1_data_o.value) == exp_bypass, (
            f"Bypass fail on rs1 for x{r}: exp=0x{exp_bypass:08x}, got=0x{int(dut.rs1_data_o.value):08x}"
        )
        assert int(dut.rs2_data_o.value) == exp_bypass, (
            f"Bypass fail on rs2 for x{r}: exp=0x{exp_bypass:08x}, got=0x{int(dut.rs2_data_o.value):08x}"
        )
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")

    # 3. Disable writes and verify every stored register value on both ports
    dut.wen_i.value = 0
    for r in range(32):
        exp = 0 if r == 0 else (0xA5000000 | (r << 8) | (r ^ 0x5A))
        dut.rs1_addr_i.value = r
        dut.rs2_addr_i.value = 31 - r
        await Timer(1, unit="ns")
        exp2 = 0 if (31 - r) == 0 else (0xA5000000 | ((31 - r) << 8) | ((31 - r) ^ 0x5A))
        assert int(dut.rs1_data_o.value) == exp, f"Read mismatch rs1 x{r}"
        assert int(dut.rs2_data_o.value) == exp2, f"Read mismatch rs2 x{31-r}"

    # 4. Verify bypass turns OFF when wen_i == 0 (old value must be returned)
    old_x5 = 0xA5000000 | (5 << 8) | (5 ^ 0x5A)
    dut.wen_i.value = 0
    dut.waddr_i.value = 5
    dut.wdata_i.value = 0xDEADBEEF
    dut.rs1_addr_i.value = 5
    dut.rs2_addr_i.value = 5
    await Timer(1, unit="ns")
    assert int(dut.rs1_data_o.value) == old_x5, "Bypass leaked when wen_i=0 (rs1)"
    assert int(dut.rs2_data_o.value) == old_x5, "Bypass leaked when wen_i=0 (rs2)"

    # 5. Same-cycle bypass on rs1 only, then rs2 only
    dut.wen_i.value = 1
    dut.waddr_i.value = 5
    dut.wdata_i.value = 0x12345678
    dut.rs1_addr_i.value = 5
    dut.rs2_addr_i.value = 6
    old_x6 = 0xA5000000 | (6 << 8) | (6 ^ 0x5A)
    await Timer(1, unit="ns")
    assert int(dut.rs1_data_o.value) == 0x12345678, "Bypass failed on rs1 only"
    assert int(dut.rs2_data_o.value) == old_x6, "Unrelated rs2 corrupted during rs1 bypass"

    dut.rs1_addr_i.value = 6
    dut.rs2_addr_i.value = 5
    await Timer(1, unit="ns")
    assert int(dut.rs1_data_o.value) == old_x6, "Unrelated rs1 corrupted during rs2 bypass"
    assert int(dut.rs2_data_o.value) == 0x12345678, "Bypass failed on rs2 only"

    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.wen_i.value = 0
    dut.rs1_addr_i.value = 5
    await Timer(1, unit="ns")
    assert int(dut.rs1_data_o.value) == 0x12345678, "New x5 value not committed after clock edge"

    dut._log.info("Passed all directed regfile & bypass checks.")


@cocotb.test()
async def test_regfile_random_2k(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    rng = random.Random(202606)
    model = [0] * 32

    for cycle in range(2000):
        # Bias toward small register pool 30% of the time to hit frequent bypasses & x0
        if rng.random() < 0.3:
            rs1 = rng.randrange(4)
            rs2 = rng.randrange(4)
            waddr = rng.randrange(4)
        else:
            rs1 = rng.randrange(32)
            rs2 = rng.randrange(32)
            waddr = rng.randrange(32)

        wen = rng.randint(0, 1)
        wdata = rng.getrandbits(32)

        dut.rs1_addr_i.value = rs1
        dut.rs2_addr_i.value = rs2
        dut.wen_i.value = wen
        dut.waddr_i.value = waddr
        dut.wdata_i.value = wdata
        await Timer(1, unit="ns")

        exp_rs1 = 0 if rs1 == 0 else (wdata if (wen and waddr == rs1) else model[rs1])
        exp_rs2 = 0 if rs2 == 0 else (wdata if (wen and waddr == rs2) else model[rs2])

        got_rs1 = int(dut.rs1_data_o.value)
        got_rs2 = int(dut.rs2_data_o.value)
        assert got_rs1 == exp_rs1, (
            f"Cycle {cycle} rs1=x{rs1} mismatch: exp=0x{exp_rs1:08x}, got=0x{got_rs1:08x}"
        )
        assert got_rs2 == exp_rs2, (
            f"Cycle {cycle} rs2=x{rs2} mismatch: exp=0x{exp_rs2:08x}, got=0x{got_rs2:08x}"
        )

        # Clock edge commits the write
        await RisingEdge(dut.clk)
        if wen and waddr != 0:
            model[waddr] = wdata
        await Timer(1, unit="ns")

    dut._log.info("Passed 2000 randomized regfile cycles with 0 mismatches.")
