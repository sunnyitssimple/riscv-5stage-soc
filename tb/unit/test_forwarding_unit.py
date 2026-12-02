import itertools
import cocotb
from cocotb.triggers import Timer

FWD_NONE, FWD_MEM, FWD_WB = 0, 1, 2


def golden_fwd(rs, mem_wen, mem_rd, wb_wen, wb_rd):
    if mem_wen and mem_rd != 0 and mem_rd == rs:
        return FWD_MEM
    if wb_wen and wb_rd != 0 and wb_rd == rs:
        return FWD_WB
    return FWD_NONE


@cocotb.test()
async def test_forwarding_exhaustive(dut):
    # Representative registers cover x0, low, mid, high, and identical/distinct pairs
    regs = [0, 1, 2, 15, 31]
    checked = 0

    for rs1, rs2, mem_rd, wb_rd, mem_wen, wb_wen in itertools.product(
        regs, regs, regs, regs, (0, 1), (0, 1)
    ):
        dut.ex_rs1_addr_i.value = rs1
        dut.ex_rs2_addr_i.value = rs2
        dut.mem_rd_addr_i.value = mem_rd
        dut.wb_rd_addr_i.value = wb_rd
        dut.mem_reg_wen_i.value = mem_wen
        dut.wb_reg_wen_i.value = wb_wen
        await Timer(1, unit="ns")

        exp_a = golden_fwd(rs1, mem_wen, mem_rd, wb_wen, wb_rd)
        exp_b = golden_fwd(rs2, mem_wen, mem_rd, wb_wen, wb_rd)
        got_a = int(dut.fwd_a_o.value)
        got_b = int(dut.fwd_b_o.value)

        assert (got_a, got_b) == (exp_a, exp_b), (
            f"FWD MISMATCH: rs1=x{rs1} rs2=x{rs2} "
            f"mem=(wen={mem_wen},rd=x{mem_rd}) wb=(wen={wb_wen},rd=x{wb_rd}) "
            f"exp=({exp_a},{exp_b}) got=({got_a},{got_b})"
        )
        checked += 1

    dut._log.info(f"Passed all {checked} exhaustive forwarding combinations.")
