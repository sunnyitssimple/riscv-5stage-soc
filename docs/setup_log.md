# Tool Setup & Smoke Test Log

## Tool Versions
```
Verilator 5.055 devel rev v5.054-474-geb5a00532 (mod)
Icarus Verilog version 12.0 (stable) ()
Yosys 0.71+164 (git sha1 9e75a4385, Release, Clang /usr/bin/clang++ 21.1.8)
SBY v0.71-7-gb21f778
3.2.4
Z3 version 4.15.5 - 64 bit
Yices 2.8.0
Copyright (c) 2026, SRI International.
Linked with GMP 6.3.0
Copyright Free Software Foundation, Inc.
Build date: 2026-12-01
Platform: x86_64-pc-linux-gnu (release)
Includes components from the Free Software Foundation and others.
See the NOTICES file for those components, the terms that apply to
them, and where to find the copies of the GNU Lesser General Public
License and the GNU General Public License distributed with Yices.
riscv-none-elf-gcc (xPack GNU RISC-V Embedded GCC x86_64) 15.2.0
Spike RISC-V ISA Simulator 1.1.1-dev
2.1.0
pytest 9.2.0
```

## Smoke Test Results
- Verilator lint + C++ sim: PASS
- Icarus Verilog + GTKWave: PASS
- Yosys synthesis: PASS
- SymbiYosys (boolector, z3, yices): PASS
- RISC-V GCC (rv32i_zicsr / ilp32): PASS
- Spike commit log: PASS
- cocotb + Icarus: PASS
