#!/usr/bin/env bash
# smoke-test.sh — adapter self-tests for bacnet-interop.
#
# Verifies that each device-server image:
#   1. Starts without error.
#   2. Emits a valid JSON ready event on stdout/logs.
#   3. Ready event contains event/address/fixture/adapter/version.
#   4. (optional) Answers a directed Who-Is with an I-Am (SMOKE_WHOIS=1).
#
# Usage:
#   BACNET_STACK_IMAGE=bacnet-interop-bacnet-stack:local \
#   BACPYPES3_IMAGE=bacnet-interop-bacpypes3:local \
#   BACPYPES_IMAGE=bacnet-interop-bacpypes:local \
#   ./scripts/smoke-test.sh
#
# Single-adapter / candidate mode:
#   SMOKE_ONLY=bacnet-stack BACNET_STACK_IMAGE=…:candidate ./scripts/smoke-test.sh
#
# Env:
#   SMOKE_ONLY     comma list: bacnet-stack,bacpypes3,bacnet4j,worldiety,sysiobacnet,cbsigma,ulbios,bacpypes,
#                  bacnet-js,bip-router,bacnet-stack-router,bacnet-stack-sc
#                  (empty = all present images; missing peers fail unless filtered)
#   SMOKE_WHOIS    1 (default) run directed Who-Is→I-Am probe on default-mode peers
#                  0 skip protocol probe
#   BIP_ROUTER_REQUIRED  if set, missing bip-router image is a failure
#   BACNET_STACK_ROUTER_REQUIRED  if set, missing bacnet-stack-router image is a failure

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WHOIS_PROBE="${SCRIPT_DIR}/whois-probe.py"

# Every check also goes to results.json (interop-result-v1), in REPORT_DIR
# (default reports/). A run with no pass, or a waiver that no longer reproduces, fails.
# shellcheck source=scripts/results.sh
source "$(dirname "${BASH_SOURCE[0]}")/results.sh"

BACNET_STACK_IMAGE="${BACNET_STACK_IMAGE:-bacnet-interop-bacnet-stack:local}"
BACPYPES3_IMAGE="${BACPYPES3_IMAGE:-bacnet-interop-bacpypes3:local}"
# Legacy BACpypes (PyPI bacpypes 0.x), not BACpypes3.
BACPYPES_IMAGE="${BACPYPES_IMAGE:-bacnet-interop-bacpypes:local}"
BACNET4J_IMAGE="${BACNET4J_IMAGE:-bacnet-interop-bacnet4j:local}"
WORLDIETY_IMAGE="${WORLDIETY_IMAGE:-bacnet-interop-worldiety:local}"
SYSIOBACNET_IMAGE="${SYSIOBACNET_IMAGE:-bacnet-interop-sysiobacnet:local}"
CBSIGMA_IMAGE="${CBSIGMA_IMAGE:-bacnet-interop-cbsigma:local}"
ULBIOS_IMAGE="${ULBIOS_IMAGE:-bacnet-interop-ulbios:local}"
BACNET_JS_IMAGE="${BACNET_JS_IMAGE:-bacnet-interop-bacnet-js:local}"
BIP_ROUTER_IMAGE="${BIP_ROUTER_IMAGE:-bacnet-interop-bip-router:local}"
BACNET_STACK_ROUTER_IMAGE="${BACNET_STACK_ROUTER_IMAGE:-bacnet-interop-bacnet-stack-router:local}"
# BACnet/SC (TCP, certificates): its own self-test, scripts/sc-smoke.sh.
BACNET_STACK_SC_IMAGE="${BACNET_STACK_SC_IMAGE:-bacnet-interop-bacnet-stack-sc:local}"
SMOKE_ONLY="${SMOKE_ONLY:-}"
SMOKE_WHOIS="${SMOKE_WHOIS:-1}"

trap results_abort EXIT
results_open smoke "${REPORT_DIR:-$(dirname "${SCRIPT_DIR}")/reports}" "SMOKE_ONLY=${SMOKE_ONLY} SMOKE_WHOIS=${SMOKE_WHOIS} scripts/smoke-test.sh"
export RESULT_IMAGE="${BACNET_STACK_IMAGE/bacnet-stack/\{\}}"

PASS=0
FAIL=0
ADAPTER=""

if [ -t 1 ]; then
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; RESET='\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; RESET=''
fi

pass() { echo -e "${GREEN}PASS${RESET} $*"; PASS=$((PASS + 1)); result pass; }
fail() { echo -e "${RED}FAIL${RESET} $*"; FAIL=$((FAIL + 1)); result fail "$*"; }
info() { echo -e "${YELLOW}INFO${RESET} $*"; }

# label_id <label>: the label, without the adapter, as a part of a scenario id.
label_id() {
    local rest="${1#"${ADAPTER}"}"
    rest=$(echo "${rest:-router}" | tr 'A-Z ' 'a-z-' | sed -E 's/^-+//')
    echo "${rest}"
}

want_adapter() {
    local name="$1"
    if [ -z "$SMOKE_ONLY" ]; then
        return 0
    fi
    case ",${SMOKE_ONLY}," in
        *",${name},"*) return 0 ;;
        *) return 1 ;;
    esac
}

image_exists() {
    docker image inspect "$1" >/dev/null 2>&1
}

# Run directed Who-Is→I-Am against peer_ip on $net. Echoes ok|fail|skip.
#
# Peers often answer with a broadcast I-Am to UDP/47808 (not the Who-Is source
# port). The probe therefore runs in a same-network container bound to 47808.
run_whois_probe() {
    local net="$1" peer_ip="$2"
    if [ -z "$peer_ip" ] || [ ! -f "$WHOIS_PROBE" ]; then
        echo "whois-probe skipped (no peer IP or probe script)" >&2
        printf '%s' "skip"
        return
    fi

    if docker run --rm --network "$net" \
        -v "${WHOIS_PROBE}:/whois-probe.py:ro" \
        python:3.12-alpine \
        python /whois-probe.py --host "$peer_ip" --port 47808 --bind-port 47808 --timeout 5 \
        >&2
    then
        echo "whois-probe OK via docker network (${peer_ip}:47808)" >&2
        printf '%s' "ok"
    else
        echo "whois-probe FAILED for ${peer_ip}:47808" >&2
        printf '%s' "fail"
    fi
}

# Start peer on a dedicated Docker network, wait for ready, optional Who-Is,
# then tear down. Prints:
#   <ready JSON line>
#   WHOIS:<ok|fail|skip>
# Diagnostics go to stderr. Callers must parse both lines (command substitution
# runs in a subshell, so globals cannot carry Who-Is status).
start_server() {
    local image="$1" host_port="$2"
    shift 2

    local net="smoke-net-${host_port}-$$"
    local name="smoke-peer-${host_port}-$$"
    local cid=""
    local ready=""
    local peer_ip=""
    local whois_status="skip"

    docker network create "$net" >/dev/null
    # Extra args (e.g. -e BACNET_BBMD=1) are docker run options before the image.
    cid=$(docker run -d \
        --name "$name" \
        --network "$net" \
        -p "${host_port}:47808/udp" \
        "$@" \
        "${image}"
    )

    local deadline=$((SECONDS + 45))
    while [ $SECONDS -lt $deadline ]; do
        ready=$(docker logs "$cid" 2>/dev/null | grep '"event":"ready"' | head -1 || true)
        [ -n "$ready" ] && break
        ready=$(docker logs "$cid" 2>&1 | grep '"event":"ready"' | head -1 || true)
        [ -n "$ready" ] && break
        if ! docker inspect -f '{{.State.Running}}' "$cid" 2>/dev/null | grep -q true; then
            echo "container exited early:" >&2
            docker logs "$cid" >&2 || true
            break
        fi
        sleep 0.2
    done

    if [ -n "$ready" ] && [ "$SMOKE_WHOIS" = "1" ]; then
        # Skip Who-Is when BBMD mode is requested (foreign-device topology).
        local bbmd=0
        local prev="" arg
        for arg in "$@"; do
            if [ "$prev" = "-e" ] && [ "$arg" = "BACNET_BBMD=1" ]; then
                bbmd=1
            fi
            case "$arg" in
                BACNET_BBMD=1) bbmd=1 ;;
            esac
            prev="$arg"
        done

        if [ "$bbmd" -eq 0 ]; then
            peer_ip=$(docker inspect -f \
                '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$cid" 2>/dev/null || true)
            whois_status=$(run_whois_probe "$net" "$peer_ip")
        fi
    fi

    docker stop -t 2 "$cid" >/dev/null 2>&1 || true
    docker rm "$cid" >/dev/null 2>&1 || true
    docker network rm "$net" >/dev/null 2>&1 || true

    printf '%s\nWHOIS:%s\n' "$ready" "$whois_status"
}

# Capture start_server output into ready + whois_status locals via namerefs.
# Usage: run_start_server ready whois image port [docker args...]
run_start_server() {
    local _ready_var="$1" _whois_var="$2"
    shift 2
    local _out _ready _whois
    _out=$(start_server "$@")
    _ready=$(printf '%s\n' "$_out" | sed '/^WHOIS:/d' | head -1)
    _whois=$(printf '%s\n' "$_out" | sed -n 's/^WHOIS://p' | head -1)
    printf -v "$_ready_var" '%s' "$_ready"
    printf -v "$_whois_var" '%s' "${_whois:-skip}"
}

# Dual-homed router smoke. bip-router and bacnet-stack-router share the
# BACNET_NETWORKS / BACNET_ADDR_NET1 / BACNET_ADDR_NET2 contract.
start_bip_router_smoke() {
    local image="$1"
    local net_a="smoke-bip-a-$$"
    local net_b="smoke-bip-b-$$"
    local name="smoke-bip-router-$$"
    # Static addressing avoids Docker eth0/eth1 reorder swapping BACnet nets.
    local subnet_a="10.230.1.0/24" gw_a="10.230.1.1" addr_a="10.230.1.2"
    local subnet_b="10.230.2.0/24" gw_b="10.230.2.1" addr_b="10.230.2.2"

    docker network create --subnet "$subnet_a" --gateway "$gw_a" "$net_a" >/dev/null
    docker network create --subnet "$subnet_b" --gateway "$gw_b" "$net_b" >/dev/null
    docker create --name "$name" --network "$net_a" --ip "$addr_a" \
        -e ADAPTER_VERSION=smoke \
        -e BACNET_NETWORKS=1,2 \
        -e "BACNET_ADDR_NET1=${addr_a}" \
        -e "BACNET_ADDR_NET2=${addr_b}" \
        "$image" >/dev/null
    docker network connect --ip "$addr_b" "$net_b" "$name"
    docker start "$name" >/dev/null

    local ready=""
    local deadline=$((SECONDS + 45))
    while [ $SECONDS -lt $deadline ]; do
        ready=$(docker logs "$name" 2>&1 | grep '"event":"ready"' | head -1 || true)
        [ -n "$ready" ] && break
        if ! docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null | grep -q true; then
            echo "router exited early:" >&2
            docker logs "$name" >&2 || true
            break
        fi
        sleep 0.2
    done

    docker stop -t 2 "$name" >/dev/null 2>&1 || true
    docker rm "$name" >/dev/null 2>&1 || true
    docker network rm "$net_a" "$net_b" >/dev/null 2>&1 || true

    printf '%s' "$ready"
}

check_ready_event() {
    local label="$1" ready="$2" want_adapter="$3" want_fixture="$4"
    at "ready.$(label_id "${label}")" "" "${ADAPTER}"

    if [ -z "$ready" ]; then
        fail "${label}: no ready event received within timeout"
        return
    fi

    if ! echo "$ready" | python3 -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
        fail "${label}: ready event is not valid JSON: ${ready}"
        return
    fi

    local missing=()
    for field in event address fixture adapter version; do
        value=$(echo "$ready" | python3 -c \
            "import sys,json; d=json.load(sys.stdin); print(d.get('${field}',''))" 2>/dev/null)
        [ -z "$value" ] && missing+=("$field")
    done
    # peer_version is optional until all images rebuild; warn only.
    peer_version=$(echo "$ready" | python3 -c \
        "import sys,json; print(json.load(sys.stdin).get('peer_version',''))" 2>/dev/null || true)
    if [ -z "$peer_version" ]; then
        info "${label}: ready event has no peer_version (optional)"
    fi

    if [ ${#missing[@]} -gt 0 ]; then
        fail "${label}: ready event missing fields: ${missing[*]}"
        fail "  got: ${ready}"
        return
    fi

    local event adapter fixture
    event=$(echo "$ready" | python3 -c "import sys,json; print(json.load(sys.stdin)['event'])")
    adapter=$(echo "$ready" | python3 -c "import sys,json; print(json.load(sys.stdin)['adapter'])")
    fixture=$(echo "$ready" | python3 -c "import sys,json; print(json.load(sys.stdin)['fixture'])")

    if [ "$event" != "ready" ]; then
        fail "${label}: event=${event}, want ready"
        return
    fi
    if [ "$adapter" != "$want_adapter" ]; then
        fail "${label}: adapter=${adapter}, want ${want_adapter}"
        return
    fi
    if [ "$fixture" != "$want_fixture" ]; then
        fail "${label}: fixture=${fixture}, want ${want_fixture}"
        return
    fi

    pass "${label}: ready event OK — adapter=${adapter}, fixture=${fixture}"
}

check_whois() {
    local label="$1" status="$2"
    at "whois.$(label_id "${label}")" "" "${ADAPTER}"
    case "${status:-skip}" in
        ok) pass "${label}: directed Who-Is → I-Am" ;;
        fail) fail "${label}: directed Who-Is → I-Am" ;;
        skip) info "${label}: Who-Is probe skipped"; result not-tested "the Who-Is probe was skipped (SMOKE_WHOIS=0 or a BBMD)" ;;
        *) info "${label}: Who-Is probe status unknown (${status})"; result not-tested "Who-Is probe status unknown: ${status}" ;;
    esac
}

check_binary() {
    local image="$1" bin="$2"
    at "binary.$(echo "${bin}" | tr '_' '-')" "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "${image}" -c "command -v ${bin}" >/dev/null 2>&1; then
        pass "binary ${bin} in ${image}"
    else
        fail "binary ${bin} MISSING in ${image}"
    fi
}

check_fixture_file() {
    local image="$1" path="$2"
    at "fixture.$(basename "${path}" .json)" "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "${image}" -c "test -f ${path}" >/dev/null 2>&1; then
        pass "fixture ${path} in ${image}"
    else
        fail "fixture ${path} MISSING in ${image}"
    fi
}

# check_licences <image> <path>...: each path is a non-empty licence directory
# or file in the image (THIRD_PARTY_NOTICES.md: /licenses/<component>/).
check_licences() {
    local image="$1" p script="true"
    shift
    at files.licence-texts "" "${ADAPTER}"
    for p in "$@"; do script="${script} && test -n \"\$(ls ${p})\""; done
    if docker run --rm --entrypoint sh "${image}" -c "${script}" >/dev/null 2>&1; then
        pass "licences in ${image}: $*"
    else
        fail "licences MISSING in ${image}: $*"
    fi
}

# ===========================================================================
if [ -n "$SMOKE_ONLY" ]; then
    info "SMOKE_ONLY=${SMOKE_ONLY}"
fi
if [ "$SMOKE_WHOIS" = "1" ]; then
    info "SMOKE_WHOIS=1 (directed Who-Is probe enabled)"
else
    info "SMOKE_WHOIS=0 (directed Who-Is probe disabled)"
fi

info "=== Images ==="
if want_adapter bacnet-stack; then
    at image.present "" bacnet-stack
    if image_exists "$BACNET_STACK_IMAGE"; then
        pass "image present: ${BACNET_STACK_IMAGE}"
    else
        fail "image missing: ${BACNET_STACK_IMAGE}"
    fi
fi
if want_adapter bacpypes3; then
    at image.present "" bacpypes3
    if image_exists "$BACPYPES3_IMAGE"; then
        pass "image present: ${BACPYPES3_IMAGE}"
    else
        fail "image missing: ${BACPYPES3_IMAGE}"
    fi
fi
if want_adapter bacpypes; then
    at image.present "" bacpypes
    if image_exists "$BACPYPES_IMAGE"; then
        pass "image present: ${BACPYPES_IMAGE}"
    else
        fail "image missing: ${BACPYPES_IMAGE}"
    fi
fi
if want_adapter bacnet4j; then
    at image.present "" bacnet4j
    if image_exists "$BACNET4J_IMAGE"; then
        pass "image present: ${BACNET4J_IMAGE}"
    else
        fail "image missing: ${BACNET4J_IMAGE}"
    fi
fi
if want_adapter worldiety; then
    at image.present "" worldiety
    if image_exists "$WORLDIETY_IMAGE"; then
        pass "image present: ${WORLDIETY_IMAGE}"
    else
        fail "image missing: ${WORLDIETY_IMAGE}"
    fi
fi
if want_adapter sysiobacnet; then
    at image.present "" sysiobacnet
    if image_exists "$SYSIOBACNET_IMAGE"; then
        pass "image present: ${SYSIOBACNET_IMAGE}"
    else
        fail "image missing: ${SYSIOBACNET_IMAGE}"
    fi
fi
if want_adapter cbsigma; then
    at image.present "" cbsigma
    if image_exists "$CBSIGMA_IMAGE"; then
        pass "image present: ${CBSIGMA_IMAGE}"
    else
        fail "image missing: ${CBSIGMA_IMAGE}"
    fi
fi
if want_adapter ulbios; then
    at image.present "" ulbios
    if image_exists "$ULBIOS_IMAGE"; then
        pass "image present: ${ULBIOS_IMAGE}"
    else
        fail "image missing: ${ULBIOS_IMAGE}"
    fi
fi
if want_adapter bacnet-js; then
    at image.present "" bacnet-js
    if image_exists "$BACNET_JS_IMAGE"; then
        pass "image present: ${BACNET_JS_IMAGE}"
    else
        fail "image missing: ${BACNET_JS_IMAGE}"
    fi
fi
if want_adapter bip-router; then
    at image.present "" bip-router
    if image_exists "$BIP_ROUTER_IMAGE"; then
        pass "image present: ${BIP_ROUTER_IMAGE}"
    elif [ "${BIP_ROUTER_REQUIRED:-}" != "" ]; then
        fail "image missing: ${BIP_ROUTER_IMAGE}"
    else
        info "bip-router image absent; skipping"
        result not-tested "the image is absent"
    fi
fi
if want_adapter bacnet-stack-sc; then
    at image.present "" bacnet-stack-sc
    if image_exists "$BACNET_STACK_SC_IMAGE"; then
        pass "image present: ${BACNET_STACK_SC_IMAGE}"
    else
        fail "image missing: ${BACNET_STACK_SC_IMAGE}"
    fi
fi
if want_adapter bacnet-stack-router; then
    at image.present "" bacnet-stack-router
    if image_exists "$BACNET_STACK_ROUTER_IMAGE"; then
        pass "image present: ${BACNET_STACK_ROUTER_IMAGE}"
    elif [ "${BACNET_STACK_ROUTER_REQUIRED:-}" != "" ]; then
        fail "image missing: ${BACNET_STACK_ROUTER_IMAGE}"
    else
        info "bacnet-stack-router image absent; skipping"
        result not-tested "the image is absent"
    fi
fi

if want_adapter bacnet-stack && image_exists "$BACNET_STACK_IMAGE"; then
    ADAPTER=bacnet-stack
    info ""
    info "=== bacnet-stack ==="
    check_binary "$BACNET_STACK_IMAGE" device_server
    at files.entrypoint "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$BACNET_STACK_IMAGE" -c "test -f /usr/local/bin/run_server.py" >/dev/null 2>&1; then
        pass "run_server.py in ${BACNET_STACK_IMAGE}"
    else
        fail "run_server.py MISSING in ${BACNET_STACK_IMAGE}"
    fi
    check_fixture_file "$BACNET_STACK_IMAGE" /fixtures/device/device-baseline-v2.json
    check_fixture_file "$BACNET_STACK_IMAGE" /fixtures/device/device-baseline-v9.json
    check_licences "$BACNET_STACK_IMAGE" /licenses/bacnet-stack /licenses/bacnet-interop/LICENSE /licenses/THIRD_PARTY_NOTICES.md
    ready=""; whois=""
    run_start_server ready whois "$BACNET_STACK_IMAGE" 47881
    check_ready_event "bacnet-stack device server" "$ready" "bacnet-stack" "device-baseline-v2"
    check_whois "bacnet-stack device server" "$whois"
fi

if want_adapter bacpypes3 && image_exists "$BACPYPES3_IMAGE"; then
    ADAPTER=bacpypes3
    info ""
    info "=== BACpypes3 ==="
    check_fixture_file "$BACPYPES3_IMAGE" /fixtures/device/device-baseline-v2.json
    check_licences "$BACPYPES3_IMAGE" /licenses/bacpypes3 /licenses/bacnet-interop/LICENSE /licenses/THIRD_PARTY_NOTICES.md
    at files.entrypoint "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$BACPYPES3_IMAGE" -c "test -f /usr/local/bin/device_server.py" >/dev/null 2>&1; then
        pass "device_server.py in ${BACPYPES3_IMAGE}"
    else
        fail "device_server.py MISSING in ${BACPYPES3_IMAGE}"
    fi
    ready=""; whois=""
    run_start_server ready whois "$BACPYPES3_IMAGE" 47882
    check_ready_event "bacpypes3 device server" "$ready" "bacpypes3" "device-baseline-v2"
    check_whois "bacpypes3 device server" "$whois"
    ready=""; whois=""
    run_start_server ready whois "$BACPYPES3_IMAGE" 47883 -e BACNET_BBMD=1
    check_ready_event "bacpypes3 BBMD device server" "$ready" "bacpypes3" "device-baseline-v2"
    check_whois "bacpypes3 BBMD device server" "$whois"
fi

if want_adapter bacpypes && image_exists "$BACPYPES_IMAGE"; then
    ADAPTER=bacpypes
    info ""
    info "=== BACpypes (legacy, bacpypes 0.x) ==="
    check_fixture_file "$BACPYPES_IMAGE" /fixtures/device/device-baseline-v2.json
    at files.entrypoint "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$BACPYPES_IMAGE" -c "test -f /usr/local/lib/bacpypes-adapter/device_server.py && test -f /usr/local/lib/bacpypes-adapter/client_driver.py" >/dev/null 2>&1; then
        pass "device_server.py and client_driver.py in ${BACPYPES_IMAGE}"
    else
        fail "device_server.py or client_driver.py MISSING in ${BACPYPES_IMAGE}"
    fi
    at files.licenses "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$BACPYPES_IMAGE" -c 'ls /opt/venv/lib/python3*/site-packages/bacpypes-"$BACPYPES_VERSION".dist-info/LICENSE' >/dev/null 2>&1; then
        pass "upstream licence in ${BACPYPES_IMAGE}"
    else
        fail "upstream licence MISSING in ${BACPYPES_IMAGE}"
    fi
    check_licences "$BACPYPES_IMAGE" /licenses/bacpypes /licenses/bacnet-interop/LICENSE /licenses/THIRD_PARTY_NOTICES.md
    ready=""; whois=""
    run_start_server ready whois "$BACPYPES_IMAGE" 47891
    check_ready_event "bacpypes device server" "$ready" "bacpypes" "device-baseline-v2"
    check_whois "bacpypes device server" "$whois"
    ready=""; whois=""
    run_start_server ready whois "$BACPYPES_IMAGE" 47892 -e BACNET_BBMD=1
    check_ready_event "bacpypes BBMD device server" "$ready" "bacpypes" "device-baseline-v2"
    check_whois "bacpypes BBMD device server" "$whois"
fi

if want_adapter bacnet4j && image_exists "$BACNET4J_IMAGE"; then
    ADAPTER=bacnet4j
    info ""
    info "=== BACnet4J ==="
    check_fixture_file "$BACNET4J_IMAGE" /fixtures/device/device-baseline-v2.json
    check_licences "$BACNET4J_IMAGE" /licenses/bacnet4j /licenses/bacnet-interop/LICENSE /licenses/THIRD_PARTY_NOTICES.md
    at files.entrypoint "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$BACNET4J_IMAGE" -c "test -f /usr/local/lib/device_server.jar" >/dev/null 2>&1; then
        pass "device_server.jar in ${BACNET4J_IMAGE}"
    else
        fail "device_server.jar MISSING in ${BACNET4J_IMAGE}"
    fi
    ready=""; whois=""
    run_start_server ready whois "$BACNET4J_IMAGE" 47884
    check_ready_event "bacnet4j device server" "$ready" "bacnet4j" "device-baseline-v2"
    check_whois "bacnet4j device server" "$whois"
    ready=""; whois=""
    run_start_server ready whois "$BACNET4J_IMAGE" 47885 -e BACNET_BBMD=1
    check_ready_event "bacnet4j BBMD device server" "$ready" "bacnet4j" "device-baseline-v2"
    check_whois "bacnet4j BBMD device server" "$whois"
fi

if want_adapter worldiety && image_exists "$WORLDIETY_IMAGE"; then
    ADAPTER=worldiety
    info ""
    info "=== Worldiety ==="
    check_fixture_file "$WORLDIETY_IMAGE" /fixtures/device/device-baseline-v2.json
    check_binary "$WORLDIETY_IMAGE" device_server
    check_licences "$WORLDIETY_IMAGE" /licenses/github.com/worldiety/bacnet /licenses/bacnet-interop/LICENSE /licenses/THIRD_PARTY_NOTICES.md
    ready=""; whois=""
    run_start_server ready whois "$WORLDIETY_IMAGE" 47886
    check_ready_event "worldiety device server" "$ready" "worldiety" "device-baseline-v2"
    check_whois "worldiety device server" "$whois"
fi

if want_adapter sysiobacnet && image_exists "$SYSIOBACNET_IMAGE"; then
    ADAPTER=sysiobacnet
    info ""
    info "=== System.IO.BACnet ==="
    check_fixture_file "$SYSIOBACNET_IMAGE" /fixtures/device/device-baseline-v2.json
    check_binary "$SYSIOBACNET_IMAGE" dotnet
    check_licences "$SYSIOBACNET_IMAGE" /licenses/sysiobacnet /licenses/bacnet-interop/LICENSE /licenses/THIRD_PARTY_NOTICES.md
    at files.entrypoint "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$SYSIOBACNET_IMAGE" -c "test -f /usr/local/lib/sysiobacnet/device_server.dll && test -f /usr/local/lib/sysiobacnet/BACnet.dll" >/dev/null 2>&1; then
        pass "device_server.dll and BACnet.dll in ${SYSIOBACNET_IMAGE}"
    else
        fail "device_server.dll or BACnet.dll MISSING in ${SYSIOBACNET_IMAGE}"
    fi
    ready=""; whois=""
    run_start_server ready whois "$SYSIOBACNET_IMAGE" 47887
    check_ready_event "sysiobacnet device server" "$ready" "sysiobacnet" "device-baseline-v2"
    check_whois "sysiobacnet device server" "$whois"
fi

if want_adapter cbsigma && image_exists "$CBSIGMA_IMAGE"; then
    ADAPTER=cbsigma
    info ""
    info "=== cB-Sigma ==="
    check_fixture_file "$CBSIGMA_IMAGE" /fixtures/device/device-baseline-v2.json
    check_binary "$CBSIGMA_IMAGE" device_server
    at files.licenses "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$CBSIGMA_IMAGE" -c "test -f /licenses/github.com/cB-Sigma/bacnet/LICENSE && test -f /licenses/github.com/cB-Sigma/bacnet-sim/LICENSE" >/dev/null 2>&1; then
        pass "upstream licences in ${CBSIGMA_IMAGE}"
    else
        fail "upstream licences MISSING in ${CBSIGMA_IMAGE}"
    fi
    ready=""; whois=""
    run_start_server ready whois "$CBSIGMA_IMAGE" 47888
    check_ready_event "cbsigma device server" "$ready" "cbsigma" "device-baseline-v2"
    check_whois "cbsigma device server" "$whois"
    ready=""; whois=""
    run_start_server ready whois "$CBSIGMA_IMAGE" 47889 -e CBSIGMA_ROLE=sim
    check_ready_event "cbsigma sim device server" "$ready" "cbsigma" "device-baseline-v2"
    check_whois "cbsigma sim device server" "$whois"
    ready=""; whois=""
    run_start_server ready whois "$CBSIGMA_IMAGE" 47890 -e CBSIGMA_ROLE=sim -e BACNET_BBMD=1
    check_ready_event "cbsigma sim BBMD device server" "$ready" "cbsigma" "device-baseline-v2"
    check_whois "cbsigma sim BBMD device server" "$whois"
fi

if want_adapter ulbios && image_exists "$ULBIOS_IMAGE"; then
    ADAPTER=ulbios
    info ""
    info "=== ulbios ==="
    check_fixture_file "$ULBIOS_IMAGE" /fixtures/device/device-baseline-v2.json
    check_fixture_file "$ULBIOS_IMAGE" /scenarios/server-baseline-v1.json
    check_binary "$ULBIOS_IMAGE" ulbios
    at files.licenses "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$ULBIOS_IMAGE" -c "test -f /licenses/github.com/ulbios/bacnet/LICENSE" >/dev/null 2>&1; then
        pass "upstream licence in ${ULBIOS_IMAGE}"
    else
        fail "upstream licence MISSING in ${ULBIOS_IMAGE}"
    fi
    ready=""; whois=""
    run_start_server ready whois "$ULBIOS_IMAGE" 47891
    check_ready_event "ulbios device server" "$ready" "ulbios" "device-baseline-v2"
    check_whois "ulbios device server" "$whois"
    # Client mode: the ready and done lines of a run without a target (the
    # one scenario is unsupported, so nothing is sent).
    at client.lines "" "${ADAPTER}"
    client_out=$(docker run --rm "$ULBIOS_IMAGE" client --device 1234 \
        --scenarios /scenarios/server-baseline-v1.json --only who-is.range 2>/dev/null || true)
    if printf '%s\n' "$client_out" | head -1 | grep -q '"mode":"client"' \
        && printf '%s\n' "$client_out" | tail -1 | grep -q '"event":"done"'; then
        pass "ulbios client mode: ready and done lines"
    else
        fail "ulbios client mode output: ${client_out}"
    fi
fi

if want_adapter bacnet-js && image_exists "$BACNET_JS_IMAGE"; then
    ADAPTER=bacnet-js
    info ""
    info "=== bacnet-js ==="
    check_fixture_file "$BACNET_JS_IMAGE" /fixtures/device/device-baseline-v2.json
    check_fixture_file "$BACNET_JS_IMAGE" /fixtures/device/device-server-v1.json
    check_fixture_file "$BACNET_JS_IMAGE" /scenarios/server-baseline-v1.json
    check_binary "$BACNET_JS_IMAGE" node
    at files.licenses "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$BACNET_JS_IMAGE" -c "test -f /licenses/@bacnet-js/client/LICENSE && test -f /licenses/debug/LICENSE && test -f /licenses/ms/license.md && test -f /licenses/iconv-lite/LICENSE && test -f /licenses/safer-buffer/LICENSE" >/dev/null 2>&1; then
        pass "upstream licences in ${BACNET_JS_IMAGE}"
    else
        fail "upstream licences MISSING in ${BACNET_JS_IMAGE}"
    fi
    # Client mode: a usage error exits 2 (docs/CLIENT_DRIVER_CONTRACT.md).
    at client.usage-error "" "${ADAPTER}"
    rc=0
    docker run --rm "$BACNET_JS_IMAGE" client --device 1234 --scenarios /scenarios/server-baseline-v1.json --fd-ttl 0 >/dev/null 2>&1 || rc=$?
    if [ "$rc" -eq 2 ]; then
        pass "client mode: usage error exits 2 in ${BACNET_JS_IMAGE}"
    else
        fail "client mode: usage error exited ${rc}, not 2, in ${BACNET_JS_IMAGE}"
    fi
    ready=""; whois=""
    run_start_server ready whois "$BACNET_JS_IMAGE" 47891
    check_ready_event "bacnet-js device server" "$ready" "bacnet-js" "device-baseline-v2"
    check_whois "bacnet-js device server" "$whois"
    ready=""; whois=""
    run_start_server ready whois "$BACNET_JS_IMAGE" 47892 -e FIXTURE=device-server-v1 -e DEVICE_FIXTURE_FILE=/fixtures/device/device-server-v1.json
    check_ready_event "bacnet-js device-server-v1 device server" "$ready" "bacnet-js" "device-server-v1"
    check_whois "bacnet-js device-server-v1 device server" "$whois"
fi

if want_adapter bip-router && image_exists "$BIP_ROUTER_IMAGE"; then
    ADAPTER=bip-router
    info ""
    info "=== bip-router ==="
    at files.entrypoint "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$BIP_ROUTER_IMAGE" -c "test -f /usr/local/bin/bip_router.py" >/dev/null 2>&1; then
        pass "bip_router.py in ${BIP_ROUTER_IMAGE}"
    else
        fail "bip_router.py MISSING in ${BIP_ROUTER_IMAGE}"
    fi
    check_licences "$BIP_ROUTER_IMAGE" /licenses/bacnet-interop/LICENSE /licenses/THIRD_PARTY_NOTICES.md
    ready=$(start_bip_router_smoke "$BIP_ROUTER_IMAGE")
    check_ready_event "bip-router" "$ready" "bip-router" "topology-router-v1"
elif want_adapter bip-router && [ "${BIP_ROUTER_REQUIRED:-}" != "" ]; then
    : # already failed above when required
elif [ -z "$SMOKE_ONLY" ] && ! image_exists "$BIP_ROUTER_IMAGE"; then
    info "bip-router image absent; skipping topology router smoke (build with make build-bip-router)"
fi

if want_adapter bacnet-stack-router && image_exists "$BACNET_STACK_ROUTER_IMAGE"; then
    ADAPTER=bacnet-stack-router
    info ""
    info "=== bacnet-stack-router ==="
    check_binary "$BACNET_STACK_ROUTER_IMAGE" bacnet-router
    check_licences "$BACNET_STACK_ROUTER_IMAGE" /licenses/bacnet-stack /licenses/bacnet-interop/LICENSE /licenses/THIRD_PARTY_NOTICES.md
    ready=$(start_bip_router_smoke "$BACNET_STACK_ROUTER_IMAGE")
    check_ready_event "bacnet-stack-router" "$ready" "bacnet-stack-router" "topology-router-v1"
elif [ -z "$SMOKE_ONLY" ] && ! image_exists "$BACNET_STACK_ROUTER_IMAGE" && [ "${BACNET_STACK_ROUTER_REQUIRED:-}" = "" ]; then
    info "bacnet-stack-router image absent; skipping native router smoke (build with make build-bacnet-stack-router)"
fi

# BACnet/SC: hub and device ready over TLS with a throwaway PKI. Its results
# go to the same REPORT_DIR as a results file of its own.
if want_adapter bacnet-stack-sc && image_exists "$BACNET_STACK_SC_IMAGE"; then
    ADAPTER=bacnet-stack-sc
    info ""
    info "=== bacnet-stack-sc ==="
    at sc.self-test "" bacnet-stack-sc
    if BACNET_STACK_SC_IMAGE="$BACNET_STACK_SC_IMAGE" "${SCRIPT_DIR}/sc-smoke.sh"; then
        pass "bacnet-stack-sc self-test (scripts/sc-smoke.sh)"
    else
        fail "bacnet-stack-sc self-test (scripts/sc-smoke.sh)"
    fi
fi

# Images outside the reference set, named by ADAPTER_IMAGE_<adapter>
# (own/*/README.md): the contract checks only, the same for every such image.
for var in $(compgen -e | grep -E '^ADAPTER_IMAGE_[a-z0-9_-]+$' || true); do
    name="${var#ADAPTER_IMAGE_}"
    image="${!var}"
    want_adapter "$name" || continue
    ADAPTER="$name"
    info ""
    info "=== ${name} (${image}) ==="
    if ! image_exists "$image"; then
        at image.present "" "${ADAPTER}"
        fail "${var}=${image}: no such image"
        continue
    fi
    # What the image says it runs (print-capabilities), for results.json.
    caps=$(docker run --rm "$image" print-capabilities 2>/dev/null | head -1 || true)
    if up=$(printf '%s' "$caps" | jq -er '.upstream | select(.version) | [.version, (.revision // ""), (.independentEngine != false)] | @tsv' 2>/dev/null); then
        IFS=$'\t' read -r up_version up_revision up_independent <<<"$up"
        implementation "$name" "$up_version" "$up_revision" "$up_independent"
        info "${name}: $(printf '%s' "$caps" | jq -r '.upstream.name // "upstream"') ${up_version} (${up_revision:-no revision}), independent: ${up_independent}"
    else
        info "${name}: no upstream version from print-capabilities"
    fi
    check_fixture_file "$image" /fixtures/device/device-baseline-v2.json
    check_fixture_file "$image" /fixtures/device/device-server-v1.json
    check_fixture_file "$image" /scenarios/server-baseline-v1.json
    at files.licenses "" "${ADAPTER}"
    if docker run --rm --entrypoint sh "$image" -c "test -n \"\$(ls /licenses)\"" >/dev/null 2>&1; then
        pass "licences in ${image}"
    else
        fail "licences MISSING in ${image}"
    fi
    at client.usage-error "" "${ADAPTER}"
    rc=0
    docker run --rm "$image" client --device 1234 --scenarios /scenarios/server-baseline-v1.json --fd-ttl 0 >/dev/null 2>&1 || rc=$?
    if [ "$rc" -eq 2 ]; then
        pass "client mode: usage error exits 2 in ${image}"
    else
        fail "client mode: usage error exited ${rc}, not 2, in ${image}"
    fi
    at client.lines "" "${ADAPTER}"
    client_out=$(docker run --rm "$image" client --device 1234 \
        --scenarios /scenarios/server-baseline-v1.json --only rp.device.object-name 2>/dev/null || true)
    if printf '%s\n' "$client_out" | head -1 | grep -q '"mode":"client"' \
        && printf '%s\n' "$client_out" | tail -1 | grep -q '"event":"done"'; then
        pass "${name} client mode: ready and done lines"
    else
        fail "${name} client mode output: ${client_out}"
    fi
    ready=""; whois=""
    run_start_server ready whois "$image" 47893
    check_ready_event "${name} device server" "$ready" "$name" "device-baseline-v2"
    check_whois "${name} device server" "$whois"
    ready=""; whois=""
    run_start_server ready whois "$image" 47894 -e FIXTURE=device-server-v1 -e DEVICE_FIXTURE_FILE=/fixtures/device/device-server-v1.json
    check_ready_event "${name} device-server-v1 device server" "$ready" "$name" "device-server-v1"
    check_whois "${name} device-server-v1 device server" "$whois"
    ready=""; whois=""
    run_start_server ready whois "$image" 47895 -e BACNET_BBMD=1 -e FIXTURE=device-server-v1 -e DEVICE_FIXTURE_FILE=/fixtures/device/device-server-v1.json
    check_ready_event "${name} BBMD device server" "$ready" "$name" "device-server-v1"
done

echo ""
echo -e "Results: ${GREEN}${PASS} passed${RESET}  ${RED}${FAIL} failed${RESET}"
results_close || FAIL=$((FAIL + 1))
[ "$FAIL" -eq 0 ]
