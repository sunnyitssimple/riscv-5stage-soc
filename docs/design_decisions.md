# Architectural Design Decisions — 5-Stage RISC-V SoC

Locked before RTL implementation (Phase 1, Sections 2.1–2.8). Any change to these
contracts must be updated here first.

---

## 1. ISA Scope (Section 2.1)
- **Base ISA:** RV32I (32-bit base integer), Machine mode (`M-mode`) only.
- **Zicsr Extension:** `csrrw`, `csrrs`, `csrrc`, `csrrwi`, `csrrsi`, `csrrci`.
- **System Instructions:**
  - `mret`: Return from machine-mode trap.
  - `ecall`: Synchronous exception, `mcause = 11` (Environment call from M-mode).
  - `ebreak`: Synchronous exception, `mcause = 3` (Breakpoint).
  - `fence`, `wfi`: Implemented as NOPs (retire normally without modifying architectural state).
- **Illegal Instructions:** Synchronous exception, `mcause = 2`, `mtval = faulting instruction word`.
- **Misaligned Accesses:** Trap precisely rather than splitting transfers:
  - Instruction address misaligned (`target_pc[1:0] != 2'b00` on taken branch/jump): `mcause = 0`, `mtval = misaligned target PC`.
  - Load address misaligned (`lh`/`lhu` with `addr[0] != 0`, or `lw` with `addr[1:0] != 0`): `mcause = 4`, `mtval = faulting address`.
  - Store address misaligned (`sh` with `addr[0] != 0`, or `sw` with `addr[1:0] != 0`): `mcause = 6`, `mtval = faulting address`.

---

## 2. Core / SoC Separation (Section 2.2)
`rtl/core/riscv_core.sv` is a pure, synthesizable RTL macro with zero memories, peripherals, or FPGA primitives inside.

**Core Port Boundary:**
- `clk`, `rst_n`
- **Instruction Fetch Port:** `imem_addr_o [31:0]`, `imem_rdata_i [31:0]`
- **Data Port (Split Read/Write for Sync BRAM):**
  - Read request (from EX): `dmem_ren_o`, `dmem_raddr_o [31:0]`
  - Read response (in MEM): `dmem_rdata_i [31:0]`
  - Write request (in MEM, gated by `!trap_squash`): `dmem_wen_o`, `dmem_wstrb_o [3:0]`, `dmem_waddr_o [31:0]`, `dmem_wdata_o [31:0]`
- **Interrupt Input:** `timer_irq_i` (driven by CLINT `mtime >= mtimecmp`)

`rtl/soc/soc_top.sv` wraps `riscv_core`, IMEM, DMEM, CLINT, UART, GPIO, and the address decoder.

---

## 3. Pipeline Organization (Section 2.3)
Five stages: **IF -> ID -> EX -> MEM -> WB**.

- **Branch & Jump Resolution:** Resolved in **EX**. A taken branch or jump (`jal`/`jalr`) redirects PC and flushes the two younger stages (**IF/ID** and **ID/EX**), incurring a 2-cycle penalty.
- **Bubble Representation:** `valid = 1'b0` with all side-effect write enables (`reg_wen`, `mem_ren`, `mem_wen`, `csr_wen`, `is_branch`, `is_jump`, `is_mret`, `exc_valid`) forced to `0`.
- **Pipeline Register Contents:**
  - **IF/ID:** `valid`, `pc`, `instr`
  - **ID/EX:** `valid`, `pc`, `instr`, `rs1_addr`, `rs2_addr`, `rd_addr`, `rs1_data`, `rs2_data`, `imm`, `uses_rs1`, `uses_rs2`, `alu_op`, `op_a_sel`, `op_b_sel`, `reg_wen`, `wb_sel`, `mem_ren`, `mem_wen`, `mem_size`, `mem_unsigned`, `is_branch`, `branch_op`, `is_jal`, `is_jalr`, `csr_en`, `csr_op`, `csr_imm`, `csr_addr`, `is_mret`, `exc_valid`, `exc_cause`, `exc_tval`
  - **EX/MEM:** `valid`, `pc`, `instr`, `rd_addr`, `alu_result`, `store_data`, `pc_plus4`, `reg_wen`, `wb_sel`, `mem_ren`, `mem_wen`, `mem_size`, `mem_unsigned`, `csr_en`, `csr_op`, `csr_wdata`, `csr_addr`, `is_mret`, `exc_valid`, `exc_cause`, `exc_tval`
  - **MEM/WB:** `valid`, `pc`, `instr`, `rd_addr`, `wb_data`, `reg_wen`
- **Hazard & Flush Priority (Highest to Lowest):**
  1. Trap flush (CP2: interrupts & synchronous exceptions in MEM)
  2. `mret` flush (CP2: return redirect in MEM)
  3. Branch/Jump redirect flush (EX)
  4. Stall (load-use hazard in ID/EX, or same-word load-after-store stall between EX and MEM)

---

## 4. Memory Timing & Port Conflict Policy (Section 2.4)
Both IMEM and DMEM model FPGA synchronous Block RAM (1-cycle registered read):
- **Instruction Memory (IMEM):** Driven by combinational `next_pc` (not current `pc`). Instruction word arrives on the same rising clock edge that updates `pc`, aligning `pc` and `instr` cleanly into `IF/ID`. During a stall, `next_pc = pc` so IMEM re-outputs the stalled instruction.
- **Data Memory Reads (Loads):** Address (`alu_result`) is presented from **EX** (before `EX/MEM` register) so raw 32-bit word returns at the start of **MEM**. Byte/halfword extraction and sign/zero extension happen in **MEM**.
- **Data Memory Writes (Stores):** Driven from the registered `EX/MEM` fields (`dmem_waddr_o`, `dmem_wdata_o`, `dmem_wstrb_o`) during **MEM**, strictly gated by `mem_wen && valid && !trap_squash`.
- **Load-After-Store Port Conflict Policy:** DMEM is a simple dual-port RAM (1 read port from EX, 1 write port from MEM). If EX holds a valid load and MEM holds a valid store to the **same 32-bit word address** (`ex_alu_result[31:2] == mem_alu_result[31:2]`), the hazard unit **stalls IF, ID, and EX for 1 cycle** and inserts a bubble into `EX/MEM`. The store completes in MEM on that cycle; on the next cycle, the load re-issues and reads the newly written word cleanly.
- **Peripherals:** Follow identical timing—address decoded in EX, read mux selected in MEM, writes executed in MEM gated by `!trap_squash`.
- **Memory Initialization:** Separate Harvard memories. Code (`.text`) is loaded into IMEM via `$readmemh("imem.hex")`. Read-only data (`.rodata`) and initialized data (`.data`) are placed in DMEM and loaded via `$readmemh("dmem.hex")`.

---

## 5. Commit Point & Interrupt Precision (Sections 2.5–2.6)
- **Architectural Commit Point:** End of **MEM**.
  - Register file writes occur in **WB** (from committed `MEM/WB` entries).
  - Data stores, peripheral writes, CSR writes, traps, and `mret` occur in **MEM**, gated by `!trap_squash`.
  - Any valid instruction already in **WB** when a trap triggers still commits normally.
- **Timer Interrupt Entry (`mstatus.MIE && mie.MTIE && mip.MTIP`):**
  - **Deferral Rule:** If the instruction currently in MEM is itself raising a synchronous exception or executing `mret`, defer the timer interrupt by 1 cycle so `mepc` is never corrupted.
  - **Squash & Flush:** Squash the MEM instruction (disable store, CSR write, and turn `MEM/WB` into a bubble); flush `IF/ID`, `ID/EX`, and `EX/MEM`.
  - **`mepc` Selection:** PC of MEM if `mem_valid`; else oldest valid instruction behind it (`ex_valid -> ex_pc`, else `id_valid -> id_pc`, else `if_valid -> if_pc`, else `pc_reg`).
  - **CSR Updates:** `mstatus.MPIE <= mstatus.MIE`, `mstatus.MIE <= 1'b0`, `mcause <= 32'h8000_0007`, `mtval <= 32'h0`, `PC <= {mtvec[31:2], 2'b00}`.
- **MRET Execution:** `mstatus.MIE <= mstatus.MPIE`, `mstatus.MPIE <= 1'b1`, flush younger stages (`IF/ID`, `ID/EX`), `PC <= mepc`.

---

## 6. CSR Set (Section 2.7)
| Address | Name | Access | Reset / Behavior |
| :--- | :--- | :--- | :--- |
| `0x300` | `mstatus` | RW | `MPP` hardwired to `2'b11` (M-mode); `MIE` (bit 3) and `MPIE` (bit 7) writable; all other bits `0`. |
| `0x301` | `misa` | RO | Fixed `0x4000_0100` (RV32I). Writes ignored (no trap, per RISC-V spec). |
| `0x304` | `mie` | RW | `MTIE` (bit 7) writable; all other bits `0`. |
| `0x305` | `mtvec` | RW | Direct mode only (`mtvec[1:0]` hardwired to `2'b00`); base `[31:2]` writable. |
| `0x340` | `mscratch` | RW | Full 32-bit scratch register. |
| `0x341` | `mepc` | RW | `[31:2]` writable, `[1:0]` hardwired to `2'b00` (IALIGN=32). |
| `0x342` | `mcause` | RW | Full 32-bit register (bit 31 = interrupt flag, bits 30:0 = exception code). |
| `0x343` | `mtval` | RW | Full 32-bit trap value register. |
| `0x344` | `mip` | RO | `MTIP` (bit 7) wired directly from CLINT; writes ignored. |
| `0xB00`/`0xB80` | `mcycle` / `mcycleh` | RW | 64-bit cycle counter, increments every clock. Writable; software write wins over increment on same cycle. |
| `0xB02`/`0xB82` | `minstret` / `minstreth` | RW | 64-bit retired-instruction counter (increments when `wb_valid`). Writable; software write wins over increment. |
| `0xF11`–`0xF14` | `mvendorid`, `marchid`, `mimpid`, `mhartid` | RO | Hardwired to `0x0000_0000`. Writes raise illegal instruction exception. |

*Unimplemented CSR addresses or writes to read-only CSRs (`0xC00`–`0xFFF`) raise an illegal instruction trap (`mcause = 2`).*

---

## 7. Memory Map (Section 2.8)
| Region | Base Address | Size | End Address | Notes |
| :--- | :--- | :--- | :--- | :--- |
| **Instruction Memory (IMEM)** | `0x0000_0000` | 32 KB | `0x0000_7FFF` | Code only (`.text`), 8192 x 32-bit words |
| **CLINT** | `0x0200_0000` | 64 KB | `0x0200_FFFF` | `mtimecmp` at `+0x4000` (lo/hi), `mtime` at `+0xBFF8` (lo/hi) |
| **Data Memory (DMEM)** | `0x1000_0000` | 32 KB | `0x1000_7FFF` | `.rodata`, `.data`, `.bss`, stacks, 8192 x 32-bit words |
| **UART** | `0x2000_0000` | 4 KB | `0x2000_0FFF` | `+0x00` TXDATA, `+0x04` STATUS (bit 0 = busy), `+0x08` BAUDDIV (reset 434) |
| **GPIO** | `0x3000_0000` | 4 KB | `0x3000_0FFF` | `+0x00` LEDs (16b), `+0x04` Switches (16b), `+0x08` 7-Seg (16b) |
| **Sim Halt / Tohost** | `0x4000_0000` | 4 B | `0x4000_0003` | Testbench-only halt address (not synthesized on FPGA) |

*Unmapped peripheral reads return `0x0000_0000`; unmapped writes are ignored.*
