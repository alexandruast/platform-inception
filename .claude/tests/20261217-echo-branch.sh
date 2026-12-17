#!/usr/bin/env bash
# be-java-echo scm_branch matches gs-rest-service's default branch; file keeps CRLF.
# Run: bash .claude/tests/20261217-echo-branch.sh   (needs network)
set -uo pipefail
f="$(cd "$(dirname "$0")/../../.." && pwd)/platform-conf/import/platform-conf/sandbox/services/be-java-echo.yml"
fail=0
url="$(tr -d '\r' < "${f}" | sed -n 's/^scm_url: *"\(.*\)"$/\1/p')"
branch="$(tr -d '\r' < "${f}" | sed -n 's/^scm_branch: *"\*\/\(.*\)"$/\1/p')"
head="$(git ls-remote --symref "${url}" HEAD | sed -n 's|^ref: refs/heads/\([^[:space:]]*\).*|\1|p')"
[[ -n "${head}" && "${branch}" == "${head}" ]] && echo "ok   scm_branch */${branch} = ${url} HEAD" \
  || { echo "FAIL scm_branch */${branch}, ${url} HEAD is '${head}'"; fail=1; }
[[ "$(grep -c $'\r$' "${f}")" -eq "$(wc -l < "${f}")" ]] && echo "ok   CRLF kept" || { echo "FAIL CRLF lost"; fail=1; }
exit "${fail}"
