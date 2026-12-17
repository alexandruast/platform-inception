#!/usr/bin/env bash
# yaml-to-consul: requirements pinned; a plain BuildKit build of the final image runs the BUILDER tests.
# Run: bash .claude/tests/20261217-yaml-to-consul-build.sh   (needs docker)
set -uo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)/cache/yaml-to-consul"
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

if grep -qvE '^[A-Za-z0-9_.-]+==[0-9][0-9.]*$' "${repo}/requirements.txt"; then
  bad "unpinned requirement: $(grep -vE '==' "${repo}/requirements.txt" | head -1)"
else
  ok "requirements pinned"
fi

log="$(docker build --no-cache --progress=plain -t yaml-to-consul-test:final "${repo}" 2>&1)"
rc=$?
[[ ${rc} -eq 0 ]] && ok "final image builds" || bad "final image build failed: $(grep -m1 ERROR <<<"${log}")"
grep -qE 'Ran [0-9]+ tests?' <<<"${log}" && grep -qE '^#[0-9]+ [0-9.]+ OK$' <<<"${log}" \
  && ok "BUILDER tests ran in the default build" || bad "BUILDER tests did not run"

freeze="$(docker run --rm yaml-to-consul-test:final pip freeze 2>/dev/null)"
for p in $(tr -d '\r' < "${repo}/requirements.txt"); do
  grep -qx "${p}" <<<"${freeze}" && ok "image has ${p}" || bad "image lacks ${p}"
done

exit "${fail}"
