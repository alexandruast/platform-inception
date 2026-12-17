#!/usr/bin/env bash
# nomad client config puts alloc_mounts_dir inside data_dir (writable by the nomad user).
# live: nomad is active on node1/node2 and both clients are ready in the platform cluster.
# Run: bash .claude/tests/20261217-nomad-alloc-mounts.sh [live]
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
t="${root}/ansible/roles/nomad/templates/nomad.hcl.j2"
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

block="$(sed -n '/^client {/,/^}/p' "${t}")"
grep -q 'alloc_mounts_dir = "{{service_data_dir}}/alloc_mounts"' <<<"${block}" \
  && ok "client block sets alloc_mounts_dir under service_data_dir" || bad "client block lacks alloc_mounts_dir"
[[ "$(grep -c 'alloc_mounts_dir' "${t}")" -eq 1 ]] && ok "only the client block sets it" || bad "alloc_mounts_dir count != 1"

if [[ "${1:-}" == "live" ]]; then
  for n in node1 node2; do
    s="$(cd "${root}" && vagrant ssh "${n}" -c 'systemctl is-active nomad; sudo grep -c alloc_mounts_dir /etc/nomad.d/service.hcl' 2>/dev/null | tr -d '\r' | tr '\n' ' ')"
    [[ "${s}" == "active 1 " ]] && ok "${n}: nomad active, config has alloc_mounts_dir" || bad "${n}: ${s}"
  done
  ready="$(curl -s -m 10 http://192.168.169.181:4646/v1/nodes | py -c 'import json,sys; print(sum(1 for n in json.load(sys.stdin) if n["Status"]=="ready"))' 2>&1)"
  [[ "${ready}" == 2 ]] && ok "2 nomad clients ready" || bad "ready clients: ${ready}"
fi
exit "${fail}"
