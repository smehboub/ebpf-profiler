#!/usr/bin/env bash
set -euo pipefail

MODE="all"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --generate-only)
      MODE="generate"
      shift
      ;;
    --prewarm-deps)
      MODE="prewarm-deps"
      shift
      ;;
    --prewarm-contrib)
      MODE="prewarm-contrib"
      shift
      ;;
    --compile-only)
      MODE="compile"
      shift
      ;;
    *)
      break
      ;;
  esac
done

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${1:-${ROOT_DIR}/_work}"
OUTPUT_BIN="${2:-${WORK_DIR}/out/otelcol-contrib}"

WORK_DIR="$(cd "${WORK_DIR}" && pwd)"
mkdir -p "$(dirname "${OUTPUT_BIN}")"
OUTPUT_BIN="$(cd "$(dirname "${OUTPUT_BIN}")" && pwd)/$(basename "${OUTPUT_BIN}")"

CORE_DIR="${WORK_DIR}/opentelemetry-collector"
CONTRIB_DIR="${WORK_DIR}/opentelemetry-collector-contrib"
BUILD_DIR="${WORK_DIR}/_build"
BUILDER_CFG="${WORK_DIR}/builder-config.yaml"

GOBIN_DIR="$(go env GOPATH)/bin"
export PATH="${GOBIN_DIR}:${PATH}"

build_pkg_chunks() {
  local label="$1"
  local gc="$2"
  shift 2
  local pkgs=()
  local total=0
  local line
  while IFS= read -r line; do
    [[ -z "${line}" ]] && continue
    pkgs+=("${line}")
    if [[ "${#pkgs[@]}" -ge 400 ]]; then
      total=$((total + ${#pkgs[@]}))
      echo ">>> [${label}] Compiling chunk (${total} packages queued so far)..."
      CGO_ENABLED=0 \
      GOOS="${TARGETOS:-linux}" \
      GOARCH="${TARGETARCH:-amd64}" \
      GOMAXPROCS="${GOMAXPROCS:-2}" \
      GOGC="${gc}" \
      go build -trimpath -tags=grpcnotrace "${pkgs[@]}"
      pkgs=()
    fi
  done
  if [[ "${#pkgs[@]}" -gt 0 ]]; then
    total=$((total + ${#pkgs[@]}))
    echo ">>> [${label}] Compiling final chunk (${total} packages total)..."
    CGO_ENABLED=0 \
    GOOS="${TARGETOS:-linux}" \
    GOARCH="${TARGETARCH:-amd64}" \
    GOMAXPROCS="${GOMAXPROCS:-2}" \
    GOGC="${gc}" \
    go build -trimpath -tags=grpcnotrace "${pkgs[@]}"
  fi
}

if [[ "${MODE}" == "all" || "${MODE}" == "generate" ]]; then
  rm -rf "${BUILD_DIR}"

  if ! command -v builder >/dev/null 2>&1; then
    echo ">>> Installing go.opentelemetry.io/collector/cmd/builder@v0.167.0..."
    go install go.opentelemetry.io/collector/cmd/builder@v0.167.0
  fi

  echo ">>> Generating ${BUILDER_CFG} from contrib v0.167.0 cmd/otelcontribcol/builder-config.yaml..."
  awk -v build_dir="${BUILD_DIR}" '
    BEGIN { in_dist = 0; in_replaces = 0 }
    /^dist:/ {
      in_dist = 1
      print "dist:"
      print "  module: github.com/open-telemetry/opentelemetry-collector-contrib/cmd/otelcontribcol"
      print "  name: otelcol-contrib"
      print "  description: OpenTelemetry Collector Contrib (patched for OTLP profiles multi-tenancy)"
      print "  version: 0.167.0-profile-tenant"
      print "  output_path: " build_dir
      print "  build_tags: \"grpcnotrace\""
      next
    }
    in_dist {
      if ($0 ~ /^$/ || $0 ~ /^[[:space:]]/ || $0 ~ /^#/) {
        next
      }
      in_dist = 0
    }
    /^replaces:/ {
      in_replaces = 1
      next
    }
    !in_replaces {
      print $0
    }
  ' "${CONTRIB_DIR}/cmd/otelcontribcol/builder-config.yaml" > "${BUILDER_CFG}"

  cat >> "${BUILDER_CFG}" <<EOF

replaces:
  - go.opentelemetry.io/collector/pdata/pprofile => ${CORE_DIR}/pdata/pprofile
  - go.opentelemetry.io/collector/exporter/exporterhelper/xexporterhelper => ${CORE_DIR}/exporter/exporterhelper/xexporterhelper
  - github.com/open-telemetry/opentelemetry-collector-contrib/processor/partitioningprocessor => ${CONTRIB_DIR}/processor/partitioningprocessor
EOF

  echo ">>> Running ocb (builder --skip-compilation)..."
  builder --skip-compilation --config "${BUILDER_CFG}"

  (
    cd "${BUILD_DIR}"
    go mod tidy
  )
fi

if [[ "${MODE}" == "prewarm-deps" ]]; then
  echo ">>> Pre-warming non-contrib dependency packages (GOGC=${PREWARM_GOGC:-100})..."
  (
    cd "${BUILD_DIR}"
    CGO_ENABLED=0 GOOS="${TARGETOS:-linux}" GOARCH="${TARGETARCH:-amd64}" \
      go list -deps -tags=grpcnotrace . \
      | grep -v '^github\.com/open-telemetry/opentelemetry-collector-contrib/' \
      | grep -v '^\.' \
      | build_pkg_chunks "prewarm-deps" "${PREWARM_GOGC:-100}"
  )
fi

if [[ "${MODE}" == "prewarm-contrib" ]]; then
  echo ">>> Pre-warming contrib component packages (GOGC=${PREWARM_GOGC:-100})..."
  (
    cd "${BUILD_DIR}"
    CGO_ENABLED=0 GOOS="${TARGETOS:-linux}" GOARCH="${TARGETARCH:-amd64}" \
      go list -deps -tags=grpcnotrace . \
      | grep '^github\.com/open-telemetry/opentelemetry-collector-contrib/' \
      | grep -v '/cmd/otelcontribcol$' \
      | build_pkg_chunks "prewarm-contrib" "${PREWARM_GOGC:-100}"
  )
fi

if [[ "${MODE}" == "all" || "${MODE}" == "compile" ]]; then
  echo ">>> Building full otelcol-contrib binary (GOOS=${TARGETOS:-linux} GOARCH=${TARGETARCH:-amd64} GOMAXPROCS=${GOMAXPROCS:-2} GOGC=${GOGC:-50})..."
  (
    cd "${BUILD_DIR}"
    CGO_ENABLED=0 \
    GOOS="${TARGETOS:-linux}" \
    GOARCH="${TARGETARCH:-amd64}" \
    GOMAXPROCS="${GOMAXPROCS:-2}" \
    GOGC="${GOGC:-50}" \
    go build -trimpath -tags=grpcnotrace -ldflags="-s -w" -o "${OUTPUT_BIN}" .
  )

  echo ">>> Built ${OUTPUT_BIN}"
  ls -lh "${OUTPUT_BIN}"
fi
