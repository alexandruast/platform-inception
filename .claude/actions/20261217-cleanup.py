# Dead code removal in platform-inception and ../platform-conf (each item verified unreferenced across both repos).
# One-shot: every path and anchor is checked before anything is written; a second run stops with "nothing written".
# Run: py .claude/actions/20261217-cleanup.py   Check: bash .claude/tests/20261217-cleanup.sh
import pathlib, subprocess, sys

I = pathlib.Path(__file__).resolve().parents[2]
C = I.parent / "platform-conf"
edits, removals = [], []


def E(path, old, new, count=1):
    edits.append((path, old, new, count))


def R(path):
    removals.append(path)


# playbooks nothing runs (live ones: target-*-{server,compute,jenkins}, target-sandbox, target-workstation, os-update, debug)
for p in ["authorized-keys", "base", "consul", "dnsmasq", "hashicorp-tools", "housekeeping", "jenkins", "kubernetes",
          "nomad-client", "nomad-job", "nomad", "os-reboot", "vault", "target-rulnomcp", "target-rulnomserv",
          "targeted-rulnomcp", "targeted-rulnomserv"]:
    R(I / f"ansible/{p}.yml")
# roles only those playbooks used, superseded templates, empty inventory, var only those playbooks set
for p in ["roles/authorized-keys", "roles/lnav", "roles/nomad-job", "roles/os-reboot", "roles/systemd-setenv", "debug",
          "obsolete", "inventories", "roles/dnsmasq/vars/main.yml"]:
    R(I / f"ansible/{p}")
# groovy scripts nothing runs; jenkins-deploy jobs duplicate jenkins-*-provision (and never set JENKINS_SCOPE)
for p in ["common/output-test.groovy", "common/plugins-update.groovy", "common/quiet-enable.groovy",
          "origin/jobs/job-dsl/jenkins_deploy_job_dsl.groovy", "origin/jobs/scm/pipeline-jenkins-deploy.groovy"]:
    R(I / p)
# policies nothing attaches: provisioner (no token/role uses it), consul agent ACL (ACLs are not enabled)
R(I / "policies/vault/provisioner.json")
R(I / "policies/consul/agent.json")
E(I / "extras/vault-init.sh", "for policy_name in admin provisioner operations jenkins; do",
  "for policy_name in admin operations jenkins; do")
# operations policy granted secret-ids of an "operations" approle that is never created
E(I / "policies/vault/operations.json",
  '    },\n    "auth/approle/role/operations/secret-id": {\n      "capabilities": ["read", "update"]\n    }\n',
  '    }\n')
# consul_acl_master_token is defined nowhere
E(I / "ansible/roles/vault/templates/vault.hcl.j2",
  '{% if consul_acl_master_token is defined %}\n  token   = "{{ consul_acl_master_token }}"\n{% endif %}\n', "")
# the role id credential is bound as VAULT_ROLE_ID but no build step reads it; vault-init keeps the role id for its self test
E(I / "common/jobs/scm/compose-service-pipeline.groovy",
  "variable: 'VAULT_TOKEN'),\n        string(credentialsId: 'JENKINS_VAULT_ROLE_ID', variable: 'VAULT_ROLE_ID'),\n    ])",
  "variable: 'VAULT_TOKEN'),\n    ])", 2)
E(I / "common/jobs/scm/compose-service-pipeline.groovy",
  "variable: 'VAULT_TOKEN'),\n          string(credentialsId: 'JENKINS_VAULT_ROLE_ID', variable: 'VAULT_ROLE_ID'),\n      ])",
  "variable: 'VAULT_TOKEN'),\n      ])")
E(I / "extras/vault-init.sh",
  '  JENKINS_CREDENTIAL_ID="JENKINS_VAULT_ROLE_ID" \\\n'
  '    JENKINS_CREDENTIAL_DESCRIPTION="Vault Role ID" \\\n'
  '    JENKINS_CREDENTIAL_SECRET="${JENKINS_VAULT_ROLE_ID}" \\\n'
  '    ./jenkins-query.sh common/credential-update.groovy\n', "")
# JENKINS_IP_ADDR is read by nothing; build-simple-job.groovy only reads JENKINS_BUILD_JOB
E(I / "extras/origin-always.sh",
  '\nJENKINS_ENV_VAR_NAME="JENKINS_IP_ADDR" \\\n  JENKINS_ENV_VAR_VALUE="${!ip_addr_var}" \\\n'
  '  ./jenkins-query.sh common/env-update.groovy\n', "")
E(I / "extras/sandbox-always.sh",
  '\nJENKINS_ENV_VAR_NAME="JENKINS_IP_ADDR" \\\n  JENKINS_ENV_VAR_VALUE="${sandbox_ip}" \\\n'
  '  ./jenkins-query.sh common/env-update.groovy\n', "")
for s in ["extras/origin-always.sh", "extras/sandbox-always.sh"]:
    E(I / s, 'PLATFORM_ENVIRONMENT="sandbox" \\\n', "", 3)
    for n in ["sys-py-yaml-to-consul", "fluentd", "fabio"]:
        E(I / s, f'SERVICE_NAME="{n}" \\\n', "")
# /home/vagrant/provision is never created (provisioners run from /vagrant)
E(I / "Vagrantfile",
  'if [ -d "/home/vagrant/provision" ];then\n'
  "  find /home/vagrant/provision -type f -name '*.sh' -exec chmod +x {} \\\\;\n"
  "fi\n", "")
# syslog input on 5140: the nomad job publishes only 24224 (fluent-bit forwards syslog there)
E(I / "services/sys-fluentd/fluent.conf",
  "<source>\n\t@type syslog\n\tport 5140\n\ttag syslog\n</source>\n\n", "")
# "updated" is set and never read
E(I / "common/plugins-install.groovy", "updated = false\n\n", "")
E(I / "common/plugins-install.groovy", "    updated = true\n", "")
# platform-conf: platform_scm_* are imported to consul and read by nothing (consul-init sets conf_scm_*); release.txt is read by nothing
E(C / "import/platform-conf/global/main.yml",
  'platform_scm_url:    "https://github.com/alexandruast/platform-inception"\n'
  'platform_scm_branch: "*/master"\n\n', "")
R(C / "release.txt")

# ================================================================ apply: check every anchor, then write
errors, out = [], {}
for p, old, new, count in edits:
    if not p.is_file():
        errors.append(f"{p}: missing")
        continue
    text = out.get(p) or p.read_bytes().decode("utf-8")
    eol = "\r\n" if "\r\n" in text else "\n"  # platform-conf files are CRLF; keep them that way
    old, new = old.replace("\n", eol), new.replace("\n", eol)
    n = text.count(old)
    if n == count:
        out[p] = text.replace(old, new)
    else:
        errors.append(f"{p}: expected {count} x {old[:60]!r}, found {n}")
errors += [f"{p}: missing" for p in removals if not p.exists()]
todo = removals
if errors:
    sys.exit("[action] nothing written:\n  " + "\n  ".join(errors))
for p in todo:
    repo = C if C in p.parents else I
    subprocess.run(["git", "-C", str(repo), "rm", "-r", "-q", str(p.relative_to(repo).as_posix())], check=True)
for p, text in out.items():
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(text)
print(f"[action] {len(todo)} paths removed, {len(out)} files edited")
