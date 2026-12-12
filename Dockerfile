# syntax=docker/dockerfile:1

FROM alpine:3.25 AS certs
RUN apk --no-cache add ca-certificates

FROM golang:1.26-alpine AS builder
RUN apk --no-cache add bash git patch curl

RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    go install go.opentelemetry.io/collector/cmd/builder@v0.167.0

WORKDIR /src
COPY patches/ ./patches/
COPY scripts/ ./scripts/
RUN chmod +x ./scripts/*.sh

ARG TARGETOS=linux
ARG TARGETARCH=amd64
ARG GOMAXPROCS=2
ARG GOGC=50
ARG RUN_TESTS=false

RUN ./scripts/prepare-sources.sh /work

RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    if [ "${RUN_TESTS}" = "true" ]; then ./scripts/test-unit.sh /work; fi \
    && ./scripts/build-binary.sh --generate-only /work /out/otelcol-contrib

FROM builder AS prewarm-deps
ARG TARGETOS=linux
ARG TARGETARCH=amd64
ARG GOMAXPROCS=2
ARG PREWARM_GOGC=100
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    TARGETOS=${TARGETOS} TARGETARCH=${TARGETARCH} GOMAXPROCS=${GOMAXPROCS} PREWARM_GOGC=${PREWARM_GOGC} \
    ./scripts/build-binary.sh --prewarm-deps /work /out/otelcol-contrib

FROM prewarm-deps AS prewarm-contrib
ARG TARGETOS=linux
ARG TARGETARCH=amd64
ARG GOMAXPROCS=2
ARG PREWARM_GOGC=100
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    TARGETOS=${TARGETOS} TARGETARCH=${TARGETARCH} GOMAXPROCS=${GOMAXPROCS} PREWARM_GOGC=${PREWARM_GOGC} \
    ./scripts/build-binary.sh --prewarm-contrib /work /out/otelcol-contrib

FROM prewarm-contrib AS compile
ARG TARGETOS=linux
ARG TARGETARCH=amd64
ARG GOMAXPROCS=2
ARG GOGC=50
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    TARGETOS=${TARGETOS} TARGETARCH=${TARGETARCH} GOMAXPROCS=${GOMAXPROCS} GOGC=${GOGC} \
    ./scripts/build-binary.sh --compile-only /work /out/otelcol-contrib

FROM scratch

ARG USER_UID=10001
ARG USER_GID=10001
USER ${USER_UID}:${USER_GID}

COPY --from=certs /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=compile --chmod=755 /out/otelcol-contrib /otelcol-contrib
COPY config/config.yaml /etc/otelcol-contrib/config.yaml

ENTRYPOINT ["/otelcol-contrib"]
CMD ["--config=/etc/otelcol-contrib/config.yaml"]
EXPOSE 4317 4318 55679
