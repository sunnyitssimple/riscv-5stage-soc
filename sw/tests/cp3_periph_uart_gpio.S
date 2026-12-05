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
    # =========================================================================
    # Part 1: GPIO OUT, Atomic SET/CLR/TGL, and Synchronized GPIO IN
    # =========================================================================
    li   x10, 0x20010000     # GPIO base

    # Verify synchronized external input (tb_soc drives gpio_in = 16'hA55A)
    lw   x5, 4(x10)          # GPIO_IN
    CHECK x5, 0x0000A55A, 2

    # Direct OUT write + readback
    li   x5, 0x00001234
    sw   x5, 0(x10)          # GPIO_OUT = 0x1234
    lw   x6, 0(x10)
    CHECK x6, 0x00001234, 3

    # Atomic OUT_SET, OUT_CLR, OUT_TGL
    li   x5, 0x000000C0
    sw   x5, 8(x10)          # OUT_SET -> 0x12F4
    lw   x6, 0(x10)
    CHECK x6, 0x000012F4, 4

    li   x5, 0x00000204
    sw   x5, 12(x10)         # OUT_CLR -> 0x10F0
    lw   x6, 0(x10)
    CHECK x6, 0x000010F0, 5

    li   x5, 0x0000FFFF
    sw   x5, 16(x10)         # OUT_TGL -> 0xEF0F
    lw   x6, 0(x10)
    CHECK x6, 0x0000EF0F, 6

    # =========================================================================
    # Part 2: UART CLKDIV, TX FIFO Burst, and Physical 8N1 TX -> RX Loopback
    # =========================================================================
    li   x11, 0x20000000     # UART base

    # Check default reset CLKDIV (868) and RXDATA empty bit
    lw   x5, 12(x11)         # CLKDIV
    CHECK x5, 868, 10
    lw   x5, 4(x11)          # RXDATA (empty -> 0x80000000)
    CHECK x5, 0x80000000, 11

    # Set fast simulation baud divider (8 clocks/bit)
    li   x5, 8
    sw   x5, 12(x11)
    lw   x6, 12(x11)
    CHECK x6, 8, 12

    # Push "RV32\n" (5 bytes) into TX FIFO
    la   x12, msg_str
    li   x13, 5
tx_loop:
    lbu  x5, 0(x12)
    sw   x5, 0(x11)          # UART_TXDATA
    addi x12, x12, 1
    addi x13, x13, -1
    bne  x13, x0, tx_loop

    # Poll UART_STATUS.RX_VALID (bit 2) and verify all 5 bytes received via loopback
    la   x12, msg_str
    li   x13, 5
rx_loop:
    li   x14, 2000           # Timeout guard
rx_wait:
    lw   x5, 8(x11)          # UART_STATUS
    andi x5, x5, 4           # RX_VALID (bit 2)
    bne  x5, x0, rx_got
    addi x14, x14, -1
    bne  x14, x0, rx_wait
    li   x29, 20             # Timed out waiting for UART RX byte
    j    test_fail
rx_got:
    lw   x6, 4(x11)          # Pop UART_RXDATA
    lbu  x7, 0(x12)          # Expected byte
    beq  x6, x7, rx_match
    li   x29, 21             # Loopback byte mismatch
    j    test_fail
rx_match:
    addi x12, x12, 1
    addi x13, x13, -1
    bne  x13, x0, rx_loop

    # Verify RX FIFO is now empty again
    lw   x5, 4(x11)
    CHECK x5, 0x80000000, 22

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
msg_str:
    .ascii "RV32\n"
