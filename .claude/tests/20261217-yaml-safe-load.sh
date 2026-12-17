#!/usr/bin/env bash
# yaml-to-consul: builds the Dockerfile's BUILDER stage (unit tests + kvstore.py import into a consul dev agent),
# then parses the repo's sample YAML with the final image.
# Run: bash .claude/tests/20261217-yaml-safe-load.sh   (needs docker)
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
repo="${here}/cache/yaml-to-consul"
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

grep -q 'yaml\.safe_load(' "${repo}/kvstore.py" && ! grep -qE 'yaml\.load\(' "${repo}/kvstore.py" \
  && ok "kvstore.py uses yaml.safe_load" || bad "kvstore.py still uses yaml.load"

if docker build -q --no-cache --target BUILDER -t yaml-to-consul-test:builder "${repo}" >/dev/null; then
  ok "BUILDER stage (tests + import) passes"
else
  bad "BUILDER stage failed"
fi

docker build -q -t yaml-to-consul-test:final "${repo}" >/dev/null
out="$(docker run --rm -v "${repo}/config:/config:ro" -v "${repo}/import:/import:ro" \
  yaml-to-consul-test:final 2>&1 || true)"
if grep -q "Loader" <<<"${out}"; then
  bad "final image: $(grep -m1 Loader <<<"${out}")"
elif grep -q "localhost', port=8500" <<<"${out}" && ! grep -q "parse_yaml" <<<"${out}"; then
  ok "final image parses YAML (stops at consul: no agent)"
else
  bad "final image: unexpected output: $(head -1 <<<"${out}")"
fi

exit "${fail}"
