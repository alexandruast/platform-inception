#!/usr/bin/env bash
# Checks .claude/actions/20261217-vault-reset.py (and the polling of 20261217-remaining-fixes.py): a vault sealed by a restart
# is wiped, restarted, re-initialised and unsealed by vault-init.sh, through the e2e always phase.
# Needs the e2e container provisioned (bash .claude/tests/20261217-el10-update.sh up; ... provision; ... always).
# Run from Git Bash: bash .claude/tests/20261217-vault-reset.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$(git -C "$HERE" rev-parse --show-toplevel)" && pwd)"
CT=pi-el10-test
LOGS="$ROOT/.claude/scratch/el10-test"
fail() { printf '[FAIL] %s\n' "$*"; exit 1; }
cx() { docker exec "$CT" bash -c "$1"; }

grep -q 'sudo systemctl restart vault' "$ROOT/extras/vault-init.sh" || fail "vault-init does not restart vault"
! grep -q 'sleep 1.25' "$ROOT/extras/vault-init.sh" || fail "fixed sleeps left in vault-init"
docker exec "$CT" true 2>/dev/null || fail "e2e container $CT not running"
bash "$HERE/20261217-el10-update.sh" sync >/dev/null
# start from an initialised, unsealed vault
cx 'curl -sf 127.0.0.1:8200/v1/sys/health >/dev/null' || bash "$HERE/20261217-el10-update.sh" always >/dev/null
cx 'systemctl restart vault; for _ in $(seq 30); do curl -s 127.0.0.1:8200/v1/sys/seal-status | jq -e ".sealed and .initialized" >/dev/null && exit 0; sleep 1; done; exit 1' \
  || fail "vault not sealed+initialized after restart"
bash "$HERE/20261217-el10-update.sh" always
grep -q 'vault data purged from consul' "$LOGS/always.log" || fail "vault-init did not reset the sealed vault"
cx 'curl -sf 127.0.0.1:8200/v1/sys/health | jq -e ".initialized and (.sealed|not)"' >/dev/null || fail "vault health after reset"
printf '[test] vault-reset PASS\n'
