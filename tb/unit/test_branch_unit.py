import random
import cocotb
from cocotb.triggers import Timer

BR_BEQ, BR_BNE, BR_BLT, BR_BGE, BR_BLTU, BR_BGEU = 0, 1, 4, 5, 6, 7
MASK32 = 0xFFFFFFFF


def to_signed32(v: int) -> int:
    v &= MASK32
    return v - 0x100000000 if (v & 0x80000000) else v


def golden_branch(valid, pc, rs1, rs2, imm, is_br, br_op, is_jal, is_jalr):
    pc &= MASK32
    rs1 &= MASK32
    rs2 &= MASK32
    imm &= MASK32

    if br_op == BR_BEQ:
        taken = int(rs1 == rs2)
    elif br_op == BR_BNE:
        taken = int(rs1 != rs2)
    elif br_op == BR_BLT:
        taken = int(to_signed32(rs1) < to_signed32(rs2))
    elif br_op == BR_BGE:
        taken = int(to_signed32(rs1) >= to_signed32(rs2))
    elif br_op == BR_BLTU:
        taken = int(rs1 < rs2)
    elif br_op == BR_BGEU:
        taken = int(rs1 >= rs2)
    else:
        taken = 0

    pc_plus4 = (pc + 4) & MASK32
    target = ((rs1 + imm) & 0xFFFFFFFE) if is_jalr else ((pc + imm) & MASK32)
    raw_redir = int(bool(valid) and (bool(is_jal) or bool(is_jalr) or (bool(is_br) and bool(taken))))
    misaligned = int(bool(raw_redir) and ((target & 0x3) != 0))
    redirect = int(bool(raw_redir) and not bool(misaligned))
    return taken, redirect, target, pc_plus4, misaligned


async def drive_and_check(dut, valid, pc, rs1, rs2, imm, is_br, br_op, is_jal, is_jalr):
    dut.valid_i.value = valid
    dut.pc_i.value = pc & MASK32
    dut.rs1_data_i.value = rs1 & MASK32
    dut.rs2_data_i.value = rs2 & MASK32
    dut.imm_i.value = imm & MASK32
    dut.is_branch_i.value = is_br
    dut.branch_op_i.value = br_op
    dut.is_jal_i.value = is_jal
    dut.is_jalr_i.value = is_jalr
    await Timer(1, unit="ns")

    exp = golden_branch(valid, pc, rs1, rs2, imm, is_br, br_op, is_jal, is_jalr)
    got = (
        int(dut.branch_taken_o.value),
        int(dut.redirect_o.value),
        int(dut.target_pc_o.value),
        int(dut.pc_plus4_o.value),
        int(dut.misaligned_o.value),
    )
    assert got == exp, (
        f"MISMATCH (v={valid}, pc=0x{pc:08x}, rs1=0x{rs1:08x}, rs2=0x{rs2:08x}, "
        f"imm=0x{imm:08x}, br={is_br}/{br_op}, jal={is_jal}, jalr={is_jalr}): "
        f"exp={exp}, got={got}"
    )


@cocotb.test()
async def test_branch_comparator_edges(dut):
    edge_vals = [
        0x00000000,  # zero
        0x00000001,  # +1
        0x7FFFFFFE,  # INT_MAX - 1
        0x7FFFFFFF,  # INT_MAX
        0x80000000,  # INT_MIN
        0x80000001,  # INT_MIN + 1
        0xFFFFFFFE,  # -2
        0xFFFFFFFF,  # -1
    ]

    count = 0
    for op in (BR_BEQ, BR_BNE, BR_BLT, BR_BGE, BR_BLTU, BR_BGEU, 2, 3):
        for a in edge_vals:
            for b in edge_vals:
                await drive_and_check(dut, 1, 0x00000100, a, b, 0x00000010, 1, op, 0, 0)
                await drive_and_check(dut, 0, 0x00000100, a, b, 0x00000010, 1, op, 0, 0)
                count += 2

    dut._log.info(f"Passed {count} exhaustive signed/unsigned comparator edge cases.")


@cocotb.test()
async def test_jal_jalr_and_alignment(dut):
    # JAL forward and backward (negative imm)
    await drive_and_check(dut, 1, 0x00000100, 0, 0, 0x00000020, 0, 0, 1, 0)
    await drive_and_check(dut, 1, 0x00000100, 0, 0, 0xFFFFFFFC, 0, 0, 1, 0)

    # JALR bit-0 clearing: odd sum with bit 1 = 0 -> aligned redirect!
    await drive_and_check(dut, 1, 0x00000200, 0x00000300, 0, 0x00000001, 0, 0, 0, 1)
    assert int(dut.target_pc_o.value) == 0x00000300
    assert int(dut.redirect_o.value) == 1
    assert int(dut.misaligned_o.value) == 0

    # JALR bit-0 clearing: sum = 0x303 -> cleared to 0x302 -> misaligned!
    await drive_and_check(dut, 1, 0x00000200, 0x00000300, 0, 0x00000003, 0, 0, 0, 1)
    assert int(dut.target_pc_o.value) == 0x00000302
    assert int(dut.redirect_o.value) == 0
    assert int(dut.misaligned_o.value) == 1

    # Branch NOT taken with misaligned offset (+2) -> must NOT trap
    await drive_and_check(dut, 1, 0x00000100, 5, 6, 2, 1, BR_BEQ, 0, 0)
    assert int(dut.misaligned_o.value) == 0
    assert int(dut.redirect_o.value) == 0

    # Branch TAKEN with misaligned offset (+2) -> must assert misaligned_o and suppress redirect_o
    await drive_and_check(dut, 1, 0x00000100, 5, 5, 2, 1, BR_BEQ, 0, 0)
    assert int(dut.misaligned_o.value) == 1
    assert int(dut.redirect_o.value) == 0

    # Bubble (valid_i == 0) on JAL/JALR -> never redirects or traps
    await drive_and_check(dut, 0, 0x00000100, 0x302, 0, 0, 0, 0, 0, 1)
    assert int(dut.redirect_o.value) == 0
    assert int(dut.misaligned_o.value) == 0

    dut._log.info("Passed all JAL, JALR bit-0 clearing, and alignment checks.")


@cocotb.test()
async def test_branch_unit_random_2k(dut):
    rng = random.Random(202607)
    for _ in range(2000):
        valid = rng.randint(0, 1)
        pc = rng.randrange(0, 0x10000, 4)
        rs1 = rng.getrandbits(32)
        rs2 = rng.getrandbits(32)
        imm = rng.getrandbits(32)
        kind = rng.randrange(4)
        is_br = int(kind == 1)
        is_jal = int(kind == 2)
        is_jalr = int(kind == 3)
        br_op = rng.choice([BR_BEQ, BR_BNE, BR_BLT, BR_BGE, BR_BLTU, BR_BGEU])
        await drive_and_check(dut, valid, pc, rs1, rs2, imm, is_br, br_op, is_jal, is_jalr)

    dut._log.info("Passed 2000 randomized branch_unit vectors with 0 mismatches.")
