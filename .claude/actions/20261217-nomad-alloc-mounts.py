#!/usr/bin/env python3
# nomad client: alloc_mounts_dir inside data_dir; the default (<data_dir>/../alloc_mounts) is not writable by the nomad user.
# Run: py .claude/actions/20261217-nomad-alloc-mounts.py   Check: bash .claude/tests/20261217-nomad-alloc-mounts.sh [live]
import pathlib
import sys

F = pathlib.Path(__file__).resolve().parents[2] / "ansible/roles/nomad/templates/nomad.hcl.j2"
OLD = "client {\n  enabled = true\n"
NEW = 'client {\n  enabled = true\n  alloc_mounts_dir = "{{service_data_dir}}/alloc_mounts"\n'

text = F.read_bytes().decode("utf-8")
if "\r\n" in text:
    sys.exit(f"unexpected CRLF in {F}")
n = text.count(OLD)
if n != 1:
    sys.exit(f"anchor count {n} != 1 in {F}")
F.write_bytes(text.replace(OLD, NEW).encode("utf-8"))
print(f"patched {F}")
