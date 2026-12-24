# bacnet-interop Releases

## How a release is made

1. Write the notes of the version below, and set `adapter_version` in
   `adapters/inventory.yaml` and the version in the documents to it, in the
   same change. `make validate-fixtures` (and CI) fails when RELEASE.md has no
   notes for `adapter_version`.
2. Push `main`. Then run the `Release` workflow on `main` from the Actions
   tab and pick the bump (`patch` by default, `minor` or `major`) that gives
   `vX.Y.Z`, or tag **that commit** `vX.Y.Z` and push the tag. Do not
   amend or rebase `main` afterwards: v0.8.0 and v0.9.0 were tagged on commits
   that were later rewritten, so their tags are not on `main`.
3. The release workflow refuses a tag that is not on `main`, whose version
   differs from `adapters/inventory.yaml` or that has no notes here. It then
   validates the fixtures, builds every adapter natively on an amd64 and an
   arm64 runner, smoke-tests each image there (`scripts/smoke-test.sh`),
   pushes the tested image to GHCR as `<image>:X.Y.Z-<arch>`, joins them into
   the multi-arch `<image>:X.Y.Z` (and `X.Y`, `X`) tags, and creates the
   GitHub release with `manifest.json` (fixture schema, upstream pins and
   digests) and `checksums.txt`. It stops before the release when an adapter
   of `adapters/inventory.yaml` has no image digest.
4. Update the pin in the consuming repository from that manifest.

The notes are the body of the GitHub release, followed by the image digests
and the pin snippet: everything after the heading `## vX.Y.Z` up to the next
line that is exactly `---` (`scripts/release-notes.sh vX.Y.Z` prints it).
This is the format of every otfabric repository and the rule of the shared
release workflow, so: one section per version, newest first, each ending with
a `---` line, and no `---` line inside a section.

Tags are immutable. A fix is a new version.

---

## v0.18.0

**Date:** 2026-12-24
**Previous release:** v0.17.0

Every upstream pin at its newest release: bacnet-stack 1.8.0, BACpypes3 0.2.2 and BACnet4J 6.1.3. The container contract, the fixtures and the scenarios are unchanged.

### Changed

- **bacnet-stack 1.6.1 (device, router) and 1.7.0 (BACnet/SC) to 1.8.0** (`2b3179b`); the three images share one pin again.
  - The stack no longer creates Notification Class objects by itself: the device adapter creates instances 0 and 1, as before.
  - BACnet/SC: `apps/server` serves only files below `BACNET_FILE_ALLOWED_DIRS`, so `run_sc.py` starts the app in the parent of the certificate directory and allows that directory. The mounts are unchanged.
- **BACpypes3 0.0.110 to 0.2.2** (wheel by sha256). Visible differences:
  - WritePropertyMultiple is executed by the stack instead of the adapter, and a failure is answered with a WritePropertyMultiple-Error that names the first failed write (it was a plain Error), except for an unknown object (below).
  - A request the stack cannot decode is answered with Reject invalid-tag, and an unknown service choice with Reject unrecognized-service; 0.0.110 did not answer either. A malformed or tokenless AuthRequest therefore gets a Reject.
  - The client decodes the ChangeList-Error, the Error of SubscribeCOVProperty and the empty GetAlarmSummary and GetEnrollmentSummary ACKs, and sends SubscribeCOVPropertyMultiple (a cancellation stays `unsupported`). These scenarios were `known-difference` or `unsupported`.
  - The audit services use the stack's own request classes instead of frames declared by the adapter.
- **BACnet4J 6.1.1 to 6.1.3.** No visible difference.
- The base images (Debian, Temurin, .NET, Go, Python) are pinned to their current digests.
- `scripts/client-matrix.py`: the known difference `wpm.unknown-object-second` with the BACpypes3 device is now the Abort above.

### Upstream defects in BACpypes3 0.2.2

Not corrected in the adapter ([adapters/bacpypes3/README.md](adapters/bacpypes3/README.md#upstream-defects)):

- WriteGroup: the group channel value has the wrong tags. The device drops a conforming request, so no `write-group` operation line appears, and the client reports `wg.group1` as `unsupported`. Both worked with 0.0.110.
- WritePropertyMultiple of an unknown object: the client gets Abort application-exceeded-reply-time instead of an Error (0.17.0 answered a plain Error).

Consumers that expect a WriteGroup receipt, an Error for that WritePropertyMultiple, or silence for a malformed AuthRequest from the BACpypes3 image have to change those expectations when they move their pin.

---

## v0.17.0

**Date:** 2026-12-01
**Previous release:** v0.16.1

The first BACnet/SC (Annex AB) peer: upstream bacnet-stack 1.7.0 as a hub function and as a node, in a new image. The BACnet/IP images, their pins and fixtures are unchanged, and so is their behaviour.

### Added

- **`bacnet-interop-bacnet-stack-sc`** ([adapters/bacnet-stack-sc/README.md](adapters/bacnet-stack-sc/README.md)): bacnet-stack 1.7.0 (`03acade`) `apps/sc-hub` and `apps/server` built unpatched with `BACDL=bsc`, linked with libwebsockets v4.3.10 (`2288cf2`, `LWS_MAX_SMP=32`). The role is the first argument: `hub` listens on TCP 4443; `device` connects to `BACNET_SC_PRIMARY_HUB_URI`. The consumer's certificates are mounted at `/certs`; the image ships none and never enables the upstream's self-signed mode. The ready event follows the listening port (hub) or the upstream's report of its hub connection (device).
- [`fixtures/topology/topology-sc-v1.json`](fixtures/topology/topology-sc-v1.json): the certificate layout, the roles and three consumer scenarios (a consumer node on the image's hub, the image's device on a consumer hub, TLS refusals).
- `scripts/sc-smoke.sh`, run by `make smoke` and the release workflow on each architecture: issues a throwaway P-256 PKI, starts the hub and a device connected to it, and checks the ready events, the usage error (exit 2) and the licence texts.
- `licenses/libwebsockets/` and the libwebsockets entry of `versions.yaml` and THIRD_PARTY_NOTICES.md.

### Changed

- Container contract 1.2 ([docs/CONTAINER_CONTRACT.md](docs/CONTAINER_CONTRACT.md)): the BACnet/SC image listens on TCP 4443 and its ready event has `role`, `device_instance`, `libwebsockets_version` and, for a device, `hub`. Everything in 1.1 is unchanged.
- `schemas/capabilities-v1.schema.json` accepts the role `hub`; `adapters/inventory.yaml` lists the image with the capabilities `sc_hub_function`, `sc_hub_connector`, `sc_mutual_tls`, `sc_direct_connect` and `sc_network_port_object`.
- [PEER_SUPPORT.md](PEER_SUPPORT.md#bacnetsc) lists the BACnet/SC capabilities as not exercised until a consumer test runs against the image.
- The version in the documents and `adapters/inventory.yaml` is 0.17.0.

---

## v0.16.1

**Date:** 2026-11-30
**Previous release:** v0.16.0

A build and dependency release. The adapter code, the upstream pins, the fixtures, the scenario files, the expected differences and the container contract (1.1) are unchanged, and so is the behaviour of the images.

### Changed

- **Image builds retry their downloads** (#24): `adapters/apt.conf`, copied before every `apt-get` in the adapter images, sets `Acquire::Retries 5` and a 30 s timeout on a stalled connection (was 120 s); the BACnet4J build retries each Maven Central download (5 attempts). The dissector workflow installs tshark with the same options, retries the install three times and runs on ubuntu-24.04: tshark 4.6.4 of Ubuntu 26.04 reports the valid `service-you-are` vector as malformed, while 4.2.2 and 4.6.9 decode it.
- **own/go-bacnet** (`bacnet-interop-otfabric`, not part of a release): go.mod requires go-bacnet v0.13.0 (was v0.10.0), the version the Own stack workflow builds as the latest release; the adapter's sources are unchanged and vet and test against it. go-bacnet v0.13.0 (engineering policy 1.7) adds decision points and security facts the image does not set, so its device still answers every client; a hook or object that ends its goroutine no longer stops a request worker, DeviceCommunicationControl and ReinitializeDevice passwords (`BACNET_DCC_PASSWORD`) are compared as SHA-256 digests in constant time, and the client's handlers run guarded. The image's PrivateTransfer hook returns no error, so `cpt.vendor999` is still acknowledged (v0.13.0 changes only the answer to a hook that fails).
- The version in the documents and `adapters/inventory.yaml` is 0.16.1.

---

## v0.16.0

**Date:** 2026-11-16
**Previous release:** v0.15.0

Licence texts in every image, the BACpypes3 wheel pinned by its hash, a release that smoke-tests each image on its own architecture before it is pushed, and a schema for the adapter inventory. The device and client behaviour of the images, the upstream pins, the fixtures, the scenario files and the container contract (1.1) are unchanged.

### Added

- Licence texts under `/licenses/` in every image: the upstream texts under `/licenses/<component>/` (from the new [`licenses/`](licenses/) directory, or copied from the linked Go modules for `worldiety`), this repository's licence under `/licenses/bacnet-interop/` and THIRD_PARTY_NOTICES.md. [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) says where the corresponding source of the GPL images (bacnet-stack, bacnet-stack-router, BACnet4J) is. `scripts/smoke-test.sh` checks the texts in each image (`files.licence-texts`); `scripts/check-versions.py` fails when a Dockerfile copies none or `license_texts` in `versions.yaml` names no text.
- [`schemas/capabilities-v1.schema.json`](schemas/capabilities-v1.schema.json), the schema of `adapters/inventory.yaml`. `make validate-fixtures` validates the inventory against it and fails on an unknown key, role or cell value; the file is read by a reader of its YAML subset that refuses what it does not parse.
- `adapters/worldiety/internal/service/loopback_test.go`: the Worldiety device's answers to ReadProperty, ReadPropertyMultiple, WriteProperty, WritePropertyMultiple (with its Error) and ReadRange, served over loopback UDP and decoded with Worldiety's own client and tag decoders. The image build runs it, with `go vet`.
- `versions.yaml`: `license_texts` per implementation; `wheel_sha256` and `upstream_commit` for BACpypes3; `base_images.python_slim`.

### Changed

- BACpypes3 0.0.110 is installed by its wheel's sha256 (`pip --require-hashes --no-deps --only-binary=:all:`), as legacy BACpypes is; the build fails when `requirements.txt` and `BACPYPES3_VERSION` disagree. The version and the wheel are the same. `scripts/check-versions.py` requires the hash; `scripts/latest-upstream.py bacpypes3` prints the latest wheel's sha256 and `make candidate-bacpypes3` takes it as `CANDIDATE_SHA`.
- Release: each image is built natively on amd64 and arm64, smoke-tested there with `scripts/smoke-test.sh` (a summary per adapter and architecture in the run) and only then pushed as `<image>:X.Y.Z-<arch>`.
- CI: the image that validates `reports/results.json` is pinned by digest, and jsonschema is installed at exactly 4.26.0 from `requirements-dev.txt` (also used by `make validate-fixtures`). `scripts/check-versions.py` also checks the digests used in the workflows.
- [docs/CLIENT_DRIVER_CONTRACT.md](docs/CLIENT_DRIVER_CONTRACT.md), "Exit codes", states what the client drivers do: exit 0 with a result line for every scenario, also when the stack cannot start (every scenario `infra-error`); 2 for a usage error or an unreadable scenario file; 1 from BACnet4J when it has no IPv4 interface or cannot start. The text said that a driver that could not run exits non-zero. No driver changed; a test of the own-stack image pins the behaviour.
- SECURITY.md, BLOCKERS.md and PLAN.md describe the current images (cB-Sigma, ulbios and bacnet-js in the lists; the Worldiety build stage is pinned by digest).

### Fixed

- `manifest.json` could list a peer with `"digest": null` when its Dockerfile was missing, and the release went ahead. `scripts/release-manifest.py` now writes the manifest and stops the release when an adapter of `adapters/inventory.yaml` has no image or no digest.
- `reports/results.json` recorded the own implementation (`otfabric`) with version `unknown`. `scripts/smoke-test.sh` records the version and revision the image reports (`print-capabilities`), and `scripts/write-results.py` uses them; the implementation stays `independent: false`.

### Unchanged

- The device and client behaviour of every image, the upstream pins, the fixtures, the device fixtures, the scenario files and the container contract (1.1).
- The reference images have no `print-capabilities` command and no `schemaVersion` in the ready line, and the exit codes stay as they are: these wait for container contract 1.2.

---

## v0.15.0

**Date:** 2026-11-09
**Previous release:** v0.14.0

An image of OT Fabric's own stack, go-bacnet, that other stacks can test against. It is not a reference and not part of this release. The fixtures, the scenario files, the container contract (1.1) and the behaviour of the reference images are unchanged.

### Added

- **`ghcr.io/otfabric/bacnet-interop-otfabric`** (adapter name `otfabric`): go-bacnet behind the container and client-driver contracts. It has a device (device-baseline-v1, -v2, -v4, -v5, -v6, -v9, device-server-v1), BBMD mode (`BACNET_BBMD=1`) and client mode with every scenario file. It declares `independentEngine: false`, so a result against it is at most Tested. It is built by hand from the latest go-bacnet release with the manual **Own stack (go-bacnet)** workflow, and tagged with go-bacnet versions and `latest`. No harness release and no `manifest.json` contains it, and neither repository pins the other (otfabric/engineering ADR-0012; [own/go-bacnet/README.md](own/go-bacnet/README.md)).
- `scripts/smoke-test.sh` smoke-tests every image given as `ADAPTER_IMAGE_<adapter>`. `scripts/client-matrix.py` adds those images as clients and devices. With `--gate <adapter>`, every pair with that adapter gates; `--extra-differences` names the expected differences of those pairs.
- CI: the job *No reference to a library under test* fails when anything under `adapters/`, `fixtures/`, `schemas/`, `scripts/` or the `Makefile` names a library under test. Comments in the adapters that named one were reworded.

### Fixed

- `scripts/write-results.py` recorded every implementation as `independent: true`. An implementation under `own_implementations` in `versions.yaml` is now recorded as `independent: false`.

### Unchanged

- The fixtures, the device fixtures, the scenario files, the container contract (1.1) and the reference images; they are rebuilt from the same pins.

---

## v0.14.0

**Date:** 2026-11-08
**Previous release:** v0.13.0

Three new peers, each with a device and a client mode: ulbios/bacnet, legacy BACpypes and @bacnet-js/client. With them six images have client mode under container contract 1.1. The fixtures, the scenario files and the other images are unchanged.

### Added

- **New peer `ulbios`** (`ghcr.io/otfabric/bacnet-interop-ulbios`): [ulbios/bacnet](https://github.com/ulbios/bacnet) (Go, MIT), pinned by commit `227d62272ce9` (pseudo-version `v0.0.0-20230910233229-227d62272ce9`; upstream has no tags). A small codec library: Who-Is, I-Am, ReadProperty, WriteProperty and their answers, with no Reject or Abort encoder. The device has an adapter object model and reports each request it cannot answer as an `unanswered` operation line; client mode sends Who-Is, ReadProperty and WriteProperty, and every other scenario is `unsupported`. The transaction timer and retries are adapter code ([PEER_SUPPORT.md](PEER_SUPPORT.md#ulbios-ulbios), [adapters/ulbios/README.md](adapters/ulbios/README.md)).
- **New peer `bacpypes`** (`ghcr.io/otfabric/bacnet-interop-bacpypes`): legacy BACpypes 0.19.0 (PyPI `bacpypes`, MIT; the asyncore predecessor of BACpypes3, not BACpypes3), the wheel hash-pinned, on Python 3.11 from the Debian bookworm base image. Device with the upstream services (RP, RPM, WP, Who-Has, COV, SubscribeCOVProperty, files, DCC, segmentation both ways) and BBMD mode (`BACNET_BBMD=1`); WritePropertyMultiple, ReadRange, ReinitializeDevice and the messaging services are adapter shims. Client mode runs every scenario file except SubscribeCOVPropertyMultiple, including foreign-device registration and the BVLC tables ([PEER_SUPPORT.md](PEER_SUPPORT.md#legacy-bacpypes-bacpypes), [adapters/bacpypes/README.md](adapters/bacpypes/README.md)).
- **New peer `bacnet-js`** (`ghcr.io/otfabric/bacnet-interop-bacnet-js`): [@bacnet-js/client](https://github.com/bacnet-js/client) 3.3.2 (TypeScript on Node.js 24.22.2, MIT; the maintained successor of node-bacnet and bacstack), pinned with its four runtime dependencies in `package-lock.json`. Upstream supplies BVLC, NPDU, APDU, the request decoders and the answer encoders; the device's object model and service procedures are adapter code. Client mode uses upstream's `BACnetClient`; requests it has no method for are built with its encoders ([PEER_SUPPORT.md](PEER_SUPPORT.md#bacnet-js-bacnet-js), [adapters/bacnet-js/README.md](adapters/bacnet-js/README.md)).
- `make build-ulbios`, `build-bacpypes`, `build-bacnet-js`; the three images in `make smoke`, CI, the release (`manifest.json`, every peer `"independent": true`), the Upstream check and `make candidate-*`. `scripts/check-versions.py` cross-checks the ulbios commit (go.mod and the Dockerfile ARG), the legacy BACpypes version (requirements.txt and the ARG) and the @bacnet-js/client version (package.json, package-lock.json and the ARG).
- `make client-matrix` runs the three new clients and devices. bacnet-stack stays the gate device; `EXPECTED_DIFFERENCES` in `scripts/client-matrix.py` lists the scenarios each new pair answers differently, each with the recorded reason ([PEER_SUPPORT.md](PEER_SUPPORT.md#clients-against-the-device-images)).
- The `ulbios` and `bacnet-js` images carry the licence texts of what they link or install under `/licenses/`; the `bacpypes` image keeps the wheel's `LICENSE` ([THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)).

### Known differences

Recorded peer behaviour a consumer must allow for ([PEER_SUPPORT.md](PEER_SUPPORT.md#known-peer-behaviour), [Client mode](PEER_SUPPORT.md#client-mode)):

- ulbios does not answer what it cannot decode (property identifiers above 255, array indexes, CharacterString, NULL, RPM, WPM, Who-Has, segmentation) where the standard has a Reject or Abort, encodes Unsigned in two octets, and does not recognise a request with segmented-response-accepted set (the adapter clears the bit unless `ULBIOS_KEEP_SA=1`).
- Legacy BACpypes rejects a value of the wrong datatype with Reject invalid-tag, sends segments of Max APDU octets of service data plus the 5-octet header (1481 for 1476), answers FDT remaining time TTL + 5 and every Write-BDT with NAK 0x0010, and enforces DCC disable.
- bacnet-js encodes a GetAlarmSummary ACK with context tags where clause 13.10.2 has application tags, does not answer GetEnrollmentSummary with the event-state filter normal and ConfirmedTextMessage, cannot send a segmented answer, decodes a WritePropertyMultiple-Error with the plain Error decoder and the day of a BACnetDateTime from the weekday.

### Unchanged

- The fixtures, the device fixtures, the scenario files and the container contract (1.1); the other images.

---

## v0.13.0

**Date:** 2026-11-06
**Previous release:** v0.12.0

### Added

- **New peer `cbsigma`** (`ghcr.io/otfabric/bacnet-interop-cbsigma`): cB-Sigma's Apache-2.0 Go modules, pinned by tag in `adapters/cbsigma/go.mod` — [bacnet](https://github.com/cB-Sigma/bacnet) `v0.2.0` (its `device` package, the default role) and [bacnet-sim](https://github.com/cB-Sigma/bacnet-sim) `v0.1.0` (`CBSIGMA_ROLE=sim`). The device role serves the fixture with a Device object, object-list and names; the simulator adds ReadRange on the seeded Trend Log, GetAlarmSummary/GetEventInformation/AcknowledgeAlarm (`CBSIGMA_EVENTS=1`), BBMD mode with foreign-device registration (`BACNET_BBMD=1`, `CBSIGMA_FD_NAK=1`) and switches that drop or stall a segment of a segmented answer or reject RPM, WPM or ReadRange by sequence number. Both roles segment answers (`CBSIGMA_MAX_APDU`, `CBSIGMA_WINDOW`) and reassemble segmented requests. Independent of go-bacnet (`independent_engine: true`). What was run against it and what it does not do: [PEER_SUPPORT.md](PEER_SUPPORT.md#cb-sigma-cbsigma) and [adapters/cbsigma/README.md](adapters/cbsigma/README.md).
- The `cbsigma` image carries the LICENSE and NOTICE of every linked Go module under `/licenses/`.
- `manifest.json` marks every peer `"independent": true`.
- Upstream check and `make candidate-cbsigma` / `candidate-cbsigma-sim` for the two cB-Sigma modules; `scripts/check-versions.py` fails when the Dockerfile ARGs disagree with `adapters/cbsigma/go.mod`.

### Not in scope

- BACnet/IPv6 and BACnet/SC: cB-Sigma's bacnet has both, but go-bacnet is a BACnet/IP (IPv4) client, so the image serves BACnet/IP only. This is a scope decision, not an upstream limitation.

### Unchanged

- The other images, the fixtures and the device fixtures and the container contract (1.1); `cbsigma` adds `role` to its ready event and has no client mode.

---

## v0.12.0

**Date:** 2026-11-06
**Previous release:** v0.11.3

Container contract 1.1: the bacnet-stack, BACnet4J and BACpypes3 images get a client mode, so a BACnet server can be tested by independent clients ([docs/CLIENT_DRIVER_CONTRACT.md](docs/CLIENT_DRIVER_CONTRACT.md)). Device mode, the fixtures of 1.0 and every other image are unchanged.

### Added

- Client mode: `client --target HOST:PORT --device N --scenarios FILE` runs a scenario file against a device under test and writes one `client-result-line-v1` JSON line per scenario. Options `--broadcast`, `--bbmd` and `--fd-ttl` (foreign-device registration); env `BACNET_CLIENT_TIMEOUT_MS` and `BACNET_CLIENT_RETRIES`.
  - bacnet-stack 1.6.1: the upstream command-line tools, unmodified; built without segmentation.
  - BACnet4J 6.1.1: upstream `LocalDevice` and `RemoteDevice` requests (`ClientDriver.java`).
  - BACpypes3 0.0.110: the upstream `Application` (`client_driver.py`).
- Scenario files `server-baseline-v1` (discovery, ReadProperty, ReadPropertyMultiple, WriteProperty, WritePropertyMultiple and their errors), `server-services-v1` (COV, ReadRange, DeviceCommunicationControl, ReinitializeDevice, files, lists, object creation and deletion, alarms, time synchronization, private transfer, WriteGroup), `server-bbmd-v1` (foreign-device registration, BDT, FDT) and `server-extended-v1` (segmented requests and replies, SubscribeCOVProperty and SubscribeCOVPropertyMultiple, GetAlarmSummary, GetEnrollmentSummary, text messages, ConfirmedPrivateTransfer), with their JSON Schemas.
- Device fixture `device-server-v1` for a server under test (Notification Class with a recipient, Trend Log, stream and record files, creatable and deletable objects).
- `client_capabilities` per image in `adapters/inventory.yaml`.
- `make client-matrix` (in CI): every client image against the bacnet-stack device passes `server-baseline-v1`; the other device pairs are reported ([PEER_SUPPORT.md](PEER_SUPPORT.md#clients-against-the-device-images)).

### Known differences

The client behaviour of each stack that a consumer must allow for is in [PEER_SUPPORT.md](PEER_SUPPORT.md#client-mode): `bacrle` prints nothing for a RemoveListElement acknowledgement; BACnet4J decodes SubscribeCOVPropertyMultiple-Error as a CHOICE; BACpypes3 cannot decode a ChangeList-Error, an Error of SubscribeCOVProperty or an empty GetAlarmSummary or GetEnrollmentSummary ACK, has no SubscribeCOVPropertyMultiple, and sends segments 6 octets longer than the device's Max APDU.

---

## v0.11.3

**Date:** 2026-11-01
**Previous release:** v0.11.1

### Changed

- The `Release` workflow can be run by hand from the Actions tab with a patch, minor or major bump. The adapters, the container contract and the fixtures do not change. No v0.11.2 was published: its run failed on the version check and the tag has no release.

---

## v0.11.1

**Date:** 2026-10-31
**Previous release:** v0.10.0

The tag v0.11.0 exists but was never released: the release workflow rejected it because `adapters/inventory.yaml` still said 0.10.0. Tags are immutable, so this release takes the next number.

### Added

- Adds `results.json` in the interop-result-v1 format.
- Policy 1.2: build output in `bin/` and `release/`, and shared CI at v3.3.0.

---

## v0.10.0

**Date:** 2026-10-10

## Summary

A fifth peer (System.IO.BACnet), a native bacnet-stack router, the large
device model, DeviceCommunicationControl on BACpypes3 and BACnet4J, corrected
codec vectors and a Wireshark check for them. Every upstream pin is at the
newest stable release.

## Changes

- **New peer `sysiobacnet`:** System.IO.BACnet 4.0.0 (C#), a fifth stack of
  independent lineage.
- **New image `bacnet-stack-router`:** upstream bacnet-stack `apps/router`,
  so routed scenarios can run through a real stack's router.
- **bacnet-stack:** upstream 1.6.0 → 1.6.1 (it now refuses a file request
  with the access method the file does not have, instead of executing it);
  fixture `device-baseline-v9` (large object model); up to 64 Analog Value
  and 64 Binary Value objects per fixture; the Trend Log is frozen at
  upstream's seed, which makes ReadRange by sequence number and by time
  assertable.
- **BACpypes3:** upstream 0.0.106 → 0.0.110; DeviceCommunicationControl wired
  in (upstream mixin); `BACNET_DCC_PASSWORD`; the device now has a subnet
  broadcast address and answers a broadcast Who-Is; a GetEnrollmentSummary
  handler on the stack's own request and ACK types.
- **BACnet4J:** upstream 6.1.0 → 6.1.1; `BACNET_DCC_PASSWORD`; a
  deterministic 36-record Trend Log, which makes ReadRange by sequence number
  and by time assertable; `BACNET_EMIT_COV_MULTIPLE=1` emits
  COVNotificationMultiple with the stack's own encoder.
- **Worldiety adapter:** the same 36-record Trend Log; ReadRange by sequence
  number and by time; two adapter defects fixed (Record_Count was served
  under the wrong property, and its WritePropertyMultiple-Error nested the
  property reference one level too deep).
- **Codec evidence for services no stack executes:** with `BACNET_EMIT_AUDIT=1`
  bacnet-stack and BACpypes3 send audit notifications from their own
  encoders; BACpypes3 decodes AuditLogQuery, SubscribeCOVPropertyMultiple and
  the VT requests with its own types and reports the decoded fields.
- **Codec vectors:** five hand-written vectors corrected
  (`service-subscribe-cov-property-multiple`, `service-rpm-ack-partial-error`,
  `service-write-property-multiple-error`, `apdu-error-unknown-property`,
  `service-get-event-information-ack`). A consumer that asserts
  byte-identical re-encoding of these vectors needs encoders that produce the
  corrected bytes.
- **`make dissect-fixtures`:** every codec vector is checked against
  Wireshark's dissector, also in CI.
- **Release workflow:** refuses a tag that is not on `main` or whose version
  differs from `adapters/inventory.yaml`.

---

## v0.9.0

**Date:** 2026-08-03

## Summary

The BBMD table operations, cell by cell. Documentation only; the adapters and
upstream pins are those of v0.8.0.

## Changes

- `PEER_SUPPORT.md` splits the BBMD row into Read-BDT, Read-FDT (after
  foreign-device registration), Delete-FDT and Write-BDT: the first three are
  executable on bacnet-stack, BACpypes3 and BACnet4J.
- Write-BDT is executable on BACnet4J only: bacnet-stack answers NAK at
  Protocol_Revision ≥ 17 and BACpypes3 answers BVLC NAK 0x0010 at the
  current pin. Both are recorded as peer behaviour, not adapter defects.
- The Worldiety README says that peer-as-BBMD and native routing are not
  available through that adapter.

---

## v0.8.0

**Date:** 2026-08-02

## Summary

The native router and BBMD audit, against unchanged upstream pins, and one
capability document instead of three.

## Changes

- **bacnet-stack** is peer-as-BBMD natively (`BBMD_ENABLED` in the device
  server, BDT self-entry, foreign-device registration); BACpypes3 and
  BACnet4J were already. Worldiety BBMD and router stay unavailable; no
  multi-homed native router is packaged yet.
- **`PEER_SUPPORT.md`** replaces `COVERAGE.md`, `EVIDENCE.md` and
  `docs/NETWORK_PEER_SURFACE.md`: what each peer executes and where it
  behaves differently.
- README, PLAN, BLOCKERS and the adapter READMEs rewritten around it.
- The release body says "BACnet/IP peers" instead of "Horizon 1 peers".

---

## v0.7.0

**Date:** 2026-08-02

## Summary

Every native handler the pinned peers have for the event, messaging, identity
and life-safety families is wired in, and what no peer has is recorded as
unsupported upstream instead of being built into an adapter.

## Changes

- **GetAlarmSummary** on bacnet-stack and BACnet4J (`device-baseline-v3`);
  **GetEnrollmentSummary** on BACnet4J.
- **Messaging, time synchronization, PrivateTransfer and WriteGroup:**
  adapters report what they received as `operation` JSON Lines, where the
  stack has the service natively.
- **Who-Am-I / You-Are** on bacnet-stack (`device-baseline-v7`).
- **LifeSafetyOperation** on bacnet-stack and BACnet4J (`device-baseline-v8`).
- SubscribeCOVPropertyMultiple, COVNotificationMultiple, the audit services,
  AuthRequest and the VT services: no pinned peer executes them; codec
  evidence only.
- `EVIDENCE.md` records the competing-stack policy and the unsupported and
  deviation matrices; `docs/NETWORK_PEER_SURFACE.md` inventories the router
  and BBMD surface of every peer.
- The upstream candidates workflow covers Worldiety as well.

---

## v0.6.0

**Date:** 2026-08-02

## Summary

File access, object lifecycle and list mutation on bacnet-stack and BACnet4J.

## Changes

- **AtomicReadFile / AtomicWriteFile**, stream and record, on bacnet-stack and
  BACnet4J (`device-baseline-v4`).
- **CreateObject / DeleteObject** on bacnet-stack and BACnet4J (fixture
  `object_lifecycle`, `device-baseline-v5`).
- **AddListElement / RemoveListElement** on the Recipient_List of a
  Notification Class, on both.
- Codec vectors for the file record write, CreateObject with initial values,
  and three malformed file and CreateObject requests; the file and
  CreateObject vectors corrected.
- `EVIDENCE.md` with the evidence labels (`codec-only`, `live-single-peer`,
  `live-multi-peer`); `BLOCKERS.md` reorganised by priority.

---

## v0.5.0

**Date:** 2026-08-02

## Summary

A fourth peer, Worldiety (Go), and the fixture generations v3 to v8.

## Changes

- **New peer `worldiety`:** worldiety/bacnet `3cb2aa80`, native transport and
  APDU layer; the adapter supplies the object model (Who-Is, Who-Has,
  ReadProperty, ReadPropertyMultiple, WriteProperty,
  WritePropertyMultiple, ReadRange). Image
  `ghcr.io/otfabric/bacnet-interop-worldiety`.
- **Device fixtures v3 to v8:** alarms and event enrollment, File objects,
  object lifecycle and list mutation, messaging and synchronization,
  identity, life safety; plus `topology-v2` and `bbmd-v2`.
- **BACnet4J** loads the v3 objects (Analog Input, Notification Class, Event
  Enrollment, intrinsic Out_Of_Range on the Analog Value) and the v4 File
  objects.
- Codec vectors for alarm and enrollment summaries, COV multiple, file
  access, list mutation, messaging, audit, life safety and VT, with malformed
  variants.
- `BLOCKERS.md` for open work.

---

## v0.4.2

**Date:** 2026-08-02

## Summary

Hygiene: the adapter inventory, evidence types in the coverage matrix, and a
directed Who-Is in the smoke test.

## Changes

- **`adapters/inventory.yaml`:** peer pins and the evidence type of every
  capability (upstream-native or adapter-shim).
- `COVERAGE.md` says which cells are adapter-shim, so they are not read as
  upstream support.
- The smoke test and the upstream candidates workflow send a directed Who-Is
  (`scripts/whois-probe.py`) besides waiting for the ready event.
- Five malformed codec vectors (duplicate or overflowing fields in
  DeviceCommunicationControl, ReadRange, ReinitializeDevice and
  WritePropertyMultiple).
- The Dockerfiles run apt with a tmpfs `/tmp` (Docker Desktop's `/tmp` broke
  signature checks); a committed object file was removed and is ignored.

---

## v0.4.1

**Date:** 2026-08-01

## Summary

BACpypes3 0.0.98 → 0.0.106.

## Changes

- **BACpypes3** upstream 0.0.106; the adapter binds `host:<port>` (BACpypes3
  0.0.106 does not answer confirmed services when bound to `0.0.0.0/0`).
- The upstream candidates workflow writes a decision table (pin, latest,
  candidate build outcome) to the job summary.

---

## v0.4.0

**Date:** 2026-08-01

## Summary

bacnet-stack 1.3.8 → 1.6.0, and a weekly probe of the newest upstreams.

## Changes

- **bacnet-stack** upstream `bacnet-stack-1.6.0`. It answers a segmented
  ComplexACK with an Abort (segmentation-not-supported); segmented
  reassembly stays covered by BACpypes3 and BACnet4J.
- **Upstream candidates workflow** (`candidate.yml`, weekly and on demand):
  builds every peer against the newest upstream without changing the release
  pins.
- **bip-router** takes its addresses from `BACNET_ADDR_NET1` and
  `BACNET_ADDR_NET2`, because Docker does not guarantee the order of `eth0`
  and `eth1`, which swapped the network numbers.

---

## v0.3.1

**Date:** 2026-08-01

## Summary

Republication of v0.3.0: the same tree, rebuilt images.

## Changes

- No change to the adapters, fixtures or documents.

---

## v0.3.0

**Date:** 2026-08-01

## Summary

More services on the three peers, the Trend Log fixture, and the codec
vectors for them.

## Changes

- **Device fixture `device-baseline-v2`:** adds a Trend Log; v1 is frozen.
- **Services:** Who-Has / I-Have, WritePropertyMultiple, ReadRange by
  position, DeviceCommunicationControl, ReinitializeDevice and an
  EventNotification on request (`BACNET_EMIT_EVENT=1`), as far as each peer
  supports them.
- **bip-router** forwards to DNET/DADR with hop count decrement, and helps
  the return path for peers without reverse routing.
- Codec vectors for alarms and events, DeviceCommunicationControl, Who-Has
  and I-Have, ReadRange, ReinitializeDevice and WritePropertyMultiple.

---

## v0.2.1

**Date:** 2026-08-01

## Summary

Malformed codec vectors.

## Changes

- Eight malformed APDU, NPDU and service vectors (reserved bits, an undefined
  max-APDU, a zero window, more-follows without segmentation, a global
  broadcast DADR, an odd I-Am-Router-To-Network, an empty ReadProperty), in
  `fixtures/manifest.json`.

---

## v0.2.0

**Date:** 2026-08-01

## Summary

Routed scenarios work for all three peers, the codec vectors get provenance,
and CI builds every adapter.

## Changes

- **BACnet4J** binds a non-loopback IPv4 address with that interface's
  subnet mask, and its ready event reports that address, so it is reachable
  behind `bip-router`.
- **Codec vectors:** equality flags and provenance on every vector.
- **bip-router** routes to remote devices for all three peers (a topology
  aid, not evidence about a router implementation).
- CI builds all adapters for linux/amd64 and smoke-tests them, including
  `bip-router`, and records the build provenance.

---

## v0.1.0

**Date:** 2026-08-01

## Summary

First release: BACnet/IP peer images and fixtures.

## Changes

- **Peers:** bacnet-stack 1.3.8 (C), BACpypes3 0.0.98 (Python) and BACnet4J
  6.1.0 (Java), each serving `device-baseline-v1` and announcing itself with
  a JSON Lines ready event.
- **Topology aid:** `bip-router`, a BACnet/IP ↔ BACnet/IP router for routed
  scenarios.
- **Fixtures:** codec vectors with `fixtures/manifest.json` and a JSON Schema.
- Multi-arch images (linux/amd64, linux/arm64) built on native runners, and a
  release `manifest.json` with the digests.

---
