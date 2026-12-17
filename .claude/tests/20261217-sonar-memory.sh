#!/usr/bin/env bash
# sys-sonar7 conf: heap caps in service_env (valid JSON after the import's unescaping), hc grace, CRLF kept.
# live: sonar is UP through Fabio on the running sandbox and its Nomad alloc has no OOM kill.
# Run: bash .claude/tests/20261217-sonar-memory.sh [live]
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
f="${root}/../platform-conf/import/platform-conf/sandbox/services/sys-sonar7.yml"
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

env_json="$(tr -d '\r' < "${f}" | sed -n "s/^service_env: *'\(.*\)'$/\1/p" | sed 's/\\"/"/g')"
if py -c 'import json,sys; d={e["key"]:e["value"] for e in json.loads(sys.argv[1])}; assert d["SONAR_WEB_JAVAOPTS"].startswith("-Xmx384m"); assert d["SONAR_CE_JAVAOPTS"].startswith("-Xmx256m"); assert "-Xmx384m" in d["SONAR_SEARCH_JAVAOPTS"]' "${env_json}"; then
  ok "service_env caps web/ce/search heaps"
else
  bad "service_env missing or invalid: ${env_json:0:80}"
fi
conf="$(tr -d '\r' < "${f}")"
grep -qx 'service_memory:     2000' <<<"${conf}" && ok "service_memory 2000" || bad "service_memory changed"
grep -qx 'service_hc_grace: 300s' <<<"${conf}" && ok "service_hc_grace 300s" || bad "service_hc_grace missing"
[[ "$(tr -cd '\r' < "${f}" | wc -c)" -eq "$(tr -cd '\n' < "${f}" | wc -c)" ]] && ok "CRLF kept" || bad "CRLF lost"

if [[ "${1:-}" == "live" ]]; then
  st="$(curl -s -m 20 http://192.168.169.170:9999/sonar/api/system/status)"
  grep -q '"status":"UP"' <<<"${st}" && ok "sonar UP via fabio" || bad "sonar status: ${st:0:80}"
  ev="$(cd "${root}" && vagrant ssh sandbox -c 'a=$(nomad job allocs -t "{{range .}}{{if eq .ClientStatus \"running\"}}{{.ID}}{{end}}{{end}}" sys-sonar7); nomad alloc status "$a"' 2>&1)"
  grep -q "OOM Killed" <<<"${ev}" && bad "sonar alloc was OOM killed" || ok "no OOM kill in running sonar alloc"
fi
exit "${fail}"
