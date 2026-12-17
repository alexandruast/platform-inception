#!/usr/bin/env bash
# End-to-end check of the Rocky Linux 10 / package update. A privileged Rocky 10 systemd container stands in
# for the sandbox VM: it runs extras/sandbox-bootstrap.sh and the non-publishing part of extras/sandbox-always.sh,
# then checks services, Jenkins jobs, nomad job templates, mo rendering and the service/builder image builds.
# GitHub URLs of platform-inception/platform-conf are redirected (git insteadOf) to snapshots of the local trees.
# Run from Git Bash on the host (needs docker + internet):
#   bash .claude/tests/20261217-el10-update.sh [all|static|up|sync|provision|always|checks|images|confimages|down]
# Phases run in order for "all"; each phase is idempotent and reuses the container. Logs: .claude/scratch/el10-test/
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$(git -C "$HERE" rev-parse --show-toplevel)" && pwd)"
CONF="$(cd "$ROOT/../platform-conf" && pwd)"
IMG=platform-inception-el10-test:20261217
CT=pi-el10-test
LOGS="$ROOT/.claude/scratch/el10-test"
CACHE="$ROOT/.claude/cache/el10-test"
PASS=welcome1
mkdir -p "$LOGS" "$CACHE"

say() { printf '[test] %s\n' "$*"; }
fail() { printf '[FAIL] %s\n' "$*"; exit 1; }
cx() { docker exec "$CT" bash -c "$1"; }                      # root shell in container
vx() { docker exec -u vagrant -w /vagrant "$CT" bash -c "$1"; } # vagrant shell in /vagrant
ct_ip() { docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$CT"; }

phase_static() {
  say "shellcheck (errors only) on tracked shell scripts"
  (cd "$ROOT" && git ls-files '*.sh' | MSYS_NO_PATHCONV=1 xargs shellcheck -S error) > "$LOGS/shellcheck.log" 2>&1 \
    || { cat "$LOGS/shellcheck.log"; fail "shellcheck"; }
  say "executable bit on every tracked *.sh"
  local nonexec
  nonexec="$(cd "$ROOT" && git ls-files -s -- '*.sh' ':!.claude' | awk '$1 != "100755" {print $4}')" # .claude/tests run via bash
  [[ -z "$nonexec" ]] || fail "not executable in git index: $nonexec"
  say "no EL7-era / removed-API leftovers, new versions in place"
  local hits
  hits="$(cd "$ROOT" && git grep -n -E 'iteritems|\|changed|virtualbox|centos-7|el7|rhel-7|yum -q|yum:|td-agent-bit|docker-compose( |$)|java8|branches\(.devel.\)|\*/devel|--no-ansi|nomad (validate|run) |port_map|mbits|ansible==2\.|stedolan|gaia-adm|mirrors\.jenkins\.io|get-pip|MasterKillSwitch|setAgentProtocols|service_mode\|default' \
    -- . ':!.claude' ':!README.md' ':!LICENSE' || true)"
  hits+="$(cd "$ROOT" && git grep -n service_network_interface -- Vagrantfile extras || true)"
  hits+="$(cd "$CONF" && git grep -n -E '\*/devel|gradle4|maven35|influxdb/1\.5|grafana-docker|checkout_dir: +7\.1' || true)"
  [[ -z "$hits" ]] || { echo "$hits"; fail "leftovers"; }
  [[ "$(grep -c 'provider "vmware_desktop"' "$ROOT/Vagrantfile")" == 6 ]] || fail "vmware_desktop provider blocks"
  grep -q 'box = "bento/rockylinux-10"' "$ROOT/Vagrantfile" || fail "box"
  for f in builders/Dockerfile-gradle-jdk25.j2 builders/Dockerfile-maven-jdk25.j2 services/sys-grafana/Dockerfile \
           ansible/roles/fluent-bit/files/fluent-bit.repo ansible/roles/java/tasks/main.yml; do
    [[ -f "$ROOT/$f" ]] || fail "missing $f"
  done
}

snapshot() { # $1 = source repo, $2 = tar path; working tree incl. uncommitted changes, exec bits from the git index
  (cd "$1" && git ls-files -co --exclude-standard -z -- . ':!.claude' | tar --force-local --null -T - -cf "$2")
  (cd "$1" && git ls-files -s | awk '$1 == "100755" {print $4}') > "$2.exec"
}

phase_up() {
  docker build -q -t "$IMG" -f "$HERE/20261217-el10-update.Dockerfile" "$HERE" >/dev/null
  docker rm -f "$CT" >/dev/null 2>&1 || true
  docker volume rm "$CT-docker" "$CT-containerd" >/dev/null 2>&1 || true # state of the previous container, not a cache
  docker run -d --name "$CT" --hostname sandbox --privileged --cgroupns=host \
    -v /sys/fs/cgroup:/sys/fs/cgroup:rw -v "$CT-docker:/var/lib/docker" -v "$CT-containerd:/var/lib/containerd" "$IMG" >/dev/null # volumes: no overlay on overlay
  for _ in $(seq 30); do grep -qE 'running|degraded' <<< "$(cx 'systemctl is-system-running' 2>/dev/null)" && break; sleep 1; done
  # docker bind-mounts these; a VM has plain files that ansible replaces by rename
  cx 'for f in /etc/resolv.conf /etc/hosts; do cp $f /tmp/f && umount $f && cat /tmp/f > $f; done'
  phase_sync
  say "container $CT up at $(ct_ip)"
}

phase_sync() { # (re)loads both working trees into /vagrant and the local git "remotes"
  snapshot "$ROOT" "$CACHE/inception.tar"
  snapshot "$CONF" "$CACHE/conf.tar"
  for r in inception conf; do (cd "$CACHE" && docker cp -q "./$r.tar" "$CT:/tmp/$r.tar" && docker cp -q "./$r.tar.exec" "$CT:/tmp/$r.exec"); done
  cx 'set -e
    mkdir -p /vagrant /srv/git/platform-inception /srv/git/platform-conf
    find /vagrant -mindepth 1 -delete
    find /srv/git/platform-inception /srv/git/platform-conf -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
    tar -xf /tmp/inception.tar -C /vagrant; tar -xf /tmp/conf.tar -C /srv/git/platform-conf
    tar -xf /tmp/inception.tar -C /srv/git/platform-inception
    while read -r f; do chmod 755 "/vagrant/$f" "/srv/git/platform-inception/$f"; done < /tmp/inception.exec
    # container stand-in only: keep the sysctls a network namespace may set (vars/main.yml is passed as extra vars)
    printf "sysctl_entries:\n  - {name: net.core.somaxconn, value: 1024}\n  - {name: net.ipv4.tcp_max_syn_backlog, value: 8096}\n" >> /vagrant/ansible/vars/main.yml
    chown -R vagrant:vagrant /vagrant'
  # local git "remotes" for the jobs Jenkins checks out from GitHub; git is installed later by the playbook
  cx 'set -e; command -v git >/dev/null || dnf -q -y install git-core >/dev/null
    for r in platform-inception platform-conf; do
      cd /srv/git/$r; [ -d .git ] || git init -q -b master; git add -A
      [ $r = platform-inception ] && while read -r f; do git update-index --chmod=+x "$f"; done < /tmp/inception.exec
      git -c user.name=test -c user.email=test@localhost commit -q --allow-empty -m snapshot
      ln -sfn /srv/git/$r /srv/git/$r.git
    done
    chmod -R a+rX /srv/git
    printf "[safe]\n\tdirectory = *\n[url \"/srv/git/platform-inception\"]\n\tinsteadOf = https://github.com/alexandruast/platform-inception\n[url \"/srv/git/platform-conf\"]\n\tinsteadOf = https://github.com/alexandruast/platform-conf\n" > /etc/gitconfig'
  say "working trees synced into $CT"
}

phase_provision() {
  say "sandbox-ssh-key.sh + sandbox-bootstrap.sh (log: provision.log)"
  vx 'bash extras/sandbox-ssh-key.sh' > "$LOGS/provision.log" 2>&1
  vx "bash extras/sandbox-bootstrap.sh $PASS $(ct_ip)" >> "$LOGS/provision.log" 2>&1 \
    || { tail -40 "$LOGS/provision.log"; fail "sandbox-bootstrap.sh"; }
  grep -E 'failed=[1-9]|unreachable=[1-9]' "$LOGS/provision.log" && fail "ansible reported failures"
  say "second playbook run must be clean (idempotency: no failures)"
  vx "source factory/.scope && ANSIBLE_TARGET=127.0.0.1 ANSIBLE_EXTRAVARS=\"{'dnsmasq_resolv':'supersede','service_bind_ip':'$(ct_ip)','dns_servers':['/consul/127.0.0.1#8600','8.8.8.8','8.8.4.4']}\" ./apl-wrapper.sh ansible/target-sandbox.yml" \
    > "$LOGS/provision-rerun.log" 2>&1 || { tail -40 "$LOGS/provision-rerun.log"; fail "playbook rerun"; }
}

phase_always() {
  say "sandbox-always.sh up to the jobs that publish images (log: always.log)"
  vx "sed '/^# bringing up platform services/,\$d' extras/sandbox-always.sh > /tmp/sandbox-always-local.sh && bash /tmp/sandbox-always-local.sh $PASS $(ct_ip)" \
    > "$LOGS/always.log" 2>&1 || { tail -40 "$LOGS/always.log"; fail "sandbox-always.sh"; }
  grep -q 'vault token wrap/unwrap tests passed, secret=bar' "$LOGS/always.log" || fail "vault-init self test"
}

phase_checks() {
  local ip; ip="$(ct_ip)"
  say "services"
  for s in consul nomad vault jenkins docker dnsmasq fluent-bit rsyslog chronyd; do
    cx "systemctl is-active -q $s" || fail "service $s not active"
  done
  cx 'curl -sf 127.0.0.1:8500/v1/status/leader | grep -q :' || fail "consul leader"
  cx 'curl -sf 127.0.0.1:4646/v1/status/leader | grep -q :' || fail "nomad leader"
  cx "curl -sf 127.0.0.1:4646/v1/nodes | jq -e '.[0].Status==\"ready\" and .[0].Drivers.docker.Healthy'" >/dev/null || fail "nomad node/docker driver"
  cx 'curl -sf 127.0.0.1:8200/v1/sys/health | jq -e ".initialized and (.sealed|not)"' >/dev/null || fail "vault health"
  cx 'getent hosts consul.service.consul >/dev/null' || fail "dnsmasq consul forwarding"
  cx 'java -version 2>&1 | grep -q "\"25\."' || fail "java 25"
  cx 'ansible --version | head -1 | grep -q "core 2\.22"' || fail "ansible-core 2.22"
  say "jenkins jobs created by the seed job"
  local jobs
  jobs="$(cx "curl -sf -u admin:$PASS http://$ip:8080/api/json | jq -r '.jobs[].name' | sort")"
  for j in system-factory-job-seed sandbox-sys-fabio-services-deploy sandbox-be-go-demo-services-deploy \
           sandbox-sys-py-yaml-to-consul-images-build sandbox-consul-data-import ansible-target-os-update \
           ansible-target-nomad-compute-provision vault-secret-update system-cron-hourly-maintenance; do
    grep -qx "$j" <<< "$jobs" || fail "jenkins job $j missing"
  done
  cx "curl -sf -u admin:$PASS http://$ip:8080/job/system-factory-job-seed/lastBuild/api/json | jq -e '.result==\"SUCCESS\"'" >/dev/null \
    || fail "seed job result"
  say "ansible syntax-check of every playbook"
  vx 'for p in ansible/*.yml builders/*.yml; do ansible-playbook -i 127.0.0.1, --syntax-check "$p" >/dev/null || echo "SYNTAX $p"; done' \
    > "$LOGS/syntax.log" 2>&1
  ! grep -q SYNTAX "$LOGS/syntax.log" || { cat "$LOGS/syntax.log"; fail "syntax-check"; }
  say "nomad job templates render, validate and convert to JSON"
  vx 'set -e; mkdir -p /tmp/jobs
    export SERVICE_NAME=demo BUILD_TAG=abc1234 DOCKER_REGISTRY_ADDRESS=docker.io DOCKER_REGISTRY_PATH=platformdemo
    export REGISTRY_USERNAME=u REGISTRY_PASSWORD=p PLATFORM_ENVIRONMENT=sandbox
    export SERVICE_ENV="[{\"key\":\"A\",\"value\":\"b\"}]" SERVICE_TAGS="[{\"value\":\"urlprefix-/demo\"}]" SERVICE_ARGS="[{\"value\":\"-x\"}]"
    for t in builders/nomad-job.hcl-*.j2 services/*/nomad-job.hcl.j2; do
      out=/tmp/jobs/$(echo "$t" | tr / _).hcl
      ansible all -i localhost, -c local -m template -a "src=$t dest=$out" >/dev/null
      nomad job validate "$out" >/dev/null
      nomad job run -output "$out" >/dev/null
    done' > "$LOGS/nomad-jobs.log" 2>&1 || { cat "$LOGS/nomad-jobs.log"; fail "nomad job templates"; }
  say "mo renders every groovy script the same as mo 2.0.4"
  vx 'set -e; curl -sfL https://raw.githubusercontent.com/tests-always-included/mo/2.0.4/mo -o /tmp/mo-2.0.4
    export JENKINS_HOME=/h JENKINS_ADMIN_USER=admin JENKINS_ADMIN_PASS=pw JENKINS_ENV_VAR_NAME=N JENKINS_ENV_VAR_VALUE=V
    export JENKINS_CREDENTIAL_ID=I JENKINS_CREDENTIAL_DESCRIPTION=D JENKINS_CREDENTIAL_SECRET=S JENKINS_BUILD_JOB=J
    export ANSIBLE_TARGET=T ANSIBLE_SERVICE=S ANSIBLE_SCOPE=C ANSIBLE_EXTRAVARS="{}" TARGET_JENKINS_ADMIN_PASS=P TARGET_JENKINS_SCOPE=F
    source factory/.scope
    for g in $(git ls-files "*.groovy" 2>/dev/null || find . -name "*.groovy"); do
      diff <(bash /tmp/mo-2.0.4 < "$g") <(mo < "$g") >/dev/null || echo "MO-DIFF $g"
    done' > "$LOGS/mo.log" 2>&1 || true
  ! grep -q MO-DIFF "$LOGS/mo.log" || { cat "$LOGS/mo.log"; fail "mo rendering differs"; }
}

phase_images() {
  say "service and builder images build inside the sandbox docker (log: images.log)"
  vx 'set -e
    docker build -q -t t/sys-fabio services/sys-fabio
    docker run --rm t/sys-fabio fabio -v
    docker build -q -t t/sys-fluentd services/sys-fluentd
    docker run --rm -e LOGGLY_CUSTOMER_TOKEN=x t/sys-fluentd fluentd --dry-run -c /fluentd/etc/fluent.conf
    render() { SERVICE_NAME=$2 ansible all -i localhost, -c local -m template -a "src=builders/Dockerfile-$1.j2 dest=$3/Dockerfile" >/dev/null; }
    rm -rf /tmp/go && cp -r services/be-go-demo /tmp/go && render golang be-go-demo /tmp/go
    docker build -q -t t/be-go-demo /tmp/go
    docker rm -f t-go >/dev/null 2>&1 || true; docker run -d --name t-go t/be-go-demo >/dev/null; sleep 2
    [ "$(docker inspect -f "{{.State.Running}}" t-go)" = true ]; docker rm -f t-go >/dev/null
    rm -rf /tmp/echo && git clone -q --depth 1 https://github.com/spring-guides/gs-rest-service /tmp/echo
    for p in gradle-jdk25 maven-jdk25; do
      rm -rf /tmp/echo-$p && cp -r /tmp/echo/complete /tmp/echo-$p && render $p be-java-echo /tmp/echo-$p
      # the sample pins a JDK 17 gradle toolchain (no auto-provisioning); the profile ships JDK 25
      [ $p != gradle-jdk25 ] || sed -i "s/JavaLanguageVersion.of(17)/JavaLanguageVersion.of(25)/" /tmp/echo-$p/build.gradle
      docker build -q -t t/echo-$p /tmp/echo-$p
      docker rm -f t-echo >/dev/null 2>&1 || true; docker run -d --name t-echo -p 18080:8080 t/echo-$p >/dev/null
      for _ in $(seq 60); do curl -sf localhost:18080/greeting > /tmp/greeting && break; sleep 1; done
      docker rm -f t-echo >/dev/null; grep -q "Hello, World" /tmp/greeting
    done' > "$LOGS/images.log" 2>&1 || { tail -40 "$LOGS/images.log"; fail "image builds"; }
}

phase_confimages() {
  say "platform-conf service images build: grafana, influxdb, sonar (log: confimages.log)"
  local svc="$CONF/import/platform-conf/sandbox/services" influx sonar
  influx="$(sed -n 's/^checkout_dir: *\([^ ]*\).*/\1/p' "$svc/sys-influxdb.yml" | tr -d '\r')"
  sonar="$(sed -n 's/^checkout_dir: *\([^ ]*\).*/\1/p' "$svc/sys-sonar7.yml" | tr -d '\r')"
  vx "set -e
    docker build -q -t t/sys-grafana services/sys-grafana
    rm -rf /tmp/influx && git clone -q --depth 1 https://github.com/influxdata/influxdata-docker /tmp/influx
    docker build -q -t t/sys-influxdb /tmp/influx/$influx
    docker run --rm t/sys-influxdb influxd version
    rm -rf /tmp/sonar && git clone -q --depth 1 https://github.com/SonarSource/docker-sonarqube /tmp/sonar
    docker build -q -t t/sys-sonar /tmp/sonar/$sonar" > "$LOGS/confimages.log" 2>&1 || { tail -40 "$LOGS/confimages.log"; fail "platform-conf images"; }
}

phase_down() { docker rm -f "$CT" >/dev/null 2>&1 || true; say "container removed"; }

case "${1:-all}" in
  all) phase_static; phase_up; phase_provision; phase_always; phase_checks; phase_images; phase_confimages; phase_down; say "PASS" ;;
  static|up|sync|provision|always|checks|images|confimages|down) "phase_$1"; say "phase $1 PASS" ;;
  *) echo "usage: $0 [all|static|up|sync|provision|always|checks|images|confimages|down]"; exit 2 ;;
esac
