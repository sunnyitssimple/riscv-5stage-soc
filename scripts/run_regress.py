#!/usr/bin/env python3
"""Run all registered unit and system tests and print a CI-friendly summary."""

import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD_DIR = ROOT / "build"
BUILD_DIR.mkdir(exist_ok=True)

# Register tests here as (name, [verilog_sources]).
TESTS = [
    (
        "unit_placeholder",
        ["rtl/soc/soc_top.sv", "tb/unit/tb_placeholder.sv"],
    ),
    (
        "sys_placeholder",
        ["rtl/soc/soc_top.sv", "tb/system/tb_soc.sv"],
    ),
]


def run_iverilog_test(name: str, sources: list[str]) -> tuple[str, int, str]:
    vvp_out = BUILD_DIR / f"{name}.vvp"
    compile_cmd = ["iverilog", "-g2012", "-Wall", "-o", str(vvp_out)] + [
        str(ROOT / s) for s in sources
    ]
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


def main() -> int:
    passed = 0
    failed = 0
    lines = []

    header = f"{'TEST NAME':<30} | {'STATUS':<6} | {'CYCLES':>8}"
    sep = "-" * len(header)
    lines.extend([header, sep])

    for name, sources in TESTS:
        status, cycles, raw_log = run_iverilog_test(name, sources)
        if status == "PASS":
            passed += 1
        else:
            failed += 1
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
