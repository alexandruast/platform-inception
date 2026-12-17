#!/usr/bin/env bash
# Checks .claude/actions/20261217-vm-memory.py: VM memory per host, Jenkins VMs above their heap + measured overhead,
# README RAM requirements above the VM totals. Run from Git Bash: bash .claude/tests/20261217-vm-memory.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$(git -C "$HERE" rev-parse --show-toplevel)" && pwd)"
fail() { printf '[FAIL] %s\n' "$*"; exit 1; }
cd "$ROOT"

memory() { awk -v h="$1" '$0 ~ ":hostname => \""h"\"" {f=1} f && /:memory =>/ {gsub(/[^0-9]/, ""); print; exit}' Vagrantfile; }
declare -A want=([origin]=1536 [factory]=3072 [prod]=1536 [server1]=1024 [server2]=1024 [node1]=2048 [node2]=2048 [sandbox]=6000 [workstation]=4000)
for h in "${!want[@]}"; do [[ "$(memory "$h")" == "${want[$h]}" ]] || fail "$h memory $(memory "$h"), expected ${want[$h]}"; done

# measured (2026-12-17): Jenkins non-heap ~150, consul ~110, OS ~250, ansible/dnf while provisioning ~300
for s in origin factory prod; do
  xmx="$(sed -n 's/.*-Xmx\([0-9]*\)m.*/\1/p' $s/.scope)"
  (( $(memory "$s") >= xmx + 810 )) || fail "$s: $(memory "$s") MB < -Xmx${xmx}m + 810"
done

full=0; for h in origin factory prod server1 server2 node1 node2; do full=$(( full + $(memory "$h") )); done
readme_full="$(sed -n 's/^\* \([0-9]*\)GB RAM to run full platform.*/\1/p' README.md)"
readme_sandbox="$(sed -n 's/^\* \([0-9]*\)GB RAM to run sandbox.*/\1/p' README.md)"
(( readme_full * 1024 >= full + 2048 )) || fail "README full platform ${readme_full}GB < VMs ${full} MB + 2 GB host"
(( readme_sandbox * 1024 >= $(memory sandbox) + 2048 )) || fail "README sandbox ${readme_sandbox}GB < VM + 2 GB host"
printf '[test] vm-memory PASS\n'
