# Formal Verification Report (`riscv_core` RVFI + SymbiYosys)

- **DUT:** `rtl/core/riscv_core.sv` (5-stage RV32I pipeline with guarded `` `ifdef FORMAL `` RVFI observation ports)
- **Harness & Config:** `formal/riscv_core_formal.sv`, `formal/riscv_core.sby`
- **Toolchain:** Yosys + SymbiYosys (`sby`) + Bitwuzla (`bmc`) / Z3 (`cover`)
- **Source Log:** `reports/formal/sby_run.log`

## Verification Summary

| Task | Mode | Depth | Solver Engine | Elapsed Time | Status |
| :--- | :---: | :---: | :--- | :---: | :---: |
| `riscv_core_bmc` | Bounded Model Checking | 14 | `smtbmc bitwuzla` | `0:04:11` (251 s) | **PASS** |
| `riscv_core_cover` | Reachability Cover | 16 | `smtbmc z3` | `0:00:10` (10 s) | **PASS** |

## Properties Proven (BMC Depth 14)

With `imem_rdata_i`, `dmem_rdata_i`, and `timer_irq_i` completely unconstrained:

1. **Operand & Forwarding Equivalence:** Every retired RV32I instruction's `rs1` and `rs2` values match a single-cycle shadow register file, proving `id_ex_fwd_a/b`, `FWD_MEM`, `FWD_WB`, `stall_id_ex` capture, load-use stalls, CSR-use stalls, and `las_hazard`.
2. **RV32I Datapath & Control Equivalence:** All retired `LUI`, `AUIPC`, `JAL`, `JALR`, `BRANCH`, `LOAD` (`LB`/`LH`/`LW`/`LBU`/`LHU`), `STORE` (`SB`/`SH`/`SW`), `OP-IMM`, and `OP` instructions match golden `rd_wdata`, `pc_wdata`, `mem_addr`, `mem_wdata`, and `mem_wstrb`.
3. **Architectural Invariants:** `x0` remains hardwired zero; `rvfi_valid` and `rvfi_trap` are mutually exclusive; squashed stores never assert `dmem_wstrb`; every retired PC is 4-byte aligned and strictly follows `expected_pc` or `rvfi_trap_pc`.

## Cover Reachability Witnesses (Depth 16)

All 5 cover goals were reached, confirming constraints are non-vacuous:

- Trap entry (`rvfi_trap`): reached at step 7 (`trace0.vcd`)
- Register-writing load (`rvfi_valid && g_is_load && rd != 0`): reached at step 7 (`trace1.vcd`)
- Store commit (`rvfi_valid && g_is_store`): reached at step 7 (`trace2.vcd`)
- Taken conditional branch: reached at step 7 (`trace3.vcd`)
- Multi-instruction stream (`retire_cnt >= 6`): reached at step 13 (`trace4.vcd`)

## Findings During Harness Bring-Up

- **Async-reset `$check` handling:** Moved formal assertions from `always @(posedge clk or negedge rst_n)` to synchronous `always @(posedge clk)` so SymbiYosys `async2sync` processes single-trigger `$check` cells cleanly.
- **Golden model signed-shift fix:** Initial BMC caught a counterexample at step 8 on `sra x4, x10, x10` (`0xfffffbf5 >>> 21`). The DUT computed the correct sign-extended `0xffffffff`, while the harness's ternary operator `f_funct7[5] ? ($signed(g_rs1) >>> shamt) : (g_rs1 >> shamt)` coerced the signed branch to unsigned under IEEE 1800 rules. Splitting `SRA`/`SRAI` into `if/else` resolved the mismatch.
