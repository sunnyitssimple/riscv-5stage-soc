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
    la   x5, trap_handler
    csrw mtvec, x5

    # --- 1. All 6 Zicsr ops on mscratch + old-value readback ---
    li   x5, 0xA5A50000
    csrrw x6, mscratch, x5       # old = 0, new = 0xA5A50000
    CHECK x6, 0, 2

    li   x5, 0x00005A0F
    csrrs x6, mscratch, x5       # old = 0xA5A50000, new = 0xA5A55A0F
    CHECK x6, 0xA5A50000, 3

    li   x5, 0x00000005
    csrrc x6, mscratch, x5       # old = 0xA5A55A0F, new = 0xA5A55A0A
    CHECK x6, 0xA5A55A0F, 4

    csrrwi x6, mscratch, 0x15    # old = 0xA5A55A0A, new = 0x00000015
    CHECK x6, 0xA5A55A0A, 5

    csrrsi x6, mscratch, 0x0A    # old = 0x15, new = 0x1F
    CHECK x6, 0x15, 6

    csrrci x6, mscratch, 0x03    # old = 0x1F, new = 0x1C
    CHECK x6, 0x1F, 7

    # --- 2. No-write cases: rs1=x0 / uimm=0 leave CSR untouched ---
    csrrs  x6, mscratch, x0
    CHECK  x6, 0x1C, 8
    csrrc  x6, mscratch, x0
    CHECK  x6, 0x1C, 9
    csrrsi x6, mscratch, 0
    CHECK  x6, 0x1C, 10
    csrrci x6, mscratch, 0
    CHECK  x6, 0x1C, 11

    # rd=x0 ignores writeback to x0 but still writes CSR
    csrrwi x0, mscratch, 0x12
    addi   x6, x0, 0
    CHECK  x6, 0, 12
    csrr   x6, mscratch
    CHECK  x6, 0x12, 13

    # --- 3. misa & mip writes are ignored without trapping ---
    csrw misa, x0
    csrr x6, misa
    CHECK x6, 0x40000100, 14

    li   x5, 0xFFFFFFFF
    csrw mip, x5
    csrr x6, mip
    CHECK x6, 0, 15

    # --- 4. 64-bit mcycle / mcycleh carry rollover ---
    li   x5, 5
    csrw mcycleh, x5
    li   x5, 0xFFFFFFF0
    csrw mcycle, x5

    li   x7, 10
mcycle_spin:
    addi x7, x7, -1
    bne  x7, x0, mcycle_spin

    csrr x6, mcycleh
    CHECK x6, 6, 20

    # --- 5. 64-bit minstret / minstreth carry rollover ---
    li   x5, 2
    csrw minstreth, x5
    li   x5, 0xFFFFFFF6
    csrw minstret, x5

    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop

    csrr x6, minstreth
    CHECK x6, 3, 21

    # --- 6. minstret precision across trap (squashed ecall NOT counted, mret IS counted) ---
    csrr x10, minstret           # Reads N, retires -> N+1
    ecall                        # Squashed -> stays N+1!
    csrr x12, minstret           # Handler ran 5 retired instrs (incl. mret) -> reads N+6

    sub  x13, x11, x10           # Inside handler first instr read N+1 -> diff == 1
    CHECK x13, 1, 30
    sub  x14, x12, x11           # 4 handler instrs + mret == 5
    CHECK x14, 5, 31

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

# Keep this handler exact (5 retired instructions: csrr, csrr, addi, csrw, mret)
.align 2
trap_handler:
    csrr x11, minstret
    csrr x25, mepc
    addi x25, x25, 4
    csrw mepc, x25
    mret
    