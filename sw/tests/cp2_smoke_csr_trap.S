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
    # 1. Install trap handler in mtvec
    la   x5, trap_handler
    csrw mtvec, x5
    csrr x6, mtvec
    bne  x5, x6, fail_2

    # 2. Check misa (RV32I) and mhartid (0)
    csrr x5, misa
    CHECK x5, 0x40000100, 3
    csrr x5, mhartid
    CHECK x5, 0, 4

    # 3. Back-to-back ALU->CSR and CSR->ALU forwarding on mscratch
    li   x5, 0x12345678
    csrw mscratch, x5
    csrr x6, mscratch
    addi x7, x6, 1
    CHECK x7, 0x12345679, 5

    # 4. Verify mcycle and minstret advance monotonically back-to-back
    csrr x5, mcycle
    csrr x6, mcycle
    bltu x5, x6, ok_mcycle
    li   x29, 6
    j    test_fail
ok_mcycle:
    csrr x5, minstret
    csrr x6, minstret
    bltu x5, x6, ok_minstret
    li   x29, 7
    j    test_fail
ok_minstret:

    # 5. Synchronous ECALL -> handler advances mepc by 4 -> MRET resumes cleanly
    li   x20, 0              # trap count
    li   x21, 0              # last mcause
    ecall
    CHECK x20, 1, 10
    CHECK x21, 11, 11

    # 6. Live CLINT timer interrupt -> handler clears mtimecmp -> MRET resumes
    li   x10, 0x02000000     # CLINT base
    li   x11, 0xBFF8
    add  x12, x10, x11       # &mtime_lo
    lw   x13, 0(x12)         # current mtime_lo
    lw   x14, 4(x12)         # current mtime_hi
    addi x13, x13, 40        # fire ~40 cycles ahead

    # Safe 64-bit mtimecmp write: hi=0xFFFFFFFF, then lo, then real hi
    li   x15, 0x4000
    add  x16, x10, x15       # &mtimecmp_lo
    li   x17, -1
    sw   x17, 4(x16)
    sw   x13, 0(x16)
    sw   x14, 4(x16)

    # Enable mie.MTIE (bit 7) and mstatus.MIE (bit 3)
    li   x5, 0x80
    csrs mie, x5
    csrsi mstatus, 8

    # Bounded wait loop until timer IRQ increments x20 to 2
    li   x8, 2
    li   x9, 200
wait_irq:
    beq  x20, x8, irq_done
    addi x9, x9, -1
    bne  x9, x0, wait_irq
    li   x29, 20             # Timed out waiting for timer IRQ
    j    test_fail

irq_done:
    csrci mstatus, 8         # Disable global interrupts
    CHECK x21, 0x80000007, 21

    # PASS
    li   x30, 0x40000000
    li   x31, 1
    sw   x31, 0(x30)
pass_loop:
    j    pass_loop

fail_2:
    li   x29, 2
test_fail:
    li   x30, 0x40000000
    sw   x29, 0(x30)
fail_loop:
    j    fail_loop

# =============================================================================
# Machine-Mode Trap Handler (uses x24..x27 exclusively so main regs stay intact)
# =============================================================================
.align 2
trap_handler:
    addi x20, x20, 1
    csrr x21, mcause

    # Check for ECALL (mcause == 11)
    li   x24, 11
    beq  x21, x24, handle_ecall

    # Check for Machine Timer Interrupt (mcause == 0x80000007)
    li   x24, 0x80000007
    beq  x21, x24, handle_timer_irq

    # Unexpected trap cause
    li   x29, 99
    j    test_fail

handle_ecall:
    csrr x25, mepc
    addi x25, x25, 4
    csrw mepc, x25
    mret

handle_timer_irq:
    # Clear MTIP by setting mtimecmp = 0xFFFF_FFFF_FFFF_FFFF
    li   x25, 0x02004000
    li   x26, -1
    sw   x26, 4(x25)
    sw   x26, 0(x25)
    mret
