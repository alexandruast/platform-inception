#!/usr/bin/env bash
# Checks that platform-inception stores and checks out text files with LF and that every tracked *.sh is executable.
# Run from Git Bash: bash .claude/tests/20261217-repo-hygiene.sh
set -euo pipefail
ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
cd "$ROOT"
crlf="$(git ls-files --eol | awk '$1 == "i/crlf" || $2 == "w/crlf" {print $NF}')"
[[ -z "$crlf" ]] || { echo "[FAIL] CRLF in index or working tree:"; echo "$crlf"; exit 1; }
nonexec="$(git ls-files -s -- '*.sh' ':!.claude' | awk '$1 != "100755" {print $4}')"  # .claude/tests run via bash
[[ -z "$nonexec" ]] || { echo "[FAIL] not executable: $nonexec"; exit 1; }
grep -qx '\* text=auto eol=lf' .gitattributes || { echo "[FAIL] .gitattributes"; exit 1; }
echo "[test] repo-hygiene PASS"
