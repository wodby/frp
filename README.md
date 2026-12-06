# frp docker container images

[![Build Status](https://github.com/wodby/frp/workflows/Build%20docker%20image/badge.svg)](https://github.com/wodby/frp/actions)
[![Docker Pulls](https://img.shields.io/docker/pulls/wodby/frp.svg)](https://hub.docker.com/r/wodby/frp)
[![Docker Stars](https://img.shields.io/docker/stars/wodby/frp.svg)](https://hub.docker.com/r/wodby/frp)

## Image revisions

Use image revision tags such as `wodby/frp:0.72-rN` to select a Wodby image revision.
Major and minor tags use the repository release number, starting at `r0`. Full-version tags such as
`wodby/frp:0.72.0-r0` start at `r0` for each exact upstream version.
Every published versioned revision tag has a matching annotated Git tag pointing to its release commit.
Existing tags remain available after support for their major or minor version ends.
See [release tags](https://github.com/wodby/frp/tags) for available revisions and the [image revision policy](https://github.com/wodby/images#image-revisions) for upgrade guidance.
Previously published image tags remain available.

## Supported tags and respective `Dockerfile` links

- [`latest` (*Dockerfile*)](https://github.com/wodby/frp/tree/master/Dockerfile)

All images are built for `linux/amd64` and `linux/arm64`.

## FRP server

The image contains both `frpc` and `frps`. It starts `frps` by default and
renders `/etc/frps.toml` from environment variables before startup.

| Variable | Default | Purpose |
| --- | --- | --- |
| `FRPS_BIND_PORT` | `7000` | FRPC control port |
| `FRPS_VHOST_HTTP_PORT` | `8080` | HTTP virtual-host proxy port |
| `FRPS_WEB_SERVER_ADDR` | `127.0.0.1` | Dashboard listen address |
| `FRPS_WEB_SERVER_PORT` | `7500` | Dashboard port |
| `FRPS_WEB_SERVER_USER` | empty | Dashboard Basic Auth username |
| `FRPS_WEB_SERVER_PASSWORD` | empty | Dashboard Basic Auth password |
| `FRPS_AUTH_METHOD` | `token` | Client authentication method |
| `FRPS_AUTH_TOKEN` | empty | Shared FRPC authentication token |
| `FRPS_AUTH_ADDITIONAL_SCOPES` | empty | JSON array of additional token-auth scopes |
| `FRPS_TLS_FORCE` | `false` | Require TLS for client control connections |
| `FRPS_TLS_CERT_FILE` | empty | Path of the TLS certificate FRPS presents to clients. Set together with `FRPS_TLS_KEY_FILE` |
| `FRPS_TLS_KEY_FILE` | empty | Path of the private key of that certificate |
| `FRPS_LOG_LEVEL` | `info` | FRPS log level |
| `FRPS_PLUGIN_ADDR` | empty | Address of an HTTP server plugin, `host:port` or `https://host:port`. Enables the plugin when set |
| `FRPS_PLUGIN_PATH` | `/` | Request path of the plugin |
| `FRPS_PLUGIN_OPS` | `["Login","NewProxy"]` | JSON array of the operations sent to the plugin |
| `FRPS_PLUGIN_NAME` | `plugin` | Plugin name shown in FRPS logs |
| `FRPS_PLUGIN_TLS_VERIFY` | empty | Set to `true` to verify the plugin's TLS certificate |

Set both dashboard credentials when listening on a non-loopback address. The
Wodby FRPS chart enables TLS for control connections and supplies generated,
stable credentials for token authentication and the dashboard.

Without `FRPS_TLS_CERT_FILE` and `FRPS_TLS_KEY_FILE`, FRPS generates a new
certificate at every start. Connections are encrypted, but clients have nothing
to verify the server against. Mount a certificate and its key and set both
variables so clients can verify it; the container refuses to start with only
one of them. FRPS reads the files at startup, so restart it after replacing
them.

## FRP client

When FRPC uses OIDC, set `FRPC_AUTH_ADDITIONAL_SCOPES` to a JSON array to
authenticate the same additional connection types required by FRPS. For
example, `["HeartBeats","NewWorkConns"]` authenticates heartbeat and work
connections as well as the initial control connection.

### Server certificate verification

FRPC always encrypts the control connection. It verifies the server
certificate when it is given a trust source:

| Variable | Default | Purpose |
| --- | --- | --- |
| `FRPC_TLS_TRUSTED_CA_FILE` | empty | Path of a PEM file with the CA certificates the server certificate must chain to |
| `FRPC_TLS_USE_SYSTEM_CA` | empty | Set to `true` to accept server certificates issued by the image's system CAs |
| `FRPC_TLS_SERVER_NAME` | `FRPC_SERVER_ADDR` | Name the server certificate must be valid for |

With both a CA file and the system CAs, a certificate from either is accepted.
A client that cannot verify the server does not exit. It logs the failure and
keeps retrying, so use the readiness check below to tell whether the tunnel is
up.

### Readiness check

`frpc-ready` exits with 0 only when the server has accepted every configured
route, which makes it suitable as a container readiness probe. It reads FRPC's
admin API, so set `FRPC_WEB_SERVER_PORT` to enable that API:

| Variable | Default | Purpose |
| --- | --- | --- |
| `FRPC_WEB_SERVER_PORT` | empty | Port of the FRPC admin API. Enables the API when set |
| `FRPC_WEB_SERVER_ADDR` | `127.0.0.1` | Listen address of the admin API |
| `FRPC_READY_TIMEOUT` | `3` | Seconds `frpc-ready` waits for the admin API |

The admin API has no authentication and can change the client's
configuration, so keep it on the loopback address.

### Terminal route

Setting `FRPC_SHELL_LOCATION`, `FRPC_SHELL_HTTP_USER` and
`FRPC_SHELL_HTTP_PASSWORD` adds a second HTTP route that forwards to
`kube-token-proxy` on `127.0.0.1:${FRPC_SHELL_LOCAL_PORT:-8002}`. The route is
not created unless all three are set, because without Basic Auth it would put
the Kubernetes API on the internet.

`kube-token-proxy` holds no credentials. It takes a Kubernetes token from the
`X-Wodby-Kube-Token` header, sends it to the API as a bearer token, and forwards
only pod exec requests.

| Variable | Default | Purpose |
| --- | --- | --- |
| `KUBE_TOKEN_PROXY_PREFIX` | required | Path prefix of the route, removed before forwarding |
| `KUBE_TOKEN_PROXY_LISTEN` | `127.0.0.1:8002` | Listen address |
| `KUBE_TOKEN_PROXY_API` | `https://kubernetes.default.svc` | Kubernetes API URL |
| `KUBE_TOKEN_PROXY_CA_FILE` | service account `ca.crt` | Cluster CA certificate |
