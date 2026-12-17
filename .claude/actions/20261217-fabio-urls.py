#!/usr/bin/env python3
# origin-always.sh: print the Fabio URLs at the node(s) Consul lists for the fabio service, not at server1
# (Fabio runs on a Nomad client).
# Run: py .claude/actions/20261217-fabio-urls.py   Check: bash .claude/tests/20261217-fabio-urls.sh [live]
import pathlib
import sys

F = pathlib.Path(__file__).resolve().parents[2] / "extras/origin-always.sh"
OLD = ('echo "Fabio UI is available at http://${server1_ip}:9998"\n'
       'echo "Fabio ALB is available at http://${server1_ip}:9999"\n')
NEW = ('for fabio_ip in $(curl -Ssf "http://${server1_ip}:8500/v1/catalog/service/fabio" | jq -r \'.[].ServiceAddress\'); do\n'
       '  echo "Fabio UI is available at http://${fabio_ip}:9998"\n'
       '  echo "Fabio ALB is available at http://${fabio_ip}:9999"\n'
       'done\n')

t = F.read_bytes().decode("utf-8")
if "\r\n" in t:
    sys.exit(f"unexpected CRLF in {F}")
n = t.count(OLD)
if n != 1:
    sys.exit(f"anchor count {n} != 1 in {F}")
F.write_bytes(t.replace(OLD, NEW).encode("utf-8"))
print(f"patched {F}")
