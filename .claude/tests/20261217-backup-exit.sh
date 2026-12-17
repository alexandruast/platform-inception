#!/usr/bin/env bash
# Checks .claude/actions/20261217-backup-exit.py: jobs-backup.groovy fails when JENKINS_HOME is missing, passes on the live
# Jenkins of the e2e container (first: bash .claude/tests/20261217-el10-update.sh up; ... provision).
# Run from Git Bash: bash .claude/tests/20261217-backup-exit.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$(git -C "$HERE" rev-parse --show-toplevel)" && pwd)"
CT=pi-el10-test
fail() { printf '[FAIL] %s\n' "$*"; exit 1; }
grep -qF "'cd {{JENKINS_HOME}} || exit 2; tar " "$ROOT/common/jobs-backup.groovy" || fail "jobs-backup cd guard"
docker exec "$CT" true 2>/dev/null || fail "e2e container $CT not running"
docker cp -q "$ROOT/common/jobs-backup.groovy" "$CT:/vagrant/common/jobs-backup.groovy"
ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$CT")"
q() { docker exec -u vagrant -w /vagrant "$CT" bash -c "source factory/.scope && export JENKINS_ADMIN_PASS=welcome1 JENKINS_ADDR=http://$ip:8080 $1 && ./jenkins-query.sh common/jobs-backup.groovy"; }
q "" >/dev/null || fail "backup on the live Jenkins"
q "JENKINS_HOME=/nonexistent" >/dev/null 2>&1 && fail "backup accepted a missing JENKINS_HOME"
printf '[test] backup-exit PASS\n'
