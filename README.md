# RV32I 5-Stage Pipelined RISC-V SoC (RTL-to-FPGA & Sky130A ASIC)

[![CI](https://github.com/sunnyitssimple/riscv-5stage-soc/actions/workflows/ci.yml/badge.svg)](https://github.com/sunnyitssimple/riscv-5stage-soc/actions/workflows/ci.yml)

A custom 32-bit RISC-V (`RV32I` + `Zicsr` + M-mode traps) 5-stage pipelined processor and SoC written in SystemVerilog from scratch, taken end-to-end through simulation, SymbiYosys formal verification, 100 MHz FPGA timing closure on a Digilent Basys 3, and DRC/LVS-clean RTL-to-GDSII signoff on SkyWater 130 nm (`sky130A`).

## Signoff Summary

| Stage | Target / Toolchain | Key Metrics | Status |
| :--- | :--- | :--- | :---: |
| **Simulation & CI** | Verilator + cocotb + GitHub Actions | `0` lint warnings, `29 / 29` unit & system tests passing | **PASS** |
| **Formal Verification** | Yosys + SymbiYosys (`bitwuzla` / `z3`) | BMC depth `14` (unconstrained ISA/data/IRQ), `5 / 5` covers reached | **PASS** |
| **FPGA Implementation** | Digilent Basys 3 (`xc7a35t-1`), Vivado 2025.2 | **100 MHz** closed (`+0.009 ns` WNS, `+0.041 ns` WHS), `3,049` LUTs, `2,489` FFs, `16` BRAM | **MET** |
| **ASIC RTL-to-GDSII** | SkyWater `sky130A` (`hd`), LibreLane Classic | **40 MHz** all 9 PVT corners (`+0.637 ns` SS WNS / `67.6 MHz` TT), `0.339 mm²`, `16,824` cells, `7.24 mW`, `0` DRC/LVS/Antenna | **PASS** |

---

## Architecture Highlights

- **5-Stage Pipeline (`rtl/core/`):** `IF -> ID -> EX -> MEM -> WB` with full `EX/MEM` and `MEM/WB` forwarding, pre-computed ID-stage forwarding control (`id_ex_fwd_a/b`), load-use and CSR-use stall logic, load-after-store (`las_hazard`) handling, and branch/jump redirection.
- **Privileged & Exception Support:** Machine-mode CSRs (`mstatus`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle`/`minstret`), precise synchronous exceptions (`ECALL`, illegal instruction, misaligned access), and asynchronous timer interrupts with squashed-store protection.
- **SoC & Peripherals (`rtl/soc/`, `rtl/periph/`):** Split-port memory interconnect, `32 KB` IMEM + `32 KB` DMEM (`64 KB` on-chip SRAM), CLINT machine timer (`mtime`/`mtimecmp`), 115200-baud UART TX/RX, and GPIO controller.
- **Bare-Metal Preemptive Kernel (`sw/kernel/`):** 2-task timer-preemptive scheduler running on the CLINT timer interrupt with live UART echo and GPIO LED/switch control.

For timing diagrams and microarchitectural rationale, see [`docs/diagrams/memory_and_trap_timing.md`](docs/diagrams/memory_and_trap_timing.md) and [`docs/design_decisions.md`](docs/design_decisions.md).

---

## Physical Layouts

| Sky130A Post-Route GDSII (`riscv_core`, `0.339 mm²`) | Basys 3 Post-Route Device Floorplan (`100 MHz`) |
| :---: | :---: |
| ![Sky130A GDSII Layout](docs/asic_gds_layout.png) | ![Basys 3 Floorplan](docs/fpga_floorplan.png) |

---

## Verification & Timing Closure

### 1. Simulation & Waveforms
All 29 unit and SoC-level tests (pipeline hazards, CSR counters, exception precision, UART/GPIO MMIO, and preemptive context switching) run automatically in CI (`make lint && make regress`).

<details>
<summary>View Key Pipeline & Preemption Waveforms</summary>

- **Load-Use Hazard Stall:**
  ![Load-Use Stall Waveform](docs/waveforms/cp1_load_use.png)
- **Precise CLINT Timer Interrupt:**
  ![Timer IRQ Waveform](docs/waveforms/cp2_timer_irq.png)
- **2-Task Preemptive Context Switch:**
  ![Preemptive Switch Waveform](docs/waveforms/cp3_preempt_switch.png)

</details>

### 2. Formal Verification (`formal/`)
Guarded `` `ifdef FORMAL `` RVFI observation ports in `rtl/core/riscv_core.sv` verify the pipelined core against a golden single-cycle RV32I shadow model under completely unconstrained instruction, data, and interrupt inputs.
- **`riscv_core_bmc`:** `smtbmc bitwuzla`, depth `14` — **PASS** (`251 s`, `0` counterexamples)
- **`riscv_core_cover`:** `smtbmc z3`, depth `16` — **PASS** (`10 s`, `5 / 5` reachability witnesses)
- Full report: [`docs/formal_verification_report.md`](docs/formal_verification_report.md)

### 3. FPGA 100 MHz Timing Closure (`scripts/build_fpga.tcl`)
Six incremental RTL and physical-optimization passes on `xc7a35tcpg236-1` reduced critical-path depth from `27` to `10` logic levels, raising $F_{\max}$ from `58.3 MHz` (`-7.141 ns` WNS) to **`100.1 MHz` (`+0.009 ns` WNS, `0 / 7,113` failing endpoints)** while lowering LUT count by `14.2%` (`3,049` LUTs, `16` `RAMB36E1`).
- Full report: [`docs/cp4_fpga_report.md`](docs/cp4_fpga_report.md)

### 4. Sky130A ASIC Signoff (`asic/riscv_core/config.json`)
`riscv_core` was implemented through LibreLane's 80-stage RTL-to-GDSII flow (`Yosys + Slang`, `OpenROAD`, `Magic`, `KLayout`, `Netgen`). Switching from area-first single-corner defaults to `DELAY 4` synthesis, multi-corner `RSZ_CORNERS`, post-GRT design repair, and excluding `clkdlybuf*` from combinational fanout trees closed all 9 PVT corners cleanly:
- **Worst Corner (`max_ss_100C_1v60`):** `+0.6374 ns` overall (`41.0 MHz`), `+6.3903 ns` internal reg-to-reg (`53.7 MHz`)
- **Typical Corner (`nom_tt_025C_1v80`):** `+10.2046 ns` overall (`67.6 MHz`), `+15.6703 ns` internal reg-to-reg (`107.2 MHz`)
- **Hold / Signoff:** `+0.1065 ns` WHS across all 9 corners; `0` Routing DRC, `0` Magic DRC, `0` KLayout DRC, `0` Netgen LVS, `0` Antenna, `0` Max Cap
- Full report: [`docs/cp5_asic_report.md`](docs/cp5_asic_report.md)

---

## Quickstart

```bash
# Lint + smoke simulation + full 29-test regression
make lint
make sim
make regress

# SymbiYosys formal verification (BMC + Cover)
make formal

# FPGA batch synthesis, implementation, and bitstream (Windows/Vivado)
vivado -mode batch -source scripts/build_fpga.tcl

# ASIC RTL-to-GDSII flow (Sky130A via LibreLane Docker)
librelane --dockerized --run-tag sky130_40mhz asic/riscv_core/config.json
