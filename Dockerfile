# Reports.Web engine image (trial).
# - Port 3107: PDF rendering API (POST /render/pdf with PREPEJ JSON, GET /health) by the C++ WebAssembly engine.
# - /opt/reports.web: browser runtime (designer, previewer, fonts, barcode) used by the samples.
#   `docker run --rm -v <volume>:/export ghcr.io/reportsweb/engine export-runtime` copies it into a volume.
# Without a license file the output carries a red "SAMPLE" mark. Mount the purchased license at
# /app/reports-web.license (or set PAO_REPORTS_LICENSE_FILE) to remove it.
FROM --platform=$BUILDPLATFORM node:22-alpine AS dependencies
ARG TARGETARCH
WORKDIR /app
COPY context/server/package.json ./
# Native preview modules belong to the target CPU, even when building on x64.
# Their optional packages contain prebuilt binaries; no build-host install script is needed.
RUN case "$TARGETARCH" in amd64) TARGET_CPU=x64 ;; arm64) TARGET_CPU=arm64 ;; *) exit 1 ;; esac \
    && npm install --omit=dev --ignore-scripts --os=linux --cpu=$TARGET_CPU --libc=musl --no-audit --no-fund \
    && test -d node_modules/@napi-rs/canvas-linux-$TARGET_CPU-musl

FROM --platform=$BUILDPLATFORM node:22-alpine AS assets
COPY context/server/ /app/
COPY --from=dependencies /app/node_modules /app/node_modules
COPY --from=dependencies /app/package-lock.json /app/package-lock.json
COPY context/reports.web/ /opt/reports.web/
COPY export-runtime /usr/local/bin/export-runtime
RUN chmod 0755 /usr/local/bin/export-runtime && chown -R root:root /app /opt/reports.web && chmod -R a+rX /app /opt/reports.web

FROM node:22-alpine
ARG VERSION=1.3.2

LABEL org.opencontainers.image.title="Reports.Web engine" \
      org.opencontainers.image.description="Reports.Web report engine (C++ WebAssembly): PREPEJ JSON to PDF over HTTP, plus the browser designer/previewer runtime. Trial build." \
      org.opencontainers.image.source="https://github.com/ReportsWeb/engine" \
      org.opencontainers.image.url="https://www.pao.ac/reports.web/" \
      org.opencontainers.image.vendor="Pao@Office" \
      org.opencontainers.image.licenses="LicenseRef-Pao-Reports-Web-Trial" \
      org.opencontainers.image.version="${VERSION}"

WORKDIR /app
COPY --from=assets /app/ /app/
COPY --from=assets /opt/reports.web/ /opt/reports.web/
COPY --from=assets /usr/local/bin/export-runtime /usr/local/bin/export-runtime

ENV REPORTS_ENGINE_ROOT=/app \
    REPORTS_ENGINE_PORT=3107 \
    NODE_ENV=production
EXPOSE 3107
USER node
HEALTHCHECK --interval=5s --timeout=3s --retries=20 \
  CMD node -e "fetch('http://127.0.0.1:3107/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "--max-old-space-size=1024", "server.mjs"]
