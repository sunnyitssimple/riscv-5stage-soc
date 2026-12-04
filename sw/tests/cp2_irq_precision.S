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

# Register allocation:
#   s0 (x8)  = delta counter (sweep)
#   s1 (x9)  = delta_end
#   s2 (x18) = &work_buf
#   s3 (x19) = golden worker result
#   s4 (x20) = golden work_buf[0]
#   s5 (x21) = golden work_buf[1]
#   s6 (x22) = timer_irq_count (incremented by handler)
#   s7 (x23) = ecall_count (incremented by handler)
#   x24..x27 = trap handler scratch ONLY

_start:
    la   x5, trap_handler
    csrw mtvec, x5

    la   s2, work_buf
    li   s6, 0
    li   s7, 0

    # =========================================================================
    # Part 1: Interrupt Masking (MTIP=1 with MTIE=0 or MIE=0 must NOT trap)
    # =========================================================================
    # Force MTIP = 1 immediately by setting mtimecmp = 0
    li   x5, 0x02004000
    sw   x0, 0(x5)
    sw   x0, 4(x5)
    nop
    nop
    csrr x6, mip
    CHECK x6, 0x80, 2            # mip.MTIP must read 1

    # Case A: MIE=1, MTIE=0 -> no IRQ
    csrw  mie, x0
    csrsi mstatus, 8
    nop
    nop
    nop
    CHECK s6, 0, 3

    # Case B: MIE=0, MTIE=1 -> no IRQ
    csrci mstatus, 8
    li    x6, 0x80
    csrw  mie, x6
    nop
    nop
    nop
    CHECK s6, 0, 4

    # Case C: Both enabled -> IRQ fires immediately and clears mtimecmp
    csrsi mstatus, 8
    nop
    nop
    nop
    csrci mstatus, 8
    CHECK s6, 1, 5

    # =========================================================================
    # Part 2: Interrupt Deferral on ECALL and MRET
    # =========================================================================
    # Inside ECALL handler, set mtimecmp=0 so MTIP=1 while MRET executes with MPIE=1.
    # MRET must complete cleanly and return to after_defer_ecall, where the deferred
    # timer IRQ then fires with mepc == after_defer_ecall (NOT mret's PC!).
    li    s6, 0
    li    s7, 0
    li    x6, 0x80
    csrw  mie, x6
    csrsi mstatus, 8
    ecall                        # Handler arms mtimecmp=0 before executing mret!
after_defer_ecall:
    nop
    nop
    csrci mstatus, 8
    CHECK s7, 1, 10              # ECALL ran
    CHECK s6, 1, 11              # Deferred timer IRQ fired cleanly after MRET
    la    x6, after_defer_ecall
    CHECK_REG x26, x6, 12        # Timer IRQ saved mepc == after_defer_ecall!

    # =========================================================================
    # Part 3: Compute Golden Reference of Worker (Interrupts Disabled)
    # =========================================================================
    csrci mstatus, 8
    jal   ra, worker_fn
    mv    s3, a0                 # Golden checksum
    lw    s4, 0(s2)              # Golden work_buf[0]
    lw    s5, 4(s2)              # Golden work_buf[1]

    # Sanity-check non-zero expected checksum (computed by 2 iterations of worker_fn)
    CHECK s3, 0x000000D4, 20       # 2 iterations of worker_fn -> 212 (0xD4)

    # =========================================================================
    # Part 4: 49-Cycle Timer-IRQ Arrival Sweep Across Active Stalls & Flushes
    # =========================================================================
    li    s0, 10                 # Start delta = 10 cycles
    li    s1, 59                 # Sweep delta = 10..58 (every pipeline slot!)

sweep_loop:
    li    s6, 0                  # Reset timer IRQ count for this iteration

    # Read current 64-bit mtime safely (hi-lo-hi pattern)
    li    x5, 0x0200BFF8
read_mtime:
    lw    x6, 4(x5)              # hi1
    lw    x7, 0(x5)              # lo
    lw    x10, 4(x5)             # hi2
    bne   x6, x10, read_mtime

    # target = mtime + delta (handle 32-bit carry)
    add   x11, x7, s0
    sltu  x12, x11, x7
    add   x13, x6, x12

    # Safe 64-bit write to mtimecmp: hi=-1, then lo, then real hi
    li    x5, 0x02004000
    li    x14, -1
    sw    x14, 4(x5)
    sw    x11, 0(x5)
    sw    x13, 4(x5)

    # Enable global interrupts and immediately run the hazard-heavy worker
    csrsi mstatus, 8
    jal   ra, worker_fn

    # Bounded wait in case delta landed just past worker_fn's final instruction
    li    x15, 100
wait_sweep_irq:
    bne   s6, x0, sweep_irq_seen
    addi  x15, x15, -1
    bne   x15, x0, wait_sweep_irq
    li    x29, 30                # Timed out waiting for sweep timer IRQ
    j     test_fail

sweep_irq_seen:
    csrci mstatus, 8

    # Verify exact architectural identity: zero lost/duplicated ops or stores!
    CHECK     s6, 1, 31          # Exactly 1 timer IRQ fired
    CHECK_REG a0, s3, 32         # Worker checksum identical to golden
    lw        x6, 0(s2)
    CHECK_REG x6, s4, 33         # work_buf[0] identical to golden
    lw        x6, 4(s2)
    CHECK_REG x6, s5, 34         # work_buf[1] identical to golden

    addi  s0, s0, 1
    blt   s0, s1, sweep_loop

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

# =============================================================================
# Hazard-Heavy Worker (~48 cycles):
#   Exercises RAW forwarding, SW->LW LAS stall, LW->ADD load-use stall,
#   taken branch flush, untaken branch, and JAL/JALR call-return.
# =============================================================================
worker_fn:
    mv   t6, ra                  # Save return address without stack
    sw   x0, 0(s2)
    sw   x0, 4(s2)
    li   a0, 11                  # Running accumulator
    li   a1, 2                   # 2 iterations

w_loop:
    # RAW forwarding chain
    addi a2, a0, 7
    add  a3, a2, a0
    xor  a4, a3, a1

    # Store -> immediate Load same word (LAS stall) -> immediate Add (load-use stall)
    sw   a4, 0(s2)
    lw   a5, 0(s2)
    add  a0, a5, a2

    # Untaken branch followed by taken branch (2-cycle flush bubble)
    beq  a1, x0, w_skip
    bne  a1, x0, w_taken
w_skip:
    addi a0, a0, 0x777           # Must never execute
w_taken:
    # Call helper via JAL / JALR
    jal  ra, worker_helper

    # Accumulate into work_buf[1] (catches any duplicated or skipped store!)
    lw   a6, 4(s2)
    add  a6, a6, a0
    sw   a6, 4(s2)

    addi a1, a1, -1
    bne  a1, x0, w_loop

    mv   ra, t6
    ret

worker_helper:
    addi a0, a0, 13
    ret

# =============================================================================
# Trap Handler (clobbers ONLY x24..x27; records last timer IRQ mepc in x26)
# =============================================================================
.align 2
trap_handler:
    csrr x24, mcause
    li   x25, 11
    beq  x24, x25, h_ecall

    li   x25, 0x80000007
    beq  x24, x25, h_timer

    li   x29, 99                 # Unexpected trap cause!
    j    test_fail

h_ecall:
    addi s7, s7, 1
    # Arm CLINT so MTIP=1 while MRET executes (tests IRQ deferral on MRET)
    li   x25, 0x02004000
    sw   x0, 0(x25)
    sw   x0, 4(x25)
    csrr x25, mepc
    addi x25, x25, 4
    csrw mepc, x25
    mret

h_timer:
    addi s6, s6, 1
    csrr x26, mepc               # Record exact interrupted PC for verification
    # Clear MTIP by setting mtimecmp = 0xFFFF_FFFF_FFFF_FFFF
    li   x25, 0x02004000
    li   x27, -1
    sw   x27, 4(x25)
    sw   x27, 0(x25)
    mret

.section .data
.align 2
work_buf:
    .word 0, 0
