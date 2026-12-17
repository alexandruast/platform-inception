#!/usr/bin/env bash
set -eEuo pipefail
trap 'RC=$?; echo [error] exit code $RC running $BASH_COMMAND; exit $RC' ERR

workstation_ip=$1

install_ansible() {
  sudo python3.14 -m pip install -q ansible==15.1.0
}

install_jq() {
  sudo curl -LSsf https://github.com/jqlang/jq/releases/download/jq-1.8.2/jq-linux-amd64 -o /usr/local/bin/jq \
  && sudo chmod +x /usr/local/bin/jq
}


sudo dnf -q -y install python3.14 python3.14-pip python3-libselinux
which ansible >/dev/null || install_ansible
which jq >/dev/null || install_jq

cd /vagrant/

ANSIBLE_TARGET="127.0.0.1" \
  ANSIBLE_EXTRAVARS="{'service_bind_ip':'${workstation_ip}','docker_host':'tcp://0.0.0.0:2375'}" \
  ./apl-wrapper.sh ansible/target-workstation.yml

