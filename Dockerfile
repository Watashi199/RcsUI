# syntax=docker/dockerfile:1.7@sha256:a57df69d0ea827fb7266491f2813635de6f17269be881f696fbfdf2d83dda33e
# RcsUI — image multi-stage (PLAN.md §10.2). Images épinglées par digest,
# mises à jour par Dependabot (.github/dependabot.yml).

# 1) Frontend SvelteKit (adapter-static)
FROM node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f AS web
WORKDIR /src/web
COPY web/package.json web/package-lock.json ./
RUN npm ci --ignore-scripts
COPY web/ ./
RUN npx svelte-kit sync && npm run build

# 2) Backend Go (pur Go, cross-compilation sans CGO)
FROM --platform=$BUILDPLATFORM golang:1.27-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS go
WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY cmd ./cmd
COPY internal ./internal
COPY web/embed.go web/embed_noweb.go ./web/
COPY --from=web /src/web/build ./web/build
ARG VERSION=dev
ARG RCLONE_VERSION=v1.76.0
ARG TARGETOS
ARG TARGETARCH
RUN --mount=type=cache,target=/root/.cache/go-build --mount=type=cache,target=/go/pkg/mod \
    CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath \
      -ldflags "-s -w -X main.version=${VERSION} -X github.com/rclone/rclone/fs.Version=${RCLONE_VERSION}" \
      -o /out/rcsui ./cmd/rcsui

# 3) Runtime : rsync + openssh-client, utilisateur non-root
FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
RUN apk add --no-cache rsync openssh-client ca-certificates tzdata tini su-exec shadow \
 && addgroup -S -g 1000 rcsui && adduser -S -D -u 1000 -G rcsui -h /home/rcsui rcsui \
 && mkdir -p /data && chown rcsui:rcsui /data
COPY --from=go /out/rcsui /usr/local/bin/rcsui
COPY deploy/entrypoint.sh /entrypoint.sh
RUN chmod 0755 /entrypoint.sh
ENV RCSUI_DATA_DIR=/data \
    RCSUI_LISTEN=:8080
VOLUME ["/data"]
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s CMD ["rcsui", "healthcheck"]
STOPSIGNAL SIGTERM
ENTRYPOINT ["/sbin/tini", "--", "/entrypoint.sh"]
CMD ["rcsui"]
