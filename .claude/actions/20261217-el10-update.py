# Moves platform-inception + platform-conf to Rocky Linux 10, current package versions and the Vagrant VMware provider.
# Run once from anywhere: py .claude/actions/20261217-el10-update.py
# Check: bash .claude/tests/20261217-el10-update.sh static   (full e2e: ... all)
import pathlib, re, subprocess, sys

I = pathlib.Path(__file__).resolve().parents[2]
C = I.parent / "platform-conf"

edits, rewrites, creates, removes, moves = {}, {}, {}, [], []


def E(path, old, new, count=1):
    edits.setdefault(path, []).append(("s", old, new, count))


def RX(path, pattern, repl, count):
    edits.setdefault(path, []).append(("r", pattern, repl, count))


def W(path, must_contain, content):
    rewrites[path] = (must_contain, content)


def git(repo, *args):
    subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True)


# ---------------------------------------------------------------- Vagrant: Rocky 10 box, VMware provider
V = I / "Vagrantfile"
E(V, 'ENV["VAGRANT_DISABLE_VBOXSYMLINKCREATE"] = "1"\n', "")
E(V, "required_plugins = []", 'required_plugins = ["vagrant-vmware-desktop"]')
E(V, '''# Network interface to use for services:
# amazon linux 2 - eth1
# centos/rhel7 - enp0s8
# service_network_interface = "enp0s8"
service_network_interface = "eth1"

box = "bento/centos-7.8"
# box = "moonphase/amazonlinux2"
# box = "xianlin/rhel-7"
''', 'box = "bento/rockylinux-10"\n')
RX(V, r'node\.vm\.provider "virtualbox" do \|vb\|\n( +)vb\.linked_clone = true\n( +)vb\.memory = (\w+)\[:memory\]\n( +)vb\.cpus = (\w+)\[:cpus\]',
   r'node.vm.provider "vmware_desktop" do |v|\n\1v.linked_clone = true\n\2v.vmx["memsize"] = \3[:memory].to_s\n\4v.vmx["numvcpus"] = \5[:cpus].to_s', 6)
E(V, "        compute_nodes.to_json.to_s,\n        service_network_interface\n", "        compute_nodes.to_json.to_s\n")
E(V, "          sandbox[:ip],\n          service_network_interface\n", "          sandbox[:ip]\n")
E(V, "          workstation[:ip],\n          service_network_interface\n", "          workstation[:ip]\n")

# ---------------------------------------------------------------- bootstrap scripts: dnf, python3.14 + ansible 15, jq 1.8.2
OLD_PIP_ANSIBLE_JQ = '''install_pip() {
  curl -LSs "https://bootstrap.pypa.io/get-pip.py" | sudo python
}

install_ansible() {
  sudo pip install ansible==2.7.5
}

install_jq() {
  sudo curl -LSs https://github.com/stedolan/jq/releases/download/jq-1.6/jq-linux64 -o /usr/local/bin/jq \\
  && sudo chmod +x /usr/local/bin/jq
}
'''
NEW_ANSIBLE_JQ = '''install_ansible() {
  sudo python3.14 -m pip install -q ansible==15.1.0
}

install_jq() {
  sudo curl -LSsf https://github.com/jqlang/jq/releases/download/jq-1.8.2/jq-linux-amd64 -o /usr/local/bin/jq \\
  && sudo chmod +x /usr/local/bin/jq
}
'''
DNF = "sudo dnf -q -y install python3.14 python3.14-pip python3-libselinux\n"

S = I / "extras/sandbox-bootstrap.sh"
E(S, "sandbox_ip=$2\nservice_network_interface=$3\n", "sandbox_ip=$2\n")
E(S, OLD_PIP_ANSIBLE_JQ, NEW_ANSIBLE_JQ)
E(S, "sudo yum -q -y install python libselinux-python\nwhich pip >/dev/null || install_pip\n", DNF)
E(S, "'service_network_interface':'${service_network_interface}',", "")

WS = I / "extras/workstation-bootstrap.sh"
E(WS, "workstation_ip=$1\nservice_network_interface=$2\n", "workstation_ip=$1\n")
E(WS, OLD_PIP_ANSIBLE_JQ, NEW_ANSIBLE_JQ)
E(WS, "sudo yum -q -y install python libselinux-python\nwhich pip >/dev/null || install_pip\n", DNF)
E(WS, "'service_network_interface':'${service_network_interface}',", "")

O = I / "extras/origin-bootstrap.sh"
E(O, "compute_nodes_json=$6\nservice_network_interface=$7\n", "compute_nodes_json=$6\n")
E(O, ",'service_network_interface':'${service_network_interface}'", "")
E(O, '''install_jq() {
  sudo curl -LSs https://github.com/stedolan/jq/releases/download/jq-1.6/jq-linux64 -o /usr/local/bin/jq \\
  && sudo chmod +x /usr/local/bin/jq
}

install_pip() {
  curl -LSs "https://bootstrap.pypa.io/get-pip.py" | sudo python
}

install_ansible() {
  sudo pip install ansible==2.7.5
}
''', NEW_ANSIBLE_JQ)
E(O, "sudo yum -q -y install python libselinux-python\n\nwhich pip >/dev/null || install_pip\n", DNF + "\n")

# remote hosts prepared by Jenkins pipelines
for p in ["common/jobs/scm/target-provision-pipeline.groovy", "origin/jobs/scm/jenkins-provision-pipeline.groovy",
          "origin/jobs/scm/pipeline-jenkins-deploy.groovy"]:
    E(I / p, "sudo yum -q -y install python libselinux-python", "sudo dnf -q -y install python3 python3-libselinux")

# ---------------------------------------------------------------- ansible-core 2.22 compatibility
A = I / "ansible"
E(A / "templates/service-systemd.j2", "service_env.iteritems()", "service_env.items()")
E(A / "roles/nomad/templates/nomad.hcl.j2", "service_meta.iteritems()", "service_meta.items()")
E(A / "roles/nomad/templates/nomad.hcl.j2", "{% if service_network_interface is defined %}", "{% if service_bind_ip is defined %}")
for r in ["consul", "nomad", "vault"]:
    E(A / f"roles/{r}/tasks/main.yml", "  when: service_mode|default(false)", "  when: service_mode is defined")
E(A / "roles/systemd-setenv/tasks/main.yml", "systemd_setenv_service|changed", "systemd_setenv_service is changed", 2)
E(A / "roles/os-update/tasks/main.yml", "  yum: name=* state=latest update_cache=true", "  dnf: name=* state=latest update_cache=true")

# ---------------------------------------------------------------- HashiCorp tools and other binaries
E(A / "roles/consul/vars/main.yml", "service_version:  1.2.4", "service_version:  2.1.1")
E(A / "roles/consul/vars/main.yml", '''  GOMAXPROCS:     "${GOMAXPROCS:-2}",
  CONSUL_UI_BETA: "true"
''', '''  GOMAXPROCS:     "${GOMAXPROCS:-2}"
''')
E(A / "roles/consul/templates/consul.hcl.j2", "ui = true\n", "ui_config {\n  enabled = true\n}\n")
E(A / "roles/nomad/vars/main.yml", "service_version:  0.8.6", "service_version:  2.1.1")
E(A / "roles/nomad/vars/main.yml", "service_meta: {}\n", '''service_meta: {}
# interface that holds service_bind_ip; replaces the per-box interface name passed in by the bootstrap scripts
service_network_interface: "{{ ansible_interfaces | map('regex_replace', '-', '_') | map('extract', ansible_facts)
  | selectattr('ipv4', 'defined') | selectattr('ipv4.address', 'equalto', service_bind_ip|default('127.0.0.1'))
  | map(attribute='device') | first | default('lo') }}"
''')
E(A / "roles/vault/vars/main.yml", "service_version:  1.0.1", "service_version:  2.2.2")
E(A / "roles/packer/vars/main.yml", "service_version: 1.3.3", "service_version: 1.16.3")
E(A / "roles/terraform/vars/main.yml", "service_version: 0.11.11", "service_version: 1.17.3")
E(A / "roles/terragrunt/vars/main.yml", "service_version: v0.17.4", "service_version: v1.2.4")
E(A / "roles/pumba/vars/main.yml", "service_version: 0.6.2", "service_version: 1.6.0")
E(A / "roles/pumba/tasks/main.yml", "https://github.com/gaia-adm/", "https://github.com/alexei-led/")
E(A / "roles/mo/vars/main.yml", "service_version: 2.0.4", "service_version: 3.1.0")
E(A / "roles/jq/vars/main.yml", "service_version: 1.6", "service_version: 1.8.2")
E(A / "roles/jq/tasks/main.yml", '''"https://github.com/stedolan/{{service_name}}/releases/download/{{service_name}}-{{service_version}}/{{service_name}}-linux64"''',
  '''"https://github.com/jqlang/{{service_name}}/releases/download/{{service_name}}-{{service_version}}/{{service_name}}-linux-amd64"''')

# ---------------------------------------------------------------- ansible role: python3.14 pip, pip role removed
removes += [A / "roles/pip", A / "roles/ansible/meta"]
E(A / "roles/ansible/vars/main.yml", 'ansible_pip_package: "ansible==2.7.5"', 'ansible_pip_package: "ansible==15.1.0"')
E(A / "roles/ansible/tasks/main.yml", '''- name: "{{ansible_pip_package}} pip package installed"
  pip:
    name: "{{ansible_pip_package}}"
  become: true
''', '''- name: "python3.14-pip package installed"
  package:
    name: python3.14-pip
    state: present
  become: true

- name: "{{ansible_pip_package}} pip package installed"
  pip:
    name: "{{ansible_pip_package}}"
    executable: pip3.14
  become: true
''')

# ---------------------------------------------------------------- base, epel, rhn, rsyslog
E(A / "roles/base/vars/redhat.yml", "  - bind-utils\n", "  - bind-utils\n  - chrony\n")
E(A / "roles/base/vars/redhat.yml", "  - ntp\n", "")
E(A / "roles/base/vars/redhat.yml", "  - vim\n", "  - vim-enhanced\n")
E(A / "roles/base/vars/redhat.yml", "  - ntpd\n", "")
E(A / "roles/epel-repo/vars/main.yml", "epel-release-latest-7.noarch.rpm", "epel-release-latest-10.noarch.rpm")
E(A / "roles/epel-repo/tasks/main.yml", "    yum:\n", "    dnf:\n")
E(A / "roles/epel-repo/meta/main.yml", '''  - role: rhn-extras
    when: ansible_distribution|lower == "redhat"
''', "")
removes += [A / "roles/rhn-extras"]
E(A / "roles/rhn-optional/vars/main.yml", "rhel_optional_repo: rhel-7-server-optional-rpms",
  "rhel_optional_repo: codeready-builder-for-rhel-10-x86_64-rpms")
E(A / "roles/rsyslog/tasks/main.yml", '''- name: "rsyslog config is in place"''', '''- name: "rsyslog package present"
  package:
    name: rsyslog
    state: present
  become: true

- name: "rsyslog config is in place"''')
E(A / "roles/rsyslog/files/rsyslog.d/99-forward.conf", "/tmp/td-agent-bit.sock", "/tmp/fluent-bit.sock")

# ---------------------------------------------------------------- td-agent-bit -> fluent-bit
moves += [(A / "roles/td-agent-bit", A / "roles/fluent-bit"),
          (A / "roles/fluent-bit/files/td-agent-bit.conf", A / "roles/fluent-bit/files/fluent-bit.conf"),
          (A / "roles/fluent-bit/files/td-agent-bit.repo", A / "roles/fluent-bit/files/fluent-bit.repo")]
FB = A / "roles/fluent-bit"
E(FB / "tasks/main.yml", "td-agent-bit", "fluent-bit", 7)
E(FB / "files/fluent-bit.conf", "/tmp/td-agent-bit.sock", "/tmp/fluent-bit.sock")
W(FB / "files/fluent-bit.repo", "packages.fluentbit.io/centos/7", '''[fluent-bit]
name = Fluent Bit
baseurl = https://packages.fluentbit.io/centos/10/
gpgcheck=1
gpgkey=https://packages.fluentbit.io/fluentbit.key
enabled=1
''')
for p in ["target-consul-server", "target-factory-jenkins", "target-nomad-compute", "target-nomad-server",
          "target-origin-jenkins", "target-prod-jenkins", "target-sandbox", "target-vault-server"]:
    E(A / f"{p}.yml", "name: td-agent-bit", "name: fluent-bit")

# ---------------------------------------------------------------- docker 29 from download.docker.com, compose plugin
D = A / "roles/docker"
removes += [D / "meta", D / "vars/centos.yml", A / "roles/docker-compose"]
E(D / "tasks/main.yml", '''        - "vars/{{ansible_distribution|lower}}.yml"
      skip: true''', '''        - "vars/{{ansible_distribution|lower}}.yml"
        - "vars/{{ansible_os_family|lower}}.yml"
      skip: true''')
E(D / "tasks/main.yml", '''      dest: /etc/yum.repos.d/docer-ce.repo
    become: true
    when: ansible_distribution|lower == 'redhat' or ansible_distribution|lower == 'centos'
  ''' + '''
  - name: "docker repository added - amazon"
    shell: "amazon-linux-extras enable docker"
    become: true
    when: ansible_distribution|lower == 'amazon'

  - name: "docker packages installed"
    package:
      name: "{{item}}"
      state: present
    become: true
    with_items:
      - "{{docker_packages}}"
''', '''      dest: /etc/yum.repos.d/docker-ce.repo
    become: true
    when: ansible_distribution|lower != 'amazon'

  - name: "docker packages installed"
    package:
      name: "{{docker_packages}}"
      state: present
    become: true
''')
E(D / "tasks/main.yml", '''  register: daemon_config

''', '''  register: daemon_config

- name: "/etc/systemd/system/docker.service.d dir created"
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

''')
E(D / "tasks/main.yml", '''  when: (docker_group is changed
        or daemon_config is changed)''', '''  when: (docker_group is changed
        or daemon_config is changed
        or service_dropin is changed)''')
W(D / "vars/redhat.yml", "docker-ce-18.06.1.ce-3.el7", '''docker_packages:
  - docker-ce-29.10.2
  - docker-ce-cli-29.10.2
  - containerd.io-2.4.3
  - docker-buildx-plugin-0.39.1
  - docker-compose-plugin-5.8.1
''')
W(D / "vars/amazon.yml", "docker-18.06.1ce-5.amzn2", '''docker_packages:
  - docker
''')
E(D / "templates/daemon.json.j2", '''  "hosts": [
    {% if docker_host is defined %}
    "{{docker_host}}"
    {% endif %}
  ]''', '''  "hosts": [
    {% if docker_host is defined %}
    "{{docker_host}}",
    {% endif %}
    "unix:///var/run/docker.sock"
  ]''')
for p in ["target-sandbox", "target-factory-jenkins"]:
    E(A / f"{p}.yml", "    - include_role:\n        name: docker-compose\n\n", "")
E(A / "target-workstation.yml", "    - role: docker-compose\n", "")
E(A / "jenkins.yml", "    - role: docker-compose\n", "")

# ---------------------------------------------------------------- java8-jre -> java (OpenJDK 25), jenkins 2.580.3 LTS
moves += [(A / "roles/java8-jre", A / "roles/java")]
W(A / "roles/java/tasks/main.yml", "java_provider == 'oracle'", '''- name: "{{java_package}} package installed"
  package:
    name: "{{java_package}}"
    state: present
  become: true

- name: "select default java version"
  alternatives:
    name: java
    link: /usr/bin/java
    path: "{{java_binary}}"
  register: java_installed
  become: true
''')
W(A / "roles/java/vars/main.yml", "java8_openjdk_yum", '''java_package: java-25-openjdk-headless
java_binary:  /usr/lib/jvm/java-25-openjdk/bin/java
''')
for p in ["target-sandbox", "target-factory-jenkins", "target-origin-jenkins", "target-prod-jenkins"]:
    E(A / f"{p}.yml", "        name: java8-jre\n      vars:\n        java_provider: openjdk\n", "        name: java\n")
E(A / "jenkins.yml", "    - role: java8-openjdk\n", "    - role: java\n")
J = A / "roles/jenkins"
E(J / "tasks/main.yml", '"http://mirrors.jenkins.io/war-stable/{{service_version}}/jenkins.war"',
  '"https://get.jenkins.io/war-stable/{{service_version}}/jenkins.war"')
E(J / "tasks/main.yml", '''    or service_config is changed
    or docker_group is changed
    or oracle_java_installed.changed|default(false)
    or openjdk_java_installed.changed|default(false))''', '''    or docker_group is changed
    or java_installed.changed|default(false))''')
E(J / "vars/main.yml", "service_version:   2.222.4", "service_version:   2.580.3")

# ---------------------------------------------------------------- workstation
WK = A / "roles/workstation"
E(WK / "vars/redhat.yml", "  - git-extras\n", "")
E(WK / "vars/redhat.yml", "  - mysql\n", "  - mysql8.4\n")
E(WK / "vars/redhat.yml", "  - python-netaddr\n  - python-pip\n", "  - python3-netaddr\n  - python3-pip\n")
E(WK / "vars/main.yml", "workstation_system_pips:\n  - pip\n\n", "")
E(WK / "vars/main.yml", "https://github.com/robbyrussell/oh-my-zsh.git", "https://github.com/ohmyzsh/ohmyzsh.git")
E(WK / "vars/main.yml", "https://github.com/gcuisinier/jenv.git", "https://github.com/jenv/jenv.git")
E(WK / "tasks/main.yml", '''- name: "system pips installed and upgraded"
  pip:
    name: "{{item}}"
    extra_args: --upgrade
  become: true
  with_items:
    - "{{workstation_system_pips}}"
  tags: pip

''', "")

# ---------------------------------------------------------------- Jenkins groovy: APIs removed in current LTS
E(I / "common/security-setup.groovy", '''// Disable agent protocols, except for protocol 4
println "Disable unsafe agent protocols"
Set<String> agentProtocolsList = ['JNLP4-connect', 'Ping']
if(!instance.getAgentProtocols().equals(agentProtocolsList)) {
  instance.setAgentProtocols(agentProtocolsList)
}

// Disable agent to master security subsystem and dismiss the warning
println "Disable agent to master security subsystem and dismiss the warning"
def rule = instance.getExtensionList(jenkins.security.s2m.MasterKillSwitchConfiguration.class)[0].rule
if(!rule.getMasterKillSwitch()) {
  rule.setMasterKillSwitch(true)
}
instance.getExtensionList(jenkins.security.s2m.MasterKillSwitchWarning.class)[0].disable(true)

''', "")
E(I / "factory/jobs/job-dsl/compose_service_job_dsl.groovy", "branches('devel')", "branches('master')")

# ---------------------------------------------------------------- builders: compose v2, nomad 2 CLI, JDK 25 profiles
B = I / "builders"
E(B / "compose-service-build.sh", "nomad validate \\\n", "nomad job validate \\\n")
E(B / "compose-service-build.sh", "nomad run \\\n", "nomad job run \\\n")
E(B / "compose-service-build.sh", "trap 'docker-compose -f", "trap 'docker compose -f")
E(B / "compose-service-build.sh", "docker-compose \\\n", "docker compose \\\n", 2)
E(B / "compose-service-build.sh", "  --no-ansi \\\n", "  --ansi never \\\n", 2)
E(B / "docker-compose.yml-default.j2", "version: '3'\n", "")
W(B / "Dockerfile-golang.j2", "FROM golang:alpine as BUILDER", '''FROM golang:1.27-alpine AS BUILDER
WORKDIR /go/src/{{lookup('env','SERVICE_NAME')}}
COPY . .
RUN [ -f go.mod ] || go mod init {{lookup('env','SERVICE_NAME')}}; go build -o {{lookup('env','SERVICE_NAME')}} ./

FROM scratch
COPY --from=BUILDER /go/src/{{lookup('env','SERVICE_NAME')}}/{{lookup('env','SERVICE_NAME')}} /usr/local/bin/{{lookup('env','SERVICE_NAME')}}
CMD ["/usr/local/bin/{{lookup('env','SERVICE_NAME')}}"]
''')
removes += [B / "Dockerfile-gradle4-openjdk8.j2", B / "Dockerfile-maven35-openjdk8.j2"]
creates[B / "Dockerfile-gradle-jdk25.j2"] = '''FROM gradle:9-jdk25 AS BUILDER
COPY --chown=gradle:gradle . /home/gradle/{{lookup('env','SERVICE_NAME')}}
WORKDIR /home/gradle/{{lookup('env','SERVICE_NAME')}}
RUN gradle build --no-daemon && rm -f build/libs/*-plain.jar

FROM eclipse-temurin:25-jre
RUN useradd --no-create-home --no-log-init --system app
USER app
COPY --from=BUILDER /home/gradle/{{lookup('env','SERVICE_NAME')}}/build/libs/*.jar /
WORKDIR /
CMD ["/bin/sh", "-c", "java -jar *.jar"]
'''
creates[B / "Dockerfile-maven-jdk25.j2"] = '''FROM maven:3-eclipse-temurin-25 AS BUILDER
COPY . /build/{{lookup('env','SERVICE_NAME')}}
WORKDIR /build/{{lookup('env','SERVICE_NAME')}}
RUN mvn --batch-mode -Dmaven.test.failure.ignore clean package

FROM eclipse-temurin:25-jre
RUN useradd --no-create-home --no-log-init --system app
USER app
COPY --from=BUILDER /build/{{lookup('env','SERVICE_NAME')}}/target/*.jar /
WORKDIR /
CMD ["/bin/sh", "-c", "java -jar *.jar"]
'''

# nomad jobs: group-level network + docker "ports" (task-level network and port_map are gone)
COUNT = "    count = {{lookup('env','SERVICE_COUNT')|default(1,true)}}\n"
G = B / "nomad-job.hcl-S1GENERIC.j2"
E(G, COUNT + "    restart {\n", COUNT + '''    network {
      port "service" {
        to = {{lookup('env','SERVICE_LISTEN')|default(8080,true)}}
      }
    }
    restart {
''')
E(G, "        args = [\n", "        ports = [\"service\"]\n        args = [\n")
E(G, '''        port_map {
          service = {{lookup('env','SERVICE_LISTEN')|default(8080,true)}}
        }
''', "")
E(G, '''        network {
          mbits = {{lookup('env','SERVICE_MBITS')|default(100,true)}}
          port "service" {}
        }
''', "")
E(B / "nomad-job.hcl-default.j2", '''        network {
          mbits = {{lookup('env','SERVICE_MBITS')|default(100,true)}}
        }
''', "")
F = I / "services/sys-fabio/nomad-job.hcl.j2"
E(F, COUNT + "    restart {\n", COUNT + '''    network {
      port "ui" {
        static = 9998
        to     = 9998
      }
      port "http" {
        static = 9999
        to     = 9999
      }
    }
    restart {
''')
E(F, '''        port_map {
          ui   = 9998
          http = 9999
        }
''', '''        ports = ["ui", "http"]
''')
E(F, '''        network {
          mbits = 100
          port "ui" {
            static = 9998
          }
          port "http" {
            static = 9999
          }
        }
''', "")
FL = I / "services/sys-fluentd/nomad-job.hcl.j2"
E(FL, COUNT + "    restart {\n", COUNT + '''    network {
      port "service" {
        static = 24224
        to     = 24224
      }
    }
    restart {
''')
E(FL, '''        port_map {
          service = 24224
        }
''', '''        ports = ["service"]
''')
E(FL, '''        network {
          mbits = 100
          port "service" {
            static = 24224
          }
        }
''', "")

# ---------------------------------------------------------------- service images
W(I / "services/sys-fabio/Dockerfile", "FROM debian:stretch-slim", '''FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update -qq \\
&& apt-get install -qq --no-install-recommends curl ca-certificates

ARG FABIO_VERSION=1.8.0

RUN curl -LSsf https://github.com/fabiolb/fabio/releases/download/v${FABIO_VERSION}/fabio-${FABIO_VERSION}-linux_amd64 -o /usr/local/bin/fabio \\
&& chmod +x /usr/local/bin/fabio

RUN useradd --no-create-home --no-log-init --system fabio

USER fabio

CMD ["fabio"]
''')
E(I / "services/sys-fluentd/Dockerfile", '''FROM fluent/fluentd:v1.2-debian

ENV DEBIAN_FRONTEND noninteractive
''', '''FROM fluent/fluentd:v1.20-debian-1

USER root

ENV DEBIAN_FRONTEND=noninteractive
''')
creates[I / "services/sys-grafana/Dockerfile"] = "FROM grafana/grafana:13.3\n"

# ---------------------------------------------------------------- vault >= 1.1 no longer mounts secret/ outside dev mode
E(I / "extras/vault-init.sh", '''  echo "[info] vault enabled approle backend"
''', '''  echo "[info] vault enabled approle backend"

  # enable kv v1 backend at secret/
  curl -Ssf -X POST \\
    -H "X-Vault-Token:${VAULT_ROOT_TOKEN}" \\
    -d "{\\"type\\":\\"kv\\",\\"options\\":{\\"version\\":\\"1\\"}}" \\
    "${VAULT_ADDR}/v1/sys/mounts/secret"
  echo "[info] vault enabled kv backend"
''')

E(I / ".gitignore", "cookie\n", "cookie\n**/.claude/scratch/\n**/.claude/cache/\n")

# ---------------------------------------------------------------- platform-conf (files are CRLF; kept that way)
PC = C / "import/platform-conf"
E(PC / "global/main.yml", 'platform_scm_branch: "*/devel"', 'platform_scm_branch: "*/master"')
E(PC / "sandbox/global/main.yml", '".extra-builders"\nbuilders_scm_branch:     "*/devel"', '".extra-builders"\n')
E(PC / "sandbox/global/main.yml", 'builders_scm_branch:     "*/devel"', 'builders_scm_branch:     "*/master"')
for s in ["be-go-demo", "sys-fabio", "sys-fluentd"]:
    E(PC / f"sandbox/services/{s}.yml", '"*/devel"', '"*/master"')
E(PC / "sandbox/services/be-java-echo.yml", "build_profile:  gradle4-openjdk8\n# build_profile:  maven35-openjdk8",
  "build_profile:  gradle-jdk25\n# build_profile:  maven-jdk25")
E(PC / "sandbox/services/sys-influxdb.yml", "checkout_dir:   influxdb/1.5", "checkout_dir:   influxdb/1.13")
E(PC / "sandbox/services/sys-sonar7.yml", "checkout_dir:   7.1", "checkout_dir:   community-build")
E(PC / "sandbox/services/sys-grafana.yml", "scm_url:        https://github.com/grafana/grafana-docker",
  "scm_url:        https://github.com/alexandruast/platform-inception")
E(PC / "sandbox/services/sys-grafana.yml", "checkout_dir:   .", "checkout_dir:   services/sys-grafana")


# ================================================================ apply: check every anchor, then write
def src_of(path):
    for _ in range(3):  # resolve chained moves (dir move, then file rename inside it)
        for s, d in reversed(moves):
            if path == d or d in path.parents:
                path = s / path.relative_to(d)
                break
        else:
            return path
    return path


errors, out = [], {}
for s, d in moves:
    if not src_of(s).exists():
        errors.append(f"move source missing: {s}")
    if d.exists():
        errors.append(f"move target exists: {d}")
for p in removes:
    if not p.exists():
        errors.append(f"remove target missing: {p}")
for p in creates:
    if p.exists():
        errors.append(f"create target exists: {p}")
for p, (must, content) in rewrites.items():
    src = src_of(p)
    if not src.exists() or must not in src.read_text(encoding="utf-8"):
        errors.append(f"rewrite anchor missing: {p}: {must!r}")
    out[p] = content
for p, ops in edits.items():
    src = src_of(p)
    if not src.exists():
        errors.append(f"edit target missing: {p}")
        continue
    text = src.read_bytes().decode("utf-8")
    eol = "\r\n" if "\r\n" in text else "\n"
    for kind, old, new, count in ops:
        if kind == "s":
            old, new = old.replace("\n", eol), new.replace("\n", eol)
            n = text.count(old)
            if n != count:
                errors.append(f"{p}: expected {count} x {old[:60]!r}, found {n}")
                continue
            text = text.replace(old, new)
        else:
            text, n = re.subn(old, new, text)
            if n != count:
                errors.append(f"{p}: regex expected {count}, found {n}: {old[:60]!r}")
    out[p] = text
if errors:
    sys.exit("[action] nothing written:\n  " + "\n  ".join(errors))

for p in removes:
    git(I if I in p.parents else C, "rm", "-r", "-q", "-f", str(p))  # -f: index holds the EOL renormalization
for s, d in moves:
    git(I, "mv", str(s), str(d))
for p, text in {**out, **creates}.items():
    p.parent.mkdir(parents=True, exist_ok=True)
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(text)
print(f"[action] {len(out)} files edited, {len(creates)} created, {len(removes)} removed, {len(moves)} moved")
