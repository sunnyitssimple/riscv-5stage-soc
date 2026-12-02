# CP1 First CPI Sanity Check (Section 3.11)

- **Program:** `sw/tests/cp1_cpi_load_use.S`
- **Source Reports:** `reports/sim/sim.log` and `reports/sim/cp1_cpi_load_use_trace.log`
- **Waveform Evidence:** [cp1_load_use.png](waveforms/cp1_load_use.png)

## Measured Results (from `reports/sim/sim.log`)
| Metric | Value | Breakdown / Notes |
| :--- | :---: | :--- |
| **Total Cycles** | `16` | `5` cold pipeline fill + `10` execution + `1` load-use stall bubble |
| **Retired Instructions** | `10` | `lui`, `addi`, `lw`, `add`, `addi`, `addi`, `bne` (not taken), `lui`, `addi`, `sw` |
| **Overall CPI (incl. reset fill)** | `1.60` | `16 / 10` |
| **Active-Window CPI (excl. 5-cycle fill)** | `1.10` | `(10 + 1) / 10` — matches 1 expected load-use stall |

## Hazard Verification
The retirement trace (`reports/sim/cp1_cpi_load_use_trace.log`) confirms all 10 instructions retire in exact program order with `x3 = 0x00000034` (`42 + 10 = 52`) and `x5 = 0x0000003c` (`60`), while `docs/waveforms/cp1_load_use.png` confirms `pc_reg` (`0x10`) and `if_id_pc` (`0x0c`) hold for 1 cycle as a bubble (`id_ex_valid = 0`) enters `ID/EX`.
