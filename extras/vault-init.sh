#!/usr/bin/env bash
set -eEuo pipefail
trap 'RC=$?; echo [error] exit code $RC running $BASH_COMMAND; exit $RC' ERR

# I am exposing a personal docker.io/loggly accounts here for demo purposes,
# saving your time and making the process more streamlined.
# PLEASE DO NOT ABUSE!
REGISTRY_CREDENTIALS='platformdemo:63hu8y1L7X3BBel8'
LOGGLY_CUSTOMER_TOKEN='fac82da1-9362-4ef3-a0e0-8869dee4a94a'
VAULT_SERVERS=( ${VAULT_SERVERS} )

seal_status() { # $1 = vault server, $2 = jq condition on its seal status
  curl -sf --connect-timeout 2 "$1/v1/sys/seal-status" | jq -e "$2" >/dev/null
}

vault_active() { # one of the servers is the active node
  for server in ${VAULT_SERVERS[*]}; do
    if curl -sf -o /dev/null --connect-timeout 2 "${server}/v1/sys/health"; then return 0; fi
  done
  return 1
}

wait_for() { # $1 = description, then a command that succeeds once the condition holds; polls up to 60s
  local what="$1"; shift
  for _ in $(seq 120); do
    if "$@"; then return 0; fi
    sleep 0.5
  done
  echo "[error] timed out waiting for ${what}"
  exit 1
}

vault_reset() {
  curl -Ssf -X DELETE ${CONSUL_HTTP_ADDR}/v1/kv/vault/?recurse >/dev/null
  # a vault that has read its keyring reports initialized until restarted: restart those on the wiped storage
  for server in ${VAULT_SERVERS[*]}; do
    if seal_status "${server}" '.initialized'; then
      host="${server#*://}"; host="${host%:*}"
      if [[ "${host}" == 127.0.0.1 ]]; then
        sudo systemctl restart vault
      else
        ssh -o LogLevel=error -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes \
          "vagrant@${host}" sudo systemctl restart vault
      fi
    fi
  done
  for server in ${VAULT_SERVERS[*]}; do
    wait_for "${server} on purged storage" seal_status "${server}" '.initialized == false'
  done
  echo "[info] vault data purged from consul"
  
  vault_init="$(curl -Ssf -X PUT \
    -d "{\"secret_shares\":1,\"secret_threshold\":1}" \
    ${VAULT_SERVERS[0]}/v1/sys/init)"
  for server in ${VAULT_SERVERS[*]}; do
    wait_for "${server} initialized" seal_status "${server}" '.initialized'
  done
  echo "[info] vault initialized"
  
  VAULT_ROOT_TOKEN="$(echo ${vault_init} | jq -re .root_token)"
  VAULT_UNSEAL_KEY="$(echo ${vault_init} | jq -re .keys[0])"
  
  # unseal all servers
  for server in ${VAULT_SERVERS[*]}; do
    curl -Ssf -X PUT \
      -d "{\"key\":\"${VAULT_UNSEAL_KEY}\"}" \
      "${server}/v1/sys/unseal" >/dev/null
  done
  
  for server in ${VAULT_SERVERS[*]}; do
    wait_for "${server} unsealed" seal_status "${server}" '.sealed == false'
  done
  wait_for "an active vault server" vault_active
  # VAULT_ADDR resolves through consul DNS, which lists vault once its health check passes
  wait_for "${VAULT_ADDR}" curl -sf -o /dev/null --connect-timeout 2 "${VAULT_ADDR}/v1/sys/health?standbyok=true"
  echo "[info] vault servers unsealed"
  
  # enable syslog backend
  curl -Ssf -X PUT \
    -H "X-Vault-Token:${VAULT_ROOT_TOKEN}" \
    -d "{\"type\":\"syslog\"}" \
    "${VAULT_ADDR}/v1/sys/audit/syslog"
  echo "[info] vault enabled syslog audit backend"
  
  # enable approle backend
  curl -Ssf -X POST \
    -H "X-Vault-Token:${VAULT_ROOT_TOKEN}" \
    -d "{\"type\":\"approle\"}" \
    "${VAULT_ADDR}/v1/sys/auth/approle"
  echo "[info] vault enabled approle backend"

  # enable kv v1 backend at secret/
  curl -Ssf -X POST \
    -H "X-Vault-Token:${VAULT_ROOT_TOKEN}" \
    -d "{\"type\":\"kv\",\"options\":{\"version\":\"1\"}}" \
    "${VAULT_ADDR}/v1/sys/mounts/secret"
  echo "[info] vault enabled kv backend"
  
  # importing policies
  for policy_name in admin operations jenkins; do
    policy_string=$(cat policies/vault/${policy_name}.json | jq -c . | sed 's/"/\\\"/g')
    curl -Ssf -X PUT \
      -H "X-Vault-Token:${VAULT_ROOT_TOKEN}" \
      -d "{\"policy\":\"${policy_string}\"}" \
      "${VAULT_ADDR}/v1/sys/policy/${policy_name}"
  done
  echo "[info] vault policies imported"
  
  # get admin token, to be used from now on
  VAULT_ADMIN_TOKEN="$(curl -Ssf -X POST \
    -H "X-Vault-Token:${VAULT_ROOT_TOKEN}" \
    -d "{\"policies\":[\"admin\"]}" \
    "${VAULT_ADDR}/v1/auth/token/create" \
    | jq -re .auth.client_token)"

  curl -Ssf -X PUT \
    -H "X-Vault-Token:${VAULT_ADMIN_TOKEN}" \
    -d "{\"secret_id_ttl\":\"5m\",\"token_ttl\":\"5m\",\"token_max_ttl\":\"10m\",\"policies\":[\"jenkins\"]}" \
    "${VAULT_ADDR}/v1/auth/approle/role/jenkins"

  echo "[info] vault approles defined"

  OPERATIONS_VAULT_TOKEN="$(curl -Ssf -X POST \
    -H "X-Vault-Token:${VAULT_ROOT_TOKEN}" \
    -d "{\"policies\":[\"operations\"],\"period\":\"96h\"}" \
    "${VAULT_ADDR}/v1/auth/token/create" \
    | jq -re .auth.client_token)"
  
  JENKINS_VAULT_TOKEN="$(curl -Ssf -X POST \
    -H "X-Vault-Token:${VAULT_ROOT_TOKEN}" \
    -d "{\"policies\":[\"jenkins\"],\"period\":\"96h\"}" \
    "${VAULT_ADDR}/v1/auth/token/create" \
    | jq -re .auth.client_token)"

  JENKINS_VAULT_ROLE_ID="$(curl -Ssf -X GET \
    -H "X-Vault-Token:${VAULT_ADMIN_TOKEN}" \
    "${VAULT_ADDR}/v1/auth/approle/role/jenkins/role-id" \
    | jq -re .data.role_id)"

  echo "[info] VAULT_ADMIN_TOKEN: ${VAULT_ADMIN_TOKEN}"
  echo "[info] OPERATIONS_VAULT_TOKEN: ${OPERATIONS_VAULT_TOKEN}"
  echo "[info] JENKINS_VAULT_TOKEN: ${JENKINS_VAULT_TOKEN}"
  echo "[info] JENKINS_VAULT_ROLE_ID: ${JENKINS_VAULT_ROLE_ID}"
  
  token_renew_seconds=$(curl -Ssf -X POST \
    -H "X-Vault-Token:${OPERATIONS_VAULT_TOKEN}" \
    -d "{\"increment\": \"96h\"}" \
    "${VAULT_ADDR}/v1/auth/token/renew-self" \
    | jq -re .auth.lease_duration)
  echo "[info] OPERATIONS_VAULT_TOKEN self renewal passed, seconds=${token_renew_seconds}"
  
  token_renew_seconds=$(curl -Ssf -X POST \
    -H "X-Vault-Token:${JENKINS_VAULT_TOKEN}" \
    -d "{\"increment\": \"96h\"}" \
    "${VAULT_ADDR}/v1/auth/token/renew-self" \
    | jq -re .auth.lease_duration)
  echo "[info] JENKINS_VAULT_TOKEN self renewal passed, seconds=${token_renew_seconds}"

  # generate secret-id for approle and wrap it (will transfer to app at deploy)
  approle_secid_unwrap_token="$(curl -Ssf -X POST \
    -H "X-Vault-Token:${JENKINS_VAULT_TOKEN}" \
    -H "X-Vault-Wrap-TTL:60" \
    "${VAULT_ADDR}/v1/auth/approle/role/jenkins/secret-id" \
    | jq -re .wrap_info.token)"
  
  # unwrap secret-id (on the application side)
  approle_vault_secret_id="$(curl -Ssf -X POST \
    -H "X-Vault-Token:${approle_secid_unwrap_token}" \
    "${VAULT_ADDR}/v1/sys/wrapping/unwrap" \
    | jq -re .data.secret_id)"
  
  # unwrapping a second time must fail, not using curl -f
  if curl -Ss -X POST \
    -H "X-Vault-Token:${approle_secid_unwrap_token}" \
    "${VAULT_ADDR}/v1/sys/wrapping/unwrap" \
    | jq -re .data.secret_id >/dev/null; then
    echo "[error] wrapped secret-id was unwrapped twice"
    exit 1
  fi
  
  # get approle token (on the application side)
  approle_token="$(curl -Ssf -X POST \
    -H "X-Vault-Token:${approle_vault_secret_id}" \
    -d "{\"role_id\":\"${JENKINS_VAULT_ROLE_ID}\",\"secret_id\":\"${approle_vault_secret_id}\"}" \
    "${VAULT_ADDR}/v1/auth/approle/login" \
    | jq -re .auth.client_token)"

  curl -Ssf -X PUT \
    -H "X-Vault-Token:${OPERATIONS_VAULT_TOKEN}" \
    -d "{\"value\":\"bar\"}" \
    "${VAULT_ADDR}/v1/secret/operations/foo"
  echo "[info] vault written operations/foo secret"
  
  # use approle token to read secret (on the application side)
  secret="$(curl -Ssf -X GET \
    -H "X-Vault-Token:${approle_token}" \
    "${VAULT_ADDR}/v1/secret/operations/foo" \
    | jq -re .data.value)"
  echo "[info] vault token wrap/unwrap tests passed, secret=$secret"
  
  # writing some first secrets, to save your time
  curl -Ssf -X PUT \
    -H "X-Vault-Token:${OPERATIONS_VAULT_TOKEN}" \
    -d "{\"value\":\"${REGISTRY_CREDENTIALS}\"}" \
    "${VAULT_ADDR}/v1/secret/operations/docker_registry"
  
  curl -Ssf -X PUT \
    -H "X-Vault-Token:${OPERATIONS_VAULT_TOKEN}" \
    -d "{\"value\":\"${LOGGLY_CUSTOMER_TOKEN}\"}" \
    "${VAULT_ADDR}/v1/secret/operations/loggly_customer_token"

  JENKINS_CREDENTIAL_ID="JENKINS_VAULT_TOKEN" \
    JENKINS_CREDENTIAL_DESCRIPTION="Vault Token" \
    JENKINS_CREDENTIAL_SECRET="${JENKINS_VAULT_TOKEN}" \
    ./jenkins-query.sh common/credential-update.groovy
}

VAULT_ADDR="$(curl -Ssf ${CONSUL_HTTP_ADDR}/v1/kv/platform/conf/global/vault_addr?raw)"

# Don't use jq -re or curl -f here, because if the result is false it will error out
vault_init="$(curl -Ss --connect-timeout 4 \
  "${VAULT_SERVERS[0]}/v1/sys/init" \
  | jq -r .initialized)"

vault_sealed="$(curl -Ss --connect-timeout 4 \
  "${VAULT_SERVERS[0]}/v1/sys/seal-status" \
  | jq -r .sealed)"

if [[ "${vault_init}" == "false" ]] || \
   [[ "${vault_sealed}" == "true" ]]; then
  vault_reset
fi
