#!/usr/bin/env python3
# sys-fabio: FABIO_ui_access = "ro"; Fabio 1.8 defaults ui.access to "no", which leaves only /health on the UI port.
# Run: py .claude/actions/20261217-fabio-ui.py   Check: bash .claude/tests/20261217-fabio-urls.sh [live]
import pathlib
import sys

F = pathlib.Path(__file__).resolve().parents[2] / "services/sys-fabio/nomad-job.hcl.j2"
OLD = '        FABIO_registry_consul_register_enabled = "false"\n      }\n'
NEW = '        FABIO_registry_consul_register_enabled = "false"\n        FABIO_ui_access = "ro"\n      }\n'

t = F.read_bytes().decode("utf-8")
if "\r\n" in t:
    sys.exit(f"unexpected CRLF in {F}")
n = t.count(OLD)
if n != 1:
    sys.exit(f"anchor count {n} != 1 in {F}")
F.write_bytes(t.replace(OLD, NEW).encode("utf-8"))
print(f"patched {F}")
