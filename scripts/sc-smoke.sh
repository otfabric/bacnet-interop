#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# sc-smoke.sh — self-test of the BACnet/SC image (adapters/bacnet-stack-sc).
#
# Issues a throwaway PKI with openssl (as a consumer does: the image has no
# certificates of its own), then on one Docker network:
#   1. starts the image as a hub and waits for its ready event;
#   2. starts it as a device connected to that hub and waits for its ready
#      event, which the device writes once its hub connection is up;
#   3. checks the ready fields and the licence texts.
# Assertions about a library under test live in its consumer, not here.
#
# Usage: BACNET_STACK_SC_IMAGE=bacnet-interop-bacnet-stack-sc:local ./scripts/sc-smoke.sh
# Needs docker, openssl, jq and python3.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/results.sh
source "${SCRIPT_DIR}/results.sh"

IMAGE="${BACNET_STACK_SC_IMAGE:-bacnet-interop-bacnet-stack-sc:local}"
ADAPTER=bacnet-stack-sc
FIXTURE=topology-sc-v1
WORK="$(mktemp -d)"
NET="sc-smoke-$$"
HUB="sc-smoke-hub-$$"
DEV="sc-smoke-device-$$"
PASS=0
FAIL=0

cleanup() {
    docker rm -f "${HUB}" "${DEV}" >/dev/null 2>&1 || true
    docker network rm "${NET}" >/dev/null 2>&1 || true
    rm -rf "${WORK}"
    results_abort
}
trap cleanup EXIT
results_open sc-smoke "${REPORT_DIR:-$(dirname "${SCRIPT_DIR}")/reports}" "BACNET_STACK_SC_IMAGE=${IMAGE} scripts/sc-smoke.sh"
export RESULT_IMAGE="${IMAGE}"

pass() { echo "PASS $*"; PASS=$((PASS + 1)); result pass; }
fail() { echo "FAIL $*"; FAIL=$((FAIL + 1)); result fail "$*"; }

if ! docker image inspect "${IMAGE}" >/dev/null 2>&1; then
    at harness.image "" "${ADAPTER}"
    fail "image ${IMAGE} not found (make build-bacnet-stack-sc)"
    results_close || true
    exit 1
fi

# A site CA and two operational certificates signed directly by it (AB.7.4),
# P-256. The hub's names the host the device connects to.
issue() {
    local name="$1" san="$2" dir="${WORK}/$1"
    mkdir -p "${dir}"
    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=${name}" \
        -keyout "${dir}/key.pem" -out "${WORK}/${name}.csr" 2>/dev/null
    printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature\nextendedKeyUsage=serverAuth,clientAuth\nsubjectAltName=%s\n' "${san}" > "${WORK}/${name}.ext"
    openssl x509 -req -in "${WORK}/${name}.csr" -CA "${WORK}/ca.pem" -CAkey "${WORK}/ca.key" -CAcreateserial \
        -days 2 -sha256 -extfile "${WORK}/${name}.ext" -out "${dir}/cert.pem" 2>/dev/null
    cp "${WORK}/ca.pem" "${dir}/ca.pem"
    chmod 0755 "${dir}"
    chmod 0644 "${dir}"/*.pem
}
openssl req -x509 -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=sc-smoke CA" \
    -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign \
    -days 2 -keyout "${WORK}/ca.key" -out "${WORK}/ca.pem" 2>/dev/null
issue hub "DNS:hub"
issue device "DNS:device"

# wait_ready <container>: the ready line, or nothing after 60 s.
wait_ready() {
    local line="" deadline=$((SECONDS + 60))
    while [ $SECONDS -lt $deadline ]; do
        line=$(docker logs "$1" 2>/dev/null | grep '"event":"ready"' | head -1 || true)
        [ -n "${line}" ] && break
        docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null | grep -q true || break
        sleep 1
    done
    printf '%s' "${line}"
}

# check_ready <label> <line> <role>
check_ready() {
    local label="$1" line="$2" role="$3"
    if [ -z "${line}" ]; then
        fail "${label}: no ready event"
        return
    fi
    if printf '%s' "${line}" | jq -e --arg a "${ADAPTER}" --arg f "${FIXTURE}" --arg r "${role}" \
        '.event == "ready" and .adapter == $a and .fixture == $f and .role == $r
         and (.version | length > 0) and (.peer_version | startswith("bacnet-stack-"))' >/dev/null; then
        pass "${label}: ${line}"
    else
        fail "${label}: ready event ${line}"
    fi
}

docker network create "${NET}" >/dev/null

at sc.hub.ready "" "${ADAPTER}"
docker run -d --name "${HUB}" --network "${NET}" --network-alias hub \
    -v "${WORK}/hub:/certs:ro" "${IMAGE}" hub >/dev/null
check_ready "hub" "$(wait_ready "${HUB}")" hub

at sc.device.ready "" "${ADAPTER}"
docker run -d --name "${DEV}" --network "${NET}" \
    -e BACNET_SC_PRIMARY_HUB_URI=wss://hub:4443/ \
    -v "${WORK}/device:/certs:ro" "${IMAGE}" device >/dev/null
check_ready "device connected to the hub" "$(wait_ready "${DEV}")" device

at sc.usage-error "" "${ADAPTER}"
rc=0
docker run --rm "${IMAGE}" >/dev/null 2>&1 || rc=$?
if [ "${rc}" -eq 2 ]; then
    pass "no role: usage error exits 2"
else
    fail "no role: exited ${rc}, not 2"
fi

at files.licenses "" "${ADAPTER}"
if docker run --rm --entrypoint sh "${IMAGE}" -c 'test -s /licenses/bacnet-stack/GPL-2.0 && test -s /licenses/libwebsockets/LICENSE'; then
    pass "licences in ${IMAGE}"
else
    fail "licences missing in ${IMAGE}"
fi

if [ "${FAIL}" -ne 0 ]; then
    echo "--- hub"; docker logs "${HUB}" 2>&1 | tail -20 || true
    echo "--- device"; docker logs "${DEV}" 2>&1 | tail -20 || true
fi
echo "Results: ${PASS} passed, ${FAIL} failed"
results_close || FAIL=$((FAIL + 1))
[ "${FAIL}" -eq 0 ]
