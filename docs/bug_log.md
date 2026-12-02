# Bug Log

Log every bug at the moment it occurs. Never reconstruct entries later.

## Template

### BUG-XXX: Short descriptive title
- **Date:** YYYY-MM-DD
- **Checkpoint:** Phase 0 / CP1 / CP2 / CP3 / CP4 / Verification / CP5
- **Symptom:** What went wrong (wrong register value, hang, mismatch, timing failure).
- **How it was found:** Exact test name, assertion, or waveform observation.
- **Root cause:** The underlying RTL, timing, or software bug.
- **Fix:** What was changed and why it solves the root cause.
- **Commit:** `<git-commit-hash>`
- **Waveform / Evidence:** `[link](waveforms/bug_xxx.png)` (or log excerpt)

---

## Entries

### BUG-001: Verilator `EOFNEWLINE` lint failures silently masked by missing `pipefail`
- **Date:** 2026-12-02
- **Checkpoint:** CP1 (Step 4)
- **Symptom:** `make lint` reported `%Warning-EOFNEWLINE` on `decoder.sv`, `imm_gen.sv`, and `riscv_defs.svh` and exited Verilator with error, yet the Makefile loop continued running and returned status 0.
- **How it was found:** Running `make lint` locally on Verilator 5.055 after adding the first core RTL files.
- **Root cause:** Piping `verilator ... | tee -a build/lint.log` under default `/bin/sh` returned `tee`'s exit code (`0`), hiding Verilator's non-zero failure status. Additionally, files pasted into VS Code lacked POSIX trailing newlines.
- **Fix:** Set `SHELL := /bin/bash` and `set -o pipefail;` in `Makefile`, added trailing newlines to all RTL files, and enabled `"files.insertFinalNewline": true` in `.vscode/settings.json`.
- **Commit:** `ce5fa7e`
- **Waveform / Evidence:** Verified `make lint` now halts immediately on any Verilator warning (caught real lint errors in Step 10 and Step 13).

### BUG-002: `cocotb` 2.1.0 `ValueError` on Icarus Verilog default timescale (`1e0`)
- **Date:** 2026-12-02
- **Checkpoint:** CP1 (Step 4–5)
- **Symptom:** `unit_decoder` failed immediately with `ValueError: Unable to accurately represent 1(ns) with the simulator precision of 1e0`.
- **How it was found:** Running `make regress` (`test_decoder.py`) on Icarus Verilog 12.0 + cocotb 2.1.0.
- **Root cause:** Synthesizable RTL and `tb_decode_wrap.sv` omitted a `` `timescale `` directive, causing Icarus to default to `1s` precision.
- **Fix:** Added `` `timescale 1ns/1ps `` via a shared `tb/unit/timescale.sv` prepended to all cocotb builds and explicitly passed `COCOTB_HDL_TIMEUNIT=1ns` and `COCOTB_HDL_TIMEPRECISION=1ps` in `scripts/run_regress.py`.
- **Commit:** `ce5fa7e`, `7e3b334`
- **Waveform / Evidence:** `reports/sim/regress.log` (`unit_decoder` and all subsequent cocotb tests pass).

### BUG-003: Fetch/Decode integration test failed on raw `rs1`/`rs2` slices of U/I-type instructions
- **Date:** 2026-12-02
- **Checkpoint:** CP1 (Step 10)
- **Symptom:** `integ_step_ab_fetch_decode` failed on the first instruction (`lui x1, 0x12345`).
- **How it was found:** Running `make regress` after wiring IF and ID into `riscv_core.sv`.
- **Root cause:** The testbench expected `rs1_addr=0, rs2_addr=0` for `LUI` and `ADDI`, whereas `decoder.sv` unconditionally slices raw `instr[19:15]` and `instr[24:20]` (which overlap immediate bits) and relies on `uses_rs1_o`/`uses_rs2_o` to gate hazard checks.
- **Fix:** Updated `tb/unit/test_step_ab_fetch_decode.py` to assert both raw register field slices and explicit `uses_rs1`/`uses_rs2` flags.
- **Commit:** `2eb4fbe`
- **Waveform / Evidence:** `reports/sim/regress.log` (`integ_step_ab_fetch_decode | PASS`).

### BUG-004: Icarus Verilog 12.0 elaboration error on hierarchical `parameter string` + Verilator `WIDTHTRUNC`
- **Date:** 2026-12-02
- **Checkpoint:** CP1 (Step 13)
- **Symptom:** Icarus failed elaboration with `Unable to bind variable 'IMEM_INIT' in 'tb_soc.dut'` when `soc_top` passed `parameter string` to `imem`/`dmem`. Switching to untyped `parameter` then triggered Verilator `%Warning-WIDTHTRUNC` on `if (INIT_FILE)`.
- **How it was found:** Running `make sim` and `make lint` after integrating `soc_top.sv`.
- **Root cause:** Icarus 12.0 treats SystemVerilog `parameter string` as a dynamic variable across module hierarchies rather than an elaboration constant. For untyped parameters, `""` is an 8-bit zero vector, so `if (INIT_FILE)` truncates 8 bits to 1 bit under Verilator `-Wall`.
- **Fix:** Changed `IMEM_INIT`/`DMEM_INIT`/`INIT_FILE` to untyped `parameter` declarations and guarded `$readmemh` with unary reduction-OR `if (|INIT_FILE)`.
- **Commit:** `48f865d`
- **Waveform / Evidence:** Clean `make lint` (0 warnings on Verilator 5.055) and clean `make sim` (`RESULT: PASS cycles=16 retired=10` on Icarus 12.0).
