.section .text.init
.globl _start

_start:
    lui  x1, 0x10000         # x1 = 0x10000000 (DMEM base, val = 0x0000002A)
    addi x4, x0, 10          # Independent instruction
    lw   x2, 0(x1)           # Load 42 from DMEM[0]
    add  x3, x2, x4          # Load-use hazard! Stalls PC & IF/ID 1 cycle, bubbles ID/EX
    addi x5, x3, 8           # x5 = 52 + 8 = 60
    li   x6, 60
    bne  x5, x6, fail
    li   x7, 0x40000000
    li   x8, 1
    sw   x8, 0(x7)           # PASS
1:  j    1b

fail:
    li   x7, 0x40000000
    li   x8, 2
    sw   x8, 0(x7)
2:  j    2b

.section .data
.align 2
val_42:
    .word 42
