# vault-init.sh: a vault process that has read its keyring keeps reporting initialized after the storage is wiped
# (seen with Vault 2.2.2), so the reset of a sealed vault (e.g. after a reboot) failed; vault is restarted on the wiped storage.
# One-shot: the anchor is checked before anything is written.
# Run: py .claude/actions/20261217-vault-reset.py   Check: bash .claude/tests/20261217-vault-reset.sh
import pathlib, sys

P = pathlib.Path(__file__).resolve().parents[2] / "extras/vault-init.sh"
old = '''  curl -Ssf -X DELETE ${CONSUL_HTTP_ADDR}/v1/kv/vault/?recurse >/dev/null
  wait_for "vault data purged" seal_status "${VAULT_SERVERS[0]}" '.initialized == false'
'''
new = '''  curl -Ssf -X DELETE ${CONSUL_HTTP_ADDR}/v1/kv/vault/?recurse >/dev/null
  # a vault that has read its keyring reports initialized until restarted: restart those on the wiped storage
  for server in ${VAULT_SERVERS[*]}; do
    if seal_status "${server}" '.initialized'; then
      host="${server#*://}"; host="${host%:*}"
      if [[ "${host}" == 127.0.0.1 ]]; then
        sudo systemctl restart vault
      else
        ssh -o LogLevel=error -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes \\
          "vagrant@${host}" sudo systemctl restart vault
      fi
    fi
  done
  for server in ${VAULT_SERVERS[*]}; do
    wait_for "${server} on purged storage" seal_status "${server}" '.initialized == false'
  done
'''
text = P.read_bytes().decode("utf-8")
if text.count(old) != 1:
    sys.exit(f"[action] nothing written: expected 1 x {old[:60]!r}, found {text.count(old)}")
with open(P, "w", encoding="utf-8", newline="") as f:
    f.write(text.replace(old, new))
print("[action] extras/vault-init.sh edited")
