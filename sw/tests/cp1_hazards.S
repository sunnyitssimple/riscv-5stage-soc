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
    la   x1, buf

    # --- 1. RAW Dependencies at Distance 1, 2, and 3 (regfile WB-to-ID bypass) ---
    # Distance 1 (EX/MEM -> EX)
    addi x2, x0, 10
    addi x3, x2, 5           # 15
    CHECK x3, 15, 2

    # Distance 2 (MEM/WB -> EX)
    addi x4, x0, 20
    nop
    addi x5, x4, 7           # 27
    CHECK x5, 27, 3

    # Distance 3 (WB -> ID regfile bypass)
    addi x6, x0, 30
    nop
    nop
    addi x7, x6, 9           # 39
    CHECK x7, 39, 4

    # Double-write priority: EX/MEM (99) beats MEM/WB (11)
    addi x8, x0, 11
    addi x8, x0, 99
    addi x9, x8, 1           # 100
    CHECK x9, 100, 5

    # --- 2. Load-Use immediately after (dist 1) & with 1 indep instr (dist 2) ---
    li   x10, 0x1234
    sw   x10, 0(x1)
    nop
    nop
    lw   x11, 0(x1)
    addi x12, x11, 1         # Distance 1 load-use stall -> 0x1235
    CHECK x12, 0x1235, 10

    lw   x13, 0(x1)
    addi x14, x0, 2          # Independent instruction in between
    add  x15, x13, x14       # Distance 2 (WB forward, no stall) -> 0x1236
    CHECK x15, 0x1236, 11

    # --- 3. Branch immediately after Load (rs1 and rs2) ---
    li   x16, 0x1234
    lw   x17, 0(x1)
    beq  x17, x16, bal_ok1   # Loaded value on rs1
    li   x29, 20
    j    test_fail
bal_ok1:
    lw   x18, 0(x1)
    beq  x16, x18, bal_ok2   # Loaded value on rs2
    li   x29, 21
    j    test_fail
bal_ok2:

    # --- 4. Store after Load (loaded value as store data AND as store base address) ---
    lw   x19, 0(x1)          # x19 = 0x1234
    sw   x19, 4(x1)          # Store loaded value immediately
    lw   x20, 4(x1)          # Also exercises adjacent LAS stall
    CHECK x20, 0x1234, 30

    addi x21, x1, 8          # Pointer to buf[2]
    sw   x21, 12(x1)         # Store pointer into buf[3]
    nop
    nop
    lw   x22, 12(x1)         # Load pointer -> x22 = &buf[2]
    sw   x16, 0(x22)         # Immediately use loaded pointer as store base address!
    lw   x23, 8(x1)          # Read back buf[2]
    CHECK x23, 0x1234, 31

    # --- 5. Adjacent Load-After-Store to same word (port conflict policy) ---
    li   x24, 0xAABBCCDD
    sw   x24, 16(x1)         # Store word to buf[4]
    lw   x25, 16(x1)         # Immediately load same word (LAS stall!)
    addi x26, x25, 1         # Immediately consume loaded word (Load-Use stall!)
    CHECK x25, 0xAABBCCDD, 40
    CHECK x26, 0xAABBCCDE, 41

    # Sub-word store immediately followed by full-word load of same word
    li   x27, 0x55
    sb   x27, 17(x1)         # buf[4] byte 1 = 0x55 -> 0xAABB55DD
    lw   x28, 16(x1)         # Adjacent LAS stall
    CHECK x28, 0xAABB55DD, 42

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

.section .data
.align 2
buf:
    .word 0, 0, 0, 0, 0, 0
