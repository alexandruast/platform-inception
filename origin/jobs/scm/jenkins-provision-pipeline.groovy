node {
  wrap([$class: 'MaskPasswordsBuildWrapper', varPasswordPairs:[
    [password: "params.TARGET_JENKINS_ADMIN_PASS", var: 'TARGET_JENKINS_ADMIN_PASS']
  ]]) {
    stage('checkout') {
      checkout([$class: 'GitSCM', 
        branches: [[name: '*/master']], 
        doGenerateSubmoduleConfigurations: false, 
        submoduleCfg: [], 
        userRemoteConfigs: [[url: 'https://github.com/alexandruast/platform-inception.git']]])
    }
    stage('provision') {
      sh '''#!/usr/bin/env bash
        set -xeEo pipefail
        trap 'RC=$?; echo [error] exit code $RC running $BASH_COMMAND; exit $RC' ERR
        trap 'ssh -S ssh-control-socket -O exit ${SSH_TARGET}' EXIT
        SSH_OPTS='-o LogLevel=error -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -o ExitOnForwardFailure=yes'
        SSH_USER=$(echo "${ANSIBLE_EXTRAVARS}" | tr "'" '"' | jq -r '.ansible_user // empty')
        SSH_TARGET="${ANSIBLE_TARGET}"
        if [[ "${SSH_TARGET}" != *@* && -n "${SSH_USER}" ]]; then SSH_TARGET="${SSH_USER}@${SSH_TARGET}"; fi
        ssh ${SSH_OPTS} ${SSH_TARGET} "sudo dnf -q -y install python3 python3-libselinux"
        source ./${TARGET_JENKINS_SCOPE}/.scope
        ./apl-wrapper.sh ansible/target-${TARGET_JENKINS_SCOPE}-jenkins.yml
        tunnel_port=$(perl -e 'print int(rand(999)) + 58000')
        ssh ${SSH_OPTS} -f -N -M -S ssh-control-socket -L ${tunnel_port}:127.0.0.1:${JENKINS_PORT} ${SSH_TARGET}
        export JENKINS_ADDR=http://127.0.0.1:${tunnel_port}
        export JENKINS_ADMIN_PASS="${TARGET_JENKINS_ADMIN_PASS}"
        JENKINS_ENV_VAR_NAME="JENKINS_SCOPE" \
          JENKINS_ENV_VAR_VALUE="${TARGET_JENKINS_SCOPE}" \
          ./jenkins-query.sh common/env-update.groovy
        ./jenkins-setup.sh
        JENKINS_BUILD_JOB=system-${TARGET_JENKINS_SCOPE}-job-seed JENKINS_ADDR=http://127.0.0.1:${tunnel_port} ./jenkins-query.sh ./common/jobs/build-simple-job.groovy
      '''
    }
    stage('cleanup') {
      cleanWs()
    }
  }
}