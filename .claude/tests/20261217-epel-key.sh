#!/usr/bin/env bash
# Checks .claude/actions/20261217-epel-key.py: the epel-repo role imports the EPEL 10 key before installing epel-release;
# behaviour: the workstation bootstrap (only user of the role) in a Rocky 10 container.
# Run from Git Bash: bash .claude/tests/20261217-epel-key.sh [workstation]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$(git -C "$HERE" rev-parse --show-toplevel)" && pwd)"
fail() { printf '[FAIL] %s\n' "$*"; exit 1; }
t="$ROOT/ansible/roles/epel-repo/tasks/main.yml"
grep -q 'RPM-GPG-KEY-EPEL-10' "$ROOT/ansible/roles/epel-repo/vars/main.yml" || fail "EPEL 10 key url"
k="$(grep -n 'rpm_key:' "$t" | cut -d: -f1)"; i="$(grep -n 'package installed' "$t" | cut -d: -f1)"
[[ -n "$k" && -n "$i" && "$k" -lt "$i" ]] || fail "key import must precede the epel-release install"
printf '[test] epel-key static PASS\n'
[[ $# -eq 0 ]] || bash "$HERE/20261217-remaining-fixes.sh" workstation
