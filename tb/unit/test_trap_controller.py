import itertools
import cocotb
from cocotb.triggers import Timer

CAUSE_INST_MISALIGNED  = 0
CAUSE_ILLEGAL_INSTR    = 2
CAUSE_BREAKPOINT       = 3
CAUSE_LOAD_MISALIGNED  = 4
CAUSE_STORE_MISALIGNED = 6
CAUSE_ECALL_M          = 11
CAUSE_IRQ_MTIMER       = 0x80000007


def clear_inputs(dut):
    dut.mstatus_mie_i.value = 0
    dut.mie_mtie_i.value = 0
    dut.mip_mtip_i.value = 0
    dut.mtvec_i.value = 0x00000203  # low 2 bits must align to 0x200
    dut.mepc_i.value = 0x00000407   # low 2 bits must align to 0x404

    dut.mem_valid_i.value = 0
    dut.mem_illegal_i.value = 0
    dut.mem_csr_illegal_i.value = 0
    dut.mem_ecall_i.value = 0
    dut.mem_ebreak_i.value = 0
    dut.mem_inst_misaligned_i.value = 0
    dut.mem_load_misaligned_i.value = 0
    dut.mem_store_misaligned_i.value = 0
    dut.mem_mret_i.value = 0

    dut.mem_instr_i.value = 0xDEADBEEF
    dut.mem_alu_result_i.value = 0x10000003
    dut.mem_target_pc_i.value = 0x00000102

    dut.mem_pc_i.value = 0x00000010
    dut.ex_valid_i.value = 0
    dut.ex_pc_i.value = 0x00000014
    dut.id_valid_i.value = 0
    dut.id_pc_i.value = 0x00000018
    dut.if_valid_i.value = 0
    dut.if_pc_i.value = 0x0000001C
    dut.pc_fallback_i.value = 0x00000020


@cocotb.test()
async def test_synchronous_exceptions_and_bubble_gating(dut):
    cases = [
        ("mem_illegal_i",          CAUSE_ILLEGAL_INSTR,    0xDEADBEEF),
        ("mem_csr_illegal_i",      CAUSE_ILLEGAL_INSTR,    0xDEADBEEF),
        ("mem_ebreak_i",           CAUSE_BREAKPOINT,       0x00000000),
        ("mem_ecall_i",            CAUSE_ECALL_M,          0x00000000),
        ("mem_inst_misaligned_i",  CAUSE_INST_MISALIGNED,  0x00000102),
        ("mem_load_misaligned_i",  CAUSE_LOAD_MISALIGNED,  0x10000003),
        ("mem_store_misaligned_i", CAUSE_STORE_MISALIGNED, 0x10000003),
    ]

    for sig_name, exp_cause, exp_tval in cases:
        # 1. Valid instruction in MEM -> must trap with exact cause/tval/mepc/mtvec
        clear_inputs(dut)
        dut.mem_valid_i.value = 1
        getattr(dut, sig_name).value = 1
        await Timer(1, unit="ns")

        assert int(dut.trap_enter_o.value) == 1, f"{sig_name}: trap_enter not set"
        assert int(dut.mret_exec_o.value) == 0
        assert int(dut.trap_squash_o.value) == 1
        assert int(dut.trap_flush_o.value) == 1
        assert int(dut.mret_flush_o.value) == 0
        assert int(dut.redirect_valid_o.value) == 1
        assert int(dut.redirect_pc_o.value) == 0x00000200
        assert int(dut.trap_mepc_o.value) == 0x00000010
        assert int(dut.trap_mcause_o.value) == exp_cause, f"{sig_name}: wrong mcause"
        assert int(dut.trap_mtval_o.value) == exp_tval, f"{sig_name}: wrong mtval"

        # 2. Same flag with mem_valid_i == 0 (bubble) -> must NOT trap
        dut.mem_valid_i.value = 0
        await Timer(1, unit="ns")
        assert int(dut.trap_enter_o.value) == 0, f"{sig_name}: trapped on bubble!"
        assert int(dut.trap_squash_o.value) == 0
        assert int(dut.redirect_valid_o.value) == 0

    dut._log.info("Passed all 7 synchronous exception types and bubble-gating checks.")


@cocotb.test()
async def test_irq_masking_and_deferral(dut):
    # 1. Exhaustive 8-way check of (MIE, MTIE, MTIP) with normal valid MEM instruction
    for mie, mtie, mtip in itertools.product((0, 1), (0, 1), (0, 1)):
        clear_inputs(dut)
        dut.mem_valid_i.value = 1
        dut.mstatus_mie_i.value = mie
        dut.mie_mtie_i.value = mtie
        dut.mip_mtip_i.value = mtip
        await Timer(1, unit="ns")

        exp_irq = int(bool(mie and mtie and mtip))
        assert int(dut.trap_enter_o.value) == exp_irq
        assert int(dut.trap_squash_o.value) == exp_irq
        assert int(dut.trap_flush_o.value) == exp_irq
        assert int(dut.redirect_valid_o.value) == exp_irq
        if exp_irq:
            assert int(dut.trap_mcause_o.value) == CAUSE_IRQ_MTIMER
            assert int(dut.trap_mtval_o.value) == 0
            assert int(dut.trap_mepc_o.value) == 0x00000010
            assert int(dut.redirect_pc_o.value) == 0x00000200

    # 2. Deferral on MRET: timer IRQ active while MRET is in MEM -> MRET wins, IRQ deferred!
    clear_inputs(dut)
    dut.mstatus_mie_i.value = 1
    dut.mie_mtie_i.value = 1
    dut.mip_mtip_i.value = 1
    dut.mem_valid_i.value = 1
    dut.mem_mret_i.value = 1
    await Timer(1, unit="ns")

    assert int(dut.mret_exec_o.value) == 1, "MRET should execute when IRQ arrives simultaneously"
    assert int(dut.mret_flush_o.value) == 1
    assert int(dut.trap_enter_o.value) == 0, "IRQ must be deferred on MRET!"
    assert int(dut.trap_squash_o.value) == 0, "MRET must not be squashed!"
    assert int(dut.redirect_valid_o.value) == 1
    assert int(dut.redirect_pc_o.value) == 0x00000404  # aligned mepc_i

    # 3. Deferral on synchronous exception: ECALL in MEM while IRQ active -> ECALL wins!
    clear_inputs(dut)
    dut.mstatus_mie_i.value = 1
    dut.mie_mtie_i.value = 1
    dut.mip_mtip_i.value = 1
    dut.mem_valid_i.value = 1
    dut.mem_ecall_i.value = 1
    await Timer(1, unit="ns")

    assert int(dut.trap_enter_o.value) == 1
    assert int(dut.trap_mcause_o.value) == CAUSE_ECALL_M, "ECALL should beat timer IRQ on same cycle"
    assert int(dut.trap_mepc_o.value) == 0x00000010

    dut._log.info("Passed IRQ masking and deferral checks on MRET and exceptions.")


@cocotb.test()
async def test_mepc_oldest_valid_fallback_exhaustive(dut):
    # Sweep all 16 combinations of (mem_v, ex_v, id_v, if_v) with timer IRQ firing
    for mem_v, ex_v, id_v, if_v in itertools.product((0, 1), repeat=4):
        clear_inputs(dut)
        dut.mstatus_mie_i.value = 1
        dut.mie_mtie_i.value = 1
        dut.mip_mtip_i.value = 1

        dut.mem_valid_i.value = mem_v
        dut.ex_valid_i.value = ex_v
        dut.id_valid_i.value = id_v
        dut.if_valid_i.value = if_v
        await Timer(1, unit="ns")

        if mem_v:
            exp_mepc = 0x00000010
        elif ex_v:
            exp_mepc = 0x00000014
        elif id_v:
            exp_mepc = 0x00000018
        elif if_v:
            exp_mepc = 0x0000001C
        else:
            exp_mepc = 0x00000020

        got_mepc = int(dut.trap_mepc_o.value)
        assert int(dut.trap_enter_o.value) == 1
        assert got_mepc == exp_mepc, (
            f"mepc fallback mismatch for (mem={mem_v},ex={ex_v},id={id_v},if={if_v}): "
            f"exp=0x{exp_mepc:08x}, got=0x{got_mepc:08x}"
        )

    dut._log.info("Passed all 16 oldest-valid mepc fallback combinations.")
