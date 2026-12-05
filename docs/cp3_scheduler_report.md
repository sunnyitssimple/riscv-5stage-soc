# CP3 Peripherals & Preemptive Scheduler Verification Summary

- **Kernel:** `sw/kernel/preempt_sched.S`
- **Source Reports:** `reports/sim/regress.log` and `reports/sim/cp3_preempt_uart.log`
- **Waveform Evidence:** [cp3_preempt_switch.png](waveforms/cp3_preempt_switch.png)

## Measured Results (`sys_cp3_preempt_sched`)
| Metric | Value | Notes |
| :--- | :---: | :--- |
| **Total Cycles** | `9114` | Full boot, 2-task execution, UART drain, and self-check |
| **Retired Instructions** | `6827` | Overall CPI = `1.335` (incl. 20 full 128-byte context switches) |
| **Timer Interrupts (`traps`)** | `20` | Periodic CLINT preemption every `360` cycles (`mcause = 0x80000007`) |
| **Final `gpio_out_o`** | `0x0303` | Bits `[1:0]` toggled 5x each via `OUT_TGL`; bits `[9:8]` set on completion |
| **UART Loopback Stream** | `ABABABABAB` + `OK` | 10 interleaved bytes verified through physical 8N1 TX -> RX loopback |
| **Regression Suite** | `29 / 29 PASS` | 14 cocotb unit tests, 3 core integration tests, 12 directed/kernel system tests |
