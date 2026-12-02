.section .text.init
.globl _start

_start:
    # --- Step C: U-type, I-type, and R-type ALU operations (3 NOPs between dependencies) ---
    lui   x1, 0x10000       # x1 = 0x10000000 (DMEM base)
    auipc x2, 0             # x2 = 0x00000004 (PC of this auipc)
    addi  x3, x0, 15        # x3 = 15 (0x0000000F)
    addi  x4, x0, -5        # x4 = -5 (0xFFFFFFFB)
    nop
    nop
    nop

    add   x5, x3, x4        # x5  = 10         (0x0000000A)
    sub   x6, x3, x4        # x6  = 20         (0x00000014)
    xor   x7, x3, x4        # x7  = 0xFFFFFFF4
    or    x8, x3, x4        # x8  = 0xFFFFFFFF
    and   x9, x3, x4        # x9  = 0x0000000B
    slt   x10, x4, x3       # x10 = 1          (signed: -5 < 15)
    sltu  x11, x4, x3       # x11 = 0          (unsigned: 0xFFFFFFFB < 15)
    slli  x12, x3, 4        # x12 = 0x000000F0
    srai  x13, x4, 1        # x13 = 0xFFFFFFFD (-3)
    srli  x14, x4, 1        # x14 = 0x7FFFFFFD
    addi  x0, x3, 99        # x0 must remain 0
    nop
    nop
    nop

    # --- Step D: Initialized DMEM loads, stores (SW/SH/SB), and read-back ---
    lw    x15, 0(x1)        # x15 = 0xCAFEBABE (from .data @ 0x10000000)
    sw    x5,  4(x1)        # DMEM[1] = 0x0000000A
    sw    x6,  8(x1)        # DMEM[2] = 0x00000014
    sb    x3,  13(x1)       # DMEM[3] byte 1 = 0x0F -> 0x00000F00
    sh    x12, 14(x1)       # DMEM[3] upper half = 0x00F0 -> 0x00F00F00
    nop
    nop
    nop

    lw    x16, 4(x1)        # x16 = 0x0000000A
    lw    x17, 8(x1)        # x17 = 0x00000014
    lb    x18, 0(x1)        # x18 = 0xFFFFFFBE (sign-extended 0xBE)
    lbu   x19, 0(x1)        # x19 = 0x000000BE (zero-extended 0xBE)
    lh    x20, 2(x1)        # x20 = 0xFFFFCAFE (sign-extended 0xCAFE)
    lhu   x21, 2(x1)        # x21 = 0x0000CAFE (zero-extended 0xCAFE)
    lw    x24, 12(x1)       # x24 = 0x00F00F00 (verifies SB + SH neighbor preservation)
    nop
    nop
    nop

    # --- Distance-3 RAW (2 NOPs): exercises WB-to-ID regfile bypass ---
    addi  x22, x0, 42       # x22 = 42
    nop
    nop
    addi  x23, x22, 8       # x23 = 50
    nop
    nop
    nop
    nop

.section .data
.align 2
init_word:
    .word 0xCAFEBABE
