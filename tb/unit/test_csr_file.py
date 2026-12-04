import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

CSR_NONE, CSR_RW, CSR_RS, CSR_RC = 0, 1, 2, 3

CSR_MSTATUS   = 0x300
CSR_MISA      = 0x301
CSR_MIE       = 0x304
CSR_MTVEC     = 0x305
CSR_MSCRATCH  = 0x340
CSR_MEPC      = 0x341
CSR_MCAUSE    = 0x342
CSR_MTVAL     = 0x343
CSR_MIP       = 0x344
CSR_MCYCLE    = 0xB00
CSR_MINSTRET  = 0xB02
CSR_MCYCLEH   = 0xB80
CSR_MINSTRETH = 0xB82
CSR_MVENDORID = 0xF11
CSR_MARCHID   = 0xF12
CSR_MIMPID    = 0xF13
CSR_MHARTID   = 0xF14


async def reset_dut(dut):
    dut.rst_n.value = 0
    dut.valid_i.value = 0
    dut.csr_en_i.value = 0
    dut.csr_op_i.value = CSR_NONE
    dut.csr_addr_i.value = 0
    dut.csr_rs1_or_uimm_i.value = 0
    dut.csr_wdata_i.value = 0
    dut.trap_squash_i.value = 0
    dut.timer_irq_i.value = 0
    dut.instret_inc_i.value = 0
    dut.trap_enter_i.value = 0
    dut.trap_mepc_i.value = 0
    dut.trap_mcause_i.value = 0
    dut.trap_mtval_i.value = 0
    dut.mret_exec_i.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst_n.value = 1
    await Timer(1, unit="ns")


async def csr_access(dut, op, addr, rs1_or_uimm, wdata, squash=0):
    dut.valid_i.value = 1
    dut.csr_en_i.value = 1
    dut.csr_op_i.value = op
    dut.csr_addr_i.value = addr
    dut.csr_rs1_or_uimm_i.value = rs1_or_uimm
    dut.csr_wdata_i.value = wdata & 0xFFFFFFFF
    dut.trap_squash_i.value = squash
    await Timer(1, unit="ns")
    rdata = int(dut.csr_rdata_o.value)
    illegal = int(dut.csr_illegal_o.value)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.valid_i.value = 0
    dut.csr_en_i.value = 0
    dut.trap_squash_i.value = 0
    return rdata, illegal


async def csr_read(dut, addr):
    dut.valid_i.value = 1
    dut.csr_en_i.value = 1
    dut.csr_op_i.value = CSR_RS
    dut.csr_addr_i.value = addr
    dut.csr_rs1_or_uimm_i.value = 0
    dut.csr_wdata_i.value = 0
    await Timer(1, unit="ns")
    rdata = int(dut.csr_rdata_o.value)
    illegal = int(dut.csr_illegal_o.value)
    dut.valid_i.value = 0
    dut.csr_en_i.value = 0
    await Timer(1, unit="ns")
    return rdata, illegal


@cocotb.test()
async def test_csr_rw_rs_rc_and_masks(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # 1. Reset values
    val, ill = await csr_read(dut, CSR_MSTATUS)
    assert val == 0x00001800 and ill == 0, f"mstatus reset mismatch: 0x{val:08x}"
    val, ill = await csr_read(dut, CSR_MISA)
    assert val == 0x40000100 and ill == 0, f"misa reset mismatch: 0x{val:08x}"
    for ro_csr in (CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MHARTID):
        val, ill = await csr_read(dut, ro_csr)
        assert val == 0 and ill == 0, f"RO CSR 0x{ro_csr:03x} read failed"

    # 2. mstatus field masking: writing all 1s only sets MIE(3), MPIE(7), plus hardwired MPP(12:11)
    old, ill = await csr_access(dut, CSR_RW, CSR_MSTATUS, 1, 0xFFFFFFFF)
    assert old == 0x00001800 and ill == 0
    val, _ = await csr_read(dut, CSR_MSTATUS)
    assert val == 0x00001888, f"mstatus mask mismatch: 0x{val:08x}"
    assert int(dut.mstatus_mie_o.value) == 1

    # CSRRCI (immediate form, uimm=8 clears bit 3 MIE only)
    old, ill = await csr_access(dut, CSR_RC, CSR_MSTATUS, 8, 8)
    assert old == 0x00001888 and ill == 0
    val, _ = await csr_read(dut, CSR_MSTATUS)
    assert val == 0x00001880 and int(dut.mstatus_mie_o.value) == 0

    # CSRRSI (immediate form, uimm=8 sets bit 3 MIE back)
    old, ill = await csr_access(dut, CSR_RS, CSR_MSTATUS, 8, 8)
    assert old == 0x00001880 and ill == 0
    val, _ = await csr_read(dut, CSR_MSTATUS)
    assert val == 0x00001888

    # 3. mie (only MTIE bit 7 writable) & mip (live from timer_irq_i, writes ignored)
    await csr_access(dut, CSR_RW, CSR_MIE, 1, 0xFFFFFFFF)
    val, _ = await csr_read(dut, CSR_MIE)
    assert val == 0x00000080 and int(dut.mie_mtie_o.value) == 1

    dut.timer_irq_i.value = 1
    await Timer(1, unit="ns")
    val, ill = await csr_read(dut, CSR_MIP)
    assert val == 0x00000080 and ill == 0 and int(dut.mip_mtip_o.value) == 1
    _, ill = await csr_access(dut, CSR_RW, CSR_MIP, 1, 0x00000000)
    assert ill == 0
    val, _ = await csr_read(dut, CSR_MIP)
    assert val == 0x00000080, "mip write should be ignored"

    dut.timer_irq_i.value = 0
    await Timer(1, unit="ns")
    val, _ = await csr_read(dut, CSR_MIP)
    assert val == 0x00000000

    # 4. mtvec & mepc low 2 bits forced to 0; mscratch/mcause/mtval full 32-bit
    await csr_access(dut, CSR_RW, CSR_MTVEC, 1, 0x00001237)
    val, _ = await csr_read(dut, CSR_MTVEC)
    assert val == 0x00001234 and int(dut.mtvec_o.value) == 0x00001234

    await csr_access(dut, CSR_RW, CSR_MEPC, 1, 0x0000ABCD)
    val, _ = await csr_read(dut, CSR_MEPC)
    assert val == 0x0000ABCC and int(dut.mepc_o.value) == 0x0000ABCC

    await csr_access(dut, CSR_RW, CSR_MSCRATCH, 1, 0xDEADBEEF)
    await csr_access(dut, CSR_RS, CSR_MSCRATCH, 2, 0x000000F0)
    await csr_access(dut, CSR_RC, CSR_MSCRATCH, 3, 0x0000000F)
    val, _ = await csr_read(dut, CSR_MSCRATCH)
    assert val == 0xDEADBEF0

    # 5. No-write case: CSRRS / CSRRC with rs1==0 must NOT modify mscratch even if wdata != 0
    await csr_access(dut, CSR_RS, CSR_MSCRATCH, 0, 0xFFFFFFFF)
    await csr_access(dut, CSR_RC, CSR_MSCRATCH, 0, 0xFFFFFFFF)
    val, _ = await csr_read(dut, CSR_MSCRATCH)
    assert val == 0xDEADBEF0, "CSRRS/CSRRC with rs1=0 modified CSR!"

    # 6. Squash gating: trap_squash_i=1 blocks write completely
    await csr_access(dut, CSR_RW, CSR_MSCRATCH, 1, 0x11112222, squash=1)
    val, _ = await csr_read(dut, CSR_MSCRATCH)
    assert val == 0xDEADBEF0, "Squashed CSR write modified register!"

    # 7. misa write ignored without trap
    _, ill = await csr_access(dut, CSR_RW, CSR_MISA, 1, 0x00000000)
    assert ill == 0
    val, _ = await csr_read(dut, CSR_MISA)
    assert val == 0x40000100

    dut._log.info("Passed CSR RW/RS/RC, immediate, mask, no-write, and squash checks.")


@cocotb.test()
async def test_csr_illegal_accesses(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # Read-only CSRs (0xF11..0xF14): pure read OK, any write illegal!
    for ro_csr in (CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MHARTID):
        _, ill = await csr_access(dut, CSR_RS, ro_csr, 0, 0)
        assert ill == 0, f"Pure CSRRS read of 0x{ro_csr:03x} falsely trapped"
        _, ill = await csr_access(dut, CSR_RC, ro_csr, 0, 0)
        assert ill == 0, f"Pure CSRRC read of 0x{ro_csr:03x} falsely trapped"

        # CSRRW always writes (even with rs1=0 / uimm=0) -> MUST trap
        _, ill = await csr_access(dut, CSR_RW, ro_csr, 0, 0)
        assert ill == 1, f"CSRRW to RO CSR 0x{ro_csr:03x} did not trap"
        _, ill = await csr_access(dut, CSR_RS, ro_csr, 1, 1)
        assert ill == 1, f"CSRRS write to RO CSR 0x{ro_csr:03x} did not trap"
        _, ill = await csr_access(dut, CSR_RC, ro_csr, 1, 1)
        assert ill == 1, f"CSRRC write to RO CSR 0x{ro_csr:03x} did not trap"

    # Unimplemented CSR addresses: even pure read must trap
    for bad_csr in (0x000, 0x100, 0x302, 0x320, 0x777, 0xC00, 0xFFF):
        _, ill = await csr_access(dut, CSR_RS, bad_csr, 0, 0)
        assert ill == 1, f"Unimplemented CSR 0x{bad_csr:03x} read did not trap"
        _, ill = await csr_access(dut, CSR_RW, bad_csr, 1, 0x1234)
        assert ill == 1, f"Unimplemented CSR 0x{bad_csr:03x} write did not trap"

    dut._log.info("Passed all CSR illegal-access checks.")


@cocotb.test()
async def test_csr_trap_mret_and_counters(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    # 1. Hardware trap entry & MRET state machine
    await csr_access(dut, CSR_RW, CSR_MSTATUS, 1, 0x00000008)  # MIE=1, MPIE=0
    dut.trap_enter_i.value = 1
    dut.trap_mepc_i.value = 0x00000107    # low 2 bits must clear to 0x104
    dut.trap_mcause_i.value = 0x80000007
    dut.trap_mtval_i.value = 0x12345678
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.trap_enter_i.value = 0

    mstatus, _ = await csr_read(dut, CSR_MSTATUS)
    mepc, _    = await csr_read(dut, CSR_MEPC)
    mcause, _  = await csr_read(dut, CSR_MCAUSE)
    mtval, _   = await csr_read(dut, CSR_MTVAL)
    assert mstatus == 0x00001880, f"Trap mstatus mismatch: 0x{mstatus:08x}"
    assert mepc == 0x00000104
    assert mcause == 0x80000007
    assert mtval == 0x12345678

    # MRET restores MIE <= MPIE (1) and sets MPIE <= 1
    dut.mret_exec_i.value = 1
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.mret_exec_i.value = 0

    mstatus, _ = await csr_read(dut, CSR_MSTATUS)
    assert mstatus == 0x00001888, f"MRET mstatus mismatch: 0x{mstatus:08x}"

    # 2. mcycle / mcycleh: write wins over increment + 32-bit carry rollover
    await csr_access(dut, CSR_RW, CSR_MCYCLEH, 1, 0x00000002)
    await csr_access(dut, CSR_RW, CSR_MCYCLE,  1, 0xFFFFFFFE)
    # Right after the write edge, mcycle must equal 0xFFFFFFFE (write won over increment!)
    lo, _ = await csr_read(dut, CSR_MCYCLE)
    hi, _ = await csr_read(dut, CSR_MCYCLEH)
    assert lo == 0xFFFFFFFE and hi == 0x00000002, f"mcycle write-wins fail: {hi:08x}_{lo:08x}"

    # 2 free clocks -> 0xFFFFFFFF, then rollover to hi=3, lo=0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    lo, _ = await csr_read(dut, CSR_MCYCLE)
    hi, _ = await csr_read(dut, CSR_MCYCLEH)
    assert lo == 0x00000000 and hi == 0x00000003, f"mcycle rollover fail: {hi:08x}_{lo:08x}"

    # 3. minstret / minstreth: increments only when instret_inc_i==1; write wins over inc
    await csr_access(dut, CSR_RW, CSR_MINSTRETH, 1, 0x00000005)
    dut.instret_inc_i.value = 1
    await csr_access(dut, CSR_RW, CSR_MINSTRET,  1, 0xFFFFFFFF)
    dut.instret_inc_i.value = 0
    lo, _ = await csr_read(dut, CSR_MINSTRET)
    hi, _ = await csr_read(dut, CSR_MINSTRETH)
    assert lo == 0xFFFFFFFF and hi == 0x00000005, f"minstret write-wins fail: {hi:08x}_{lo:08x}"

    # Idle cycle with instret_inc_i=0 -> must NOT change
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    lo, _ = await csr_read(dut, CSR_MINSTRET)
    hi, _ = await csr_read(dut, CSR_MINSTRETH)
    assert lo == 0xFFFFFFFF and hi == 0x00000005

    # One retired instruction -> rolls over to hi=6, lo=0
    dut.instret_inc_i.value = 1
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.instret_inc_i.value = 0
    lo, _ = await csr_read(dut, CSR_MINSTRET)
    hi, _ = await csr_read(dut, CSR_MINSTRETH)
    assert lo == 0x00000000 and hi == 0x00000006, f"minstret rollover fail: {hi:08x}_{lo:08x}"

    dut._log.info("Passed trap/MRET transitions and 64-bit mcycle/minstret checks.")
