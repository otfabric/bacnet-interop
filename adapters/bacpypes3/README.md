# BACpypes3 adapter

Containerized [BACpypes3](https://github.com/JoelBender/BACpypes3) peer for [`bacnet-interop`](../..).

**Status:** device-server image and client mode (see "Client mode" below). Pin: `bacpypes3==0.2.2` (`BACPYPES3_VERSION` in Dockerfile).

## Role

Primary **readable** Python semantic oracle for BACnet/IP interop:

- Independently implemented BACnet application layer for semantic cross-checks
- BACnet/IP device server built from the fixture JSON: Device, commandable
  Analog Value, Binary Value and Analog Input objects. The image ships
  `device-baseline-v1`–`v8`; object types the adapter does not build
  with BACpypes3 (trend-log, notification-class,
  event-enrollment, file, audit-log, life-safety) are skipped with a note on
  stderr
- Who-Has / I-Have, WritePropertyMultiple, ReinitializeDevice warmstart SimpleACK
- DeviceCommunicationControl: upstream `DeviceCommunicationControlServices` mixed
  into the adapter's Application, which acknowledges enable, disable and
  disable-initiation and checks the password. Upstream 0.2.2 does **not
  enforce** the state: a "disabled" device keeps answering every request (see
  "DeviceCommunicationControl" below)
- Optional UnconfirmedEventNotification emit via `BACNET_EMIT_EVENT=1` (**adapter-shim**)
- Messaging / time `do_*` sinks for `device-baseline-v6` emit
  `{"event":"operation",...}` JSONL (**adapter diagnostic**)
- Decode-evidence handlers for VT-Open / VT-Data / VT-Close,
  SubscribeCOVPropertyMultiple and AuditLogQuery, and audit notifications via
  `BACNET_EMIT_AUDIT=1` (**adapter diagnostic**, see "Decode and encode
  evidence" below)
- GetEnrollmentSummary (**adapter-shim**): upstream has the request and ACK
  types but no handler; see "GetEnrollmentSummary" below
- Discovery and property access for dual-peer evidence alongside bacnet-stack

Neither peer is linked into MIT-licensed `go-bacnet`.

## Target image

```text
bacnet-interop-bacpypes3:local
ghcr.io/otfabric/bacnet-interop-bacpypes3:<version>
ghcr.io/otfabric/bacnet-interop-bacpypes3@sha256:<digest>
```

## Commands

| Mode | Entrypoint | Purpose |
|---|---|---|
| Device server (default) | `device_server.py` | Bind UDP, emit `event=ready`, serve fixture objects |
| Peer-as-BBMD | `BACNET_BBMD=1` | Same server with BBMD + FDT; Read-BDT/FDT + Delete-FDT executable; Write-BDT NAK |
| EventNotification emit | `BACNET_EMIT_EVENT=1` | Emit one UnconfirmedEventNotification after first ReadProperty |
| Client mode | `client` as the first argument | Run the scenarios of a scenario file against a device under test (`client_driver.py`) |
| Audit notification emit | `BACNET_EMIT_AUDIT=1` | Emit one Unconfirmed and one ConfirmedAuditNotification after first ReadProperty |

## Readiness contract

Same stdout contract as the bacnet-stack adapter:

```json
{"event":"ready","adapter":"bacpypes3","version":"0.18.0","fixture":"device-baseline-v2","address":"0.0.0.0:47808","peer_version":"0.2.2"}
```

Consumers can swap peers by image name without changing wait logic.

## Build

```bash
# from bacnet-interop root
make build-bacpypes3
docker run --rm -p 47808:47808/udp bacnet-interop-bacpypes3:local
# BBMD mode (foreign-device registration tests):
docker run --rm -e BACNET_BBMD=1 bacnet-interop-bacpypes3:local
# EventNotification emit:
docker run --rm -e BACNET_EMIT_EVENT=1 bacnet-interop-bacpypes3:local
```

Environment overrides:

| Variable | Purpose |
|---|---|
| `BACNET_IP_PORT` | UDP port (default 47808) |
| `FIXTURE` / `DEVICE_FIXTURE_FILE` | Fixture id / JSON path |
| `BACNET_DEVICE_ADDRESS` | BACpypes3 address (default: the primary IPv4 address with the prefix length of its interface, e.g. `172.19.0.3/16:47808`, so the device listens on its subnet broadcast address). An address given without a prefix gets the interface prefix added |
| `BACNET_MAX_APDU` | Small `maxApduLengthAccepted` for segmented-response stress |
| `BACNET_BBMD=1` | Enable BBMD with a BDT entry for the device's own address |
| `BACNET_EMIT_EVENT=1` | Emit one UnconfirmedEventNotification after first ReadProperty (**adapter-shim**) |
| `BACNET_EMIT_AUDIT=1` | Emit one UnconfirmedAuditNotification and one ConfirmedAuditNotification (two notifications each) after first ReadProperty (**adapter-shim**) |
| `BACNET_NETWORK` | Optional local BACnet network number |
| `BACNET_DCC_PASSWORD` | DeviceCommunicationControl password (unset = upstream checks none) |
| `ADAPTER_VERSION` / `BACPYPES3_VERSION` | Ready-event version fields |

## Client mode

`client` as the first argument runs the image as a client against a device
under test ([CLIENT_DRIVER_CONTRACT.md](../../docs/CLIENT_DRIVER_CONTRACT.md)):

```bash
docker run --rm --network <net> bacnet-interop-bacpypes3:local client \
  --target 10.89.0.10:47808 --device 1234 \
  --scenarios /scenarios/server-baseline-v1.json
```

`client_driver.py` runs one upstream `Application` (0.2.2, not modified,
device instance 4001, vendor 999) and sends each scenario's request as an
upstream APDU class (`ReadPropertyRequest`, `AtomicWriteFileRequest`,
`SubscribeCOVPropertyRequest`, `GetAlarmSummaryRequest`,
`ConfirmedTextMessageRequest`, …) with `Application.request()`, or through
the Application's own helpers (`who_is`, `who_has`,
`read_property_multiple`). Answers are decoded by BACpypes3 (property values
with its object model's datatypes, otherwise as application-tagged
primitives) and compared with the scenario's `expect` as in the bacnet-stack
driver. The image ships every published scenario file under `/scenarios`.
Inputs: `--target`, `--device`, `--scenarios`, `--only`, `--broadcast`,
`--bbmd`, `--fd-ttl`; defaults `BACNET_CLIENT_TIMEOUT_MS=3000` and
`BACNET_CLIENT_RETRIES=1` (the local Device's APDU_Timeout and
Number_Of_APDU_Retries). No dependency beyond the image's pin.

- **Binding:** before the first confirmed request the driver sends a unicast
  Who-Is to `--target` (`Application.who_is`), so BACpypes3 caches the
  device's maximum APDU and segmentation. No I-Am, or an I-Am from another
  address, is `infra-error` for every confirmed scenario. Discovery
  scenarios broadcast (global broadcast, or a Who-Is to `--broadcast`) and
  check that every I-Am came from `--target`.
- **Addresses:** the client binds `<own IPv4>/<prefix>:47808`, so it hears
  broadcast I-Ams. With `--bbmd` the network port is an upstream foreign
  device (`IPMode.foreign`, `fdBBMDAddress`, `fdSubscriptionLifetime` =
  `--fd-ttl`) on `<own IPv4>:47808`; the driver waits for the registration's
  BVLC-Result before the first scenario. Who-Is is then sent as
  Distribute-Broadcast-To-Network.
- **BVLC table services** (Read-BDT, Read-FDT, Write-BDT) use upstream
  `BVLLServiceElement` on a second, unregistered `NormalLinkLayer` on port
  47809. In foreign mode BACpypes3 takes every BVLC-Result as its
  registration result: a Write-BDT NAK never reaches the service element and
  sets the registration status to 0x0010 (observed against the go-bacnet
  BBMD).
- **COV:** the adapter records COV notifications in its own `do_*`
  handlers and acknowledges confirmed ones with a SimpleACK, because
  upstream delivers them only to its subscription context manager, which
  cancels the subscription when it exits, and has no handler for
  COVNotificationMultiple; a scenario leaves the subscription
  to the device (a later scenario cancels it). The notifications are decoded
  by upstream. The driver waits up to max(2 s, timeout) for the initial one.
- **Segmentation:** the local Device is `segmented-both` with 16 segments
  (upstream defaults); BACpypes3 reassembles segmented ComplexACKs and
  segments requests longer than the device's maximum APDU.
- **Unconfirmed services** (TimeSynchronization, UTC, private transfer,
  text message, WriteGroup) are sent unicast to `--target` and report
  `sent`; the consumer checks what the device received.
- **Undecodable answers:** BACpypes3 drops an Error or ComplexACK it cannot
  decode, and the request then times out. The driver wraps the
  ApplicationServiceAccessPoint's `sap_response`: it decodes a copy of each
  Error and ComplexACK with the same upstream `APCISequence.decode`, records
  a failure with the octets, and passes the original on unchanged. A
  recorded failure ends the scenario at once: `fail` with
  `observed.undecodable`.
- **Names:** enumeration names are compared without case, spaces and
  hyphens, because BACpypes3 derives them from camel case (error code 22 is
  `property-is-not-alist`) and the scenarios give reject reasons in
  bacnet-stack's text (`Undefined Enumeration`). `observed` keeps the
  BACpypes3 name.
- **Outcomes:** no answer after the timeout and retries (BACpypes3 Abort
  no-response) is `infra-error`; an Error, Reject or Abort from the device
  is compared with `expect`. A **SubscribeCOVPropertyMultiple** cancellation
  is `unsupported`: upstream's request class requires
  `issueConfirmedNotifications`, which a cancellation leaves out.
- **WriteGroup** is `unsupported` (see "Upstream defects").

Run against the go-bacnet server (go-bacnet
`interop/server_clients_test.go`), see
[PEER_SUPPORT.md](../../PEER_SUPPORT.md#client-mode) for the
results.

## Behaviour to know

- **Broadcasts:** BACpypes3 opens a broadcast socket only when its address
  carries a prefix length. Since 0.10.0 the adapter adds the prefix of the
  container's interface, so the device answers a subnet-directed Who-Is. Up
  to 0.9.0 it was started as `host:47808` and heard unicast only. It answers
  a Who-Is with a unicast I-Am to the requester.
- **Device wildcard:** a ReadProperty of `device,4194303` is answered with
  Error object/unknown-object.
- **Writes are permissive:** a WriteProperty to an Analog Value's
  `Object_Type` or to the Device `Object_Identifier` is accepted.
- **No handler** for CreateObject, list elements, alarm summary and event
  services, or SubscribeCOVProperty. Upstream has one for ReadRange and File;
  the adapter skips the Trend Log and File objects of the fixtures.
- **Malformed and unknown requests:** Reject invalid-tag for a request it
  cannot decode, Reject unrecognized-service for an unknown service choice.

## GetEnrollmentSummary

BACpypes3 decodes the request (`GetEnrollmentSummaryRequest`) and encodes the
ACK (`GetEnrollmentSummaryACK`); it has no handler and no Event Enrollment
objects, and without the adapter answers Reject unrecognized-service. The
adapter's handler lists one fixed enrollment per Analog Value (out-of-range,
priority 100, notification class 1) and per Binary Value (change-of-state,
priority 200, notification class 2) of the fixture, all in event state normal
and acknowledged, applies the request's five filters to that list, and writes
an operation line `get-enrollment-summary`. The enrollments are not backed by
any event logic: the point is that every filter a client encodes is decoded
by a second implementation.

## WritePropertyMultiple

Upstream executes the service since 0.1 (up to 0.17.0 of this image the
adapter looped `write_property`). The writes before a failing one stay
applied, and the WritePropertyMultiple-Error names the first failed write. A
value of the wrong datatype is answered with Reject invalid-tag.

## Upstream defects

Found with 0.2.2 and not corrected in the adapter: the point of the image is
the stack's own behaviour.

- **WriteGroup:** upstream declares BACnetGroupChannelValue as channel [0],
  value [1], overriding-priority [2]. Clause 21 has channel [0],
  overriding-priority [1] OPTIONAL and an untagged value, as 0.0.110 did. The
  device drops a conforming request, so there is no `write-group` operation
  line, and the client reports the scenario as `unsupported`.
- **WritePropertyMultiple-Error for an unknown object:** upstream leaves the
  mandatory property identifier out of first-failed-write-attempt, so its own
  encoder refuses the error ("propertyIdentifier is a required element of
  ObjectPropertyReference"), nothing is sent, and the client gets Abort
  application-exceeded-reply-time. The writes before it are applied.

## Decode and encode evidence (not service execution)

The handlers below run a BACpypes3 decoder on the request and write the
decoded fields in the `operation` line
(`{"event":"operation","adapter":"bacpypes3","operation":…,"result":"accepted","decoder":…,"fields":{…}}`).
None of them executes the service: there is no VT session, no COV-multiple
subscription and no Audit Log object.

The request and answer classes are upstream's. The one exception is
SubscribeCOVPropertyMultiple: upstream's class requires
`issueConfirmedNotifications`, so it cannot decode a cancellation, and the
**adapter declares the service frame** with that field optional; the
subscription list inside is decoded by the upstream type.

| Request | `operation` | Decoder | `fields` | Reply |
|---|---|---|---|---|
| VT-Open | `vt-open` | `bacpypes3.apdu.VTOpenRequest` | `vt_class`, `local_vt_session_identifier` | `VTOpenACK`, remote session = local + 100 (mod 256) |
| VT-Data | `vt-data` | `bacpypes3.apdu.VTDataRequest` | `vt_session_identifier`, `vt_new_data_hex`, `vt_data_flag` | `VTDataACK` all-new-data-accepted TRUE, accepted-octet-count = length (the adapter always sends the optional count) |
| VT-Close | `vt-close` | `bacpypes3.apdu.VTCloseRequest` | `remote_vt_session_identifiers` | SimpleACK |
| SubscribeCOVPropertyMultiple | `subscribe-cov-property-multiple` | adapter frame + `basetypes.COVMultipleSubscriptionList` | `subscriber_process_identifier`, `issue_confirmed_notifications`, `lifetime`, `max_notification_delay` (null when absent), `cov_subscription_specifications[]` = `monitored_object_identifier{type,instance}`, `cov_references[]` = `property_identifier`, `property_array_index`, `cov_increment`, `timestamped` | SimpleACK; no notification follows |
| AuditLogQuery | `audit-log-query` | `bacpypes3.apdu.AuditLogQueryRequest` | `audit_log{type,instance}`, `start_at_sequence_number`, `requested_count`, and `by_target{…}` or `by_source{…}` (`operations` = numbers of the bits set) | `AuditLogQueryACK` with two `basetypes.AuditLogRecordResult` records numbered from start-at-sequence-number (100 when absent): log-status {buffer-purged}, then the full audit notification; `no-more-items` TRUE |

With `BACNET_EMIT_AUDIT=1` the first ReadProperty is answered and then
followed by one UnconfirmedAuditNotification and one
ConfirmedAuditNotification to the requester (upstream request classes). Both
carry the same two notifications: one with every field set (the content the
bacnet-stack adapter reports, with result property/write-access-denied) and
one with only source-device, operation general and target-device, the target
given as a BACnetAddress (network 7, MAC `0a000001bac0`). Operation lines:
`emit-unconfirmed-audit-notification` (`"result":"sent"`), then
`confirmed-audit-notification-ack` (`"result":"simple-ack"`) when the
requester's SimpleACK completes the transaction.

Not covered: the `time-change` record alternative, AuthRequest (upstream has
the classes and no handler) and COVNotificationMultiple emit.

## DeviceCommunicationControl

The upstream mixin needs two things from the adapter: it writes its state to
`self.smap`, which `Application` does not have (the adapter aliases it to
`app.asap`; without that every request ends in Error
device/operational-problem), and it reads the password from the private
`device_object._dcc_password`, which `BACNET_DCC_PASSWORD` sets.

What 0.2.2 then does, as asserted by go-bacnet (earlier versions behaved the same):

| Request | Result |
|---|---|
| enable, disable-initiation, disable (with or without duration) | SimpleACK |
| after "disable" | ReadProperty, WriteProperty, Who-Is and ReinitializeDevice are all still answered and executed |
| password configured, missing or wrong password | Error security/password-failure |
| no password configured | a password in the request is ignored |

The state never takes effect because upstream compares the decoded
enumeration with strings (`apdu.enableDisable == "enable"`), which is never
true. The adapter does not correct that: the point of the image is the
stack's own behaviour.

## Fixture notes

Default `/fixtures/device/device-baseline-v2.json` (`device-baseline-v1`
frozen); select another with `DEVICE_FIXTURE_FILE` and `FIXTURE`. The adapter
constructs a commandable Analog Value (`present-value` 21.5, COV-capable) and
a Binary Value (`inactive`) from the JSON. Upstream gaps are recorded in
[`PEER_SUPPORT.md`](../../PEER_SUPPORT.md).

## Capability tracking

Update [`PEER_SUPPORT.md`](../../PEER_SUPPORT.md) and [`inventory.yaml`](../inventory.yaml) when additional modes become smoke-tested.
