import itertools
import cocotb
from cocotb.triggers import Timer


def golden_hazard(
    id_v, id_rs1, id_rs2, use_rs1, use_rs2,
    ex_v, ex_ren, ex_rd,
    trap_f, mret_f, ex_redir, las_haz
):
    load_use = (
        bool(id_v) and bool(ex_v) and bool(ex_ren) and (ex_rd != 0)
        and ((bool(use_rs1) and id_rs1 == ex_rd) or (bool(use_rs2) and id_rs2 == ex_rd))
    )

    if trap_f or mret_f:
        return (0, 0, 0, 1, 1, 1)
    if ex_redir:
        return (0, 0, 0, 1, 1, 0)
    if las_haz:
        return (1, 1, 1, 0, 0, 1)
    if load_use:
        return (1, 1, 0, 0, 1, 0)
    return (0, 0, 0, 0, 0, 0)


@cocotb.test()
async def test_hazard_exhaustive_priority(dut):
    # Exhaustive sweep over all control/trigger combinations and representative register matches
    checked = 0
    reg_cases = [
        # (id_rs1, id_rs2, ex_rd)
        (0, 0, 0),  # x0 must never trigger load-use stall
        (5, 6, 5),  # rs1 matches ex_rd
        (6, 5, 5),  # rs2 matches ex_rd
        (5, 5, 5),  # both match ex_rd
        (6, 7, 5),  # neither matches ex_rd
    ]

    for (id_rs1, id_rs2, ex_rd), id_v, use_rs1, use_rs2, ex_v, ex_ren, trap_f, mret_f, ex_redir, las_haz in itertools.product(
        reg_cases, (0, 1), (0, 1), (0, 1), (0, 1), (0, 1), (0, 1), (0, 1), (0, 1), (0, 1)
    ):
        dut.id_valid_i.value = id_v
        dut.id_rs1_addr_i.value = id_rs1
        dut.id_rs2_addr_i.value = id_rs2
        dut.id_uses_rs1_i.value = use_rs1
        dut.id_uses_rs2_i.value = use_rs2
        dut.ex_valid_i.value = ex_v
        dut.ex_mem_ren_i.value = ex_ren
        dut.ex_rd_addr_i.value = ex_rd
        dut.trap_flush_i.value = trap_f
        dut.mret_flush_i.value = mret_f
        dut.ex_redirect_i.value = ex_redir
        dut.las_hazard_i.value = las_haz
        await Timer(1, unit="ns")

        exp = golden_hazard(
            id_v, id_rs1, id_rs2, use_rs1, use_rs2,
            ex_v, ex_ren, ex_rd,
            trap_f, mret_f, ex_redir, las_haz,
        )
        got = (
            int(dut.stall_pc_o.value),
            int(dut.stall_if_id_o.value),
            int(dut.stall_id_ex_o.value),
            int(dut.flush_if_id_o.value),
            int(dut.flush_id_ex_o.value),
            int(dut.flush_ex_mem_o.value),
        )

        assert got == exp, (
            f"HAZARD MISMATCH: regs=({id_rs1},{id_rs2},{ex_rd}) "
            f"id_v={id_v} use=({use_rs1},{use_rs2}) ex_v={ex_v} ren={ex_ren} "
            f"trap={trap_f} mret={mret_f} redir={ex_redir} las={las_haz} "
            f"exp={exp} got={got}"
        )
        checked += 1

    dut._log.info(f"Passed all {checked} exhaustive hazard combinations.")
