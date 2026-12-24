# bacnet-interop BIP↔BIP topology router.
#
# Build from repository root:
#   docker buildx build --platform=linux/amd64 \
#       -f adapters/bip-router/Dockerfile \
#       -t bacnet-interop-bip-router:local .

ARG DEBIAN_DIGEST=sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c

FROM debian:bookworm-slim@${DEBIAN_DIGEST}

ARG ADAPTER_VERSION=dev

COPY adapters/apt.conf /etc/apt/apt.conf.d/80-otfabric
# tmpfs /tmp: Docker Desktop's default /tmp breaks apt-key/gpgv status-fd.
RUN --mount=type=tmpfs,target=/tmp \
    apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      iproute2 \
      python3 \
    && rm -rf /var/lib/apt/lists/* \
    && addgroup --system --gid 10001 adapter \
    && adduser --system --uid 10001 --ingroup adapter --no-create-home adapter

ENV ADAPTER_VERSION=${ADAPTER_VERSION} \
    BACNET_IP_PORT=47808 \
    BACNET_NETWORKS=1,2 \
    PYTHONUNBUFFERED=1

COPY adapters/bip-router/bip_router.py /usr/local/bin/bip_router.py
COPY adapters/bip-router/entrypoint.sh /usr/local/bin/entrypoint.sh
# Licence texts (THIRD_PARTY_NOTICES.md): this repository's code only.
COPY LICENSE /licenses/bacnet-interop/LICENSE
COPY THIRD_PARTY_NOTICES.md /licenses/THIRD_PARTY_NOTICES.md

RUN chmod 755 /usr/local/bin/bip_router.py /usr/local/bin/entrypoint.sh

# Cap_net_bind / broadcast: run as root for SO_BROADCAST on dual interfaces.
# Topology fixture only; not a production image.
USER root
EXPOSE 47808/udp

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
