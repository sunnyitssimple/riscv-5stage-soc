# CP5 ASIC RTL-to-GDSII Implementation & Signoff Report (`sky130A`)

- **Design:** `riscv_core` (5-stage RV32I pipeline with forwarding, hazard detection, Zicsr, and precise M-mode traps)
- **PDK / Standard Cell Library:** SkyWater 130 nm (`sky130A`, `sky130_fd_sc_hd`)
- **Flow / Toolchain:** LibreLane Classic Flow (Yosys + Slang, OpenROAD, Magic, KLayout, Netgen)
- **Configuration & Reports:** `asic/riscv_core/config.json`, `reports/asic/metrics.json`, `reports/asic/sta_summary.rpt`
- **Layout Render:** `docs/asic_gds_layout.png`

## Final Post-Route Signoff Summary (`sky130_40mhz`, `CLOCK_PERIOD = 25.0 ns`)

| Metric | Value | Status |
| :--- | :---: | :---: |
| **Die Area / Core Area** | `338,829 µm²` (`0.339 mm²`) / `318,309 µm²` | ~`582 × 582 µm` |
| **Standard Cells / Core Utilization** | `16,824` cells / `46.92%` | Clean routing |
| **Total Power (Nominal)** | `7.24 mW` (`0.00724 W`) | — |
| **Overall Setup WNS / TNS (9 Corners)** | `+0.6374 ns` / `0.0000 ns` (`0` violations) | **MET (`41.0 MHz` worst-corner)** |
| **Internal Reg-to-Reg Setup WNS (`max_ss`)** | `+6.3903 ns` (`0` violations) | **MET (`53.7 MHz` worst-corner)** |
| **Typical Corner Setup WNS (`nom_tt`)** | `+10.2046 ns` overall / `+15.6703 ns` reg-to-reg | **`67.6 MHz` overall / `107.2 MHz` internal** |
| **Hold WNS / TNS (9 Corners)** | `+0.1065 ns` / `0.0000 ns` (`0` violations) | **MET** |
| **Max Capacitance Violations** | `0` across all 9 corners | **MET** |
| **Routing / Magic / KLayout DRC** | `0` / `0` / `0` | **PASS** |
| **Netgen LVS / Antenna Violations** | `0` / `0` | **PASS** |

## Multi-Corner Post-PnR Static Timing Analysis (`25.0 ns` Target)

| PVT Corner | Hold WNS (ns) | Setup WNS (ns) | Reg-to-Reg Setup WNS (ns) | Setup / Hold Vio | Max Cap Vio |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `nom_tt_025C_1v80` | `+0.3148` | `+10.2046` | `+15.6703` | `0 / 0` | `0` |
| `min_tt_025C_1v80` | `+0.3127` | `+10.5558` | `+15.9730` | `0 / 0` | `0` |
| `max_tt_025C_1v80` | `+0.3169` | `+9.8229` | `+15.3614` | `0 / 0` | `0` |
| `nom_ss_100C_1v60` | `+0.8822` | `+1.3233` | `+6.9651` | `0 / 0` | `0` |
| `min_ss_100C_1v60` | `+0.8727` | `+1.9641` | `+7.5242` | `0 / 0` | `0` |
| `max_ss_100C_1v60` | `+0.8912` | `+0.6374` | `+6.3903` | `0 / 0` | `0` |
| `nom_ff_n40C_1v95` | `+0.1080` | `+12.3178` | `+22.5756` | `0 / 0` | `0` |
| `min_ff_n40C_1v95` | `+0.1065` | `+12.4356` | `+22.6328` | `0 / 0` | `0` |
| `max_ff_n40C_1v95` | `+0.1095` | `+12.1979` | `+22.5141` | `0 / 0` | `0` |

## Optimization Progression

1. **Pass 1 (`sky130_baseline`, `20.0 ns`, `AREA 0`):** Passed DRC, LVS, Antenna, and Hold (`+0.107 ns`), but missed slow-corner setup (`-5.275 ns`, `348` violations) because resizer ran only on `nom_tt_025C_1v80` and inserted `sky130_fd_sc_hd__clkdlybuf4s25_1` cells on combinational fanout trees (`3.505 ns` wasted on the worst path).
2. **Pass 2 (`sky130_50mhz`, `20.0 ns`, `DELAY 4` + multi-corner `RSZ_CORNERS` + `RUN_POST_GRT_DESIGN_REPAIR` + `clkdlybuf*` excluded):** Closed all internal reg-to-reg paths across all 9 corners (`+1.390 ns` worst-corner WNS, `0` reg-to-reg violations, `0` max-cap violations) and lowered power to `9.05 mW`. Remaining `32` violations per SS corner were isolated to the combinational `imem_addr_o[31:0]` boundary bus (`20%` I/O delay + `2.61 ns` CTS launch latency).
3. **Pass 3 (`sky130_40mhz`, `25.0 ns`):** Preserved RTL equivalence with CP4 FPGA and SymbiYosys formal verification while closing all 9 PVT corners with `+0.6374 ns` worst-corner setup slack, `+0.1065 ns` hold slack, `7.24 mW` total power, and `0` DRC/LVS/Antenna errors.
