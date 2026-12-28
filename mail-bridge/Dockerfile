# Proton Mail Bridge without a screen, from Proton's own package. The checksum is of the 3.27.3 package whose signature
# was verified against Proton's key (D51E 64D3 E63E DC3E EF78 64CE E2C7 5D68 E623 4B07).
FROM debian:bookworm-slim AS fetch
ARG VERSION=3.27.3
ARG SHA256=ebdb6a5a7fbe0671e474f9be313c973efef13087fab8441ad89021fa90d8e789
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates
RUN curl -fsSL -o /bridge.deb "https://github.com/ProtonMail/proton-bridge/releases/download/v${VERSION}/protonmail-bridge_${VERSION}-1_amd64.deb" \
 && echo "${SHA256}  /bridge.deb" | sha256sum -c -

FROM debian:bookworm-slim
COPY --from=fetch /bridge.deb /tmp/bridge.deb
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates gnupg pass socat tini /tmp/bridge.deb \
 && rm -rf /tmp/bridge.deb /var/lib/apt/lists/* \
 && useradd -u 10001 -m bridge
COPY --chmod=755 entrypoint.sh /entrypoint.sh
USER bridge
VOLUME /home/bridge
HEALTHCHECK --interval=60s --timeout=5s --start-period=60s CMD bash -c 'echo > /dev/tcp/127.0.0.1/1143' 2>/dev/null || exit 1
ENTRYPOINT ["tini", "-g", "--", "/entrypoint.sh"]
