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

### BUG-005: `cp2_exceptions.S` attempted to read IMEM instruction word over the Harvard data bus
- **Date:** 2026-12-04
- **Checkpoint:** CP2 (Step 19)
- **Symptom:** `sys_cp2_exceptions` failed at check `44` (`RESULT: FAIL code=44`) when comparing `mtval` for an illegal `csrrw x0, mhartid, x0` instruction against `lw x5, 0(x11)`.
- **How it was found:** Running `make regress` after adding the CP2 directed exception suite.
- **Root cause:** `x11` held an IMEM address (`0x0000_xxxx`). In this Harvard SoC, the data bus only decodes DMEM (`0x1000_xxxx`) and CLINT (`0x0200_xxxx`), returning `0` for unmapped reads, so `lw` read `0` instead of the instruction encoding (`0xF1401073`).
- **Fix:** Updated check `44` in `sw/tests/cp2_exceptions.S` to compare `mtval` directly against the known encoding `0xF1401073` (and corrected the hand-calculated worker golden constant in `sw/tests/cp2_irq_precision.S` from `0x18A` to `0xD4`).
- **Commit:** `2cfe12e`
- **Waveform / Evidence:** `reports/sim/regress.log` (`sys_cp2_exceptions`, `sys_cp2_csr_counters`, and `sys_cp2_irq_precision` all `PASS`, 24/24 total).

### BUG-006: UART RX FSM false-triggered on low stop bit due to level-sensitive `RX_IDLE`
- **Date:** 2026-12-04
- **Checkpoint:** CP3 (Step 21)
- **Symptom:** `unit_uart` (`test_uart_rx_glitch_and_framing`) failed immediately after rejecting a framing-error byte (`stop_bit=0`), desynchronizing the subsequent valid multi-byte burst.
- **How it was found:** Running `make regress` (`tb/unit/test_uart.py`) on Icarus Verilog 12.0 + cocotb 2.1.0.
- **Root cause:** `RX_STOP` samples the stop bit at mid-bit and returns to `RX_IDLE` while the invalid `0` stop bit still occupies the second half of the bit period. Because `RX_IDLE` checked `if (!rx_sync2_q)` (level-triggered), it immediately re-entered `RX_START` on the remainder of the bad stop bit.
- **Fix:** Added a registered `rx_prev_q` stage in `rtl/periph/uart.sv` and gated `RX_IDLE -> RX_START` on a true falling edge (`rx_fall = rx_prev_q && !rx_sync2_q`).
- **Commit:** `cccb12c`
- **Waveform / Evidence:** `reports/sim/regress.log` (`unit_uart | PASS | 3`).

### BUG-007: Pipeline missed cross-register MMIO Load-After-Store hazards (and broad MMIO decode broke dummy-address unit test)
- **Date:** 2026-12-04
- **Checkpoint:** CP3 (Step 23)
- **Symptom:** `sys_cp3_periph_uart_gpio` failed check `4` (`lw x6, 0(x10)` after `sw x5, 8(x10)` to `GPIO_OUT_SET`), reading stale `0x1234` even though `gpio_out` updated to `0x12F4`. An initial fix classifying all non-DMEM addresses as MMIO then caused `integ_step_ab_fetch_decode` to fail due to an unexpected stall on dummy address `0x1234_5010`.
- **How it was found:** Running `make regress` after integrating `bus_interconnect`, `uart`, and `gpio` into `soc_top.sv`.
- **Root cause:** `las_hazard` in `rtl/core/riscv_core.sv` only compared exact 32-bit word addresses (`[31:2]`), missing side-effecting MMIO writes that mutate another register offset within the same peripheral (e.g., `GPIO OUT_SET -> OUT`, `UART TXDATA -> STATUS`).
- **Fix:** Extended `las_hazard` to stall whenever an EX load follows a MEM store within the same 64 KB window of an actual MMIO peripheral (`0x0200` CLINT, `0x2000` UART, `0x2001` GPIO), keeping DMEM and unmapped dummy addresses stall-free unless word addresses match.
- **Commit:** `e54b651`
- **Waveform / Evidence:** `reports/sim/regress.log` (`integ_step_ab_fetch_decode`, `sys_cp3_periph_uart_gpio`, and `sys_cp3_preempt_sched` all `PASS`, 29/29 total).

