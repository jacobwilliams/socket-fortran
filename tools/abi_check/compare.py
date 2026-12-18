#!/usr/bin/env python3
"""Compare socket-fortran's platform constants with the system C headers.

Usage: python tools/abi_check/compare.py

1. Compiles tools/abi_check/abi_dump.c with $ABI_CC, else $FPM_CC, else `cc`
   (into build/abi_check/) and runs it: the values from the C headers.
2. Runs `fpm run --example abi_dump`: the values from src/platform/<os>.inc.
3. Compares the two. A Fortran value of -1 (SF_UNSUPPORTED) for a name the C
   headers do not define means "not on this platform" and is skipped. Every
   other Fortran value must match C (so a real -1, such as EAI_BADFLAGS on
   Linux, is checked), and every C name must exist on the Fortran side.

Exits with status 1 on any mismatch.
"""

import os
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCE = ROOT / "tools" / "abi_check" / "abi_dump.c"
BUILD = ROOT / "build" / "abi_check"
LINE_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(-?\d+)$")
UNSUPPORTED = -1


def parse(output: str) -> dict[str, int]:
    """Extract NAME=value lines from program output."""
    values = {}
    for line in output.splitlines():
        match = LINE_RE.match(line.strip())
        if match:
            values[match.group(1)] = int(match.group(2))
    return values


def c_values() -> dict[str, int]:
    """Compile and run the C reference dump."""
    compiler = os.environ.get("ABI_CC") or os.environ.get("FPM_CC") or "cc"
    BUILD.mkdir(parents=True, exist_ok=True)
    exe = BUILD / ("abi_dump_c.exe" if os.name == "nt" else "abi_dump_c")
    subprocess.run([compiler, str(SOURCE), "-o", str(exe)], check=True)
    result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
    return parse(result.stdout)


def fortran_values() -> dict[str, int]:
    """Build and run the Fortran dump through fpm."""
    result = subprocess.run(["fpm", "run", "--example", "abi_dump"], cwd=ROOT, check=True,
                            capture_output=True, text=True)
    return parse(result.stdout)


def main() -> int:
    """Compare the two dumps and report the differences."""
    c = c_values()
    fortran = fortran_values()
    if not c:
        print("abi-check: the C dump produced no values", file=sys.stderr)
        return 1
    if not fortran:
        print("abi-check: the Fortran dump produced no values", file=sys.stderr)
        return 1

    problems = []
    checked = skipped = 0
    for name, value in fortran.items():
        if value == UNSUPPORTED and name not in c:
            skipped += 1
            continue
        if name not in c:
            problems.append(f"{name}: Fortran has {value}, but the C headers do not define it")
        elif c[name] != value:
            problems.append(f"{name}: Fortran has {value}, C headers have {c[name]}")
        else:
            checked += 1
    for name in c:
        if name not in fortran:
            problems.append(f"{name}: defined in the C dump but missing from example/abi_dump.f90")

    for problem in problems:
        print(f"MISMATCH {problem}")
    if problems:
        print(f"abi-check: {len(problems)} mismatch(es)", file=sys.stderr)
        return 1
    print(f"abi-check: {checked} constants match the C headers ({skipped} not used on this platform)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
