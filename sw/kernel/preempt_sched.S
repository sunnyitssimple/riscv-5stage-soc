.section .text.init
.globl _start

.equ CLINT_MTIMECMP, 0x02004000
.equ CLINT_MTIME,    0x0200BFF8
.equ UART_BASE,      0x20000000
.equ GPIO_BASE,      0x20010000
.equ HALT_ADDR,      0x40000000

.equ TIME_SLICE,     360
.equ ITER_TARGET,    5

.macro CHECK reg, exp, id
    li   t6, \exp
    beq  \reg, t6, 1f
    li   a7, \id
    j    sched_fail
1:
.endm

# =============================================================================
# Boot & Scheduler Initialization
# =============================================================================
_start:
    # 1. Configure UART fast simulation divider (8 clocks/bit) and clear GPIO
    li   t0, UART_BASE
    li   t1, 8
    sw   t1, 12(t0)              # UART_CLKDIV = 8

    li   t0, GPIO_BASE
    sw   x0, 0(t0)               # GPIO_OUT = 0

    # 2. Install machine trap handler
    la   t0, trap_handler
    csrw mtvec, t0

    # 3. Initialize shared scheduler state
    la   t0, current_task
    sw   x0, 0(t0)
    la   t0, switch_count
    sw   x0, 0(t0)
    la   t0, task_a_iters
    sw   x0, 0(t0)
    la   t0, task_b_iters
    sw   x0, 0(t0)
    la   t0, task_a_done
    sw   x0, 0(t0)
    la   t0, task_b_done
    sw   x0, 0(t0)

    # 4. Build initial 128-byte context frame for Task A
    la   t0, stack_a_top
    addi t0, t0, -128
    la   t1, task_a
    sw   t1, 124(t0)             # Initial mepc = task_a
    la   t2, tcb_sp
    sw   t0, 0(t2)               # tcb_sp[0] = sp_a_init

    # 5. Build initial 128-byte context frame for Task B
    la   t0, stack_b_top
    addi t0, t0, -128
    la   t1, task_b
    sw   t1, 124(t0)             # Initial mepc = task_b
    la   t2, tcb_sp
    sw   t0, 4(t2)               # tcb_sp[1] = sp_b_init

    # 6. Arm first CLINT timer slice (mtime + TIME_SLICE)
    jal  ra, arm_next_slice

    # 7. Enable mie.MTIE (bit 7) and set mstatus.MPIE=1 (bit 7, MIE stays 0)
    #    so mret atomically enters Task A with global interrupts enabled
    li   t0, 0x80
    csrw mie, t0
    csrs mstatus, t0

    # 8. Launch Task A via the standard context-restore path
    la   t0, tcb_sp
    lw   sp, 0(t0)
    j    restore_and_mret

# =============================================================================
# Helper: Safe 64-Bit CLINT Re-Arm (mtimecmp = mtime + TIME_SLICE)
#   Clobbers: t0..t5
# =============================================================================
arm_next_slice:
    li   t0, CLINT_MTIME
1:
    lw   t1, 4(t0)               # hi1
    lw   t2, 0(t0)               # lo
    lw   t3, 4(t0)               # hi2
    bne  t1, t3, 1b

    addi t4, t2, TIME_SLICE
    sltu t5, t4, t2              # 32-bit carry out
    add  t1, t1, t5              # new hi

    li   t0, CLINT_MTIMECMP
    li   t3, -1
    sw   t3, 4(t0)               # Safe 64-bit order: hi = all-1s first
    sw   t4, 0(t0)               # Write new lo
    sw   t1, 4(t0)               # Write new hi
    ret

# =============================================================================
# Helper: Interrupt-Safe UART Putc (a0 = byte to transmit)
#   Clobbers: t0, t1, t2
# =============================================================================
uart_putc:
    csrrci t1, mstatus, 8        # Atomically clear MIE; save old mstatus in t1
    li     t0, UART_BASE
1:
    lw     t2, 8(t0)             # UART_STATUS
    andi   t2, t2, 1             # TX_FULL (bit 0)
    bne    t2, x0, 1b
    sw     a0, 0(t0)             # UART_TXDATA
    andi   t1, t1, 8             # Restore MIE only if it was previously 1
    beq    t1, x0, 2f
    csrsi  mstatus, 8
2:
    ret

# =============================================================================
# Preemptive Round-Robin Trap Handler (128-Byte Full Context Frame)
# =============================================================================
.align 2
trap_handler:
    addi sp, sp, -128
    sw   x1,    0(sp)
    sw   x3,    8(sp)
    sw   x4,   12(sp)
    sw   x5,   16(sp)
    sw   x6,   20(sp)
    sw   x7,   24(sp)
    sw   x8,   28(sp)
    sw   x9,   32(sp)
    sw   x10,  36(sp)
    sw   x11,  40(sp)
    sw   x12,  44(sp)
    sw   x13,  48(sp)
    sw   x14,  52(sp)
    sw   x15,  56(sp)
    sw   x16,  60(sp)
    sw   x17,  64(sp)
    sw   x18,  68(sp)
    sw   x19,  72(sp)
    sw   x20,  76(sp)
    sw   x21,  80(sp)
    sw   x22,  84(sp)
    sw   x23,  88(sp)
    sw   x24,  92(sp)
    sw   x25,  96(sp)
    sw   x26, 100(sp)
    sw   x27, 104(sp)
    sw   x28, 108(sp)
    sw   x29, 112(sp)
    sw   x30, 116(sp)
    sw   x31, 120(sp)
    csrr t0, mepc
    sw   t0,  124(sp)

    # Confirm trap is Machine Timer Interrupt (mcause == 0x80000007)
    csrr t0, mcause
    li   t1, 0x80000007
    beq  t0, t1, sched_tick
    li   a7, 99                  # Unexpected synchronous trap inside scheduler!
    j    sched_fail

sched_tick:
    # 1. Save outgoing task's stack pointer into tcb_sp[current_task]
    la   t0, current_task
    lw   t1, 0(t0)
    slli t2, t1, 2
    la   t3, tcb_sp
    add  t3, t3, t2
    sw   sp, 0(t3)

    # 2. Increment context-switch counter
    la   t4, switch_count
    lw   t5, 0(t4)
    addi t5, t5, 1
    sw   t5, 0(t4)

    # 3. Round-robin select next task (0 <-> 1) and load its stack pointer
    xori t1, t1, 1
    sw   t1, 0(t0)
    slli t2, t1, 2
    la   t3, tcb_sp
    add  t3, t3, t2
    lw   sp, 0(t3)

    # 4. Re-arm CLINT for next time slice
    jal  ra, arm_next_slice

restore_and_mret:
    lw   t0,  124(sp)
    csrw mepc, t0

    lw   x1,    0(sp)
    lw   x3,    8(sp)
    lw   x4,   12(sp)
    lw   x5,   16(sp)
    lw   x6,   20(sp)
    lw   x7,   24(sp)
    lw   x8,   28(sp)
    lw   x9,   32(sp)
    lw   x10,  36(sp)
    lw   x11,  40(sp)
    lw   x12,  44(sp)
    lw   x13,  48(sp)
    lw   x14,  52(sp)
    lw   x15,  56(sp)
    lw   x16,  60(sp)
    lw   x17,  64(sp)
    lw   x18,  68(sp)
    lw   x19,  72(sp)
    lw   x20,  76(sp)
    lw   x21,  80(sp)
    lw   x22,  84(sp)
    lw   x23,  88(sp)
    lw   x24,  92(sp)
    lw   x25,  96(sp)
    lw   x26, 100(sp)
    lw   x27, 104(sp)
    lw   x28, 108(sp)
    lw   x29, 112(sp)
    lw   x30, 116(sp)
    lw   x31, 120(sp)

    addi sp, sp, 128
    mret

# =============================================================================
# Task A: Live Signatures 0x11110001..0x11110008, Toggles GPIO[0], Emits 'A'
#   Expected checksum: 5 * (16 + 15 + ... + 1) = 5 * 136 = 680
# =============================================================================
task_a:
    li   s0, 0x11110001
    li   s1, 0x11110002
    li   s2, 0x11110003
    li   s3, 0x11110004
    li   s4, 0x11110005
    li   s5, 0x11110006
    li   s6, 0x11110007
    li   s7, 0x11110008
    li   s8, 0                   # Outer iteration counter
    li   s9, 0                   # Running accumulator
    li   s11, ITER_TARGET

task_a_outer:
    li   s10, 16                 # Inner loop counter (16..1)
task_a_inner:
    jal  ra, task_a_verify_step
    addi s10, s10, -1
    bne  s10, x0, task_a_inner

    # Outer iteration completed
    addi s8, s8, 1
    la   t0, task_a_iters
    sw   s8, 0(t0)

    # Atomic toggle of GPIO LED[0]
    li   t0, GPIO_BASE
    li   t1, 0x0001
    sw   t1, 16(t0)              # GPIO_OUT_TGL

    # Emit 'A' over UART
    li   a0, 'A'
    jal  ra, uart_putc

    blt  s8, s11, task_a_outer

    # Record final accumulator, light GPIO[8] completion bit, mark done
    la   t0, task_a_accum
    sw   s9, 0(t0)
    li   t0, GPIO_BASE
    li   t1, 0x0100
    sw   t1, 8(t0)               # GPIO_OUT_SET
    la   t0, task_a_done
    li   t1, 1
    sw   t1, 0(t0)

    # Wait until Task B also completes, then run final verification
task_a_wait_b:
    la   t0, task_b_done
    lw   t1, 0(t0)
    beq  t1, x0, task_a_wait_b
    j    verify_and_halt

task_a_verify_step:
    add  t0, s0, s1
    add  t0, t0, s2
    add  t0, t0, s3
    add  t0, t0, s4
    add  t0, t0, s5
    add  t0, t0, s6
    add  t0, t0, s7
    CHECK t0, 0x88880024, 10     # Task A sentinel sum corrupted!

    xor  t1, s0, s1
    xor  t1, t1, s2
    xor  t1, t1, s3
    xor  t1, t1, s4
    xor  t1, t1, s5
    xor  t1, t1, s6
    xor  t1, t1, s7
    CHECK t1, 0x00000008, 11     # Task A sentinel XOR corrupted!

    add  s9, s9, s10
    ret

# =============================================================================
# Task B: Live Signatures 0x02020010..0x02020080, Toggles GPIO[1], Emits 'B'
#   Expected checksum: 5 * 2 * (16 + 15 + ... + 1) = 5 * 272 = 1360
# =============================================================================
task_b:
    li   s0, 0x02020010
    li   s1, 0x02020020
    li   s2, 0x02020030
    li   s3, 0x02020040
    li   s4, 0x02020050
    li   s5, 0x02020060
    li   s6, 0x02020070
    li   s7, 0x02020080
    li   s8, 0                   # Outer iteration counter
    li   s9, 0                   # Running accumulator
    li   s11, ITER_TARGET

task_b_outer:
    li   s10, 16
task_b_inner:
    jal  ra, task_b_verify_step
    addi s10, s10, -1
    bne  s10, x0, task_b_inner

    # Outer iteration completed
    addi s8, s8, 1
    la   t0, task_b_iters
    sw   s8, 0(t0)

    # Atomic toggle of GPIO LED[1]
    li   t0, GPIO_BASE
    li   t1, 0x0002
    sw   t1, 16(t0)              # GPIO_OUT_TGL

    # Emit 'B' over UART
    li   a0, 'B'
    jal  ra, uart_putc

    blt  s8, s11, task_b_outer

    # Record final accumulator, light GPIO[9] completion bit, mark done
    la   t0, task_b_accum
    sw   s9, 0(t0)
    li   t0, GPIO_BASE
    li   t1, 0x0200
    sw   t1, 8(t0)               # GPIO_OUT_SET
    la   t0, task_b_done
    li   t1, 1
    sw   t1, 0(t0)

task_b_idle:
    j    task_b_idle

task_b_verify_step:
    add  t0, s0, s1
    add  t0, t0, s2
    add  t0, t0, s3
    add  t0, t0, s4
    add  t0, t0, s5
    add  t0, t0, s6
    add  t0, t0, s7
    CHECK t0, 0x10100240, 20     # Task B sentinel sum corrupted!

    xor  t1, s0, s1
    xor  t1, t1, s2
    xor  t1, t1, s3
    xor  t1, t1, s4
    xor  t1, t1, s5
    xor  t1, t1, s6
    xor  t1, t1, s7
    CHECK t1, 0x00000080, 21     # Task B sentinel XOR corrupted!

    slli t2, s10, 1
    add  s9, s9, t2
    ret

# =============================================================================
# Final Self-Check (Runs Exclusively from Task A with Interrupts Disabled)
# =============================================================================
verify_and_halt:
    csrci mstatus, 8             # Disable global interrupts

    # Disarm CLINT timer
    li   t0, CLINT_MTIMECMP
    li   t1, -1
    sw   t1, 4(t0)
    sw   t1, 0(t0)

    # 1. Verify iteration counts and arithmetic checksums
    la   t0, task_a_iters
    lw   t1, 0(t0)
    CHECK t1, 5, 30

    la   t0, task_b_iters
    lw   t1, 0(t0)
    CHECK t1, 5, 31

    la   t0, task_a_accum
    lw   t1, 0(t0)
    CHECK t1, 680, 32

    la   t0, task_b_accum
    lw   t1, 0(t0)
    CHECK t1, 1360, 33

    # 2. Verify genuine preemptive context switching occurred (switch_count >= 6)
    la   t0, switch_count
    lw   t1, 0(t0)
    li   t2, 6
    bgeu t1, t2, switches_ok
    li   a7, 34
    j    sched_fail
switches_ok:

    # 3. Verify GPIO_OUT == 0x0303 (bits [9:8] done + bits [1:0] toggled 5x each)
    li   t0, GPIO_BASE
    lw   t1, 0(t0)
    CHECK t1, 0x0303, 35

    # 4. Wait for UART TX to drain completely (TX_EMPTY=1, TX_BUSY=0)
    li   t0, UART_BASE
    li   t3, 3000
wait_tx_idle:
    lw   t1, 8(t0)
    andi t1, t1, 0x12            # Mask TX_BUSY (bit 4) and TX_EMPTY (bit 1)
    li   t2, 0x02                # Expect TX_BUSY=0, TX_EMPTY=1
    beq  t1, t2, tx_drained
    addi t3, t3, -1
    bne  t3, x0, wait_tx_idle
    li   a7, 36
    j    sched_fail
tx_drained:
    # Short settle margin for final looped-back stop bit through 2-flop RX sync
    li   t3, 16
rx_settle:
    addi t3, t3, -1
    bne  t3, x0, rx_settle

    # 5. Drain 10 looped-back UART RX bytes and verify interleaved 'A' & 'B' stream
    li   s0, 0                   # count('A')
    li   s1, 0                   # count('B')
    li   s2, 0                   # A <-> B transition count
    li   s3, 0                   # previous byte
    li   s4, 10                  # expected bytes

drain_rx:
    lw   t1, 4(t0)               # UART_RXDATA
    blt  t1, x0, rx_underflow    # Bit 31 set => RX FIFO empty too early!

    li   t2, 'A'
    beq  t1, t2, got_a
    li   t2, 'B'
    beq  t1, t2, got_b
    li   a7, 38                  # Unexpected byte in UART RX FIFO
    j    sched_fail

got_a:
    addi s0, s0, 1
    j    check_trans
got_b:
    addi s1, s1, 1
check_trans:
    beq  s3, x0, first_byte
    beq  t1, s3, first_byte
    addi s2, s2, 1
first_byte:
    mv   s3, t1
    addi s4, s4, -1
    bne  s4, x0, drain_rx

    CHECK s0, 5, 39              # Must receive 5 'A' bytes
    CHECK s1, 5, 40              # Must receive 5 'B' bytes
    li    t2, 4
    bgeu  s2, t2, interleave_ok
    li    a7, 41                 # Tasks did not interleave on UART!
    j     sched_fail
interleave_ok:
    lw   t1, 4(t0)               # RX FIFO must now be empty (0x80000000)
    CHECK t1, 0x80000000, 42

    # 6. Emit clean console trailer "\nOK\n" for UART log capture
    li   a0, '\n'
    jal  ra, uart_putc
    li   a0, 'O'
    jal  ra, uart_putc
    li   a0, 'K'
    jal  ra, uart_putc
    li   a0, '\n'
    jal  ra, uart_putc

    # PASS
    li   t0, HALT_ADDR
    li   t1, 1
    sw   t1, 0(t0)
pass_loop:
    j    pass_loop

rx_underflow:
    li   a7, 37
sched_fail:
    csrci mstatus, 8
    li   t0, HALT_ADDR
    sw   a7, 0(t0)
fail_loop:
    j    fail_loop

# =============================================================================
# DMEM: Task Control Blocks, Shared Metrics, and Per-Task 512-Byte Stacks
# =============================================================================
.section .data
.align 2
tcb_sp:
    .word 0, 0
current_task:
    .word 0
switch_count:
    .word 0
task_a_iters:
    .word 0
task_b_iters:
    .word 0
task_a_accum:
    .word 0
task_b_accum:
    .word 0
task_a_done:
    .word 0
task_b_done:
    .word 0

.align 4
stack_a_base:
    .space 512
stack_a_top:

.align 4
stack_b_base:
    .space 512
stack_b_top:
