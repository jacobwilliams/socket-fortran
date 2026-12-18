#!/usr/bin/env python3
"""Fail if any Fortran source would be changed by fprettify.

Usage: python tools/fmt_check.py DIR [DIR ...]

Runs fprettify with the repository's .fprettify.rc in diff mode, prints
the differences, and exits with status 1 if there are any. Fix them with
`pixi run fmt`.
"""

import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def main(argv: list[str]) -> int:
    """Run fprettify in diff mode over the given directories."""
    if not argv:
        print(__doc__)
        return 2
    command = ["fprettify", "-c", str(ROOT / ".fprettify.rc"), "--diff", "-r", *argv]
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
    if result.returncode != 0:
        print(result.stdout + result.stderr, file=sys.stderr)
        print("fmt-check: fprettify failed", file=sys.stderr)
        return result.returncode
    if result.stdout.strip():
        print(result.stdout)
        print("fmt-check: the files above are not formatted; run `pixi run fmt`", file=sys.stderr)
        return 1
    print("fmt-check: all Fortran sources are formatted")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
