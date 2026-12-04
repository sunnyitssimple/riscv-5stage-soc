.section .text.init
.globl _start

.macro CHECK reg, exp, id
    li   x31, \exp
    beq  \reg, x31, 1f
    li   x29, \id
    j    test_fail
1:
.endm

.macro CHECK_REG reg, exp_reg, id
    beq  \reg, \exp_reg, 1f
    li   x29, \id
    j    test_fail
1:
.endm

# Handler convention:
#   x19 = bytes to add to mepc before mret (usually 4; 8 to skip a poison slot)
#   x20 = trap_count
#   x21 = last mcause
#   x22 = last mtval
#   x23 = last mepc
#   x24 = mstatus observed INSIDE handler (MIE must be 0!)
#   x25..x27 = handler scratch (never touched by main)

_start:
    la   x5, trap_handler
    csrw mtvec, x5

    la   x10, mem_canary
    li   x6, 0xCAFEBABE
    sw   x6, 0(x10)
    sw   x0, 4(x10)          # wp_canary at 4(x10) = 0

    li   x19, 4
    li   x20, 0

    # --- 1. ECALL with MIE=1: verify mcause=11, mtval=0, MIE/MPIE stacking,
    #        and wrong-path store immediately after ECALL is squashed ---
    csrsi mstatus, 8         # MIE = 1 before trap
    li   x19, 8              # Handler skips both ecall (+4) and poison store (+8)
    li   x7, 0xBAD0BEEF
    la   x11, ecall_pc
ecall_pc:
    ecall
    sw   x7, 4(x10)          # Younger store behind ecall: MUST be squashed!
    li   x19, 4

    CHECK     x20, 1, 10
    CHECK     x21, 11, 11    # CAUSE_ECALL_M
    CHECK     x22, 0, 12     # mtval = 0
    CHECK_REG x23, x11, 13   # mepc == ecall_pc
    CHECK     x24, 0x1880, 14 # Inside handler: MPP=11, MPIE=1, MIE=0
    csrr x5, mstatus
    CHECK     x5,  0x1888, 15 # After MRET: MPP=11, MPIE=1, MIE=1
    lw   x5, 4(x10)
    CHECK     x5,  0, 16     # Poison store never touched memory!
    csrci mstatus, 8         # Clear MIE=0 for remaining synchronous tests

    # --- 2. EBREAK (mcause=3, mtval=0) ---
    la   x11, ebreak_pc
ebreak_pc:
    ebreak
    CHECK     x20, 2, 20
    CHECK     x21, 3, 21     # CAUSE_BREAKPOINT
    CHECK     x22, 0, 22
    CHECK_REG x23, x11, 23
    CHECK     x24, 0x1800, 24 # MIE was 0 -> MPIE=0, MIE=0 inside handler

    # --- 3. Back-to-back synchronous traps (ECALL immediately followed by EBREAK) ---
    ecall
    ebreak
    CHECK x20, 4, 25
    CHECK x21, 3, 26

    # --- 4. Illegal instructions (0x00000000 and 0xFFFFFFFF) ---
    la   x11, ill0_pc
ill0_pc:
    .word 0x00000000
    CHECK     x20, 5, 30
    CHECK     x21, 2, 31     # CAUSE_ILLEGAL_INSTR
    CHECK     x22, 0x00000000, 32
    CHECK_REG x23, x11, 33

    la   x11, ill1_pc
ill1_pc:
    .word 0xFFFFFFFF
    CHECK     x20, 6, 34
    CHECK     x21, 2, 35
    CHECK     x22, 0xFFFFFFFF, 36
    CHECK_REG x23, x11, 37

    # --- 5. Illegal CSR accesses (RO write & unimplemented CSR read) ---
    # Pure read of mhartid must NOT trap
    csrr x5, mhartid
    CHECK x20, 6, 40

    # CSRRW to read-only mhartid (0xF14) always writes -> MUST trap!
    la   x11, ill_csr_ro_pc
ill_csr_ro_pc:
    csrrw x0, mhartid, x0
    CHECK     x20, 7, 41
    CHECK     x21, 2, 42
    CHECK_REG x23, x11, 43
    CHECK     x22, 0xF1401073, 44 # exact encoding of `csrrw x0, mhartid, x0`

    # Read of unimplemented CSR 0x777 -> MUST trap and preserve rd!
    li   x15, 0x13572468
    la   x11, ill_csr_unimp_pc
ill_csr_unimp_pc:
    csrr x15, 0x777
    CHECK     x20, 8, 45
    CHECK     x21, 2, 46
    CHECK_REG x23, x11, 47
    CHECK     x15, 0x13572468, 48

    # --- 6. Instruction Address Misaligned (mcause=0, mtval=target) ---
    # 6a. Untaken branch with +2 offset (beq x0, x1, +2 -> 0x00100163) must NOT trap
    li   x1, 1
    .word 0x00100163
    CHECK x20, 8, 50

    # 6b. Taken branch with +2 offset (beq x0, x0, +2 -> 0x00000163) MUST trap!
    la   x11, br_mis_pc
br_mis_pc:
    .word 0x00000163
    addi x12, x11, 2
    CHECK     x20, 9, 51
    CHECK     x21, 0, 52     # CAUSE_INST_MISALIGNED
    CHECK_REG x22, x12, 53   # mtval == br_mis_pc + 2
    CHECK_REG x23, x11, 54

    # 6c. JALR with misaligned target (aligned + 2) MUST trap AND preserve rd!
    li   x15, 0x5555AAAA
    la   x14, aligned_dummy
    la   x11, jalr_mis_pc
jalr_mis_pc:
    jalr x15, 2(x14)
    addi x12, x14, 2
    CHECK     x20, 10, 55
    CHECK     x21, 0, 56
    CHECK_REG x22, x12, 57
    CHECK_REG x23, x11, 58
    CHECK     x15, 0x5555AAAA, 59 # Faulting JALR must NOT write link register!

    # --- 7. Load Address Misaligned (mcause=4, mtval=addr, rd preserved) ---
    li   x15, 0xA5A55A5A
    la   x11, lh_mis_pc
lh_mis_pc:
    lh   x15, 1(x10)
    addi x12, x10, 1
    CHECK     x20, 11, 60
    CHECK     x21, 4, 61     # CAUSE_LOAD_MISALIGNED
    CHECK_REG x22, x12, 62
    CHECK_REG x23, x11, 63
    CHECK     x15, 0xA5A55A5A, 64

    la   x11, lw_mis_pc
lw_mis_pc:
    lw   x15, 2(x10)
    addi x12, x10, 2
    CHECK     x20, 12, 65
    CHECK     x21, 4, 66
    CHECK_REG x22, x12, 67
    CHECK_REG x23, x11, 68
    CHECK     x15, 0xA5A55A5A, 69

    # --- 8. Store Address Misaligned (mcause=6, mtval=addr, DMEM untouched) ---
    li   x7, 0xDEAD1234
    la   x11, sh_mis_pc
sh_mis_pc:
    sh   x7, 1(x10)
    addi x12, x10, 1
    CHECK     x20, 13, 70
    CHECK     x21, 6, 71     # CAUSE_STORE_MISALIGNED
    CHECK_REG x22, x12, 72
    CHECK_REG x23, x11, 73
    lw   x5, 0(x10)
    CHECK     x5, 0xCAFEBABE, 74

    la   x11, sw_mis_pc
sw_mis_pc:
    sw   x7, 2(x10)
    addi x12, x10, 2
    CHECK     x20, 14, 75
    CHECK     x21, 6, 76
    CHECK_REG x22, x12, 77
    CHECK_REG x23, x11, 78
    lw   x5, 0(x10)
    CHECK     x5, 0xCAFEBABE, 79

    # PASS
    li   x30, 0x40000000
    li   x31, 1
    sw   x31, 0(x30)
pass_loop:
    j    pass_loop

.align 2
aligned_dummy:
    nop

test_fail:
    li   x30, 0x40000000
    sw   x29, 0(x30)
fail_loop:
    j    fail_loop

.align 2
trap_handler:
    addi x20, x20, 1
    csrr x21, mcause
    csrr x22, mtval
    csrr x23, mepc
    csrr x24, mstatus
    add  x25, x23, x19
    csrw mepc, x25
    mret

.section .data
.align 2
mem_canary:
    .word 0, 0
