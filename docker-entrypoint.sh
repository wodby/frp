#!/usr/bin/env bash

set -e

if [[ -n "${DEBUG}" ]]; then
  set -x
fi

_gotpl() {
    if [[ -f "/etc/gotpl/$1" ]]; then
        gotpl "/etc/gotpl/$1" > "$2"
    fi
}

if [[ -f /var/run/secrets/kubernetes.io/serviceaccount/token ]]; then
  export TOKEN=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token)
fi

# With only one of the two, FRPS would silently fall back to a certificate it
# generates at every start.
if [[ -n "${FRPS_TLS_CERT_FILE}" && -z "${FRPS_TLS_KEY_FILE}" ]] || [[ -z "${FRPS_TLS_CERT_FILE}" && -n "${FRPS_TLS_KEY_FILE}" ]]; then
  echo "FRPS_TLS_CERT_FILE and FRPS_TLS_KEY_FILE must be set together" >&2
  exit 1
fi

_gotpl "frps.toml.tmpl" "/etc/frps.toml"
_gotpl "frpc.toml.tmpl" "/etc/frpc.toml"

exec "$@"
