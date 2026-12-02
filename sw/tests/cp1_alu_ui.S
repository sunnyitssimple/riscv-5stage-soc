.section .text.init
.globl _start

.macro CHECK reg, exp, id
    li   x31, \exp
    beq  \reg, x31, 1f
    li   x29, \id
    j    test_fail
1:
.endm

_start:
    # --- AUIPC at exact known PCs (0x00000000 and 0x00000004) ---
    auipc x10, 0x12          # x10 = 0x00000000 + 0x00012000 = 0x00012000
    auipc x11, 0             # x11 = 0x00000004
    CHECK x10, 0x00012000, 2
    CHECK x11, 0x00000004, 3

    # --- LUI ---
    lui   x12, 0xABCDE
    CHECK x12, 0xABCDE000, 4
    lui   x12, 0x00000
    CHECK x12, 0x00000000, 5

    # --- Setup boundary operands ---
    li    x1, 0x7FFFFFFF     # INT_MAX
    li    x2, 0x80000000     # INT_MIN
    li    x3, 0xFFFFFFFF     # -1
    li    x4, 0              # 0
    li    x5, 15             # +15
    li    x6, -5             # 0xFFFFFFFB
    li    x8, 0xFFFFFFE4     # low 5 bits = 4 (tests shift masking)

    # --- R-type arithmetic & logic ---
    add   x7, x1, x5         # INT_MAX + 15 = 0x8000000E
    CHECK x7, 0x8000000E, 10
    add   x7, x2, x2         # INT_MIN + INT_MIN = 0
    CHECK x7, 0x00000000, 11
    sub   x7, x4, x5         # 0 - 15 = -15
    CHECK x7, 0xFFFFFFF1, 12
    sub   x7, x2, x3         # INT_MIN - (-1) = 0x80000001
    CHECK x7, 0x80000001, 13
    and   x7, x1, x3
    CHECK x7, 0x7FFFFFFF, 14
    or    x7, x1, x2
    CHECK x7, 0xFFFFFFFF, 15
    xor   x7, x1, x3
    CHECK x7, 0x80000000, 16
    sll   x7, x5, x8         # 15 << 4 = 0xF0
    CHECK x7, 0x000000F0, 17
    srl   x7, x2, x8         # 0x80000000 >> 4 = 0x08000000
    CHECK x7, 0x08000000, 18
    sra   x7, x2, x8         # 0x80000000 >>> 4 = 0xF8000000
    CHECK x7, 0xF8000000, 19
    sra   x7, x1, x8         # 0x7FFFFFFF >>> 4 = 0x07FFFFFF
    CHECK x7, 0x07FFFFFF, 20
    slt   x7, x2, x1         # INT_MIN < INT_MAX -> 1
    CHECK x7, 1, 21
    slt   x7, x1, x2         # INT_MAX < INT_MIN -> 0
    CHECK x7, 0, 22
    sltu  x7, x2, x1         # 0x80000000 < 0x7FFFFFFF -> 0
    CHECK x7, 0, 23
    sltu  x7, x1, x2         # 0x7FFFFFFF < 0x80000000 -> 1
    CHECK x7, 1, 24

    # --- I-type arithmetic & logic ---
    addi  x7, x3, 1          # -1 + 1 = 0
    CHECK x7, 0x00000000, 30
    addi  x7, x4, -2048      # minimum 12-bit signed imm
    CHECK x7, 0xFFFFF800, 31
    slti  x7, x6, 0          # -5 < 0 -> 1
    CHECK x7, 1, 32
    slti  x7, x5, -1         # 15 < -1 -> 0
    CHECK x7, 0, 33
    sltiu x7, x3, 0          # 0xFFFFFFFF < 0 -> 0
    CHECK x7, 0, 34
    sltiu x7, x4, 1          # 0 < 1 -> 1
    CHECK x7, 1, 35
    xori  x7, x5, -1         # ~15 = 0xFFFFFFF0
    CHECK x7, 0xFFFFFFF0, 36
    ori   x7, x4, 0x5A5
    CHECK x7, 0x000005A5, 37
    andi  x7, x3, 0x0FF
    CHECK x7, 0x000000FF, 38
    slli  x7, x3, 31         # 0xFFFFFFFF << 31 = 0x80000000
    CHECK x7, 0x80000000, 39
    srli  x7, x2, 31         # 0x80000000 >> 31 = 1
    CHECK x7, 0x00000001, 40
    srai  x7, x2, 31         # 0x80000000 >>> 31 = 0xFFFFFFFF
    CHECK x7, 0xFFFFFFFF, 41

    # --- Writes to x0 must be completely ignored ---
    addi  x0, x0, 123
    lui   x0, 0x12345
    add   x0, x1, x2
    addi  x7, x0, 0
    CHECK x7, 0, 50

    # --- PASS ---
    li    x30, 0x40000000
    li    x31, 1
    sw    x31, 0(x30)
pass_loop:
    j     pass_loop

test_fail:
    li    x30, 0x40000000
    sw    x29, 0(x30)
fail_loop:
    j     fail_loop
