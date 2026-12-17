#!/usr/bin/env python3
# yaml-to-consul kvstore.py: yaml.load(f) -> yaml.safe_load(f) (PyYAML 6 needs a Loader).
# Run: py .claude/actions/20261217-yaml-safe-load.py   Check: bash .claude/tests/20261217-yaml-safe-load.sh
import pathlib
import sys

F = pathlib.Path(__file__).resolve().parents[1] / "cache" / "yaml-to-consul" / "kvstore.py"
OLD = "            f_dict = yaml.load(\n                open(file)\n            )\n"
NEW = "            with open(file) as f:\n                f_dict = yaml.safe_load(f)\n"

text = F.read_text(encoding="utf-8")
n = text.count(OLD)
if n != 1:
    sys.exit(f"anchor count {n} != 1 in {F}")
F.write_text(text.replace(OLD, NEW), encoding="utf-8", newline="\n")
print(f"patched {F}")
