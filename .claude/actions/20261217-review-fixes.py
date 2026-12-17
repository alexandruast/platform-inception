# Fixes the confirmed bugs from the 2026-12-17 code review of platform-inception (after 20261217-el10-update.py).
# Run once: py .claude/actions/20261217-review-fixes.py   Check: bash .claude/tests/20261217-review-fixes.sh
import pathlib, sys

I = pathlib.Path(__file__).resolve().parents[2]
edits = []


def E(path, old, new, count=1):
    edits.append((I / path, old, new, count))


# container DNS on compute nodes: jobs use the node IP as DNS server, dnsmasq listened on 127.0.0.1 only
E("ansible/target-nomad-compute.yml", "          dnsmasq_resolv: prepend\n",
  "          dnsmasq_resolv: prepend\n          dnsmasq_bind: dynamic\n")

# vault: no unconditional wipe; periodic tokens (children of the admin token died with it after 32 days);
# the double-unwrap self test could never fail under set -e
V = "extras/vault-init.sh"
E(V, '''VAULT_ADDR="$(curl -Ssf ${CONSUL_HTTP_ADDR}/v1/kv/platform/conf/global/vault_addr?raw)"

vault_reset

''', '''VAULT_ADDR="$(curl -Ssf ${CONSUL_HTTP_ADDR}/v1/kv/platform/conf/global/vault_addr?raw)"

''')
for policy in ["operations", "jenkins"]:
    E(V, f'''TOKEN="$(curl -Ssf -X POST \\
    -H "X-Vault-Token:${{VAULT_ADMIN_TOKEN}}" \\
    -d "{{\\"policies\\":[\\"{policy}\\"]}}" \\''', f'''TOKEN="$(curl -Ssf -X POST \\
    -H "X-Vault-Token:${{VAULT_ROOT_TOKEN}}" \\
    -d "{{\\"policies\\":[\\"{policy}\\"],\\"period\\":\\"96h\\"}}" \\''')
E(V, '''  # unwrapping a second time should fail, not using curl -f
  ! curl -Ss -X POST \\
    -H "X-Vault-Token:${approle_secid_unwrap_token}" \\
    "${VAULT_ADDR}/v1/sys/wrapping/unwrap" \\
    | jq -re .data.secret_id >/dev/null
''', '''  # unwrapping a second time must fail, not using curl -f
  if curl -Ss -X POST \\
    -H "X-Vault-Token:${approle_secid_unwrap_token}" \\
    "${VAULT_ADDR}/v1/sys/wrapping/unwrap" \\
    | jq -re .data.secret_id >/dev/null; then
    echo "[error] wrapped secret-id was unwrapped twice"
    exit 1
  fi
''')

# jenkins setup
E("common/plugins-install.groovy", 'println "Uninstalling ${it}"', 'println "Uninstalling ${plugin}"')
E("common/jobs/job-dsl-import.groovy", "job.getPublishersList().add(dslBuilder)\n", "")  # DSL ran twice per seed build

# target provisioning: "user@host" targets were never recognised; a missing ansible_user aborted the job
P = "common/jobs/scm/target-provision-pipeline.groovy"
E(P, 'if [[ *"@"* == "${s}" ]]; then', 'if [[ "${s}" == *@* ]]; then')
E(P, "| jq -re .ansible_user)", "| jq -r '.ansible_user // empty')")

# builders: failed vault reads went unnoticed; deploy recorded the previous build tag; grace used the timeout
B = "builders/compose-service-build-env.sh"
E(B, "#!/usr/bin/env bash\n\n", "#!/usr/bin/env bash\nset -eEo pipefail\ntrap 'RC=$?; echo [error] exit code $RC running $BASH_COMMAND; exit $RC' ERR\n\n")
E(B, "jq -re .[] | tr", "jq -r '.[]' | tr")
E("builders/compose-service-deploy.sh", '        -d "${CURRENT_BUILD_TAG}" \\\n', '        -d "$(git rev-parse --short HEAD)" \\\n')
E("builders/nomad-job.hcl-S1GENERIC.j2", "grace = \"{{lookup('env','SERVICE_HC_TIMEOUT')|default('90s',true)}}\"",
  "grace = \"{{lookup('env','SERVICE_HC_GRACE')|default('90s',true)}}\"")

# leader checks passed with an empty leader ("")
for svc, port in [("consul", 8500), ("nomad", 4646)]:
    E(f"ansible/roles/{svc}/tasks/main.yml", f'''      url: http://127.0.0.1:{port}/v1/status/leader
      status_code: 200
    when: not bootstrap_enabled|default(false)''', f'''      url: http://127.0.0.1:{port}/v1/status/leader
      status_code: 200
      return_content: true
    register: service_leader
    until: service_leader.content|default('') not in ['', '""']
    retries: 15
    delay: 2
    when: not bootstrap_enabled|default(false)''')

# README debug command: role "kubernetes" does not exist
E("ansible/debug.yml", "    - role: kubernetes\n", "")

# empty target: ansible matched no hosts and the job passed
E("apl-wrapper.sh", "readonly ANSIBLE_DIR=$(dirname $ANSIBLE_PLAYBOOK)\n",
  'readonly ANSIBLE_DIR=$(dirname $ANSIBLE_PLAYBOOK)\nif [[ -z "${ANSIBLE_TARGET}" ]]; then echo "[error] ANSIBLE_TARGET is empty"; usage; exit 1; fi\n')

# origin: unknown previous ansible dir state now forces setup
E("extras/origin-bootstrap.sh", "# if ansible dir content changed, force_setup is true\n",
  "# if ansible dir content changed or is unknown, force_setup is true\n")
E("extras/origin-bootstrap.sh", "    force_setup='true'\n  fi\nfi\n", "    force_setup='true'\n  fi\nelse\n  force_setup='true'\nfi\n")

# sandbox: DNAT rule was appended again on every provision
R = "-t nat -A PREROUTING -p tcp --dport 4646 -j DNAT --to-destination 127.0.0.1:4646"
E("extras/sandbox-always.sh", f"sudo iptables {R}\n",
  f"sudo iptables {R.replace('-A', '-C')} 2>/dev/null \\\n  || sudo iptables {R}\n")

# Vagrantfile: "vagrant up --provision sandbox" did not define the sandbox machine
for m in ["sandbox", "workstation"]:
    E("Vagrantfile", f'(ARGV.length > 1 and ARGV[1] == "{m}")', f'ARGV.include?("{m}")')

# ================================================================ apply: check every anchor, then write
errors, out = [], {}
for p, old, new, count in edits:
    text = out.get(p) or p.read_text(encoding="utf-8")
    n = text.count(old)
    if n != count:
        errors.append(f"{p}: expected {count} x {old[:70]!r}, found {n}")
        continue
    out[p] = text.replace(old, new)
if errors:
    sys.exit("[action] nothing written:\n  " + "\n  ".join(errors))
for p, text in out.items():
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(text)
print(f"[action] {len(out)} files edited")
