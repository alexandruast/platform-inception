#!/usr/bin/env bash
# Probe curls in jenkins-query.sh and jenkins-setup.sh (wait_for_restart) give up on a Jenkins that accepts a
# connection and never answers (what a request hits mid-restart). Fake Jenkins: python, in the e2e image.
# Run: bash .claude/tests/20261217-jenkins-probe-timeout.sh   (needs docker, image platform-inception-el10-test:20261217)
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

# static: every curl in jenkins-query.sh except the scriptText call is bounded; so is wait_for_restart's
unbounded="$(grep -n 'curl ' "${root}/jenkins-query.sh" | grep -v 'scriptText' | grep -vc -- '--max-time')"
[[ "${unbounded}" == 0 ]] && ok "jenkins-query.sh probe curls have --max-time" || bad "${unbounded} probe curls without --max-time"
grep -q -- '--max-time' <<<"$(sed -n '/^wait_for_restart() {/,/^}/p' "${root}/jenkins-setup.sh")" \
  && ok "wait_for_restart curl has --max-time" || bad "wait_for_restart curl unbounded"

# fake Jenkins on 18080: the first request of each run hangs; then /api/json answers 200, /scriptText "Result: true".
# mode=down: every /api/json hangs (wait_for_restart must treat that as "restarting").
server='import http.server,socketserver,sys,time,threading
mode=sys.argv[1]; seen={"n":0}; lock=threading.Lock()
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def reply(self,body):
        self.send_response(200); self.send_header("Content-Type","application/json"); self.end_headers(); self.wfile.write(body.encode())
    def do_GET(self):
        with lock: seen["n"]+=1; n=seen["n"]
        if mode=="down" or n==1: time.sleep(3600)
        self.reply("{\"useCrumbs\":false}")
    def do_POST(self):
        self.reply("Result: true")
class S(socketserver.ThreadingMixIn,http.server.HTTPServer): daemon_threads=True
S(("127.0.0.1",18080),H).serve_forever()'

run='set -u; mkdir -p /tmp/stub; printf "#!/bin/sh\ncat\n" > /tmp/stub/mo; printf "#!/bin/sh\ncat >/dev/null\necho false\n" > /tmp/stub/jq
chmod +x /tmp/stub/mo /tmp/stub/jq; export PATH=/tmp/stub:$PATH; cd /tmp
export JENKINS_ADDR=http://127.0.0.1:18080 JENKINS_ADMIN_USER=a JENKINS_ADMIN_PASS=b
python3 -c "$SERVER" up & sleep 1
s=$(date +%s); timeout 60 /repo/jenkins-query.sh /repo/common/is-online.groovy >/tmp/q.out 2>&1; rc=$?
echo "query rc=$rc secs=$(( $(date +%s) - s ))"; kill %1; wait 2>/dev/null
python3 -c "$SERVER" down & sleep 1
eval "$(sed -n "/^wait_for_restart() {/,/^}/p" /repo/jenkins-setup.sh)"
s=$(date +%s); out=$(timeout 40 bash -c "$(declare -f wait_for_restart); wait_for_restart" 2>&1); rc=$?
echo "restart rc=$rc secs=$(( $(date +%s) - s )) out=$out"; kill %1'

res="$(MSYS_NO_PATHCONV=1 docker run --rm -e SERVER="${server}" -v "${root}:/repo:ro" --entrypoint bash \
  platform-inception-el10-test:20261217 -c "${run}" 2>&1)"
q="$(grep '^query ' <<<"${res}")"; r="$(grep '^restart ' <<<"${res}")"
[[ "${q}" =~ rc=0\ secs=([0-9]+) && ${BASH_REMATCH[1]} -lt 40 ]] && ok "jenkins-query.sh recovers from a hung request (${q})" \
  || bad "jenkins-query.sh: ${q:-no result: $(head -c 200 <<<"${res}")}"
[[ "${r}" =~ rc=0\ secs=([0-9]+).*Jenkins\ is\ restarting && ${BASH_REMATCH[1]} -lt 30 ]] && ok "wait_for_restart treats a hung /api/json as restarting (${r})" \
  || bad "wait_for_restart: ${r:-no result: $(head -c 200 <<<"${res}")}"
exit "${fail}"
