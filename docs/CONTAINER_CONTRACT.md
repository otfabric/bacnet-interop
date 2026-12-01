# Container contract

Contract version **1.2** (`contract_version` in [versions.yaml](../versions.yaml)). It records what every image does today. 1.2 adds the BACnet/SC image (below); everything in 1.1 is unchanged. 1.1 added client mode to the bacnet-stack, BACnet4J and BACpypes3 images ([CLIENT_DRIVER_CONTRACT.md](CLIENT_DRIVER_CONTRACT.md)); everything in 1.0 is unchanged. Assertions about a library live in the consumer (go-bacnet `interop/`), not here.

## Images

`ghcr.io/otfabric/bacnet-interop-<name>`, one per entry of [adapters/inventory.yaml](../adapters/inventory.yaml), listening on UDP 47808 (`EXPOSE 47808/udp`). A container runs one device or router, or, for an image with client mode started with `client` as its first argument, one client run ([CLIENT_DRIVER_CONTRACT.md](CLIENT_DRIVER_CONTRACT.md)). Environment variables per image are in `adapters/<name>/README.md`.

The BACnet/SC image `bacnet-interop-bacnet-stack-sc` (1.2) listens on TCP 4443 instead (`EXPOSE 4443/tcp`, secure WebSocket). Its first argument is the role, `hub` or `device`; the consumer mounts its certificates (`ca.pem`, `cert.pem`, `key.pem`) read-only at `/certs`, and a `device` needs `BACNET_SC_PRIMARY_HUB_URI`. Without a role, or without the hub URI or a certificate file, it exits 2 ([adapters/bacnet-stack-sc/README.md](../adapters/bacnet-stack-sc/README.md)).

`ghcr.io/otfabric/bacnet-interop-otfabric` (adapter name `otfabric`) is OT Fabric's own stack, go-bacnet, under the same contract. It is not in the inventory, a release or `manifest.json`, its tags are go-bacnet versions, and its ready line has `"independent_engine": false` ([own/go-bacnet/README.md](../own/go-bacnet/README.md)). `scripts/smoke-test.sh` and `scripts/client-matrix.py` take an image that is not in the inventory through `ADAPTER_IMAGE_<adapter>`.

## Output

Every image writes JSON Lines to stdout. The first line is the ready event, written once the BACnet/IP socket is bound (for the BACnet/SC image: once the hub listens, or once the device's hub connection is up):

```json
{"event":"ready","adapter":"bacnet-stack","version":"0.17.0","fixture":"device-baseline-v2","address":"0.0.0.0:47808","peer_version":"bacnet-stack-1.6.1"}
```

`version` is the adapter release (a commit for a local build), `peer_version` the upstream stack. The two routers add `networks` and `addresses`; `cbsigma` adds `role` (`device` or `sim`, `CBSIGMA_ROLE`). `bacnet-stack-sc` adds `role` (`hub` or `device`), `device_instance`, `libwebsockets_version`, and `hub` (the URI) in place of `address` for a device. The legacy BACpypes image (`bacpypes`, not BACpypes3) has client mode as well, under the same contract 1.1. Some adapters then write `{"event":"operation","adapter":…,"operation":…,"result":…}` lines for requests that have no observable reply. Diagnostics go to stderr.

## Fixtures

Fixtures are listed in [fixtures/manifest.json](../fixtures/manifest.json) and validated against [fixtures/schema/fixture.schema.json](../fixtures/schema/fixture.schema.json) by `make validate-fixtures`.

## Capabilities

[adapters/inventory.yaml](../adapters/inventory.yaml) states per peer and capability: `native`, `adapter-shim`, `unsupported` or `topology-aid` (`client_capabilities`: the first three). Its schema is [schemas/capabilities-v1.schema.json](../schemas/capabilities-v1.schema.json); `make validate-fixtures` validates the file against it and fails on an unknown key, role or cell value. [PEER_SUPPORT.md](../PEER_SUPPORT.md) has the observed behaviour. The images do not report their capabilities themselves (no `print-capabilities` command, no `schemaVersion` in the ready line); only the own-stack image has `print-capabilities` ([own/go-bacnet/README.md](../own/go-bacnet/README.md)).

## Exit codes

Not specified. The organisation exit codes (`otfabric/engineering` `standards/interoperability.md`) apply when this contract gets its next minor version.

## Pinning

A consumer pins images by digest from the release's `manifest.json` (go-bacnet: `interop/bacnet-interop-pin.json`).
