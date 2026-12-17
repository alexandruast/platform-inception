#!/usr/bin/env bash
# origin-always.sh prints Fabio URLs from the Consul catalog, not at server1; the fabio job enables the read-only UI
# (actions 20261217-fabio-urls.py, 20261217-fabio-ui.py).
# live: runs that loop on origin against the running platform; every printed Fabio UI URL serves /routes.
# Run: bash .claude/tests/20261217-fabio-urls.sh [live]
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
f="${root}/extras/origin-always.sh"
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

grep -q 'Fabio .*${server1_ip}' "${f}" && bad "Fabio URL still printed at server1" || ok "no Fabio URL at server1"
grep -q 'v1/catalog/service/fabio' "${f}" && ok "Fabio address read from the Consul catalog" || bad "no catalog lookup"
bash -n "${f}" && ok "bash -n" || bad "syntax error"
grep -qE '^ +FABIO_ui_access = "ro"$' "${root}/services/sys-fabio/nomad-job.hcl.j2" \
  && ok "fabio job sets ui.access ro" || bad "fabio job leaves ui.access at Fabio 1.8's default (no)"

if [[ "${1:-}" == "live" ]]; then
  loop="$(sed -n '/^for fabio_ip in/,/^done$/p' "${f}")"
  out="$(cd "${root}" && vagrant ssh origin -c "server1_ip=192.168.169.181; ${loop}" 2>/dev/null | tr -d '\r')"
  urls="$(grep -o 'http://[0-9.]*:9998' <<<"${out}")"
  [[ -n "${urls}" ]] || bad "loop printed no Fabio UI URL: ${out:0:120}"
  for u in ${urls}; do
    c="$(curl -s -m 8 -o /dev/null -w '%{http_code}' "${u}/routes")"
    [[ "${c}" == 200 ]] && ok "${u}/routes answers 200" || bad "${u}/routes: ${c}"
  done
fi
exit "${fail}"
