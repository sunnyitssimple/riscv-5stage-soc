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
    la   x10, wp_canary
    sw   x0, 0(x10)          # Wrong-path store canary = 0
    li   x20, 0              # Wrong-path register canary = 0
    li   x21, 0xBAD          # Poison value for wrong-path stores

    li   x1, 5
    li   x2, 5
    li   x3, 9
    li   x4, -1              # 0xFFFFFFFF
    li   x5, 0x7FFFFFFF      # INT_MAX
    li   x6, 0x80000000      # INT_MIN

    # --- 1. BEQ (not taken, then taken + wrong-path reg write & store) ---
    beq  x1, x3, fail_10
    beq  x1, x2, ok_10
    addi x20, x0, 1          # Slot 1 (ID when branch is in EX): must flush
    sw   x21, 0(x10)         # Slot 2 (IF when branch is in EX): must flush
fail_10:
    li   x29, 10
    j    test_fail
ok_10:

    # --- 2. BNE (not taken, then taken + swapped wrong-path store & reg write) ---
    bne  x1, x2, fail_11
    bne  x1, x3, ok_11
    sw   x21, 0(x10)         # Slot 1: must flush
    addi x20, x0, 2          # Slot 2: must flush
fail_11:
    li   x29, 11
    j    test_fail
ok_11:

    # --- 3. BLT (signed: equal/greater not taken; sign-crossing taken) ---
    blt  x1, x2, fail_12
    blt  x5, x6, fail_12     # INT_MAX < INT_MIN is FALSE (signed)
    blt  x6, x5, ok_12       # INT_MIN < INT_MAX is TRUE (signed)
    addi x20, x0, 3
fail_12:
    li   x29, 12
    j    test_fail
ok_12:

    # --- 4. BGE (signed: lesser not taken; equal & sign-crossing taken) ---
    bge  x4, x1, fail_13     # -1 >= 5 is FALSE
    bge  x1, x2, ok_13a      # 5 >= 5 is TRUE
fail_13:
    li   x29, 13
    j    test_fail
ok_13a:
    bge  x5, x6, ok_13b      # INT_MAX >= INT_MIN is TRUE
    j    fail_13
ok_13b:

    # --- 5. BLTU (unsigned: 0xFFFFFFFF < 5 FALSE; INT_MAX < INT_MIN TRUE) ---
    bltu x1, x2, fail_14
    bltu x4, x1, fail_14     # 0xFFFFFFFF < 5 is FALSE (unsigned)
    bltu x5, x6, ok_14       # 0x7FFFFFFF < 0x80000000 is TRUE (unsigned)
    addi x20, x0, 5
fail_14:
    li   x29, 14
    j    test_fail
ok_14:

    # --- 6. BGEU (unsigned: INT_MAX >= INT_MIN FALSE; equal & -1 >= 5 TRUE) ---
    bgeu x5, x6, fail_15
    bgeu x1, x2, ok_15a
fail_15:
    li   x29, 15
    j    test_fail
ok_15a:
    bgeu x4, x1, ok_15b      # 0xFFFFFFFF >= 5 is TRUE (unsigned)
    j    fail_15
ok_15b:

    # --- 7. Backward branch (loop counting down 4 -> 0, sum = 10) ---
    li   x7, 4
    li   x8, 0
bwd_loop:
    add  x8, x8, x7
    addi x7, x7, -1
    bne  x7, x0, bwd_loop
    CHECK x8, 10, 20

    # --- 8. JAL + JALR (verify exact link PC + odd bit-0 clearing + wrong-path flush) ---
    jal  x15, sub_target
ret_pc_lbl:
    addi x20, x20, 0         # Valid landing instruction
    la   x16, ret_pc_lbl
    beq  x15, x16, ok_jal_link
    li   x29, 21
    j    test_fail
ok_jal_link:
    CHECK x17, 0x42, 22

    # --- 9. Confirm wrong-path register and memory canaries were NEVER touched ---
    CHECK x20, 0, 30
    lw   x22, 0(x10)
    CHECK x22, 0, 31

    # PASS
    li   x30, 0x40000000
    li   x31, 1
    sw   x31, 0(x30)
pass_loop:
    j    pass_loop

sub_target:
    li   x17, 0x42
    jalr x18, 1(x15)         # Target = (ret_pc_lbl + 1) & ~1 == ret_pc_lbl!
    addi x20, x0, 99         # Wrong path after JALR: must flush
    sw   x21, 0(x10)         # Wrong path after JALR: must flush

test_fail:
    li   x30, 0x40000000
    sw   x29, 0(x30)
fail_loop:
    j    fail_loop

.section .data
.align 2
wp_canary:
    .word 0x00000000
