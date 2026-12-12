#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${1:-${ROOT_DIR}/_work}"
OTEL_VERSION="v0.167.0"

mkdir -p "${WORK_DIR}"
WORK_DIR="$(cd "${WORK_DIR}" && pwd)"

CORE_DIR="${WORK_DIR}/opentelemetry-collector"
CONTRIB_DIR="${WORK_DIR}/opentelemetry-collector-contrib"

if [[ ! -d "${CORE_DIR}/.git" ]]; then
  echo ">>> Cloning open-telemetry/opentelemetry-collector (${OTEL_VERSION})..."
  git clone --depth 1 --branch "${OTEL_VERSION}" \
    https://github.com/open-telemetry/opentelemetry-collector.git "${CORE_DIR}"
else
  echo ">>> Resetting existing core checkout to ${OTEL_VERSION}..."
  git -C "${CORE_DIR}" reset --hard "${OTEL_VERSION}"
  git -C "${CORE_DIR}" clean -fdx
fi

if [[ ! -d "${CONTRIB_DIR}/.git" ]]; then
  echo ">>> Cloning open-telemetry/opentelemetry-collector-contrib (${OTEL_VERSION})..."
  git clone --depth 1 --branch "${OTEL_VERSION}" \
    https://github.com/open-telemetry/opentelemetry-collector-contrib.git "${CONTRIB_DIR}"
else
  echo ">>> Resetting existing contrib checkout to ${OTEL_VERSION}..."
  git -C "${CONTRIB_DIR}" reset --hard "${OTEL_VERSION}"
  git -C "${CONTRIB_DIR}" clean -fdx
fi

for p in "${ROOT_DIR}"/patches/core/*.patch; do
  echo ">>> Applying core patch: $(basename "${p}")"
  git -C "${CORE_DIR}" apply --whitespace=nowarn "${p}"
done

for p in "${ROOT_DIR}"/patches/contrib/*.patch; do
  echo ">>> Applying contrib patch: $(basename "${p}")"
  git -C "${CONTRIB_DIR}" apply --whitespace=nowarn "${p}"
done

# Wire partitioningprocessor to the locally patched pdata/pprofile module for go test.
(
  cd "${CONTRIB_DIR}/processor/partitioningprocessor"
  go mod edit -replace "go.opentelemetry.io/collector/pdata/pprofile=${CORE_DIR}/pdata/pprofile"
)

echo ">>> Patched sources prepared in ${WORK_DIR}"
