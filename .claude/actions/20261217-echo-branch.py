#!/usr/bin/env python3
# platform-conf be-java-echo: scm_branch */master -> */main (spring-guides/gs-rest-service renamed its default branch).
# Run: py .claude/actions/20261217-echo-branch.py   Check: bash .claude/tests/20261217-echo-branch.sh
import pathlib
import sys

F = pathlib.Path(__file__).resolve().parents[3] / "platform-conf/import/platform-conf/sandbox/services/be-java-echo.yml"
OLD = b'scm_branch:     "*/master"\r\n'
NEW = b'scm_branch:     "*/main"\r\n'

data = F.read_bytes()
n = data.count(OLD)
if n != 1:
    sys.exit(f"anchor count {n} != 1 in {F}")
F.write_bytes(data.replace(OLD, NEW))
print(f"patched {F}")
