import random
import cocotb
from cocotb.triggers import Timer

# Constants matching rtl/core/riscv_defs.svh
(
    ALU_ADD, ALU_SUB, ALU_AND, ALU_OR, ALU_XOR,
    ALU_SLL, ALU_SRL, ALU_SRA, ALU_SLT, ALU_SLTU, ALU_PASS_B,
) = range(11)

MASK32 = 0xFFFFFFFF


def to_signed32(val: int) -> int:
    val &= MASK32
    return val - 0x100000000 if (val & 0x80000000) else val


def golden_alu(op: int, a: int, b: int) -> int:
    a &= MASK32
    b &= MASK32
    shamt = b & 0x1F

    if op == ALU_ADD:
        return (a + b) & MASK32
    if op == ALU_SUB:
        return (a - b) & MASK32
    if op == ALU_AND:
        return a & b
    if op == ALU_OR:
        return a | b
    if op == ALU_XOR:
        return a ^ b
    if op == ALU_SLL:
        return (a << shamt) & MASK32
    if op == ALU_SRL:
        return a >> shamt
    if op == ALU_SRA:
        return (to_signed32(a) >> shamt) & MASK32
    if op == ALU_SLT:
        return 1 if to_signed32(a) < to_signed32(b) else 0
    if op == ALU_SLTU:
        return 1 if a < b else 0
    if op == ALU_PASS_B:
        return b
    return 0


async def check_vector(dut, op: int, a: int, b: int):
    dut.alu_op_i.value = op
    dut.op_a_i.value = a & MASK32
    dut.op_b_i.value = b & MASK32
    await Timer(1, unit="ns")

    exp = golden_alu(op, a, b)
    got = int(dut.result_o.value)
    assert got == exp, (
        f"ALU MISMATCH: op={op} a=0x{a:08x} b=0x{b:08x} "
        f"expected=0x{exp:08x} got=0x{got:08x}"
    )


@cocotb.test()
async def test_alu_directed_corners(dut):
    corners = [
        # 32-bit wraparound (ADD / SUB)
        (ALU_ADD, 0xFFFFFFFF, 0x00000001),
        (ALU_ADD, 0x7FFFFFFF, 0x00000001),
        (ALU_ADD, 0x80000000, 0x80000000),
        (ALU_SUB, 0x00000000, 0x00000001),
        (ALU_SUB, 0x80000000, 0x00000001),
        (ALU_SUB, 0x7FFFFFFF, 0xFFFFFFFF),
        # Shifts by 0, 1, 31, and upper bits of op_b non-zero (must mask to 5 bits)
        (ALU_SLL, 0x80000001, 0),
        (ALU_SLL, 0x00000001, 31),
        (ALU_SLL, 0x00000001, 0xFFFFFFE0),  # low 5 bits = 0
        (ALU_SLL, 0x12345678, 0xFFFFFFE4),  # low 5 bits = 4
        (ALU_SRL, 0x80000001, 0),
        (ALU_SRL, 0x80000000, 31),
        (ALU_SRL, 0x80000000, 1),
        (ALU_SRL, 0x80000000, 0xFFFFFFDF),  # low 5 bits = 31
        # Arithmetic right shift (sign extension on negative vs zero-fill on positive)
        (ALU_SRA, 0x80000000, 0),
        (ALU_SRA, 0x80000000, 1),
        (ALU_SRA, 0x80000000, 31),
        (ALU_SRA, 0x80000000, 0xFFFFFFDF),  # low 5 bits = 31 -> 0xFFFFFFFF
        (ALU_SRA, 0x7FFFFFFF, 1),
        (ALU_SRA, 0x7FFFFFFF, 31),          # positive -> 0x00000000
        (ALU_SRA, 0xF0000000, 4),           # 0xFF000000
        # Signed vs unsigned compare with sign bit set
        (ALU_SLT,  0x80000000, 0x00000000),
        (ALU_SLT,  0x00000000, 0x80000000),
        (ALU_SLT,  0xFFFFFFFF, 0x00000001),
        (ALU_SLT,  0x7FFFFFFF, 0x80000000),
        (ALU_SLT,  0x80000000, 0x7FFFFFFF),
        (ALU_SLT,  0x80000000, 0x80000000),
        (ALU_SLTU, 0x80000000, 0x00000000),
        (ALU_SLTU, 0x00000000, 0x80000000),
        (ALU_SLTU, 0xFFFFFFFF, 0x00000001),
        (ALU_SLTU, 0x7FFFFFFF, 0x80000000),
        (ALU_SLTU, 0x80000000, 0x7FFFFFFF),
        (ALU_SLTU, 0xFFFFFFFF, 0xFFFFFFFF),
        # Bitwise and PASS_B (LUI)
        (ALU_AND, 0xA5A5A5A5, 0x0F0F0F0F),
        (ALU_OR,  0xA5A5A5A5, 0x0F0F0F0F),
        (ALU_XOR, 0xA5A5A5A5, 0xFFFFFFFF),
        (ALU_PASS_B, 0xDEADBEEF, 0x12345000),
        (ALU_PASS_B, 0xFFFFFFFF, 0x00000000),
        # Unused opcode must cleanly return 0
        (15, 0x12345678, 0x9ABCDEF0),
    ]

    for op, a, b in corners:
        await check_vector(dut, op, a, b)

    dut._log.info(f"Passed {len(corners)} directed ALU corner cases.")


@cocotb.test()
async def test_alu_random_10k(dut):
    rng = random.Random(202605)
    num_vectors = 10000

    for _ in range(num_vectors):
        op = rng.randrange(11)
        a = rng.getrandbits(32)
        b = rng.getrandbits(32)
        await check_vector(dut, op, a, b)

    dut._log.info(f"Passed {num_vectors} randomized ALU vectors with 0 mismatches.")
