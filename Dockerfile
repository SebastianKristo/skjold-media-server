# ---- Build web client ----
FROM node:22-bookworm-slim AS web
WORKDIR /src/web
COPY web/package*.json ./
RUN npm ci || npm install
COPY web/ ./
RUN npm run build

# ---- Build server ----
FROM node:22-bookworm-slim AS server
WORKDIR /src/server
COPY server/package*.json ./
RUN npm ci || npm install
COPY server/ ./
RUN npm run build && npm prune --omit=dev

# Node runtime to copy into the Jellyfin image
FROM node:22-bookworm-slim AS noderuntime

# cloudflared for «Fjerntilgang via Skjold Cloud» (Skjold starts it itself with the tunnel token it gets from Skjold Cloud)
FROM debian:bookworm-slim AS cloudflared
ARG TARGETARCH
ARG CLOUDFLARED_VERSION=latest
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl \
 && if [ "$CLOUDFLARED_VERSION" = "latest" ]; then base=https://github.com/cloudflare/cloudflared/releases/latest/download; \
    else base=https://github.com/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION; fi \
 && curl -fsSL -o /cloudflared "$base/cloudflared-linux-${TARGETARCH:-amd64}" \
 && chmod +x /cloudflared && /cloudflared --version

# ---- Runtime: official Jellyfin image + Node 22 ----
# One container runs Skjold (port 7979) and the bundled Jellyfin engine, which Skjold starts as a child process
# bound to 127.0.0.1:8096 only (no extra public port – the base image's EXPOSE 8096 is only metadata, nothing listens publicly).
# jellyfin-ffmpeg (chromaprint, zscale tonemapping, VAAPI/QSV/NVENC drivers) is used by Skjold too.
FROM jellyfin/jellyfin:10.11.11@sha256:aefb67e6a7ff1debdd154a78a7bbb780fd0c873d8639210a7f6a2016ad2b35db
COPY --from=noderuntime /usr/local/bin/node /usr/local/bin/node
COPY --from=cloudflared /cloudflared /usr/local/bin/cloudflared
RUN apt-get update \
 && apt-get install -y --no-install-recommends tini ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && node --version
WORKDIR /app
COPY --from=server /src/server/node_modules ./server/node_modules
COPY --from=server /src/server/dist ./server/dist
COPY --from=server /src/server/package.json ./server/package.json
COPY --from=web /src/web/dist ./web/dist
# The base image preloads jemalloc for every process – Skjold re-adds it only for the Jellyfin child (see engine/jellyfin/managed.ts).
ENV NODE_ENV=production \
    LD_PRELOAD= \
    SKJOLD_DATA_DIR=/config \
    SKJOLD_WEB_DIR=/app/web/dist \
    SKJOLD_PORT=7979 \
    SKJOLD_ENGINE=jellyfin \
    SKJOLD_JELLYFIN_BIN=/jellyfin/jellyfin \
    SKJOLD_JELLYFIN_FFMPEG=/usr/lib/jellyfin-ffmpeg/ffmpeg \
    SKJOLD_FFMPEG=/usr/lib/jellyfin-ffmpeg/ffmpeg \
    SKJOLD_FFPROBE=/usr/lib/jellyfin-ffmpeg/ffprobe \
    XDG_CACHE_HOME=/config/cache
VOLUME ["/config"]
EXPOSE 7979
HEALTHCHECK --interval=30s --timeout=5s CMD node -e "fetch('http://127.0.0.1:7979/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["node", "--disable-warning=ExperimentalWarning", "server/dist/index.js"]
