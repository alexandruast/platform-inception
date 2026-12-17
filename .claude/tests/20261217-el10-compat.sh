#!/usr/bin/env bash
# Checks the fixes of .claude/actions/20261217-el10-compat.py; behaviour is covered by the e2e phases it passes on.
# Run from Git Bash: bash .claude/tests/20261217-el10-compat.sh [e2e phase, e.g. all|provision|checks]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$(git -C "$HERE" rev-parse --show-toplevel)" && pwd)"
fail() { printf '[FAIL] %s\n' "$*"; exit 1; }

cd "$ROOT"
# play-level vars as a list (rejected by ansible-core 2.19+)
hits="$(grep -n -A1 -E '^  vars:$' ansible/*.yml | grep -E '^ansible/.*-[0-9]+-    - ' || true)"
[[ -z "$hits" ]] || { echo "$hits"; fail "list-form play vars"; }
# quoted booleans in "#jinja2:" template headers (rejected by ansible-core 2.22)
hits="$(git grep -n -E '^#jinja2:.*"(True|False)"' -- . ':!.claude' || true)"
[[ -z "$hits" ]] || { echo "$hits"; fail "quoted jinja2 header override"; }
# acl (setfacl) for become_user to an unprivileged user
grep -qx '  - acl' ansible/roles/base/vars/redhat.yml || fail "acl not in base packages"
# fonts for Jenkins (java.awt)
[[ "$(grep -c -- '- dejavu-sans-fonts' ansible/roles/jenkins/tasks/main.yml)" == 1 ]] || fail "jenkins fonts task missing or duplicated"
# be-java-echo builds with the maven profile (sample pins a JDK 17 gradle toolchain)
grep -q '^build_profile:  maven-jdk25' ../platform-conf/import/platform-conf/sandbox/services/be-java-echo.yml || fail "be-java-echo profile"
[[ "$(grep -c $'\r$' ../platform-conf/import/platform-conf/sandbox/services/be-java-echo.yml)" -gt 0 ]] || fail "be-java-echo lost CRLF"

printf '[test] el10-compat static PASS\n'
[[ $# -eq 0 ]] || bash "$HERE/20261217-el10-update.sh" "$1"
