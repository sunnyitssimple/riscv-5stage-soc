#!/usr/bin/env python3
"""Run all registered unit, integration, and system directed tests."""

import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD_DIR = ROOT / "build"
BUILD_DIR.mkdir(exist_ok=True)

CORE_SRCS = [
    "rtl/core/imm_gen.sv",
    "rtl/core/decoder.sv",
    "rtl/core/regfile.sv",
    "rtl/core/alu.sv",
    "rtl/core/branch_unit.sv",
    "rtl/core/forwarding_unit.sv",
    "rtl/core/hazard_unit.sv",
    "rtl/core/lsu.sv",
    "rtl/core/csr_file.sv",
    "rtl/core/trap_controller.sv",
    "rtl/core/riscv_core.sv",
]

SOC_SRCS = [
    "rtl/soc/imem.sv",
    "rtl/soc/dmem.sv",
    "rtl/soc/bus_interconnect.sv",
    "rtl/periph/clint.sv",
    "rtl/periph/uart.sv",
    "rtl/periph/gpio.sv",
] + CORE_SRCS + [
    "rtl/soc/soc_top.sv",
]

# cocotb unit & incremental integration tests: (name, toplevel, test_module, [sources])
COCOTB_TESTS = [
    (
        "unit_decoder",
        "tb_decode_wrap",
        "test_decoder",
        ["rtl/core/imm_gen.sv", "rtl/core/decoder.sv", "tb/unit/tb_decode_wrap.sv"],
    ),
    ("unit_alu", "alu", "test_alu", ["rtl/core/alu.sv"]),
    ("unit_regfile", "regfile", "test_regfile", ["rtl/core/regfile.sv"]),
    ("unit_branch_unit", "branch_unit", "test_branch_unit", ["rtl/core/branch_unit.sv"]),
    ("unit_forwarding_unit", "forwarding_unit", "test_forwarding_unit", ["rtl/core/forwarding_unit.sv"]),
    ("unit_hazard_unit", "hazard_unit", "test_hazard_unit", ["rtl/core/hazard_unit.sv"]),
    ("unit_lsu", "lsu", "test_lsu", ["rtl/core/lsu.sv"]),
    ("unit_dmem", "dmem", "test_dmem", ["rtl/soc/dmem.sv"]),
    ("unit_csr_file", "csr_file", "test_csr_file", ["rtl/core/csr_file.sv"]),
    ("unit_clint", "clint", "test_clint", ["rtl/periph/clint.sv"]),
    ("unit_trap_controller", "trap_controller", "test_trap_controller", ["rtl/core/trap_controller.sv"]),
    ("unit_uart", "uart", "test_uart", ["rtl/periph/uart.sv"]),
    ("unit_gpio", "gpio", "test_gpio", ["rtl/periph/gpio.sv"]),
    ("unit_bus_interconnect", "bus_interconnect", "test_bus_interconnect", ["rtl/soc/bus_interconnect.sv"]),
    (
        "integ_step_ab_fetch_decode",
        "tb_core_ab_wrap",
        "test_step_ab_fetch_decode",
        ["rtl/soc/imem.sv"] + CORE_SRCS + ["tb/unit/tb_core_ab_wrap.sv"],
    ),
    (
        "integ_step_cd_exec_mem_wb",
        "tb_core_cd_wrap",
        "test_step_cd_exec_mem_wb",
        ["rtl/soc/imem.sv", "rtl/soc/dmem.sv"] + CORE_SRCS + ["tb/unit/tb_core_cd_wrap.sv"],
    ),
    (
        "integ_step_efgh_pipeline",
        "tb_core_efgh_wrap",
        "test_step_efgh_pipeline",
        ["rtl/soc/imem.sv", "rtl/soc/dmem.sv"] + CORE_SRCS + ["tb/unit/tb_core_efgh_wrap.sv"],
    ),
]

# Directed system tests compiled to ELF/hex and run on tb/system/tb_soc.sv
SYS_DIRECTED_TESTS = [
    ("sys_hello_world",     "sw/tests/hello_world.S"),
    ("sys_cp1_alu_ui",      "sw/tests/cp1_alu_ui.S"),
    ("sys_cp1_mem_ls",      "sw/tests/cp1_mem_ls.S"),
    ("sys_cp1_branch_jump", "sw/tests/cp1_branch_jump.S"),
    ("sys_cp1_hazards",     "sw/tests/cp1_hazards.S"),
    ("sys_cp1_cpi_load_use","sw/tests/cp1_cpi_load_use.S"),
    ("sys_cp2_smoke_csr_trap", "sw/tests/cp2_smoke_csr_trap.S"),
    ("sys_cp2_exceptions",    "sw/tests/cp2_exceptions.S"),
    ("sys_cp2_csr_counters",  "sw/tests/cp2_csr_counters.S"),
    ("sys_cp2_irq_precision", "sw/tests/cp2_irq_precision.S"),
    ("sys_cp3_periph_uart_gpio", "sw/tests/cp3_periph_uart_gpio.S"),
    ("sys_cp3_preempt_sched",    "sw/kernel/preempt_sched.S"),
]


def compile_sys_tb() -> tuple[bool, Path, str]:
    vvp_out = BUILD_DIR / "tb_soc.vvp"
    cmd = [
        "iverilog", "-g2012", "-Wall", f"-I{ROOT / 'rtl/core'}",
        "-o", str(vvp_out),
    ] + [str(ROOT / s) for s in SOC_SRCS] + [str(ROOT / "tb/system/tb_soc.sv")]
    res = subprocess.run(cmd, capture_output=True, text=True)
    return (res.returncode == 0), vvp_out, (res.stdout + res.stderr)


def run_sys_test(vvp_out: Path, name: str, asm_rel: str) -> tuple[str, int, str]:
    sw_dir = BUILD_DIR / "sw" / name
    sw_dir.mkdir(parents=True, exist_ok=True)

    build = subprocess.run(
        [str(ROOT / "scripts/build_sw.sh"), str(sw_dir), name, str(ROOT / asm_rel)],
        capture_output=True,
        text=True,
    )
    if build.returncode != 0:
        return "FAIL", 0, f"SW build failed:\n{build.stdout}\n{build.stderr}"

    imem_hex = sw_dir / f"{name}_imem.hex"
    dmem_hex = sw_dir / f"{name}_dmem.hex"
    trace_log = sw_dir / f"{name}_trace.log"

    sim = subprocess.run(
        [
            "vvp", str(vvp_out),
            f"+IMEM={imem_hex}",
            f"+DMEM={dmem_hex}",
            f"+TRACE={trace_log}",
        ],
        capture_output=True,
        text=True,
    )
    output = sim.stdout + sim.stderr

    m_pass = re.search(r"RESULT:\s+PASS\s+cycles=(\d+)\s+retired=(\d+)", output)
    if sim.returncode == 0 and m_pass:
        return "PASS", int(m_pass.group(1)), output
    m_fail = re.search(r"cycles=(\d+)", output)
    cycles = int(m_fail.group(1)) if m_fail else 0
    return "FAIL", cycles, output


def run_cocotb_test(
    name: str, toplevel: str, test_module: str, sources: list[str]
) -> tuple[str, int, str]:
    mk_dir = subprocess.check_output(
        ["cocotb-config", "--makefiles"], text=True
    ).strip()
    sim_dir = BUILD_DIR / f"cocotb_{name}"
    sim_dir.mkdir(parents=True, exist_ok=True)

    if name == "integ_step_ab_fetch_decode":
        words = [
            "123450b7", "ff008113", "002081b3", "40110233",
            "0030a423", "0100a283", "00208863", "020000ef",
        ]
        words += ["00000013"] * (256 - len(words))
        (sim_dir / "step_ab_imem.hex").write_text("\n".join(words) + "\n")

    if name == "integ_step_cd_exec_mem_wb":
        build_res = subprocess.run(
            [str(ROOT / "scripts/build_sw.sh"), str(sim_dir), "step_cd", str(ROOT / "sw/tests/step_cd_nop_padded.S")],
            capture_output=True, text=True,
        )
        if build_res.returncode != 0:
            return "FAIL", 0, f"SW build failed:\n{build_res.stdout}\n{build_res.stderr}"

    if name == "integ_step_efgh_pipeline":
        build_res = subprocess.run(
            [str(ROOT / "scripts/build_sw.sh"), str(sim_dir), "step_efgh", str(ROOT / "sw/tests/step_efgh_hazards_ctrl.S")],
            capture_output=True, text=True,
        )
        if build_res.returncode != 0:
            return "FAIL", 0, f"SW build failed:\n{build_res.stdout}\n{build_res.stderr}"

    env = os.environ.copy()
    env["PYTHONPATH"] = str(ROOT / "tb/unit") + (
        ":" + env["PYTHONPATH"] if env.get("PYTHONPATH") else ""
    )

    all_sources = [ROOT / "tb/unit/timescale.sv"] + [ROOT / s for s in sources]
    cmd = [
        "make", "-f", f"{mk_dir}/Makefile.sim",
        "SIM=icarus",
        "TOPLEVEL_LANG=verilog",
        "COCOTB_HDL_TIMEUNIT=1ns",
        "COCOTB_HDL_TIMEPRECISION=1ps",
        f"VERILOG_SOURCES={' '.join(str(s) for s in all_sources)}",
        f"COMPILE_ARGS=-I{ROOT / 'rtl/core'}",
        f"COCOTB_TOPLEVEL={toplevel}",
        f"COCOTB_TEST_MODULES={test_module}",
        f"SIM_BUILD={sim_dir / 'sim_build'}",
    ]
    res = subprocess.run(cmd, cwd=sim_dir, env=env, capture_output=True, text=True)
    output = res.stdout + res.stderr

    m = re.search(r"TESTS=(\d+)\s+PASS=(\d+)\s+FAIL=(\d+)", output)
    if res.returncode == 0 and m and int(m.group(3)) == 0 and int(m.group(2)) > 0:
        return "PASS", int(m.group(1)), output
    return "FAIL", 0, output


def main() -> int:
    passed = 0
    failed = 0
    lines = []

    header = f"{'TEST NAME':<30} | {'STATUS':<6} | {'CYCLES/N':>8}"
    sep = "-" * len(header)
    lines.extend([header, sep])

    # 1. cocotb unit & incremental integration tests
    for name, top, mod, sources in COCOTB_TESTS:
        status, count, raw_log = run_cocotb_test(name, top, mod, sources)
        passed += int(status == "PASS")
        failed += int(status != "PASS")
        lines.append(f"{name:<30} | {status:<6} | {count:>8}")
        if status != "PASS":
            lines.append(f"  >> Details for {name}:\n{raw_log.strip()}")

    # 2. Directed system tests on tb_soc.sv
    ok, vvp_out, comp_log = compile_sys_tb()
    if not ok:
        failed += len(SYS_DIRECTED_TESTS)
        lines.append(f"{'sys_tb_compile':<30} | {'FAIL':<6} | {0:>8}")
        lines.append(f"  >> Compile error:\n{comp_log.strip()}")
    else:
        for name, asm_rel in SYS_DIRECTED_TESTS:
            status, cycles, raw_log = run_sys_test(vvp_out, name, asm_rel)
            passed += int(status == "PASS")
            failed += int(status != "PASS")
            lines.append(f"{name:<30} | {status:<6} | {cycles:>8}")
            if status != "PASS":
                lines.append(f"  >> Details for {name}:\n{raw_log.strip()}")

    summary = f"SUMMARY: total={passed + failed} passed={passed} failed={failed}"
    lines.extend([sep, summary])

    report_text = "\n".join(lines) + "\n"
    print(report_text, end="")
    (BUILD_DIR / "regress.log").write_text(report_text)

    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
