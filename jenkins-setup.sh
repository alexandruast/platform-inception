#!/usr/bin/env bash
set -eEuo pipefail
trap 'RC=$?; echo [error] exit code $RC running $BASH_COMMAND; exit $RC' ERR

readonly JENKINS_SCRIPT_RUN_WRAPPER='./jenkins-query.sh'

usage() {
  cat << EOF
    Usage: ${0##*/}
    Environment variables:
        JENKINS_ADDR
        JENKINS_ADMIN_USER
        JENKINS_ADMIN_PASS
EOF
}

if [[ $# -gt 0 ]];then usage;exit 1; fi

if [[ "$JENKINS_ADMIN_PASS" == "stdin" ]]; then
  read -esp "[info] stdin option on, enter Jenkins admin password: " JENKINS_ADMIN_PASS
  printf "\n"
fi

export JENKINS_ADDR
export JENKINS_ADMIN_USER
export JENKINS_ADMIN_PASS

# safe restart waits for running builds, then restarts: wait until Jenkins stops answering 200 (is-online.groovy,
# which runs next, waits until it is back)
wait_for_restart() {
  local deadline=$(( $(date +%s) + 900 ))
  while [[ "$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 10 --user "${JENKINS_ADMIN_USER}:${JENKINS_ADMIN_PASS}" \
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
