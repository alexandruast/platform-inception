# Remaining review fixes: workstation docker API, eval in the wrappers, Jenkins setup order + safe-restart wait,
# backup/restore exit codes, service_alias (consul KV path), vault health polling, fabio TCP listener, jenkins provision SSH user.
# One-shot: every anchor is checked before anything is written; a second run stops with "nothing written".
# Run: py .claude/actions/20261217-remaining-fixes.py   Check: bash .claude/tests/20261217-remaining-fixes.sh
import pathlib, sys

I = pathlib.Path(__file__).resolve().parents[2]
C = I.parent / "platform-conf"
edits = []


def E(path, old, new, count=1):
    edits.append((I / path if isinstance(path, str) else path, old, new, count))


# --- workstation: docker API only on the local unix socket (default); "hosts" and the drop-in it needed go
E("extras/workstation-bootstrap.sh", "'service_bind_ip':'${workstation_ip}','docker_host':'tcp://0.0.0.0:2375'",
  "'service_bind_ip':'${workstation_ip}'")
E("ansible/roles/docker/templates/daemon.json.j2",
  '  ],\n  "hosts": [\n    {% if docker_host is defined %}\n    "{{docker_host}}",\n    {% endif %}\n'
  '    "unix:///var/run/docker.sock"\n  ]\n}', "  ]\n}")
E("ansible/roles/docker/tasks/main.yml", '''- name: "/etc/systemd/system/docker.service.d dir created"
  file:
    path: /etc/systemd/system/docker.service.d
    state: directory
    mode: 0755
  become: true

# the packaged unit passes -H fd://, which conflicts with "hosts" in daemon.json
- name: "service drop-in updated"
  copy:
    content: |
      [Service]
      ExecStart=
      ExecStart=/usr/bin/dockerd --containerd=/run/containerd/containerd.sock
    dest: /etc/systemd/system/docker.service.d/hosts.conf
    mode: 0644
  become: true
  register: service_dropin

- name: "systemd daemon reload"
  systemd: daemon_reload=yes
  become: true
  when: service_dropin is changed

''', "")
E("ansible/roles/docker/tasks/main.yml", "        or daemon_config is changed\n        or service_dropin is changed)",
  "        or daemon_config is changed)")

# --- apl-wrapper.sh: argv array instead of eval (ANSIBLE_EXTRAVARS is a job parameter); dead -c option
E("apl-wrapper.sh", "while getopts i:j:t:e:c: opt; do", "while getopts i:j:t:e: opt; do")
E("apl-wrapper.sh", '''case "${ANSIBLE_TARGET}" in
  127.0.0.1)
    connect_args=('-i' "${ANSIBLE_TARGET}," '--connection=local')
    ;;
  *)
    connect_args=('-i' "${ANSIBLE_TARGET},")
    ;;
esac

case "${ANSIBLE_JUMPHOST}" in
  none)
    connect_args=(${connect_args[@]} "--ssh-common-args='-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ForwardAgent=yes'")
    ;;
  *)
    connect_args=(${connect_args[@]} "--ssh-common-args='-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ForwardAgent=yes -o ProxyCommand=\\"ssh -W %h:%p -q ${ANSIBLE_JUMPHOST}\\"'")
    ;;
esac

cmd_args=(
  "ANSIBLE_HOST_KEY_CHECKING=False"
  ansible-playbook
  ${connect_args[@]}
  "--module-path=${ANSIBLE_DIR}/roles"
  "--extra-vars=\\"ansible_port=${ANSIBLE_PORT}\\""
  "--extra-vars=@${ANSIBLE_DIR}/vars/main.yml"
  "--extra-vars=\\"${ANSIBLE_EXTRAVARS}\\""
  $ANSIBLE_PLAYBOOK
  "--tags=${ANSIBLE_TAGS}"
)

# Running ansible playbook
echo "[info] running ${cmd_args[*]}"
eval "${cmd_args[@]}"
''', '''connect_args=('-i' "${ANSIBLE_TARGET},")
if [[ "${ANSIBLE_TARGET}" == 127.0.0.1 ]]; then connect_args+=('--connection=local'); fi

# ansible splits this with shlex, so the quoted ProxyCommand stays one option
ssh_args='-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ForwardAgent=yes'
if [[ "${ANSIBLE_JUMPHOST}" != none ]]; then ssh_args+=" -o ProxyCommand=\\"ssh -W %h:%p -q ${ANSIBLE_JUMPHOST}\\""; fi

cmd_args=(
  ansible-playbook
  "${connect_args[@]}"
  "--ssh-common-args=${ssh_args}"
  "--module-path=${ANSIBLE_DIR}/roles"
  "--extra-vars=ansible_port=${ANSIBLE_PORT}"
  "--extra-vars=@${ANSIBLE_DIR}/vars/main.yml"
  "--extra-vars=${ANSIBLE_EXTRAVARS}"
  "${ANSIBLE_PLAYBOOK}"
  "--tags=${ANSIBLE_TAGS}"
)

# Running ansible playbook
echo "[info] running ${cmd_args[*]}"
ANSIBLE_HOST_KEY_CHECKING=False "${cmd_args[@]}"
''')

# --- jenkins-setup.sh: no eval; safe restart only schedules the restart, so wait until Jenkins is actually down
E("jenkins-setup.sh", "readonly JENKINS_SCRIPT_RUN_WRAPPER='./jenkins-query.sh'\ndeclare -a cmd_args\n",
  "readonly JENKINS_SCRIPT_RUN_WRAPPER='./jenkins-query.sh'\n")
E("jenkins-setup.sh", '''for i in ${JENKINS_SETUP_SCRIPTS}; do
  cmd_args=($JENKINS_SCRIPT_RUN_WRAPPER "./$i")
  echo "[info] running ${cmd_args[*]}"
  eval "${cmd_args[@]}"
done
''', '''# safe restart waits for running builds, then restarts: wait until Jenkins stops answering 200 (is-online.groovy,
# which runs next, waits until it is back)
wait_for_restart() {
  local deadline=$(( $(date +%s) + 900 ))
  while [[ "$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --user "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" \\
      "${JENKINS_ADDR}/api/json" || true)" == 200 ]]; do
    if (( $(date +%s) > deadline )); then echo "[error] Jenkins did not restart within 900s"; exit 1; fi
    sleep 0.5
  done
  echo "[info] Jenkins is restarting"
}

for i in ${JENKINS_SETUP_SCRIPTS}; do
  echo "[info] running ${JENKINS_SCRIPT_RUN_WRAPPER} ./$i"
  "${JENKINS_SCRIPT_RUN_WRAPPER}" "./$i"
  if [[ "$i" == */safe-restart.groovy ]]; then wait_for_restart; fi
done
''')

# --- setup order: jobs are deleted only after plugins, admin user and security are in place
for s in ["origin/.scope", "factory/.scope", "prod/.scope"]:
    E(s, '''  "common/jobs-backup.groovy"
  "common/jobs-delete.groovy"
  "common/views-delete.groovy"
  "common/plugins-install.groovy"
  "common/useradd-admin.groovy"
  "common/security-setup.groovy"
''', '''  "common/plugins-install.groovy"
  "common/useradd-admin.groovy"
  "common/security-setup.groovy"
  "common/jobs-backup.groovy"
  "common/jobs-delete.groovy"
  "common/views-delete.groovy"
''')
# backup/restore fail the setup when tar fails (backup: exit 1 is "file changed as we read it", a live Jenkins)
E("common/jobs-backup.groovy", '''println new ProcessBuilder(
  'sh',
  '-c',
  'tar -cpf /tmp/jenkins_backup.tar --exclude="config.xml" --exclude="*_ws-cleanup_*" --one-file-system -C {{JENKINS_HOME}} ./jobs ./workspace'
).redirectErrorStream(true).start().text''', '''def p = new ProcessBuilder(
  'sh',
  '-c',
  'cd {{JENKINS_HOME}} && tar -cpf /tmp/jenkins_backup.tar --exclude="config.xml" --exclude="*_ws-cleanup_*" --one-file-system $(ls -d ./jobs ./workspace 2>/dev/null)'
).redirectErrorStream(true).start()
def out = p.text
if (p.waitFor() > 1) {
  throw new Exception("jobs backup failed: ${out}")
}
println out''')
E("common/jobs-restore.groovy", '''println new ProcessBuilder(
  'sh',
  '-c',
  'tar -xpf /tmp/jenkins_backup.tar -C {{JENKINS_HOME}} --numeric-owner'
).redirectErrorStream(true).start().text''', '''def p = new ProcessBuilder(
  'sh',
  '-c',
  'tar -xpf /tmp/jenkins_backup.tar -C {{JENKINS_HOME}} --numeric-owner'
).redirectErrorStream(true).start()
def out = p.text
if (p.waitFor() != 0) {
  throw new Exception("jobs restore failed: ${out}")
}
println out''')

# --- service_alias: platform-conf "service_name" became SERVICE_NAME in .build-env and moved the job's consul KV data path
for n, a in [("be-java-echo", "echo"), ("sys-grafana", "grafana"), ("sys-influxdb", "influxdb"), ("sys-sonar7", "sonar")]:
    E(C / f"import/platform-conf/sandbox/services/{n}.yml", f"service_name:   {a}\n", f"service_alias:  {a}\n")
ALIAS = "lookup('env','SERVICE_NAME')|default(lookup('env','SERVICE_NAME'),true)"
E("builders/nomad-job.hcl-S1GENERIC.j2", ALIAS, "lookup('env','SERVICE_ALIAS')|default(lookup('env','SERVICE_NAME'),true)", 3)
E("builders/nomad-job.hcl-default.j2", ALIAS, "lookup('env','SERVICE_ALIAS')|default(lookup('env','SERVICE_NAME'),true)")

# --- vault-init.sh: poll vault state instead of fixed sleeps
E("extras/vault-init.sh", "VAULT_SERVERS=( ${VAULT_SERVERS} )\n", '''VAULT_SERVERS=( ${VAULT_SERVERS} )

seal_status() { # $1 = vault server, $2 = jq condition on its seal status
  curl -sf --connect-timeout 2 "$1/v1/sys/seal-status" | jq -e "$2" >/dev/null
}

vault_active() { # one of the servers is the active node
  for server in ${VAULT_SERVERS[*]}; do
    if curl -sf -o /dev/null --connect-timeout 2 "${server}/v1/sys/health"; then return 0; fi
  done
  return 1
}

wait_for() { # $1 = description, then a command that succeeds once the condition holds; polls up to 60s
  local what="$1"; shift
  for _ in $(seq 120); do
    if "$@"; then return 0; fi
    sleep 0.5
  done
  echo "[error] timed out waiting for ${what}"
  exit 1
}
''')
E("extras/vault-init.sh", '''  # sleep is required here, delete is not instant
  sleep 1.25
  echo "[info] vault data purged from consul"
''', '''  wait_for "vault data purged" seal_status "${VAULT_SERVERS[0]}" '.initialized == false'
  echo "[info] vault data purged from consul"
''')
E("extras/vault-init.sh", '''    ${VAULT_SERVERS[0]}/v1/sys/init)"
  sleep 1.25
  echo "[info] vault initialized"
''', '''    ${VAULT_SERVERS[0]}/v1/sys/init)"
  for server in ${VAULT_SERVERS[*]}; do
    wait_for "${server} initialized" seal_status "${server}" '.initialized'
  done
  echo "[info] vault initialized"
''')
E("extras/vault-init.sh", '''  # sleep is required here, unseal is not instant
  sleep 1.25
  echo "[info] vault servers unsealed"
''', '''  for server in ${VAULT_SERVERS[*]}; do
    wait_for "${server} unsealed" seal_status "${server}" '.sealed == false'
  done
  wait_for "an active vault server" vault_active
  # VAULT_ADDR resolves through consul DNS, which lists vault once its health check passes
  wait_for "${VAULT_ADDR}" curl -sf -o /dev/null --connect-timeout 2 "${VAULT_ADDR}/v1/sys/health?standbyok=true"
  echo "[info] vault servers unsealed"
''')

# --- fabio: TCP listener for the influxdb route "urlprefix-:8086 proto=tcp"
E("services/sys-fabio/nomad-job.hcl.j2", '''      port "http" {
        static = 9999
        to     = 9999
      }
''', '''      port "http" {
        static = 9999
        to     = 9999
      }
      port "tcp8086" {
        static = 8086
        to     = 8086
      }
''')
E("services/sys-fabio/nomad-job.hcl.j2", 'ports = ["ui", "http"]', 'ports = ["ui", "http", "tcp8086"]')
E("services/sys-fabio/nomad-job.hcl.j2", '        FABIO_proxy_noroutestatus = "503"\n',
  '        FABIO_proxy_noroutestatus = "503"\n        FABIO_proxy_addr = ":9999,:8086;proto=tcp"\n')

# --- jenkins-provision pipeline: ssh as ansible_user, like target-provision (ansible already uses it)
P = "origin/jobs/scm/jenkins-provision-pipeline.groovy"
E(P, "trap 'ssh -S ssh-control-socket -O exit ${ANSIBLE_TARGET}' EXIT", "trap 'ssh -S ssh-control-socket -O exit ${SSH_TARGET}' EXIT")
E(P, '''-o ExitOnForwardFailure=yes'
        ssh ${SSH_OPTS} ${ANSIBLE_TARGET} "sudo''', '''-o ExitOnForwardFailure=yes'
        SSH_USER=$(echo "${ANSIBLE_EXTRAVARS}" | tr "'" '"' | jq -r '.ansible_user // empty')
        SSH_TARGET="${ANSIBLE_TARGET}"
        if [[ "${SSH_TARGET}" != *@* && -n "${SSH_USER}" ]]; then SSH_TARGET="${SSH_USER}@${SSH_TARGET}"; fi
        ssh ${SSH_OPTS} ${SSH_TARGET} "sudo''')
E(P, "-L ${tunnel_port}:127.0.0.1:${JENKINS_PORT} ${ANSIBLE_TARGET}", "-L ${tunnel_port}:127.0.0.1:${JENKINS_PORT} ${SSH_TARGET}")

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
if errors:
    sys.exit("[action] nothing written:\n  " + "\n  ".join(errors))
for p, text in out.items():
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(text)
print(f"[action] {len(out)} files edited")
