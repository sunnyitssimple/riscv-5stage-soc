# CP4 FPGA Synthesis, Implementation & Timing Closure Report

- **Target Device:** Digilent Basys 3 (`xc7a35tcpg236-1`, Artix-7 Speed Grade `-1`)
- **Toolchain:** AMD Vivado v2025.2 (Non-Project Batch Tcl Flow: `scripts/build_fpga.tcl`)
- **Top Module / Constraints:** `rtl/soc/fpga_top.sv`, `constraints/basys3.xdc`
- **Preloaded Firmware:** `sw/kernel/fpga_demo.S` (2-task preemptive scheduler, 115200 baud UART TX/RX echo, 250 ms CLINT slice, GPIO LED/switch control)
- **Source Reports:** `reports/fpga/utilization.rpt`, `reports/fpga/timing_summary.rpt`, `reports/fpga/critical_paths.rpt`, `reports/fpga/power.rpt`, `reports/fpga/drc.rpt`

## Final Post-Route Timing Signoff (100 MHz / 10.000 ns)

| Metric | Value | Failing Endpoints | Status |
| :--- | :---: | :---: | :---: |
| **Setup WNS / TNS** | `+0.009 ns` / `0.000 ns` | `0 / 7,113` | **MET** |
| **Hold WHS / THS** | `+0.041 ns` / `0.000 ns` | `0 / 7,113` | **MET** |
| **Pulse Width WPWS / TPWS** | `+4.500 ns` / `0.000 ns` | `0 / 2,514` | **MET** |
| **Critical Path Delay** | `9.705 ns` (`10` logic levels) | — | `mem_wb_data_reg[11]/C` -> `id_ex_instr_reg[16]/CE` |

## Final Post-Route Resource Utilization

| Resource | Used | Available | Utilization | Notes |
| :--- | :---: | :---: | :---: | :--- |
| **Slice LUTs (Logic)** | `3,049` | `20,800` | `14.66%` | `0` LUTRAM (`0%` distributed memory) |
| **Slice Registers (FFs)** | `2,489` | `41,600` | `5.98%` | `0` inferred latches |
| **F7 Muxes** | `282` | `16,300` | `1.73%` | Regfile / CSR read muxing |
| **Block RAM (`RAMB36E1`)** | `16` | `50` | `32.00%` | Exact: `8` tiles 32 KB IMEM + `8` tiles 32 KB DMEM |
| **DSP48E1** | `0` | `90` | `0.00%` | Pure RV32I integer pipeline |

## 100 MHz Timing-Closure Progression

| Pass | RTL / Flow Change | WNS (ns) | TNS (ns) | Failing Endpoints | Logic Levels | $F_{\max}$ |
| :---: | :--- | :---: | :---: | :---: | :---: | :---: |
| 1 | Baseline 100 MHz build | `-7.141` | `-7,087.460` | `2,432` | `27` | `58.3 MHz` |
| 2 | Stall back-to-back CSR-use (WB forward) + dedicated `ex_mem_addr` adder | `-2.903` | `-880.048` | `958` | `16` | `77.5 MHz` |
| 3 | Pre-compute and register `id_ex_fwd_a/b` in ID + simplify `wb_reg_wen` | `-1.195` | `-92.556` | `164` | `14` | `89.3 MHz` |
| 4 | Fold `WB_PC4` before `EX/MEM` + post-route `phys_opt_design` | `-0.034` | `-0.117` | `8` | `14` | `99.66 MHz` |
| 5 | `max_fanout = 8` on `id_ex_fwd_a/b` + `phys_opt_design -directive Explore` | `-0.066` | `-0.490` | `12` | `16` | `99.34 MHz` |
| 6 | Registered `mem_is_mmio` + low-bit `[7:2]` `las_hazard` compare | **`+0.009`** | **`0.000`** | **`0`** | **`10`** | **`100.1 MHz`** |
