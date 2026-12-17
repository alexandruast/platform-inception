#!/usr/bin/env bash
# Checks the fixes of .claude/actions/20261217-review-fixes.py: static checks, apl-wrapper locally, and the shell logic
# + vault tokens inside the e2e container (first: bash .claude/tests/20261217-el10-update.sh up; ... provision; ... always).
# Run from Git Bash: bash .claude/tests/20261217-review-fixes.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$(git -C "$HERE" rev-parse --show-toplevel)" && pwd)"
CT=pi-el10-test
fail() { printf '[FAIL] %s\n' "$*"; exit 1; }
has() { grep -qF -- "$2" "$1" || fail "$1: missing: $2"; }
hasnt() { ! grep -qF -- "$2" "$1" || fail "$1: still has: $2"; }
count() { [[ "$(grep -cF -- "$2" "$1")" == "$3" ]] || fail "$1: expected $3 x $2"; }
cd "$ROOT"

has ansible/target-nomad-compute.yml "dnsmasq_bind: dynamic"
[[ "$(grep -c '^vault_reset$' extras/vault-init.sh)" == 0 ]] || fail "unconditional vault_reset"
count extras/vault-init.sh '\"period\":\"96h\"' 2
hasnt extras/vault-init.sh '! curl'
has common/plugins-install.groovy 'Uninstalling ${plugin}'
hasnt common/jobs/job-dsl-import.groovy 'getPublishersList().add(dslBuilder)'
has builders/compose-service-build-env.sh 'set -eEo pipefail'
hasnt builders/compose-service-deploy.sh '-d "${CURRENT_BUILD_TAG}"'
has builders/nomad-job.hcl-S1GENERIC.j2 SERVICE_HC_GRACE
has ansible/roles/consul/tasks/main.yml "register: service_leader"
has ansible/roles/nomad/tasks/main.yml "register: service_leader"
hasnt ansible/debug.yml kubernetes
has extras/origin-bootstrap.sh "or is unknown"
count Vagrantfile 'ARGV.include?(' 2
for f in apl-wrapper.sh extras/vault-init.sh extras/origin-bootstrap.sh extras/sandbox-always.sh \
         builders/compose-service-build-env.sh builders/compose-service-deploy.sh; do
  bash -n "$f" || fail "bash -n $f"
done

out="$(ANSIBLE_TARGET='' bash apl-wrapper.sh ansible/debug.yml 2>&1)" && fail "apl-wrapper accepted an empty target"
grep -q 'ANSIBLE_TARGET is empty' <<< "$out" || fail "apl-wrapper empty-target message"

docker exec "$CT" true 2>/dev/null || fail "e2e container $CT not running"
say_ct() { docker exec -u vagrant "$CT" bash -c "$1"; }
guard="$(sed -n '/iptables -t nat -C/,/iptables -t nat -A/p' extras/sandbox-always.sh)"
say_ct "set -e; $guard; $guard"
[[ "$(say_ct 'sudo iptables -t nat -S PREROUTING' | grep -c 'dport 4646')" == 1 ]] || fail "duplicate DNAT rule"

loop="$(sed -n '/for s in \${ANSIBLE_TARGET/,/^      done$/p' common/jobs/scm/target-provision-pipeline.groovy)"
targets() { say_ct "set -eEuo pipefail; ANSIBLE_TARGET='$1'; ANSIBLE_EXTRAVARS=\"$2\"; $loop"$'\n'' echo "${SSH_TARGETS[*]}"'; }
[[ "$(targets 'ec2-user@10.0.0.5,10.0.0.6' "{'ansible_user':'vagrant'}")" == "ec2-user@10.0.0.5 vagrant@10.0.0.6" ]] \
  || fail "target parsing with ansible_user"
[[ "$(targets 'ec2-user@10.0.0.5,10.0.0.6' '{}')" == "ec2-user@10.0.0.5 10.0.0.6" ]] || fail "target parsing without ansible_user"

ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$CT")"
tok="$(docker exec -u vagrant -w /vagrant "$CT" bash -c "source factory/.scope && JENKINS_ADMIN_PASS=welcome1 \
  JENKINS_ADDR=http://$ip:8080 ./jenkins-query.sh common/credentials-show.groovy" | sed -n 's/^\[info\] JENKINS_VAULT_TOKEN://p')"
[[ -n "$tok" ]] || fail "no JENKINS_VAULT_TOKEN credential in Jenkins (run the e2e always phase)"
[[ "$(say_ct "curl -sf -H 'X-Vault-Token: $tok' 127.0.0.1:8200/v1/auth/token/lookup-self | jq -r .data.period")" == 345600 ]] \
  || fail "jenkins vault token is not periodic (96h)"
printf '[test] review-fixes PASS\n'
