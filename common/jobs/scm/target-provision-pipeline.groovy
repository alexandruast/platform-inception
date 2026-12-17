node {
  stage('checkout') {
    checkout([$class: 'GitSCM', 
      branches: [[name: '*/master']], 
      doGenerateSubmoduleConfigurations: false, 
      submoduleCfg: [], 
      userRemoteConfigs: [[url: 'https://github.com/alexandruast/platform-inception.git']]])
  }
  stage('provision') {
    sh '''#!/usr/bin/env bash
      set -xeEuo pipefail
      trap 'RC=$?; echo [error] exit code $RC running $BASH_COMMAND; exit $RC' ERR
      SSH_OPTS='-o LogLevel=error -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes'
      for s in ${ANSIBLE_TARGET//,/ }; do
        if [[ "${s}" == *@* ]]; then
          SSH_TARGETS=(${SSH_TARGETS[@]-} "${s}")
        else
          SSH_USER=$(echo "${ANSIBLE_EXTRAVARS}" | tr "'" '"' | jq -r '.ansible_user // empty')
          if [[ "${SSH_USER}" != "" ]]; then
            SSH_TARGETS=(${SSH_TARGETS[@]-} "${SSH_USER}@${s}")
          else
            SSH_TARGETS=(${SSH_TARGETS[@]-} "${s}")
          fi
        fi
      done
      for s in ${SSH_TARGETS[@]}; do
        ssh ${SSH_OPTS} ${s} "sudo dnf -q -y install python3 python3-libselinux"
      done
      ./apl-wrapper.sh ansible/target-${ANSIBLE_SERVICE}-${ANSIBLE_SCOPE}.yml
    '''
  }
  stage('cleanup') {
    cleanWs()
  }
}
