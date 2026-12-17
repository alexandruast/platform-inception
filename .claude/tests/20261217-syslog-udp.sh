#!/usr/bin/env bash
# rsyslog forwards to fluent-bit over UDP 127.0.0.1:514; no unix socket left anywhere.
# live: on every running platform VM, no SELinux denial since rsyslog last started, fluent-bit listens on 514,
#       and a logger line reaches fluentd (sys-fluentd file output on node1/node2).
#       Denials in rsyslog's start second are skipped: the stopping process logs them.
#       Right after the switch, setroubleshootd's backlog can trip imjournal's rate limit (20000/600s) and drop the logger line.
# Run: bash .claude/tests/20261217-syslog-udp.sh [live]
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
rs="${root}/ansible/roles/rsyslog/files/rsyslog.d/99-forward.conf"
fb="${root}/ansible/roles/fluent-bit/files/fluent-bit.conf"
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

[[ "$(cat "${rs}")" == '*.* @127.0.0.1:514' ]] && ok "rsyslog forwards *.* to udp 127.0.0.1:514" || bad "99-forward.conf: $(head -1 "${rs}")"
input="$(sed -n '/^\[INPUT\]/,/^$/p' "${fb}")"
grep -qE '^ +Mode +udp$' <<<"${input}" && grep -qE '^ +Listen +127\.0\.0\.1$' <<<"${input}" && grep -qE '^ +Port +514$' <<<"${input}" \
  && ok "fluent-bit syslog input on udp 127.0.0.1:514" || bad "fluent-bit input: $(tr '\n' ' ' <<<"${input}")"
refs="$(grep -rln 'fluent-bit.sock\|omuxsock' "${root}/ansible" "${root}/extras" "${root}/builders" "${root}/services" 2>/dev/null)"
[[ -z "${refs}" ]] && ok "no fluent-bit.sock / omuxsock left" || bad "still referenced: ${refs}"

if [[ "${1:-}" == "live" ]]; then
  tag="pi-syslog-udp-$(date +%s)"
  vms="$("/c/Program Files/VMware/VMware Workstation/vmrun.exe" list | sed -n 's|.*\\machines\\\([^\\]*\)\\vmware_desktop.*|\1|p')"
  for m in ${vms}; do
    r="$(cd "${root}" && vagrant ssh "${m}" -c "since=\$(systemctl show rsyslog -p ActiveEnterTimestamp --value); \
      t=\$(date -d \"\$since\" +%s); n=\$(sudo awk -v t=\"\$t\" -F'[(.]' '/avc:  denied/ && \$2+0 > t' /var/log/audit/audit.log | wc -l); \
      l=\$(sudo ss -lunp | grep -c '127.0.0.1:514 .*fluent-bit'); logger -t ${tag} \$(hostname); echo \"avc=\$n listen=\$l\"" 2>/dev/null | tr -d '\r' | tail -1)"
    [[ "${r}" == "avc=0 listen=1" ]] && ok "${m}: no denials since rsyslog start, fluent-bit on 514" || bad "${m}: ${r}"
  done
  sleep 15
  got=""
  for n in node1 node2; do
    got+="$(cd "${root}" && vagrant ssh "${n}" -c "c=\$(sudo docker ps -q --filter name=sys-fluentd); [ -n \"\$c\" ] && sudo docker exec \$c sh -c 'grep -h ${tag} /fluentd/log/*.log' | grep -o '\"host\":\"[^\"]*\"' | sort -u" 2>/dev/null | tr -d '\r')"
  done
  for m in ${vms}; do
    grep -q "\"host\":\"${m}\"" <<<"${got}" && ok "${m}: logger line reached fluentd" || bad "${m}: logger line not in fluentd output"
  done
fi
exit "${fail}"
