#!/usr/bin/env bash

# Runs FRPS and FRPC against each other to check that a client with a trust
# source accepts only a server whose certificate it can verify, and that
# frpc-ready follows the tunnel state.

set -euo pipefail

image="${1:?image is required}"

id="frp-tls-test-$$"
network="$id"
certs=$(mktemp -d)
containers=()

cleanup() {
  if (( ${#containers[@]} )); then
    docker rm -f "${containers[@]}" >/dev/null 2>&1 || true
  fi
  docker network rm "$network" >/dev/null 2>&1 || true
  rm -rf "$certs"
}
trap cleanup EXIT

openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Test CA" \
  -addext "basicConstraints=critical,CA:TRUE" \
  -keyout "$certs/ca.key" -out "$certs/ca.crt" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=frps.test" \
  -keyout "$certs/tls.key" -out "$certs/tls.csr" 2>/dev/null
printf 'subjectAltName=DNS:frps.test\n' >"$certs/ext"
openssl x509 -req -in "$certs/tls.csr" -CA "$certs/ca.crt" -CAkey "$certs/ca.key" -CAcreateserial \
  -days 2 -extfile "$certs/ext" -out "$certs/tls.crt" 2>/dev/null
chmod 644 "$certs"/*

docker network create "$network" >/dev/null

# frps.test serves the certificate above and also answers as alias.test, a
# name the certificate does not cover. other.test generates its own.
containers+=("$id-frps" "$id-frps-other")
docker run -d --name "$id-frps" --network "$network" --network-alias frps.test --network-alias alias.test \
  -v "$certs/tls.crt:/tls/tls.crt:ro" -v "$certs/tls.key:/tls/tls.key:ro" \
  -e FRPS_AUTH_TOKEN=test-token -e FRPS_TLS_FORCE=true \
  -e FRPS_TLS_CERT_FILE=/tls/tls.crt -e FRPS_TLS_KEY_FILE=/tls/tls.key \
  "$image" >/dev/null
docker run -d --name "$id-frps-other" --network "$network" --network-alias other.test \
  -e FRPS_AUTH_TOKEN=test-token -e FRPS_TLS_FORCE=true \
  "$image" >/dev/null

# start_client <name> <server> [docker run options...]
start_client() {
  local name="$id-$1" server="$2"
  shift 2
  containers+=("$name")
  docker run -d --name "$name" --network "$network" \
    -v "$certs/ca.crt:/tls/ca.crt:ro" \
    -e FRPC_SERVER_ADDR="$server" -e FRPC_SERVER_PORT=7000 \
    -e FRPC_AUTH_METHOD=token -e FRPC_AUTH_TOKEN=test-token \
    -e FRPC_NAME="$name" -e FRPC_LOCAL_PORT=8001 -e FRPC_CUSTOM_DOMAIN="$name.example.com" \
    -e FRPC_WEB_SERVER_PORT=7400 \
    "$@" "$image" frpc -c /etc/frpc.toml >/dev/null
}

# ready <name>: waits up to 15 seconds for frpc-ready to succeed.
ready() {
  local name="$id-$1"
  for _ in $(seq 1 15); do
    if docker exec "$name" frpc-ready >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  return 1
}

expect_ready() {
  if ! ready "$1"; then
    echo "$2" >&2
    docker logs "$id-$1" >&2 || true
    exit 1
  fi
}

# expect_refused <name> <message>: the client must report a certificate
# failure, stay not ready and keep running.
expect_refused() {
  local name="$id-$1"
  for _ in $(seq 1 15); do
    if docker logs "$name" 2>&1 | grep -Fq 'failed to verify certificate'; then
      break
    fi
    sleep 1
  done
  if ! docker logs "$name" 2>&1 | grep -Fq 'failed to verify certificate'; then
    echo "$2: no certificate failure reported" >&2
    docker logs "$name" >&2 || true
    exit 1
  fi
  if docker exec "$name" frpc-ready >/dev/null 2>&1; then
    echo "$2: frpc-ready succeeded" >&2
    exit 1
  fi
  if [[ "$(docker inspect -f '{{.State.Running}}' "$name")" != "true" ]]; then
    echo "$2: the client exited instead of retrying" >&2
    exit 1
  fi
}

verify=(-e FRPC_TLS_TRUSTED_CA_FILE=/tls/ca.crt)

start_client trusted frps.test "${verify[@]}"
start_client refused other.test "${verify[@]}"
start_client wrong-name alias.test "${verify[@]}"
start_client server-name alias.test "${verify[@]}" -e FRPC_TLS_SERVER_NAME=frps.test
start_client system-ca frps.test -e FRPC_TLS_USE_SYSTEM_CA=true
start_client both frps.test "${verify[@]}" -e FRPC_TLS_USE_SYSTEM_CA=true
start_client default other.test

expect_ready trusted "a client that trusts the CA did not connect"
expect_refused refused "a client that trusts the CA accepted another certificate"
expect_refused wrong-name "a client accepted a certificate for another name"
expect_ready server-name "FRPC_TLS_SERVER_NAME was not used for verification"
expect_refused system-ca "a client using only system CAs accepted a private CA"
expect_ready both "a client with a CA file and system CAs did not connect"
# Without a trust source the certificate is not checked.
expect_ready default "a client without a trust source did not connect"
