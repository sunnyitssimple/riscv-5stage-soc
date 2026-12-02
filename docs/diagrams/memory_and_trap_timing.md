# Memory & Trap Cycle-Accurate Timing Diagrams (Sections 2.4 & 2.6)

All memories use **1-cycle synchronous read** (FPGA Block RAM). Signals update on the rising edge of `clk`.

---

## 1. Instruction Fetch & Load-Use Stall (IMEM Next-PC Addressing)
`imem_addr_o` is driven by `next_pc` so `imem_rdata_i` arrives in the same cycle `pc_reg` holds that PC. On a stall (C2), `imem_addr_o` holds `pc_reg` so `I2` repeats cleanly in C3.

~~~text
Cycle        |  C0  |  C1  | C2(STALL) |  C3  |  C4  |
-------------+------+------+-----------+------+------+
stall_if_id  |  0   |  0   |     1     |  0   |  0   |
pc_reg (IF)  | 0x00 | 0x04 |   0x08    | 0x08 | 0x0C |
imem_addr_o  | 0x04 | 0x08 |   0x08    | 0x0C | 0x10 | <-- next_pc (held on stall)
imem_rdata_i |  I0  |  I1  |    I2     |  I2  |  I3  | <-- aligned with pc_reg
IF/ID.instr  |  -   |  I0  |    I1     |  I1  |  I2  | <-- held in C3
ID/EX.instr  |  -   |  -   |  I0 (LW)  | BUB  |  I1  | <-- bubble injected
~~~

---

## 2. Data Memory Load & Adjacent Store-to-Load Conflict
`dmem_raddr_o` is driven from EX so BRAM returns the word in MEM. If a committing store in MEM hits the same word as a load in EX, MEM overlays the registered store bytes via `wstrb` before sign/zero extension.

~~~text
Cycle        |   C0    |    C1     |    C2      |   C3    |
-------------+---------+-----------+------------+---------+
EX stage     | SW[100] |  LW[100]  |    ADD     |   ...   |
MEM stage    |    -    |  SW[100]  |   LW[100]  |   ADD   |
dmem_raddr_o |    -    | 0x100(EX) |    ...     |   ...   |
dmem_wen_o   |    0    | 1(SW@100) |     0      |    0    |
dmem_rdata_i |    -    |     -     |  OLD word  |   ...   | <-- BRAM 1-cycle read
MEM load mux |    -    |     -     | FWD+EXTEND |   ...   | <-- overlays SW bytes
MEM/WB.data  |    -    |     -     |     -      | NEW val |
~~~

---

## 3. Data Memory Store & Interrupt Squash Gating
Stores commit in MEM (not when entering MEM) with `dmem_wen_o` gated by `!trap_squash && !mem_exc` so a squashed store never modifies BRAM.

~~~text
Cycle         |   C0    |    C1     |     C2      |   C3    |
--------------+---------+-----------+-------------+---------+
EX stage      | SW1(ok) | SW2(trap) |    ADD      |  FLUSH  |
MEM stage     |    -    |  SW1(ok)  | SW2(SQUASH) | BUBBLE  |
trap_squash   |    0    |     0     |      1      |    0    |
EX/MEM.mem_we |    0    |     1     |      1      |    0    |
dmem_wen_o    |    0    | 1(COMMIT) |  0(BLOCKED) |    0    | <-- gated by !squash
BRAM memory   |  init   |   init    | SW1 written | SW2 NOT | <-- SW2 runs after mret
~~~

---

## 4. Precise Machine Timer Interrupt Entry (Commit Point = End of MEM)
On IRQ in C2: WB commits `I0`, MEM squashes `I1` (`mepc = PC(I1)`), `IF/ID`, `ID/EX`, and `EX/MEM` flush, `MPIE <= MIE`, `MIE <= 0`, and `imem_addr_o = mtvec` fetches `ISR0` for C3.

~~~text
Cycle        |  C0   |  C1   |    C2 (IRQ)     |   C3    |   C4    |
-------------+-------+-------+-----------------+---------+---------+
irq_taken    |   0   |   0   |        1        |    0    |    0    |
WB stage     |   -   |   -   |  I0 (COMMITS)   | BUBBLE  |   ...   |
MEM stage    |   -   |  I0   |  I1 (SQUASH)    | BUBBLE  | BUBBLE  |
EX stage     |  I0   |  I1   |  I2 (FLUSH)     | BUBBLE  | BUBBLE  |
ID stage     |  I1   |  I2   |  I3 (FLUSH)     | BUBBLE  |  ISR0   |
pc / imem_a  | I2/I3 | I3/I4 |   I4 / mtvec    | mtvec/+4|  +4/+8  |
CSR update   | MIE=1 | MIE=1 | mepc=I1, MIE<=0 | MIE=0   |  MIE=0  |
~~~