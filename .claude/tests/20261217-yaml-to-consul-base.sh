#!/usr/bin/env bash
# yaml-to-consul: both stages on python:3.15-alpine; BUILDER tests against the platform's consul version.
# Run: bash .claude/tests/20261217-yaml-to-consul-base.sh   (needs docker)
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
repo="${root}/.claude/cache/yaml-to-consul"
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

[[ "$(grep -c '^FROM python:3.15-alpine' "${repo}/Dockerfile")" -eq 2 ]] && ok "both stages python:3.15-alpine" \
  || bad "FROM lines: $(grep '^FROM' "${repo}/Dockerfile" | tr '\n' ' ')"
want="$(sed -n 's/^service_version: *\([0-9.]*\).*/\1/p' "${root}/ansible/roles/consul/vars/main.yml")"
have="$(grep -oE 'consul/[0-9.]+/consul_[0-9.]+_linux' "${repo}/Dockerfile" | sed 's|consul/\([0-9.]*\)/.*|\1|')"
[[ -n "${want}" && "${have}" == "${want}" ]] && ok "test consul ${have} = platform consul" || bad "test consul '${have}', platform '${want}'"

log="$(docker build --no-cache --progress=plain -t yaml-to-consul-test:final "${repo}" 2>&1)" \
  && ok "image builds" || bad "image build failed: $(grep -m1 ERROR <<<"${log}")"
grep -qE 'Ran [0-9]+ tests?' <<<"${log}" && grep -qE '^#[0-9]+ [0-9.]+ OK$' <<<"${log}" \
  && ok "BUILDER tests + import against consul ${have} pass" || bad "BUILDER tests did not pass"
v="$(docker run --rm yaml-to-consul-test:final python -V 2>&1)"
[[ "${v}" == "Python 3.15."* ]] && ok "image runs ${v}" || bad "image python: ${v}"

exit "${fail}"
