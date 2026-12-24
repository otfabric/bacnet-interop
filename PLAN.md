# Plan

## Current state

v0.18.0 ([RELEASE.md](RELEASE.md#v0180)) moves bacnet-stack (all three
images), BACpypes3, BACnet4J and the base images to their newest releases.

Before it: v0.17.0 ([RELEASE.md](RELEASE.md#v0170)) added `bacnet-stack-sc`, the first
BACnet/SC peer: upstream bacnet-stack `apps/sc-hub` (a hub function)
and `apps/server` (a node) with libwebsockets 4.3.10, on TCP 4443 with the
consumer's certificates, and the fixture `topology-sc-v1` (container contract
1.2). The other images are unchanged.

Before it: [v0.16.1](https://github.com/otfabric/bacnet-interop/releases/tag/v0.16.1)
([RELEASE.md](RELEASE.md#v0161)): the adapter images retry their apt and
Maven downloads, and OT Fabric's own image (not in a release) builds against
go-bacnet v0.13.0. No image behaviour changed.

Before it: v0.16.0 added the licence texts of every upstream under
`/licenses/` in every image, the BACpypes3 wheel pinned by its sha256, each
release image smoke-tested on its architecture before it is pushed, a JSON
Schema for `adapters/inventory.yaml`, and tests that decode the Worldiety
device's answers with Worldiety's own client, and
v0.15.0 added the image of OT Fabric's own stack, go-bacnet (not
a reference, not in a release; [own/go-bacnet/README.md](own/go-bacnet/README.md)),
v0.14.0 the peers ulbios, legacy BACpypes and bacnet-js, v0.13.0 cB-Sigma and
v0.12.0 client mode (container contract 1.1). v0.17.0 has twelve images:
nine BACnet/IP peers, two routers and one BACnet/SC peer ([adapters/inventory.yaml](adapters/inventory.yaml)).
go-bacnet pins a release in `interop/bacnet-interop-pin.json`.

## Upstream versions

| Stack | Pinned | Newest stable upstream |
|---|---|---|
| bacnet-stack (device, router and BACnet/SC images) | 1.8.0 | 1.8.0 (2026-12-08) |
| libwebsockets (BACnet/SC image) | 4.3.10 | not evaluated (pinned to the v4.3-stable line upstream's BACnet/SC workflow builds) |
| BACpypes3 | 0.2.2 | 0.2.2 (2026-12-20) |
| legacy BACpypes | 0.19.0 | 0.19.0 |
| BACnet4J | 6.1.3 | 6.1.3 |
| Worldiety | `3cb2aa80` | the same commit (HEAD of `main`) |
| System.IO.BACnet | 4.0.0 | 4.0.0 (4.1.0 is a beta) |
| cB-Sigma bacnet (device role) | `v0.2.0` | `v0.2.0` (2026-10-12) |
| cB-Sigma bacnet-sim | `v0.1.0` | `v0.1.0` (2026-10-11) |
| ulbios/bacnet | `227d6227` | the same commit (HEAD; no tags) |
| @bacnet-js/client | 3.3.2 | 3.3.2 |

Every pin is at the newest stable upstream on 2026-12-24. What the last
moves changed (v0.18.0):

- **bacnet-stack 1.6.1 and 1.7.0 → 1.8.0.** Notification Class objects are no
  longer created by the stack (the adapter creates instances 0 and 1), and
  `apps/server` serves only files below `BACNET_FILE_ALLOWED_DIRS`.
- **BACpypes3 0.0.110 → 0.2.2.** It executes WritePropertyMultiple and has
  the audit and COV-multiple request classes. WriteGroup no longer works
  and an unknown object in WritePropertyMultiple gets no Error. The
  DeviceCommunicationControl defects are not fixed in it.
- **BACnet4J 6.1.1 → 6.1.3.** No visible behaviour change.

## Principles

- Keep peer pins deliberate and reproducible.
- Never patch an upstream stack. Expose what it does, and record what it does
  not do, instead of repairing it in the adapter.
- Say which behaviour is the stack's and which the adapter's
  ([PEER_SUPPORT.md](PEER_SUPPORT.md)).
- Add fixtures when go-bacnet adds or corrects client behaviour.
- A codec vector needs a second opinion ([fixtures/README.md](fixtures/README.md)).

## Next

- **BACnet/SC (v0.17.0):** the scenarios of `topology-sc-v1` run in the
  consumer (go-bacnet `interop/`); until a consumer test runs them, nothing
  in [PEER_SUPPORT.md](PEER_SUPPORT.md#bacnetsc) is claimed beyond the ready
  events of `scripts/sc-smoke.sh`. Direct connections are built into the
  upstream datalink but not enabled by the adapter, and the BACnet/SC
  properties of the Network Port object are not exercised.
- **cB-Sigma (v0.13.0):** client mode (contract 1.1) is not wired for it, and
  `make client-matrix` does not run the reference clients against its
  device; cB-Sigma's bacnet has a client that could serve. BACnet/IPv6 and
  BACnet/SC are out of scope for it.
- **System.IO.BACnet:** a global Who-Is to it through `bip-router` produces no
  I-Am (it works through `bacnet-stack-router`); not investigated. The
  linux/amd64 image was only partly exercised. CreateObject/DeleteObject,
  PrivateTransfer and the BBMD code of the package are not wired.
- **BACpypes3 0.2.2 regressions:** WriteGroup and the
  WritePropertyMultiple-Error for an unknown object
  ([adapters/bacpypes3/README.md](adapters/bacpypes3/README.md#upstream-defects)):
  restore the WriteGroup scenario and drop the known differences when upstream
  fixes them.
- **bacnet-stack record files:** a record read of the v4 record file returns
  one empty record; the seeding in `run_server.py` or upstream needs a look.
- **BACnet4J releases:** upstream stopped publishing to the Maven repository
  the pom and `scripts/latest-upstream.py` read ("publish only to GitHub
  Packages"), so the daily Upstream check will not see the next 6.x or 7.x.
  BACnet4J 7.0 (alpha today) adds the audit services and AuthRequest and
  would turn the audit codec evidence into a real service codec.
- **Upstream defects to watch:** BACpypes3 DeviceCommunicationControl never
  takes effect in 0.2.2 either; when it is fixed the adapter's `smap`
  alias goes and the "not enforced" test changes.
- **Worldiety BBMD and router:** not possible until upstream exposes a server
  path the adapter can configure without inventing forwarding. Upstream HEAD
  is the pinned commit.
- **Services no stack executes** (SubscribeCOVPropertyMultiple,
  COVNotificationMultiple, the audit services, VT sessions, AuthRequest):
  there is codec evidence for all but AuthRequest
  ([PEER_SUPPORT.md](PEER_SUPPORT.md)); a stack that really subscribes, logs
  or opens a session is still missing.
- **Client-driver mode** (contract 1.1, v0.12.0): images run their stack as a
  client against a device under test, for the go-bacnet server. Done:
  scenario and result-line schemas; `server-baseline-v1`,
  `server-services-v1`, `server-bbmd-v1` and `server-extended-v1`
  (segmentation, SubscribeCOVProperty(Multiple), GetAlarmSummary,
  GetEnrollmentSummary, text messages, ConfirmedPrivateTransfer); the
  `device-server-v1` fixture; client mode in six images (bacnet-stack,
  BACnet4J, BACpypes3, legacy BACpypes, ulbios, bacnet-js) and in the
  own-stack image; `make client-matrix` in CI. Next: client mode for
  sysiobacnet, worldiety and cbsigma, and their devices in
  `make client-matrix`, which today runs the reference clients only against
  the devices of the six client images
  ([docs/CLIENT_DRIVER_CONTRACT.md](docs/CLIENT_DRIVER_CONTRACT.md)).
- **Container contract 1.2:** `print-capabilities` and `schemaVersion` in
  every image, and the organisation exit codes, together (the maintainer's
  decision; [docs/CONTAINER_CONTRACT.md](docs/CONTAINER_CONTRACT.md)).
