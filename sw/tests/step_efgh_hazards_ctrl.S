.section .text.init
.globl _start

_start:
    lui  x1, 0x10000        # x1 = 0x10000000 (DMEM base)

    # --- Step E: Back-to-back RAW forwarding (zero NOPs) ---
    addi x2, x0, 10         # x2 = 10
    addi x3, x2, 5          # x3 = 15 (EX/MEM -> EX rs1)
    add  x4, x3, x2         # x4 = 25 (EX/MEM -> EX rs1, MEM/WB -> EX rs2)
    add  x5, x4, x4         # x5 = 50 (EX/MEM -> EX both operands)

    # Double-producer priority: EX/MEM (200) must beat MEM/WB (100)
    addi x6, x0, 100
    addi x6, x0, 200
    addi x7, x6, 1          # x7 = 201

    # x0 must never forward
    addi x0, x0, 99
    addi x8, x0, 7          # x8 = 7

    # Store-data (rs2) forwarding directly from EX/MEM
    addi x9, x0, 0x55
    sw   x9, 0(x1)          # DMEM[0] = 0x00000055

    # --- Step F: Load-After-Store (LAS) & Load-Use Stalls ---
    # Adjacent SW -> LW (same word) -> ADD (uses loaded value)
    lw   x10, 0(x1)         # x10 = 0x55 (triggers LAS stall)
    add  x11, x10, x10      # x11 = 0xAA (triggers load-use stall)

    # Load-use directly feeding SW store data (rs2)
    addi x12, x0, 0x77
    sw   x12, 4(x1)         # DMEM[1] = 0x77
    lw   x13, 4(x1)         # x13 = 0x77 (LAS stall)
    sw   x13, 8(x1)         # DMEM[2] = 0x77 (load-use stall -> WB fwd to rs2)

    # Load with 1 independent instruction in between (WB fwd, no load-use stall)
    lw   x14, 8(x1)         # x14 = 0x77 (LAS stall)
    addi x15, x0, 1         # x15 = 1
    add  x16, x14, x15      # x16 = 0x78

    # --- Step G: Branches, Wrong-Path Safety, Loop, JAL & JALR ---
    addi x25, x0, 0         # Wrong-path / failure canary register (must stay 0)
    sw   x0, 16(x1)         # DMEM[4] wrong-path canary word (must stay 0)
    addi x17, x0, -1        # 0xFFFFFFFF (-1 signed)
    addi x18, x0, 1         # 0x00000001 (+1)
    addi x19, x0, 0         # Bitmask of passed control-flow tests (expect 0x3F)

    # 1. BEQ taken + wrong-path reg write (ID slot) & store (IF slot)
    beq  x18, x18, br_ok1
    addi x25, x0, 0x111
    sw   x18, 16(x1)
br_ok1:
    ori  x19, x19, 1

    # 2. BNE not-taken, then taken + wrong-path store (ID slot) & reg write (IF slot)
    bne  x18, x18, br_fail
    bne  x17, x18, br_ok2
    sw   x18, 16(x1)
    addi x25, x0, 0x222
br_ok2:
    ori  x19, x19, 2

    # 3. Signed BLT (-1 < 1 taken) vs BGE (-1 >= 1 not taken)
    bge  x17, x18, br_fail
    blt  x17, x18, br_ok3
    addi x25, x0, 0x333
br_ok3:
    ori  x19, x19, 4

    # 4. Unsigned BLTU (0xFFFFFFFF < 1 not taken) vs BGEU (taken)
    bltu x17, x18, br_fail
    bgeu x17, x18, br_ok4
    addi x25, x0, 0x444
br_ok4:
    ori  x19, x19, 8

    # 5. Branch immediately depending on LW (load-use stall + WB fwd to comparator)
    lw   x20, 0(x1)         # x20 = 0x55
    beq  x20, x9, br_ok5    # x20 == x9 (0x55) -> taken!
    addi x25, x0, 0x555
br_ok5:
    ori  x19, x19, 16

    # 6. Backward branch loop: sum 5+4+3+2+1 = 15
    addi x21, x0, 0         # sum
    addi x22, x0, 5         # counter
sum_loop:
    add  x21, x21, x22
    addi x22, x22, -1
    bne  x22, x0, sum_loop

    # 7. JAL call + JALR return (odd offset +1 tests bit-0 clearing!)
    jal  x23, func_double
    ori  x19, x19, 32       # Executed right after JALR returns -> x19 = 0x3F

    # --- Step H: All load/store sizes back-to-back without NOPs ---
    li   x26, 0x817AFE05
    sw   x26, 24(x1)        # DMEM[6] = 0x817AFE05
    lb   x27, 25(x1)        # 0xFFFFFFFE (LAS stall)
    lbu  x28, 25(x1)        # 0x000000FE
    lh   x29, 26(x1)        # 0xFFFF817A
    lhu  x30, 26(x1)        # 0x0000817A
    sb   x18, 25(x1)        # byte 1 -> 0x01 => 0x817A0105
    sh   x9,  26(x1)        # upper half -> 0x0055 => 0x00550105
    lw   x31, 24(x1)        # 0x00550105 (LAS stall after SH)

    j    done_loop

br_fail:
    addi x25, x0, 0x7FF
done_loop:
    j    done_loop

func_double:
    add  x24, x21, x21      # x24 = 15 + 15 = 30
    jalr x0, 1(x23)         # (x23 + 1) & ~1 == x23 (clears bit 0!)
    addi x25, x0, 0x666     # Wrong path after JALR (must be flushed!)
