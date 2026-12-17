#!/usr/bin/env python3
# platform-conf sys-sonar7: cap SonarQube JVM heaps to fit service_memory 2000, health check grace 300s.
# Run: py .claude/actions/20261217-sonar-memory.py   Check: bash .claude/tests/20261217-sonar-memory.sh [live]
import pathlib
import sys

F = pathlib.Path(__file__).resolve().parents[3] / "platform-conf/import/platform-conf/sandbox/services/sys-sonar7.yml"
ENV = ('[{\\"key\\":\\"SONAR_WEB_JAVAOPTS\\",\\"value\\":\\"-Xmx384m -Xms128m\\"},'
       '{\\"key\\":\\"SONAR_CE_JAVAOPTS\\",\\"value\\":\\"-Xmx256m -Xms128m\\"},'
       '{\\"key\\":\\"SONAR_SEARCH_JAVAOPTS\\",\\"value\\":\\"-Xmx384m -Xms384m -XX:MaxDirectMemorySize=128m\\"}]')
EDITS = [
    (b"service_memory:     2000\r\n",
     b"service_memory:     2000\r\n"
     b"# default heaps peak at ~2.8 GB and get OOM killed at 2000; capped they start in ~110s within it\r\n"
     b"service_env:    '" + ENV.encode() + b"'\r\n"),
    (b"service_hc_path:  /sonar/health",
     b"service_hc_path:  /sonar/health\r\nservice_hc_grace: 300s"),
]

data = F.read_bytes()
for old, _ in EDITS:
    n = data.count(old)
    if n != 1:
        sys.exit(f"anchor count {n} != 1 in {F}: {old[:40]!r}")
if data.endswith(b"\n"):
    sys.exit(f"unexpected trailing newline in {F}")
for old, new in EDITS:
    data = data.replace(old, new)
F.write_bytes(data)
print(f"patched {F}")
