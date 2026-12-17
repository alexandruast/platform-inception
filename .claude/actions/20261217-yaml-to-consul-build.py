#!/usr/bin/env python3
# yaml-to-consul: pin requirements; final stage copies from BUILDER so BuildKit runs the tests.
# Run: py .claude/actions/20261217-yaml-to-consul-build.py   Check: bash .claude/tests/20261217-yaml-to-consul-build.sh
import pathlib
import sys

R = pathlib.Path(__file__).resolve().parents[1] / "cache" / "yaml-to-consul"
EDITS = [
    (R / "requirements.txt",
     "pyyaml\npython-consul",
     "PyYAML==6.0.1\npython-consul==1.1.0\n"),
    (R / "Dockerfile",
     'FROM python:3.6-alpine\n\nCOPY [ \\\n  "requirements.txt", \\\n  "kvstore.py", \\\n   "/" \\\n]\n',
     'FROM python:3.6-alpine\n\n# copied from BUILDER so BuildKit runs its tests\n'
     'COPY --from=BUILDER [ \\\n  "/build/requirements.txt", \\\n  "/build/kvstore.py", \\\n   "/" \\\n]\n'),
]

texts = {}
for f, old, _ in EDITS:
    t = texts.get(f) or f.read_text(encoding="utf-8").replace("\r\n", "\n")
    texts[f] = t
    n = t.count(old)
    if n != 1:
        sys.exit(f"anchor count {n} != 1 in {f}: {old[:40]!r}")
for f, old, new in EDITS:
    texts[f] = texts[f].replace(old, new)
for f, t in texts.items():
    f.write_text(t, encoding="utf-8", newline="\n")
    print(f"patched {f}")
