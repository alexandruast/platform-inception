#!/usr/bin/env bash
# Checks .claude/actions/20261217-remaining-fixes.py: static checks and apl-wrapper locally, the rest inside the e2e container
# (first: bash .claude/tests/20261217-el10-update.sh up; ... provision; ... always). "workstation" runs
# extras/workstation-bootstrap.sh in a second Rocky 10 container.
# Run from Git Bash: bash .claude/tests/20261217-remaining-fixes.sh [static|container|workstation|all]   (default: all)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$(git -C "$HERE" rev-parse --show-toplevel)" && pwd)"
CONF="$(cd "$ROOT/../platform-conf" && pwd)"
CT=pi-el10-test
WS=pi-el10-ws
LOGS="$ROOT/.claude/scratch/el10-test"
mkdir -p "$LOGS"
fail() { printf '[FAIL] %s\n' "$*"; exit 1; }
say() { printf '[test] %s\n' "$*"; }
has() { grep -qF -- "$2" "$1" || fail "$1: missing: $2"; }
hasnt() { ! grep -qF -- "$2" "$1" || fail "$1: still has: $2"; }
cd "$ROOT"

static() {
  say "static"
  [[ -z "$(git grep -n -E '2375|docker_host|hosts\.conf|service_dropin' -- . ':!.claude' || true)" ]] || fail "docker TCP API / drop-in leftovers"
  hasnt ansible/roles/docker/templates/daemon.json.j2 '"hosts"'
  hasnt apl-wrapper.sh eval
  hasnt jenkins-setup.sh eval
  for s in origin factory prod; do
    order="$(grep -oE 'common/[a-z/-]+\.groovy' $s/.scope | tr '\n' ' ')"
    [[ "$order" == *security-setup*jobs-backup*jobs-delete*job-dsl*jobs-restore* ]] || fail "$s/.scope order: $order"
  done
  [[ -z "$(git -C "$CONF" grep -n service_name || true)" ]] || fail "platform-conf still sets service_name"
  [[ "$(git -C "$CONF" grep -c service_alias | wc -l)" == 4 ]] || fail "service_alias in 4 services"
  [[ "$(grep -c $'\r$' "$CONF/import/platform-conf/sandbox/services/sys-influxdb.yml")" -gt 0 ]] || fail "platform-conf lost CRLF"
  hasnt builders/nomad-job.hcl-S1GENERIC.j2 "lookup('env','SERVICE_NAME')|default(lookup('env','SERVICE_NAME')"
  hasnt extras/vault-init.sh 'sleep 1.25'
  has services/sys-fabio/nomad-job.hcl.j2 'FABIO_proxy_addr = ":9999,:8086;proto=tcp"'
  hasnt origin/jobs/scm/jenkins-provision-pipeline.groovy '${ANSIBLE_TARGET} "sudo'
  for f in apl-wrapper.sh jenkins-setup.sh extras/vault-init.sh extras/workstation-bootstrap.sh; do bash -n "$f" || fail "bash -n $f"; done

  say "apl-wrapper passes arguments without eval"
  local tmp out
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' RETURN
  printf '#!/bin/sh\necho "HKC=$ANSIBLE_HOST_KEY_CHECKING"\nfor a in "$@"; do echo "ARG:$a"; done\n' > "$tmp/ansible-playbook"
  chmod +x "$tmp/ansible-playbook"
  out="$(PATH="$tmp:$PATH" ANSIBLE_TARGET=10.0.0.1 ANSIBLE_JUMPHOST=jump@j ANSIBLE_EXTRAVARS="{'a':'\$(touch $tmp/pwned) b'}" \
    bash apl-wrapper.sh ansible/debug.yml)"
  [[ ! -e "$tmp/pwned" ]] || fail "apl-wrapper executed ANSIBLE_EXTRAVARS"
  grep -qx 'HKC=False' <<< "$out" || fail "ANSIBLE_HOST_KEY_CHECKING not passed"
  grep -qxF "ARG:--extra-vars={'a':'\$(touch $tmp/pwned) b'}" <<< "$out" || fail "extra vars not passed verbatim"
  grep -qxF 'ARG:--ssh-common-args=-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ForwardAgent=yes -o ProxyCommand="ssh -W %h:%p -q jump@j"' <<< "$out" \
    || fail "ssh common args"
  grep -qxF 'ARG:10.0.0.1,' <<< "$out" && ! grep -q 'connection=local' <<< "$out" || fail "remote target args"
  out="$(PATH="$tmp:$PATH" ANSIBLE_TARGET=127.0.0.1 bash apl-wrapper.sh ansible/debug.yml)"
  grep -qxF 'ARG:--connection=local' <<< "$out" && grep -qxF 'ARG:--extra-vars={}' <<< "$out" || fail "local target args"
}

container() {
  docker exec "$CT" true 2>/dev/null || fail "e2e container $CT not running"
  cx() { docker exec "$CT" bash -c "$1"; }
  vx() { docker exec -u vagrant -w /vagrant "$CT" bash -c "$1"; }
  local ip; ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$CT")"

  say "docker: unix socket only"
  cx 'jq -e "has(\"hosts\") | not" /etc/docker/daemon.json >/dev/null' || fail "daemon.json still sets hosts"
  cx 'test ! -e /etc/systemd/system/docker.service.d/hosts.conf' || fail "drop-in still installed"
  cx 'docker -H unix:///var/run/docker.sock info >/dev/null' || fail "docker unix socket"
  cx '! ss -ltn | grep -q ":2375 "' || fail "something listens on 2375"

  say "jenkins-setup waited for both safe restarts"
  [[ "$(grep -c '^\[info\] Jenkins is restarting' "$LOGS/provision.log")" == 2 ]] || fail "provision.log: expected 2 waits for restart"

  say "jobs backup/restore fail when tar fails"
  vx "source factory/.scope && export JENKINS_ADMIN_PASS=welcome1 JENKINS_ADDR=http://$ip:8080 && ./jenkins-query.sh common/jobs-backup.groovy" >/dev/null \
    || fail "jobs backup on the live Jenkins"
  for g in jobs-backup jobs-restore; do
    vx "source factory/.scope && export JENKINS_ADMIN_PASS=welcome1 JENKINS_ADDR=http://$ip:8080 JENKINS_HOME=/nonexistent && ./jenkins-query.sh common/$g.groovy" \
      >/dev/null 2>&1 && fail "$g accepted a failing tar"
  done

  say "service_alias: job, image and KV path keep SERVICE_NAME; consul service and route use the alias"
  vx 'set -e; export BUILD_TAG=abc1234 DOCKER_REGISTRY_ADDRESS=docker.io DOCKER_REGISTRY_PATH=platformdemo PLATFORM_ENVIRONMENT=sandbox
    r() { ansible all -i localhost, -c local -m template -a "src=builders/nomad-job.hcl-S1GENERIC.j2 dest=$1" >/dev/null; }
    SERVICE_NAME=be-java-echo SERVICE_ALIAS=echo r /tmp/alias.hcl
    grep -q "job \"be-java-echo\"" /tmp/alias.hcl; grep -q "name = \"echo\"" /tmp/alias.hcl; grep -q "urlprefix-/echo strip=/echo" /tmp/alias.hcl
    SERVICE_NAME=be-java-echo r /tmp/noalias.hcl
    grep -q "name = \"be-java-echo\"" /tmp/noalias.hcl' || fail "SERVICE_ALIAS rendering"

  say "jenkins-provision pipeline ssh target"
  local lines
  lines="$(sed -n '/SSH_USER=/,/SSH_TARGET="\${SSH_USER}@/p' origin/jobs/scm/jenkins-provision-pipeline.groovy)"
  t() { docker exec -u vagrant "$CT" bash -c "set -eEo pipefail; ANSIBLE_TARGET='$1'; ANSIBLE_EXTRAVARS=\"$2\"; $lines"$'\n''echo "$SSH_TARGET"'; }
  [[ "$(t 10.0.0.5 "{'ansible_user':'ec2-user'}")" == ec2-user@10.0.0.5 ]] || fail "ssh target with ansible_user"
  [[ "$(t vagrant@10.0.0.5 "{'ansible_user':'ec2-user'}")" == vagrant@10.0.0.5 ]] || fail "ssh target with user@host"
  [[ "$(t 10.0.0.5 '{}')" == 10.0.0.5 ]] || fail "ssh target without ansible_user"

  say "fabio listens on the TCP port of the influxdb route"
  vx 'set -e; docker build -q -t t/sys-fabio services/sys-fabio >/dev/null; docker rm -f t-fabio >/dev/null 2>&1 || true
    docker run -d --name t-fabio --network host -e FABIO_registry_consul_addr=127.0.0.1:8500 -e FABIO_proxy_addr=":9999,:8086;proto=tcp" \
      -e FABIO_registry_consul_register_enabled=false t/sys-fabio >/dev/null
    ok=; for _ in $(seq 30); do if curl -sf 127.0.0.1:9998/health >/dev/null && (exec 3<>/dev/tcp/127.0.0.1/8086) 2>/dev/null; then ok=1; break; fi; sleep 1; done
    docker logs t-fabio > /tmp/fabio.log 2>&1; docker rm -f t-fabio >/dev/null; [ -n "$ok" ]' || { cx 'tail -20 /tmp/fabio.log'; fail "fabio tcp listener"; }
  # vault-init polling: .claude/tests/20261217-vault-reset.sh
}

workstation() {
  say "workstation-bootstrap.sh in a Rocky 10 container (log: workstation.log)"
  docker rm -f "$WS" >/dev/null 2>&1 || true
  docker volume rm "$WS-docker" "$WS-containerd" >/dev/null 2>&1 || true
  docker run -d --name "$WS" --hostname workstation --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
    -v "$WS-docker:/var/lib/docker" -v "$WS-containerd:/var/lib/containerd" platform-inception-el10-test:20261217 >/dev/null
  wx() { docker exec "$WS" bash -c "$1"; }
  for _ in $(seq 30); do grep -qE 'running|degraded' <<< "$(wx 'systemctl is-system-running' 2>/dev/null)" && break; sleep 1; done
  wx 'for f in /etc/resolv.conf /etc/hosts; do cp $f /tmp/f && umount $f && cat /tmp/f > $f; done'
  local snap="$ROOT/.claude/cache/el10-test"; mkdir -p "$snap"  # working tree incl. uncommitted changes, exec bits from the index
  (cd "$ROOT" && git ls-files -co --exclude-standard -z -- . ':!.claude' | tar --force-local --null -T - -cf "$snap/ws.tar")
  (cd "$ROOT" && git ls-files -s | awk '$1 == "100755" {print $4}') > "$snap/ws.tar.exec"
  (cd "$snap" && docker cp -q ./ws.tar "$WS:/tmp/inception.tar" && docker cp -q ./ws.tar.exec "$WS:/tmp/inception.exec")
  wx 'set -e; mkdir -p /vagrant; tar -xf /tmp/inception.tar -C /vagrant; while read -r f; do chmod 755 "/vagrant/$f"; done < /tmp/inception.exec
    printf "sysctl_entries:\n  - {name: net.core.somaxconn, value: 1024}\n" >> /vagrant/ansible/vars/main.yml; chown -R vagrant:vagrant /vagrant'
  local ip; ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$WS")"
  docker exec -u vagrant -w /vagrant "$WS" bash -c "bash extras/sandbox-ssh-key.sh && bash extras/workstation-bootstrap.sh $ip" \
    > "$LOGS/workstation.log" 2>&1 || { tail -40 "$LOGS/workstation.log"; fail "workstation-bootstrap.sh"; }
  grep -E 'failed=[1-9]|unreachable=[1-9]' "$LOGS/workstation.log" && fail "ansible reported failures"
  wx 'systemctl is-active -q docker && docker -H unix:///var/run/docker.sock info >/dev/null' || fail "workstation docker"
  wx '! ss -ltn | grep -q ":2375 "' || fail "workstation docker API on 2375"
  docker rm -f "$WS" >/dev/null
  say "workstation container removed"
}

case "${1:-all}" in
  static) static ;;
  container) container ;;
  workstation) workstation ;;
  all) static; container; workstation ;;
  *) echo "usage: $0 [static|container|workstation|all]"; exit 2 ;;
esac
say "remaining-fixes ${1:-all} PASS"
