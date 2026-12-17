#!/usr/bin/env bash
set -eEuo pipefail
trap 'RC=$?; echo [error] exit code $RC running $BASH_COMMAND; exit $RC' ERR

ci_admin_pass=$1
sandbox_ip=$2

install_ansible() {
  sudo python3.14 -m pip install -q ansible==15.1.0
}

install_jq() {
  sudo curl -LSsf https://github.com/jqlang/jq/releases/download/jq-1.8.2/jq-linux-amd64 -o /usr/local/bin/jq \
  && sudo chmod +x /usr/local/bin/jq
}

overwrite_factory_keypair() {
  # Overwrites ssh key pair, created by Ansible in previous steps
  cat /home/vagrant/.ssh/id_rsa | sudo tee /home/jenkins/.ssh/id_rsa >/dev/null
  ssh-keygen -y -f "$HOME/.ssh/id_rsa" | sudo tee /home/jenkins/.ssh/id_rsa.pub >/dev/null
}

setup_sandbox() {
  scope='factory'
  source "${scope}/.scope"
  export JENKINS_ADMIN_PASS="${ci_admin_pass}"
  export JENKINS_ADDR="http://${sandbox_ip}:${JENKINS_PORT}"
  ANSIBLE_TARGET="127.0.0.1" \
    ANSIBLE_EXTRAVARS="{'dnsmasq_resolv':'supersede','service_bind_ip':'${sandbox_ip}','dns_servers':['/consul/127.0.0.1#8600','8.8.8.8','8.8.4.4']}" \
    ./apl-wrapper.sh ansible/target-sandbox.yml
  JENKINS_ENV_VAR_NAME="JENKINS_SCOPE" \
    JENKINS_ENV_VAR_VALUE="${scope}" \
    ./jenkins-query.sh common/env-update.groovy
  ./jenkins-setup.sh
  echo "${scope}-jenkins is online: ${JENKINS_ADDR} ${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}"
  JENKINS_BUILD_JOB="system-${scope}-job-seed"
  echo "waiting for ${JENKINS_BUILD_JOB} job to complete..."
  JENKINS_BUILD_JOB=${JENKINS_BUILD_JOB} \
    ./jenkins-query.sh \
    ./common/jobs/build-simple-job.groovy
}

sudo dnf -q -y install python3.14 python3.14-pip python3-libselinux
which ansible >/dev/null || install_ansible
which jq >/dev/null || install_jq

cd /vagrant/

setup_sandbox
overwrite_factory_keypair

