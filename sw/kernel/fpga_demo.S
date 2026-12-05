.section .text.init
.globl _start

.equ CLINT_MTIMECMP, 0x02004000
.equ CLINT_MTIME,    0x0200BFF8
.equ UART_BASE,      0x20000000
.equ GPIO_BASE,      0x20010000

.equ UART_DIV_115200, 868        # 100 MHz / 115200 baud
.equ TIME_SLICE,      25000000   # 250 ms per slice @ 100 MHz

# =============================================================================
# Boot & Preemptive Scheduler Setup
# =============================================================================
_start:
    # 1. Configure UART for 115200 baud and clear LEDs
    li   t0, UART_BASE
    li   t1, UART_DIV_115200
    sw   t1, 12(t0)              # UART_CLKDIV

    li   t0, GPIO_BASE
    sw   x0, 0(t0)               # GPIO_OUT = 0

    # 2. Install machine-mode trap handler
    la   t0, trap_handler
    csrw mtvec, t0

    # 3. Initialize scheduler state
    la   t0, current_task
    sw   x0, 0(t0)
    la   t0, tick_seq
    sw   x0, 0(t0)

    # 4. Prepare initial 128-byte context frames for Task A and Task B
    la   t0, stack_a_top
    addi t0, t0, -128
    la   t1, task_a
    sw   t1, 124(t0)             # Task A entry PC
    la   t2, tcb_sp
    sw   t0, 0(t2)

    la   t0, stack_b_top
    addi t0, t0, -128
    la   t1, task_b
    sw   t1, 124(t0)             # Task B entry PC
    la   t2, tcb_sp
    sw   t0, 4(t2)

    # 5. Arm first 250 ms CLINT slice and enable MTIE + MPIE
    jal  ra, arm_next_slice
    li   t0, 0x80
    csrw mie, t0
    csrs mstatus, t0

    # 6. Launch Task A via mret (atomically enables MIE)
    la   t0, tcb_sp
    lw   sp, 0(t0)
    j    restore_and_mret

# =============================================================================
# Safe 64-Bit CLINT Re-Arm (mtimecmp = mtime + TIME_SLICE)
# =============================================================================
arm_next_slice:
    li   t0, CLINT_MTIME
1:
    lw   t1, 4(t0)               # hi1
    lw   t2, 0(t0)               # lo
    lw   t3, 4(t0)               # hi2
    bne  t1, t3, 1b

    li   t6, TIME_SLICE
    add  t4, t2, t6              # new lo
    sltu t5, t4, t2              # carry out
    add  t1, t1, t5              # new hi

    li   t0, CLINT_MTIMECMP
    li   t3, -1
    sw   t3, 4(t0)               # Safe order: hi = all-1s first
    sw   t4, 0(t0)               # Write new lo
    sw   t1, 4(t0)               # Write new hi
    ret

# =============================================================================
# Interrupt-Safe UART Putc (a0 = byte)
# =============================================================================
uart_putc:
    csrrci t1, mstatus, 8        # Disable MIE while polling TX_FULL
    li     t0, UART_BASE
1:
    lw     t2, 8(t0)             # UART_STATUS
    andi   t2, t2, 1             # TX_FULL
    bne    t2, x0, 1b
    sw     a0, 0(t0)             # UART_TXDATA
    andi   t1, t1, 8
    beq    t1, x0, 2f
    csrsi  mstatus, 8            # Restore MIE if it was enabled
2:
    ret

# =============================================================================
# Machine Timer Trap Handler (Full 30-GPR + mepc Context Switch)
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

    # Save outgoing task stack pointer
    la   t0, current_task
    lw   t1, 0(t0)
    slli t2, t1, 2
    la   t3, tcb_sp
    add  t3, t3, t2
    sw   sp, 0(t3)

    # Increment global tick sequence and toggle heartbeat LED[2]
    la   t4, tick_seq
    lw   t5, 0(t4)
    addi t5, t5, 1
    sw   t5, 0(t4)

    li   t4, GPIO_BASE
    li   t5, 0x0004
    sw   t5, 16(t4)              # GPIO_OUT_TGL LED[2]

    # Switch task 0 <-> 1 and restore incoming stack pointer
    xori t1, t1, 1
    sw   t1, 0(t0)
    slli t2, t1, 2
    la   t3, tcb_sp
    add  t3, t3, t2
    lw   sp, 0(t3)

    # Re-arm next 250 ms slice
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
# Task A: Toggles LED[0], Prints 'A', Mirrors Switches SW[15:8] -> LED[15:8]
# =============================================================================
task_a:
    li   s0, -1                  # Last observed tick_seq
task_a_loop:
    la   t0, tick_seq
    lw   t1, 0(t0)
    beq  t1, s0, task_a_loop     # Wait for next scheduled slice
    mv   s0, t1

    li   t0, GPIO_BASE
    li   t1, 0x0001
    sw   t1, 16(t0)              # Toggle LED[0]

    # Mirror upper 8 slide switches onto upper 8 LEDs atomically
    lw   t2, 4(t0)               # GPIO_IN
    li   t1, 0xFF00
    and  t2, t2, t1
    sw   t1, 12(t0)              # GPIO_OUT_CLR [15:8]
    sw   t2, 8(t0)               # GPIO_OUT_SET [15:8]

    li   a0, 'A'
    jal  ra, uart_putc
    j    task_a_loop

# =============================================================================
# Task B: Toggles LED[1], Prints 'B', Echoes Any Incoming UART RX Bytes
# =============================================================================
task_b:
    li   s0, -1
task_b_loop:
    # Poll UART RX continuously and echo received characters back over TX
    li   t0, UART_BASE
    lw   t1, 4(t0)               # UART_RXDATA (bit 31 == 1 if empty)
    blt  t1, x0, task_b_check_tick
    mv   a0, t1
    jal  ra, uart_putc

task_b_check_tick:
    la   t0, tick_seq
    lw   t1, 0(t0)
    beq  t1, s0, task_b_loop
    mv   s0, t1

    li   t0, GPIO_BASE
    li   t1, 0x0002
    sw   t1, 16(t0)              # Toggle LED[1]

    li   a0, 'B'
    jal  ra, uart_putc
    j    task_b_loop

# =============================================================================
# DMEM: Task Control Blocks and Stacks
# =============================================================================
.section .data
.align 2
tcb_sp:
    .word 0, 0
current_task:
    .word 0
tick_seq:
    .word 0

.align 4
stack_a_base:
    .space 512
stack_a_top:

.align 4
stack_b_base:
    .space 512
stack_b_top:
