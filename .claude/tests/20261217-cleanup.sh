#!/usr/bin/env bash
# Checks .claude/actions/20261217-cleanup.py: removed paths gone, no references left, every playbook and role still in use.
# Behaviour (syntax-check of all playbooks, groovy rendering, fluentd config, vault policies) runs in the e2e phases.
# Run from Git Bash: bash .claude/tests/20261217-cleanup.sh [e2e phase, e.g. all|checks]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$(git -C "$HERE" rev-parse --show-toplevel)" && pwd)"
CONF="$(cd "$ROOT/../platform-conf" && pwd)"
fail() { printf '[FAIL] %s\n' "$*"; exit 1; }
cd "$ROOT"

for p in ansible/{authorized-keys,base,consul,dnsmasq,hashicorp-tools,housekeeping,jenkins,kubernetes,nomad-client,nomad-job,nomad,os-reboot,vault}.yml \
         ansible/{target,targeted}-rulnom{cp,serv}.yml ansible/roles/{authorized-keys,lnav,nomad-job,os-reboot,systemd-setenv} \
         ansible/{debug,obsolete,inventories} ansible/roles/dnsmasq/vars common/{output-test,plugins-update,quiet-enable}.groovy \
         origin/jobs/job-dsl/jenkins_deploy_job_dsl.groovy origin/jobs/scm/pipeline-jenkins-deploy.groovy \
         policies/vault/provisioner.json policies/consul; do
  [[ -z "$(git ls-files -- "$p")" && ! -e "$p" ]] || fail "still present: $p"
done
[[ -z "$(git -C "$CONF" ls-files release.txt)" && ! -e "$CONF/release.txt" ]] || fail "still present: platform-conf/release.txt"

# no reference left to anything removed (README keeps its changelog)
pat='authorized-keys|systemd-setenv|os-reboot|lnav|role: nomad-job|kubernetes|rulnom|provisioner|output-test|plugins-update|quiet-enable'
pat+='|jenkins_deploy|jenkins-deploy|consul_acl|VAULT_ROLE_ID|JENKINS_IP_ADDR|dnsmasq_supersede|5140|/home/vagrant/provision|platform_scm|role: debug'
pat+='|policies/consul|release\.txt|updated = '
hits="$(git grep -n -E "$pat" -- . ':!.claude' ':!README.md' | grep -v '^extras/vault-init.sh:.*JENKINS_VAULT_ROLE_ID' || true)"
hits+="$(git -C "$CONF" grep -n -E "$pat" -- . ':!README.md' || true)"
[[ -z "$hits" ]] || { echo "$hits"; fail "references to removed code"; }
grep -q 'role_id.*JENKINS_VAULT_ROLE_ID' extras/vault-init.sh || fail "vault-init self test lost the role id"
! grep -q '^PLATFORM_ENVIRONMENT=\|^SERVICE_NAME=' extras/origin-always.sh extras/sandbox-always.sh || fail "unused env prefixes"

# every playbook is one something runs, every role is one a playbook or role meta uses
live="debug os-update target-consul-server target-factory-jenkins target-nomad-compute target-nomad-server target-origin-jenkins"
live+=" target-prod-jenkins target-sandbox target-vault-server target-workstation"
actual="$(for f in ansible/*.yml; do basename "$f" .yml; done | tr '\n' ' ' | sed 's/ $//')"
[[ "$actual" == "$live" ]] || fail "playbook set changed: $actual"
used="$(grep -rhE '^ *-? *(role|name): *[a-z0-9_-]+ *$' ansible/*.yml ansible/roles/*/meta | sed -E 's/^ *-? *(role|name): *//; s/ *$//' | sort -u)"
for d in ansible/roles/*/; do r="$(basename "$d")"; grep -qx "$r" <<< "$used" || fail "role $r is used by nothing"; done
for r in $used; do [[ -d "ansible/roles/$r" ]] || fail "role $r referenced but missing"; done

for f in policies/vault/*.json; do py -c "import json,sys; json.load(open(sys.argv[1]))" "$f" || fail "json $f"; done
grep -q '"auth/approle/role/operations' policies/vault/operations.json && fail "operations approle grant"
for f in extras/vault-init.sh extras/origin-always.sh extras/sandbox-always.sh; do bash -n "$f" || fail "bash -n $f"; done
command -v ruby >/dev/null && { ruby -c Vagrantfile >/dev/null || fail "ruby -c Vagrantfile"; }

printf '[test] cleanup static PASS\n'
[[ $# -eq 0 ]] || bash "$HERE/20261217-el10-update.sh" "$1"
