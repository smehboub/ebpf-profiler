#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${1:-${ROOT_DIR}/_work}"
WORK_DIR="$(cd "${WORK_DIR}" && pwd)"

CORE_DIR="${WORK_DIR}/opentelemetry-collector"
CONTRIB_DIR="${WORK_DIR}/opentelemetry-collector-contrib"

echo "=== [1/4] Testing patched core: pdata/pprofile ==="
(
  cd "${CORE_DIR}/pdata/pprofile"
  go test -count=1 ./...
)

echo "=== [2/4] Testing patched core: exporter/exporterhelper/xexporterhelper ==="
(
  cd "${CORE_DIR}/exporter/exporterhelper/xexporterhelper"
  go test -count=1 ./...
)

echo "=== [3/4] Testing patched contrib: TestPartitionProfiles (incl. CheckDictionaryOrphans: true) ==="
(
  cd "${CONTRIB_DIR}/processor/partitioningprocessor"
  go test -count=1 -v -run TestPartitionProfiles ./...
)

echo "=== [4/4] Testing patched contrib: full processor/partitioningprocessor suite ==="
(
  cd "${CONTRIB_DIR}/processor/partitioningprocessor"
  go test -count=1 ./...
)

echo ">>> All Go unit tests passed!"
