#!/usr/bin/env python3
# yaml-to-consul: python:3.6-alpine -> 3.15-alpine, test consul 1.0.6 -> 2.1.1 (platform's version), PyYAML 6.0.5.
# Run: py .claude/actions/20261217-yaml-to-consul-base.py   Check: bash .claude/tests/20261217-yaml-to-consul-base.sh
import pathlib
import sys

R = pathlib.Path(__file__).resolve().parents[1] / "cache" / "yaml-to-consul"
EDITS = {
    R / "Dockerfile": [
        ("FROM python:3.6-alpine as BUILDER\n", "FROM python:3.15-alpine AS BUILDER\n", 1),
        ("consul/1.0.6/consul_1.0.6_linux_amd64.zip -o consul_1.0.6_linux_amd64.zip",
         "consul/2.1.1/consul_2.1.1_linux_amd64.zip -o consul_2.1.1_linux_amd64.zip", 1),
        ("unzip consul_1.0.6_linux_amd64.zip\n", "unzip consul_2.1.1_linux_amd64.zip\n", 1),
        ("\nFROM python:3.6-alpine\n", "\nFROM python:3.15-alpine\n", 1),
    ],
    R / "requirements.txt": [
        ("PyYAML==6.0.1\n", "PyYAML==6.0.5\n", 1),
    ],
}

texts = {f: f.read_text(encoding="utf-8").replace("\r\n", "\n") for f in EDITS}
for f, edits in EDITS.items():
    t = texts[f]
    for old, new, want in edits:
        n = t.count(old)
        if n != want:
            sys.exit(f"anchor count {n} != {want} in {f}: {old[:40]!r}")
        t = t.replace(old, new)
    texts[f] = t
for f, t in texts.items():
    f.write_text(t, encoding="utf-8", newline="\n")
    print(f"patched {f}")
