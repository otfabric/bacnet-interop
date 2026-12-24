# bacnet-stack BACnet/SC peer

Upstream [bacnet-stack](https://github.com/bacnet-stack/bacnet-stack) 1.8.0
built for the BACnet Secure Connect datalink (ASHRAE 135 Annex AB,
`BACDL=bsc`), unpatched, linked with
[libwebsockets](https://github.com/warmcat/libwebsockets) v4.3.10. It is an
independent BACnet/SC hub and node for the SC tests of
[`go-bacnet/interop`](https://github.com/otfabric/go-bacnet).

This image pins bacnet-stack 1.8.0 (`2b3179b`), like the BACnet/IP images.
libwebsockets is on the v4.3-stable line that upstream's BACnet/SC workflow
(`.github/workflows/bsc-tests-linux.yml` at the pin) builds against.

`go-bacnet` must never link against bacnet-stack or libwebsockets. Both run
only in this image, under their upstream licences
([THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)).

## Roles

The first argument picks the upstream app.

| Role | Upstream app | What it does | Ready when |
|---|---|---|---|
| `hub [instance]` | `apps/sc-hub` (`bacschub`) | A hub function on TCP `BACNET_SC_PORT` (4443), any path, subprotocol `hub.bsc.bacnet.org` | the port listens |
| `device [instance]` | `apps/server` (`bacserv`) | A device (Object_Name `SimpleServer`) whose hub connector connects to `BACNET_SC_PRIMARY_HUB_URI` | its hub connector reports a connection |

Default device instances: 4194001 (hub), 4194002 (device). Without a role,
or with `device` and no `BACNET_SC_PRIMARY_HUB_URI`, the image exits 2.

## Certificates

The consumer issues them per run and mounts them read-only at `/certs`
(`BACNET_SC_CERTS`):

| File | Content |
|---|---|
| `ca.pem` | The issuer certificate (one CA) |
| `cert.pem` | The operational certificate, signed directly by `ca.pem` |
| `key.pem` | Its private key |

The image ships no certificate and removes `BACNET_SC_SELFSIGNED_ENABLED`,
so the upstream's certificate checks run as they do by default. The files
must be readable by uid 10001.

## Environment

`BACNET_SC_PORT` (default 4443), `BACNET_SC_CERTS` (default `/certs`),
`BACNET_SC_PRIMARY_HUB_URI` (device, required, for example
`wss://hub:4443/`), `BACNET_SC_FAILOVER_HUB_URI` (device, defaults to the
primary). Every other `BACNET_SC_*` variable of upstream
`src/bacnet/datalink/dlenv.c` is passed through. The entrypoint sets the
certificate file variables, `BACNET_SC_HUB_FUNCTION_BINDING` (hub) and
`BACNET_DATALINK_DEBUG=7` (device; the upstream then writes when its hub
connection is up). Diagnostics go to stderr.

## What it does (observed)

- The upstream refuses absolute certificate paths, and since 1.8.0 a path
  outside the directories of `BACNET_FILE_ALLOWED_DIRS`
  (`src/bacnet/basic/sys/filename.c`). The app runs in the parent of the
  certificate directory, with that directory as the only one allowed.
- The device checks the host name of the hub it connects to: the hub's
  certificate names the host of the URI as a subjectAltName, or the device
  never connects.
- The upstream's WebSocket client offers ALPN as one protocol entry,
  `"h2;http/1.1"`. A hub that negotiates ALPN refuses it in the TLS
  handshake.
- The device's start-up (`dlenv_init`) blocks until the hub connection is
  up.

## Readiness

One JSON line on stdout:

```json
{"event":"ready","adapter":"bacnet-stack-sc","version":"0.18.0","fixture":"topology-sc-v1","role":"hub","peer_version":"bacnet-stack-1.8.0","libwebsockets_version":"v4.3.10","address":"0.0.0.0:4443","device_instance":4194001}
{"event":"ready","adapter":"bacnet-stack-sc","version":"0.18.0","fixture":"topology-sc-v1","role":"device","peer_version":"bacnet-stack-1.8.0","libwebsockets_version":"v4.3.10","hub":"wss://hub:4443/","device_instance":4194002}
```

## Run

```bash
make build-bacnet-stack-sc
docker network create scnet
docker run -d --name hub --network scnet --network-alias hub \
  -v "$PWD/certs/hub:/certs:ro" bacnet-interop-bacnet-stack-sc:local hub
docker run -d --name device --network scnet \
  -e BACNET_SC_PRIMARY_HUB_URI=wss://hub:4443/ \
  -v "$PWD/certs/device:/certs:ro" bacnet-interop-bacnet-stack-sc:local device
```

`scripts/sc-smoke.sh` does this with a throwaway PKI (openssl, P-256) and
checks both ready events and the licence texts. The scenarios a consumer runs
are in [`fixtures/topology/topology-sc-v1.json`](../../fixtures/topology/topology-sc-v1.json).

## Layout

| Path | Purpose |
|---|---|
| `Dockerfile` | Builds libwebsockets (`LWS_MAX_SMP=32`) and upstream `apps/sc-hub` and `apps/server` with `BACDL=bsc` at the pinned SHAs; minimal runtime |
| `run_sc.py` | Sets the upstream's environment, starts the app in the parent of `/certs`, emits `event=ready` |
| `entrypoint.sh` | `exec python3 run_sc.py` |

## Image

```text
bacnet-interop-bacnet-stack-sc:local
ghcr.io/otfabric/bacnet-interop-bacnet-stack-sc:<version>
```

Built by `make build-bacnet-stack-sc` / `make build`
(`BACNET_STACK_SC_IMAGE`). `make smoke` runs `scripts/sc-smoke.sh` against it.
