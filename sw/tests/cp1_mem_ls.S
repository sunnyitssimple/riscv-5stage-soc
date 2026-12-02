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
    # 1. Verify .rodata string ("RV32") and .data word (0x817AFE05) in DMEM
    la   x1, ro_tag
    lw   x2, 0(x1)
    CHECK x2, 0x32335652, 2

    la   x3, init_pattern
    lw   x4, 0(x3)
    CHECK x4, 0x817AFE05, 3

    # 2. All 4 byte offsets with LB (signed) and LBU (unsigned)
    lb   x5, 0(x3)
    CHECK x5, 0x00000005, 10
    lbu  x5, 0(x3)
    CHECK x5, 0x00000005, 11
    lb   x5, 1(x3)
    CHECK x5, 0xFFFFFFFE, 12
    lbu  x5, 1(x3)
    CHECK x5, 0x000000FE, 13
    lb   x5, 2(x3)
    CHECK x5, 0x0000007A, 14
    lbu  x5, 2(x3)
    CHECK x5, 0x0000007A, 15
    lb   x5, 3(x3)
    CHECK x5, 0xFFFFFF81, 16
    lbu  x5, 3(x3)
    CHECK x5, 0x00000081, 17

    # 3. Both halfword offsets with LH (signed) and LHU (unsigned)
    lh   x5, 0(x3)
    CHECK x5, 0xFFFFFE05, 20
    lhu  x5, 0(x3)
    CHECK x5, 0x0000FE05, 21
    lh   x5, 2(x3)
    CHECK x5, 0xFFFF817A, 22
    lhu  x5, 2(x3)
    CHECK x5, 0x0000817A, 23

    # 4. SW, SB (lanes 0..3), and SH (lanes 0, 2) neighbor-byte preservation
    la   x10, scratch_word
    li   x11, 0x11223344
    sw   x11, 0(x10)
    lw   x5,  0(x10)
    CHECK x5, 0x11223344, 30

    li   x12, 0xDEADBEAA
    sb   x12, 0(x10)
    lw   x5,  0(x10)
    CHECK x5, 0x112233AA, 31

    li   x12, 0xDEADBEBB
    sb   x12, 1(x10)
    lw   x5,  0(x10)
    CHECK x5, 0x1122BBAA, 32

    li   x12, 0xDEADBECC
    sb   x12, 2(x10)
    lw   x5,  0(x10)
    CHECK x5, 0x11CCBBAA, 33

    li   x12, 0xDEADBEDD
    sb   x12, 3(x10)
    lw   x5,  0(x10)
    CHECK x5, 0xDDCCBBAA, 34

    li   x12, 0xCAFE1234
    sh   x12, 0(x10)
    lw   x5,  0(x10)
    CHECK x5, 0xDDCC1234, 35

    li   x12, 0xCAFE5678
    sh   x12, 2(x10)
    lw   x5,  0(x10)
    CHECK x5, 0x56781234, 36

    # 5. Negative immediate offset load
    addi x13, x10, 16
    lw   x5, -16(x13)
    CHECK x5, 0x56781234, 37

    # PASS
    li   x30, 0x40000000
    li   x31, 1
    sw   x31, 0(x30)
pass_loop:
    j    pass_loop

test_fail:
    li   x30, 0x40000000
    sw   x29, 0(x30)
fail_loop:
    j    fail_loop

.section .rodata
.align 2
ro_tag:
    .ascii "RV32"

.section .data
.align 2
init_pattern:
    .word 0x817AFE05
scratch_word:
    .word 0x00000000
