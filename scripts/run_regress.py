#!/usr/bin/env python3
"""Run all registered Verilog and cocotb tests and print a CI-friendly summary."""

import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD_DIR = ROOT / "build"
BUILD_DIR.mkdir(exist_ok=True)

# Pure Icarus Verilog tests: (name, [verilog_sources])
IVERILOG_TESTS = [
    ("unit_placeholder", ["rtl/soc/soc_top.sv", "tb/unit/tb_placeholder.sv"]),
    ("sys_placeholder", ["rtl/soc/soc_top.sv", "tb/system/tb_soc.sv"]),
]

# cocotb unit tests: (name, toplevel, test_module, [verilog_sources])
COCOTB_TESTS = [
    (
        "unit_decoder",
        "tb_decode_wrap",
        "test_decoder",
        [
            "rtl/core/imm_gen.sv",
            "rtl/core/decoder.sv",
            "tb/unit/tb_decode_wrap.sv",
        ],
    ),
    (
        "unit_alu",
        "alu",
        "test_alu",
        [
            "rtl/core/alu.sv",
        ],
    ),
    (
        "unit_regfile",
        "regfile",
        "test_regfile",
        [
            "rtl/core/regfile.sv",
        ],
    ),
    (
        "unit_branch_unit",
        "branch_unit",
        "test_branch_unit",
        [
            "rtl/core/branch_unit.sv",
        ],
    ),
    (
        "unit_forwarding_unit",
        "forwarding_unit",
        "test_forwarding_unit",
        [
            "rtl/core/forwarding_unit.sv",
        ],
    ),
    (
        "unit_hazard_unit",
        "hazard_unit",
        "test_hazard_unit",
        [
            "rtl/core/hazard_unit.sv",
        ],
    ),
    (
        "unit_lsu",
        "lsu",
        "test_lsu",
        [
            "rtl/core/lsu.sv",
        ],
    ),
    (
        "unit_dmem",
        "dmem",
        "test_dmem",
        [
            "rtl/soc/dmem.sv",
        ],
    ),
    (
        "integ_step_ab_fetch_decode",
        "tb_core_ab_wrap",
        "test_step_ab_fetch_decode",
        [
            "rtl/soc/imem.sv",
            "rtl/core/imm_gen.sv",
            "rtl/core/decoder.sv",
            "rtl/core/regfile.sv",
            "rtl/core/riscv_core.sv",
            "tb/unit/tb_core_ab_wrap.sv",
        ],
    ),
    (
        "integ_step_ab_fetch_decode",
        "tb_core_ab_wrap",
        "test_step_ab_fetch_decode",
        [
            "rtl/soc/imem.sv",
            "rtl/core/imm_gen.sv",
            "rtl/core/decoder.sv",
            "rtl/core/regfile.sv",
            "rtl/core/alu.sv",
            "rtl/core/lsu.sv",
            "rtl/core/riscv_core.sv",
            "tb/unit/tb_core_ab_wrap.sv",
        ],
    ),
    (
        "integ_step_cd_exec_mem_wb",
        "tb_core_cd_wrap",
        "test_step_cd_exec_mem_wb",
        [
            "rtl/soc/imem.sv",
            "rtl/soc/dmem.sv",
            "rtl/core/imm_gen.sv",
            "rtl/core/decoder.sv",
            "rtl/core/regfile.sv",
            "rtl/core/alu.sv",
            "rtl/core/lsu.sv",
            "rtl/core/riscv_core.sv",
            "tb/unit/tb_core_cd_wrap.sv",
        ],
    ),
]


def run_iverilog_test(name: str, sources: list[str]) -> tuple[str, int, str]:
    vvp_out = BUILD_DIR / f"{name}.vvp"
    compile_cmd = [
        "iverilog", "-g2012", "-Wall", f"-I{ROOT / 'rtl/core'}",
        "-o", str(vvp_out),
    ] + [str(ROOT / s) for s in sources]

    comp = subprocess.run(compile_cmd, capture_output=True, text=True)
    if comp.returncode != 0:
        return "FAIL", 0, f"Compile error:\n{comp.stderr}"

    sim = subprocess.run(["vvp", str(vvp_out)], capture_output=True, text=True)
    output = sim.stdout + sim.stderr

    match = re.search(r"RESULT:\s+(PASS|FAIL)\s+cycles=(\d+)", output)
    if sim.returncode == 0 and match and match.group(1) == "PASS":
        return "PASS", int(match.group(2)), output
    cycles = int(match.group(2)) if match else 0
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
            "0030a423", "0080a283", "00208863", "020000ef",
        ]
        words += ["00000013"] * (256 - len(words))
        (sim_dir / "step_ab_imem.hex").write_text("\n".join(words) + "\n")

    if name == "integ_step_cd_exec_mem_wb":
        build_res = subprocess.run(
            [
                str(ROOT / "scripts/build_sw.sh"),
                str(sim_dir),
                "step_cd",
                str(ROOT / "sw/tests/step_cd_nop_padded.S"),
            ],
            capture_output=True,
            text=True,
        )
        if build_res.returncode != 0:
            return "FAIL", 0, f"SW build failed:\n{build_res.stdout}\n{build_res.stderr}"
        (sim_dir / "step_ab_imem.hex").write_text(
            "\n".join([
                "123450b7", "ff008113", "002081b3", "40110233",
                "0030a423", "0080a283", "00208863", "020000ef",
            ]) + "\n"
        )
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

    # cocotb summary line: TESTS=N PASS=N FAIL=0 ...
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

    for name, sources in IVERILOG_TESTS:
        status, count, raw_log = run_iverilog_test(name, sources)
        passed += int(status == "PASS")
        failed += int(status != "PASS")
        lines.append(f"{name:<30} | {status:<6} | {count:>8}")
        if status != "PASS":
            lines.append(f"  >> Details for {name}:\n{raw_log.strip()}")

    for name, top, mod, sources in COCOTB_TESTS:
        status, count, raw_log = run_cocotb_test(name, top, mod, sources)
        passed += int(status == "PASS")
        failed += int(status != "PASS")
        lines.append(f"{name:<30} | {status:<6} | {count:>8}")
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
