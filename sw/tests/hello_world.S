.section .text.init
.globl _start

_start:
    la   x1, hello_msg      # x1 = 0x10000000 (string in DMEM)
    lw   x2, 0(x1)          # x2 = 0x6c6c6548 ("Hell")
    la   x4, magic_val      # x4 = 0x10000010 (word in .data)
    lw   x3, 0(x4)          # x3 = 0xCAFEBABE
    li   x5, 0x40000000     # Sim halt / tohost address
    li   x6, 1              # 1 = PASS
    sw   x6, 0(x5)          # Write PASS to halt address
halt_loop:
    j    halt_loop

.section .rodata
.align 2
hello_msg:
    .asciz "Hello, RV32I!"

.section .data
.align 2
magic_val:
    .word 0xCAFEBABE
