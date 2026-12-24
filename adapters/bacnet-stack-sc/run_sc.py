#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Start an upstream bacnet-stack BACnet/SC app and emit the ready event.

Roles (first argument):

  hub [instance]     apps/sc-hub (bacschub): a hub function on BACNET_SC_PORT.
                     Ready once the port listens.
  device [instance]  apps/server (bacserv): a node of the hub at
                     BACNET_SC_PRIMARY_HUB_URI. Ready once its hub connector
                     reports a connection.

The certificates are the consumer's: BACNET_SC_CERTS (default /certs) holds
ca.pem (the issuer), cert.pem and key.pem (the operational certificate and
its key). The upstream apps take everything else from the environment
(src/bacnet/datalink/dlenv.c); BACNET_SC_SELFSIGNED_ENABLED is removed, so
that the upstream's certificate checks run as they do by default.
"""

from __future__ import annotations

import json
import os
import signal
import subprocess
import sys
import threading
import time

ADAPTER = "bacnet-stack-sc"
FIXTURE = "topology-sc-v1"
ROLES = {"hub": "bacschub", "device": "bacserv"}
DEFAULT_INSTANCE = {"hub": "4194001", "device": "4194002"}
# dlenv_init() returns once the hub connector is connected, after writing
# this at debug severity (src/bacnet/datalink/dlenv.c at the pin,
# bsc_register_as_node; BACNET_DATALINK_DEBUG=7 enables it).
CONNECTED_MARKER = "connected to a bacnet/sc hub"


def listening(port: int) -> bool:
    """Whether a TCP socket listens on port (from /proc, without connecting)."""
    for table in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            with open(table, encoding="ascii") as f:
                next(f)
                for line in f:
                    fields = line.split()
                    local, state = fields[1], fields[3]
                    if state == "0A" and int(local.rsplit(":", 1)[1], 16) == port:
                        return True
        except OSError:
            continue
    return False


def ready(role: str, extra: dict) -> None:
    event = {
        "event": "ready",
        "adapter": ADAPTER,
        "version": os.environ.get("ADAPTER_VERSION", "dev"),
        "fixture": FIXTURE,
        "role": role,
        "peer_version": os.environ.get("BACNET_STACK_VERSION", ""),
        "libwebsockets_version": os.environ.get("LIBWEBSOCKETS_VERSION", ""),
    }
    event.update(extra)
    print(json.dumps(event, separators=(",", ":")), flush=True)


def fail(msg: str) -> None:
    print(f"{ADAPTER}: {msg}", file=sys.stderr, flush=True)
    sys.exit(2)


def main(argv: list[str]) -> None:
    if not argv or argv[0] not in ROLES:
        fail("usage: hub|device [device-instance]")
    role = argv[0]
    instance = argv[1] if len(argv) > 1 else DEFAULT_INSTANCE[role]
    certs = os.environ.get("BACNET_SC_CERTS", "/certs")
    port = int(os.environ.get("BACNET_SC_PORT", "4443"))
    env = dict(os.environ)
    env.pop("BACNET_SC_SELFSIGNED_ENABLED", None)
    # The upstream's File objects refuse absolute paths, and since 1.8.0
    # bacserv serves only files inside the relative directories of
    # BACNET_FILE_ALLOWED_DIRS (src/bacnet/basic/sys/filename.c): the app runs
    # in the parent of the certificate directory, and that directory is the
    # one allowed.
    cwd, certs_dir = os.path.split(os.path.realpath(certs))
    env["BACNET_FILE_ALLOWED_DIRS"] = certs_dir
    env["BACNET_SC_ISSUER_1_CERTIFICATE_FILE"] = f"{certs_dir}/ca.pem"
    env["BACNET_SC_OPERATIONAL_CERTIFICATE_FILE"] = f"{certs_dir}/cert.pem"
    env["BACNET_SC_OPERATIONAL_CERTIFICATE_PRIVATE_KEY_FILE"] = f"{certs_dir}/key.pem"
    for name in ("ca.pem", "cert.pem", "key.pem"):
        if not os.path.isfile(os.path.join(certs, name)):
            fail(f"{os.path.join(certs, name)} is missing (mount the consumer's certificates)")
    if role == "hub":
        env["BACNET_SC_HUB_FUNCTION_BINDING"] = str(port)
    else:
        primary = env.get("BACNET_SC_PRIMARY_HUB_URI")
        if not primary:
            fail("device: BACNET_SC_PRIMARY_HUB_URI is required")
        env.setdefault("BACNET_SC_FAILOVER_HUB_URI", primary)
        env.setdefault("BACNET_DATALINK_DEBUG", "7")

    proc = subprocess.Popen(
        [ROLES[role], instance],
        env=env,
        cwd=cwd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
    )
    signal.signal(signal.SIGTERM, lambda *_: proc.terminate())
    connected = threading.Event()

    def pump() -> None:
        # The upstream's output is diagnostics: stderr.
        assert proc.stdout is not None
        for line in proc.stdout:
            sys.stderr.write(line)
            sys.stderr.flush()
            if CONNECTED_MARKER in line.lower():
                connected.set()

    threading.Thread(target=pump, daemon=True).start()

    deadline = time.monotonic() + 60
    while proc.poll() is None and time.monotonic() < deadline:
        if role == "hub" and listening(port):
            ready(role, {"address": f"0.0.0.0:{port}", "device_instance": int(instance)})
            break
        if role == "device" and connected.is_set():
            ready(role, {"hub": env["BACNET_SC_PRIMARY_HUB_URI"], "device_instance": int(instance)})
            break
        time.sleep(0.1)
    else:
        if proc.poll() is None:
            proc.terminate()
            fail(f"{role}: not ready within 60 s")
        fail(f"{role}: {ROLES[role]} exited with {proc.returncode}")
    sys.exit(proc.wait())


if __name__ == "__main__":
    main(sys.argv[1:])
