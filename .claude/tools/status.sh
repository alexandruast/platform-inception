#!/usr/bin/env bash
# Read-only status of the lab: running VMs, vagrant run, Jenkins, Nomad, Consul, sandbox routes, repos.
# Run: bash .claude/tools/status.sh   Raw output: .claude/scratch/status/
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="${root}/.claude/scratch/status"
mkdir -p "${out}"
rm -f "${out}"/*.sum
net=192.168.169
vmrun="/c/Program Files/VMware/VMware Workstation/vmrun.exe"

# py snippets read JSON from stdin and print one judged line
jenkins_py='import json,sys
d=json.load(sys.stdin); jobs=d.get("jobs",[])
run=[j["name"] for j in jobs if j.get("color","").endswith("_anime")]
bad=[j["name"] for j in jobs if (j.get("lastBuild") or {}).get("result") in ("FAILURE","ABORTED")]
done=sum(1 for j in jobs if (j.get("lastBuild") or {}).get("result")=="SUCCESS")
msg=("FAIL " if bad else "OK   ")+str(len(jobs))+" jobs, "+str(done)+" last ok"
if run: msg+=", running: "+" ".join(run)
if bad: msg+=", failed: "+" ".join(bad)
print(msg)'
nomad_py='import json,sys
jobs=json.load(sys.stdin); bad=[]
for j in jobs:
    s={k:sum(g.get(k,0) for g in j["JobSummary"]["Summary"].values()) for k in ("Running","Queued","Starting","Failed")}
    if j["Status"]!="running" or s["Running"]==0 or s["Queued"] or s["Starting"]: bad.append(j["ID"]+"("+j["Status"]+",run="+str(s["Running"])+")")
print(("WARN " if bad else "OK   ")+str(len(jobs))+" jobs"+(", not healthy: "+" ".join(bad) if bad else " running"))'
consul_py='import json,sys
c=json.load(sys.stdin); n=sorted({x["ServiceName"] or x["Name"] for x in c})
print(("WARN "+str(len(c))+" critical: "+" ".join(n)) if c else "OK   no critical checks")'

check_vms() {
  "${vmrun}" list > "${out}/vms.raw" 2>&1
  local names; names="$(sed -n 's|.*\\machines\\\([^\\]*\)\\vmware_desktop.*|\1|p' "${out}/vms.raw" | sort | tr '\n' ' ')"
  echo "vms        OK   running: ${names:-none}" > "${out}/1.sum"
}

check_run() {
  local f s
  f="$(ls -t "${root}"/.claude/scratch/vagrant-*.log 2>/dev/null | head -1)"
  [[ -f "${f}" ]] || { echo "run        --   no vagrant run log" > "${out}/2.sum"; return; }
  echo "run        log: $(basename "${f}")" > "${out}/2a.sum"
  if grep -q '^EXIT' "${f}"; then
    s="$(grep '^EXIT' "${f}" | tail -1 | cut -d' ' -f2)"
    echo "run        $([[ "${s}" == 0 ]] && echo 'OK  ' || echo 'FAIL') vagrant up finished, exit ${s}, $(grep '^ELAPSED' "${f}" | tail -1 | cut -d' ' -f2)" > "${out}/2.sum"
  else
    local age=$(( $(date +%s) - $(stat -c %Y "${f}") ))
    local step; step="$(grep -E 'waiting for .* job|Running provisioner|PLAY \[' "${f}" | tail -1 | sed 's/^ *//' | cut -c1-90)"
    local err; err="$(grep -cE '\[error\]|FAILURE' "${f}")"
    echo "run        $([[ ${age} -gt 900 ]] && echo 'WARN' || echo 'OK  ') vagrant up running, log idle ${age}s, at: ${step}$([[ ${err} -gt 0 ]] && echo ", ${err} error lines")" > "${out}/2.sum"
  fi
}

check_jenkins() { # name ip n
  local raw="${out}/jenkins-$1.raw"
  if curl -s -m 8 -u admin:welcome1 "http://$2:8080/api/json?tree=jobs\[name,color,lastBuild\[result\]\]" -o "${raw}"; then
    echo "jenkins-$1 $(py -c "${jenkins_py}" < "${raw}" 2>&1 | head -1)" > "${out}/$3.sum"
  else
    echo "jenkins-$1 --   unreachable ($2:8080)" > "${out}/$3.sum"
  fi
}

check_nomad() { # name ip n
  local raw="${out}/nomad-$1.raw"
  if curl -s -m 8 "http://$2:4646/v1/jobs" -o "${raw}"; then
    echo "nomad-$1   $(py -c "${nomad_py}" < "${raw}" 2>&1 | head -1)" > "${out}/$3.sum"
  else
    echo "nomad-$1   --   unreachable ($2:4646)" > "${out}/$3.sum"
  fi
}

check_consul() { # name ip n
  local raw="${out}/consul-$1.raw"
  if curl -s -m 8 "http://$2:8500/v1/health/state/critical" -o "${raw}"; then
    echo "consul-$1  $(py -c "${consul_py}" < "${raw}" 2>&1 | head -1)" > "${out}/$3.sum"
  else
    echo "consul-$1  --   unreachable ($2:8500)" > "${out}/$3.sum"
  fi
}

check_routes() { # sandbox Fabio routes
  local r line="" bad=0
  for r in "9999/echo/greeting" "9999/grafana/api/health" "9999/sonar/api/system/status" "8086/ping"; do
    local c; c="$(curl -s -m 8 -o /dev/null -w '%{http_code}' "http://${net}.170:${r}")"
    [[ "${c}" =~ ^20 ]] || bad=1
    line+=" ${r#*/}=${c}"
  done
  echo "routes-sb  $([[ ${bad} == 0 ]] && echo 'OK  ' || echo 'WARN')${line}" > "${out}/9.sum"
}

check_repos() {
  local r line="" warn=0
  for r in "${root}" "${root}/../platform-conf" "${root}/.claude/cache/yaml-to-consul"; do
    local d a; d="$(git -C "${r}" status --porcelain 2>/dev/null | wc -l)"
    a="$(git -C "${r}" rev-list --count '@{u}..HEAD' 2>/dev/null || echo '?')"
    [[ "${d}" -gt 0 || "${a}" != 0 ]] && warn=1
    line+=" $(basename "${r}"):${d} dirty/${a} unpushed"
  done
  echo "repos      $([[ ${warn} == 0 ]] && echo 'OK  ' || echo 'WARN')${line}" > "${out}/10.sum"
}

check_vms & check_run &
check_jenkins origin "${net}.171" 3 & check_jenkins factory "${net}.172" 4 & check_jenkins prod "${net}.173" 5 &
check_nomad platform "${net}.181" 7 & check_consul platform "${net}.181" 11 &
check_repos &
if grep -qF 'machines\sandbox\' <<<"$("${vmrun}" list 2>/dev/null)"; then
  check_jenkins sandbox "${net}.170" 6 & check_nomad sandbox "${net}.170" 8 & check_consul sandbox "${net}.170" 12 & check_routes &
else
  echo "sandbox    --   halted, its checks skipped" > "${out}/6.sum"
fi
wait
for n in 1 2a 2 3 4 5 6 7 8 11 12 9 10; do cat "${out}/${n}.sum" 2>/dev/null; done
