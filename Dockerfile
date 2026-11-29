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

# ---- Runtime ----
FROM node:22-bookworm-slim
# ffmpeg from Debian is built with chromaprint (intro detection), libzimg (HDR tonemapping), VAAPI and libass.
# VAAPI drivers: Intel iGPU (intel-media-va-driver, amd64 only) and AMD (mesa-va-drivers) for SKJOLD_HWACCEL=vaapi.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg ca-certificates tini mesa-va-drivers \
 && if [ "$(dpkg --print-architecture)" = "amd64" ]; then apt-get install -y --no-install-recommends intel-media-va-driver i965-va-driver; fi \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=server /src/server/node_modules ./server/node_modules
COPY --from=server /src/server/dist ./server/dist
COPY --from=server /src/server/package.json ./server/package.json
COPY --from=web /src/web/dist ./web/dist
ENV NODE_ENV=production \
    SKJOLD_DATA_DIR=/config \
    SKJOLD_WEB_DIR=/app/web/dist \
    SKJOLD_PORT=7979
VOLUME ["/config"]
EXPOSE 7979
HEALTHCHECK --interval=30s --timeout=5s CMD node -e "fetch('http://127.0.0.1:7979/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["node", "--disable-warning=ExperimentalWarning", "server/dist/index.js"]
