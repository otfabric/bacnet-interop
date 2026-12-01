# bacnet-interop BACnet/SC peer: upstream bacnet-stack built for the
# BACnet/SC datalink (Annex AB), unpatched.
#
# Build from repository root:
#   docker buildx build \
#       -f adapters/bacnet-stack-sc/Dockerfile \
#       -t bacnet-interop-bacnet-stack-sc:local .
#
# Roles (first argument, adapters/bacnet-stack-sc/README.md): "hub" runs
# apps/sc-hub (a hub function), "device" runs apps/server as a node of a
# hub. The certificates are the consumer's, mounted at /certs. Peer code retains its upstream license inside the image. No
# library under test may link against bacnet-stack or libwebsockets.

ARG DEBIAN_DIGEST=sha256:7b140f374b289a7c2befc338f42ebe6441b7ea838a042bbd5acbfca6ec875818

# ---------------------------------------------------------------------------
# Stage 1: libwebsockets and the bacnet-stack BACnet/SC apps
# ---------------------------------------------------------------------------
FROM debian:bookworm-slim@${DEBIAN_DIGEST} AS bacnet-stack-sc-build

ARG LIBWEBSOCKETS_REPO=https://github.com/warmcat/libwebsockets.git
# Tag v4.3.10, the v4.3-stable line upstream's BACnet/SC CI builds against
# (.github/workflows/bsc-tests-linux.yml at the bacnet-stack pin).
ARG LIBWEBSOCKETS_SHA=2288cf200bc1c28680765bd4f07e437356106c2d
ARG LIBWEBSOCKETS_VERSION=v4.3.10
ARG BACNET_STACK_REPO=https://github.com/bacnet-stack/bacnet-stack.git
# Tag bacnet-stack-1.7.0
ARG BACNET_STACK_SHA=03acade70f4586b4f9aacd77c13d63f6192a021c
ARG BACNET_STACK_VERSION=bacnet-stack-1.7.0

COPY adapters/apt.conf /etc/apt/apt.conf.d/80-otfabric
# tmpfs /tmp: Docker Desktop's default /tmp breaks apt-key/gpgv status-fd.
RUN --mount=type=tmpfs,target=/tmp \
    apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      cmake \
      gcc \
      git \
      libc6-dev \
      libcap-dev \
      libconfig-dev \
      libssl-dev \
      make \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
# libwebsockets with LWS_MAX_SMP=32: bacnet-stack runs one service thread per
# WebSocket server and client instance and asks for LWS_MAX_SMP > 1
# (src/bacnet/datalink/bsc/README.md at the pin).
RUN git clone --filter=blob:none "${LIBWEBSOCKETS_REPO}" libwebsockets \
    && cd libwebsockets \
    && git checkout --detach "${LIBWEBSOCKETS_SHA}" \
    && test "$(git rev-parse HEAD)" = "${LIBWEBSOCKETS_SHA}" \
    && cmake -S . -B build \
         -DCMAKE_BUILD_TYPE=Release \
         -DCMAKE_INSTALL_PREFIX=/opt/lws \
         -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
         -DLWS_MAX_SMP=32 \
         -DLWS_WITH_SSL=ON \
         -DLWS_WITH_MINIMAL_EXAMPLES=OFF \
         -DLWS_WITHOUT_TESTAPPS=ON \
         -DLWS_WITH_STATIC=OFF \
    && cmake --build build -j"$(nproc)" \
    && cmake --install build \
    && cp -a /opt/lws/include/. /usr/local/include/ \
    && cp -a /opt/lws/lib/. /usr/local/lib/

RUN git clone --filter=blob:none "${BACNET_STACK_REPO}" bacnet-stack \
    && cd bacnet-stack \
    && git checkout --detach "${BACNET_STACK_SHA}" \
    && test "$(git rev-parse HEAD)" = "${BACNET_STACK_SHA}"

# Build configuration only (no source patch): each app through the
# per-directory rule of apps/Makefile with BACDL=bsc.
ARG SC_APPS="sc-hub server"
ARG SC_TOOLS="bacschub bacserv"
RUN ldconfig \
    && for app in $SC_APPS; do make -C /src/bacnet-stack/apps BACDL=bsc "$app" || exit 1; done \
    && mkdir -p /src/tools \
    && for tool in $SC_TOOLS; do cp "/src/bacnet-stack/bin/$tool" /src/tools/ || exit 1; done

# ---------------------------------------------------------------------------
# Stage 2: minimal runtime image
# ---------------------------------------------------------------------------
FROM debian:bookworm-slim@${DEBIAN_DIGEST} AS runtime

COPY adapters/apt.conf /etc/apt/apt.conf.d/80-otfabric
RUN --mount=type=tmpfs,target=/tmp \
    apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      libcap2 \
      libconfig9 \
      libssl3 \
      python3 \
    && rm -rf /var/lib/apt/lists/* \
    && addgroup --system --gid 10001 adapter \
    && adduser --system --uid 10001 --ingroup adapter --no-create-home adapter

COPY --from=bacnet-stack-sc-build /opt/lws/lib/ /usr/local/lib/
COPY --from=bacnet-stack-sc-build /src/tools/ /usr/local/bin/
COPY adapters/bacnet-stack-sc/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY adapters/bacnet-stack-sc/run_sc.py /usr/local/bin/run_sc.py
# Licence texts (THIRD_PARTY_NOTICES.md): the upstreams' from licenses/ under
# /licenses/<component>/, this repository's under /licenses/bacnet-interop/.
COPY licenses/bacnet-stack /licenses/bacnet-stack
COPY licenses/libwebsockets /licenses/libwebsockets
COPY LICENSE /licenses/bacnet-interop/LICENSE
COPY THIRD_PARTY_NOTICES.md /licenses/THIRD_PARTY_NOTICES.md

RUN ldconfig \
    && chmod 755 /usr/local/bin/entrypoint.sh /usr/local/bin/run_sc.py \
    && ldd /usr/local/bin/bacschub | grep -q libwebsockets

ARG ADAPTER_VERSION=dev
ARG BACNET_STACK_VERSION=bacnet-stack-1.7.0
ARG LIBWEBSOCKETS_VERSION=v4.3.10
ENV ADAPTER_VERSION=${ADAPTER_VERSION} \
    BACNET_STACK_VERSION=${BACNET_STACK_VERSION} \
    LIBWEBSOCKETS_VERSION=${LIBWEBSOCKETS_VERSION} \
    BACNET_SC_PORT=4443 \
    BACNET_SC_CERTS=/certs \
    PYTHONUNBUFFERED=1

USER adapter
EXPOSE 4443/tcp

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
