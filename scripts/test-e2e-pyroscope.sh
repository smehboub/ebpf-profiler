#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${1:-ghcr.io/smehboub/otelcol-contrib:0.167.0-profile-tenant}"

NET_NAME="otelcol-e2e-net-$$"
PYRO_CONTAINER="pyroscope-e2e-$$"
OTEL_CONTAINER="otelcol-e2e-$$"
SENDER_BIN="/tmp/otel-e2e-sender-$$"

cleanup() {
  docker rm -f "${OTEL_CONTAINER}" "${PYRO_CONTAINER}" >/dev/null 2>&1 || true
  docker network rm "${NET_NAME}" >/dev/null 2>&1 || true
  rm -f "${SENDER_BIN}"
}
trap cleanup EXIT

echo "=== [1/5] Validate binary version & 4-pipeline config (Protocol B) ==="
docker run --rm --platform linux/amd64 "${IMAGE}" --version

docker run --rm --platform linux/amd64 \
  -v "${ROOT_DIR}/test/e2e/validate-config.yaml:/etc/otelcol-contrib/validate-config.yaml:ro" \
  "${IMAGE}" \
  validate --config=/etc/otelcol-contrib/validate-config.yaml --feature-gates=service.profilesSupport

echo "=== [2/5] Building OTLP profiles E2E sender ==="
(
  cd "${ROOT_DIR}/test/e2e/sender"
  go build -o "${SENDER_BIN}" .
)

echo "=== [3/5] Starting isolated Docker network, Pyroscope 2.5.1, and otelcol-contrib ==="
docker network create "${NET_NAME}" >/dev/null

docker run -d --rm \
  --name "${PYRO_CONTAINER}" \
  --network "${NET_NAME}" \
  --network-alias pyroscope \
  -p 127.0.0.1::4040 \
  grafana/pyroscope:2.5.1 \
  -auth.multitenancy-enabled=true \
  -architecture.storage=v2 \
  -metastore.min-ready-duration=0 \
  -segment-writer.min-ready-duration=0 >/dev/null

PYRO_PORT="$(docker port "${PYRO_CONTAINER}" 4040/tcp | head -n1 | awk -F: '{print $NF}')"
PYRO_URL="http://127.0.0.1:${PYRO_PORT}"

echo "Waiting for Pyroscope readiness at ${PYRO_URL}/ready..."
for i in $(seq 1 90); do
  if curl -sf "${PYRO_URL}/ready" >/dev/null 2>&1; then
    break
  fi
  if [[ "$i" == "90" ]]; then
    echo "ERROR: Pyroscope failed to become ready"
    docker logs "${PYRO_CONTAINER}" || true
    exit 1
  fi
  sleep 1
done
echo "Pyroscope is ready."

docker run -d --rm \
  --name "${OTEL_CONTAINER}" \
  --network "${NET_NAME}" \
  --network-alias otelcol \
  -p 127.0.0.1::4317 \
  -p 127.0.0.1::13133 \
  -v "${ROOT_DIR}/test/e2e/collector-e2e-config.yaml:/etc/otelcol-contrib/config.yaml:ro" \
  "${IMAGE}" \
  --config=/etc/otelcol-contrib/config.yaml \
  --feature-gates=service.profilesSupport >/dev/null

OTLP_PORT="$(docker port "${OTEL_CONTAINER}" 4317/tcp | head -n1 | awk -F: '{print $NF}')"
HEALTH_PORT="$(docker port "${OTEL_CONTAINER}" 13133/tcp | head -n1 | awk -F: '{print $NF}')"

echo "Waiting for otelcol-contrib health check at http://127.0.0.1:${HEALTH_PORT}..."
for i in $(seq 1 30); do
  if curl -sf "http://127.0.0.1:${HEALTH_PORT}/" >/dev/null 2>&1; then
    break
  fi
  if [[ "$i" == "30" ]]; then
    echo "ERROR: otelcol-contrib failed health check"
    docker logs "${OTEL_CONTAINER}" || true
    exit 1
  fi
  sleep 1
done
echo "otelcol-contrib is ready."

echo "=== [4/5] Sending single 3-profile ExportProfilesServiceRequest (org-a, org-b, default) ==="
START_MS=$(( ($(date +%s) - 300) * 1000 ))
"${SENDER_BIN}" --endpoint "127.0.0.1:${OTLP_PORT}" --span-a "aaaaaaaaaaaaaaaa" --span-b "bbbbbbbbbbbbbbbb"

# Wait for batch flush (200ms) + Pyroscope segment flush across all 3 tenants
sleep 1
END_MS=$(( ($(date +%s) + 300) * 1000 ))
for i in $(seq 1 30); do
  A_OK=$(curl -sf -H "Content-Type: application/json" -H "X-Scope-OrgID: org-a" \
    -d "{\"name\":\"service_name\",\"start\":${START_MS},\"end\":${END_MS}}" \
    "${PYRO_URL}/querier.v1.QuerierService/LabelValues" | jq -r '.names // [] | length' 2>/dev/null || echo 0)
  B_OK=$(curl -sf -H "Content-Type: application/json" -H "X-Scope-OrgID: org-b" \
    -d "{\"name\":\"service_name\",\"start\":${START_MS},\"end\":${END_MS}}" \
    "${PYRO_URL}/querier.v1.QuerierService/LabelValues" | jq -r '.names // [] | length' 2>/dev/null || echo 0)
  D_OK=$(curl -sf -H "Content-Type: application/json" -H "X-Scope-OrgID: default" \
    -d "{\"name\":\"service_name\",\"start\":${START_MS},\"end\":${END_MS}}" \
    "${PYRO_URL}/querier.v1.QuerierService/LabelValues" | jq -r '.names // [] | length' 2>/dev/null || echo 0)
  if [[ "${A_OK}" -ge 1 && "${B_OK}" -ge 1 && "${D_OK}" -ge 1 ]]; then
    break
  fi
  if [[ "$i" == "30" ]]; then
    echo "ERROR: Timed out waiting for all 3 tenants in Pyroscope (A=${A_OK}, B=${B_OK}, D=${D_OK})"
    echo "--- otelcol logs ---"
    docker logs "${OTEL_CONTAINER}" || true
    echo "--- pyroscope logs ---"
    docker logs "${PYRO_CONTAINER}" || true
    exit 1
  fi
  sleep 1
done

echo "=== [5/5] Verifying Pyroscope multi-tenant isolation & SelectMergeSpanProfile ==="

# 1. Request without X-Scope-OrgID must return HTTP 401
NO_TENANT_STATUS="$(curl -s -o /tmp/pyro-unauth-$$ -w "%{http_code}" \
  -H "Content-Type: application/json" \
  -d "{\"name\":\"service_name\",\"start\":${START_MS},\"end\":${END_MS}}" \
  "${PYRO_URL}/querier.v1.QuerierService/LabelValues")"
NO_TENANT_BODY="$(cat /tmp/pyro-unauth-$$)"
rm -f "/tmp/pyro-unauth-$$"
echo "[check:no-header] HTTP ${NO_TENANT_STATUS}: ${NO_TENANT_BODY}"
if [[ "${NO_TENANT_STATUS}" != "401" ]]; then
  echo "ERROR: Expected HTTP 401 without X-Scope-OrgID, got ${NO_TENANT_STATUS}"
  exit 1
fi

query_services() {
  local org="$1"
  curl -sf -H "Content-Type: application/json" -H "X-Scope-OrgID: ${org}" \
    -d "{\"name\":\"service_name\",\"start\":${START_MS},\"end\":${END_MS}}" \
    "${PYRO_URL}/querier.v1.QuerierService/LabelValues"
}

query_span_profile() {
  local org="$1"
  local selector="$2"
  local span="$3"
  curl -sf -H "Content-Type: application/json" -H "X-Scope-OrgID: ${org}" \
    -d "{\"profileTypeID\":\"process_cpu:cpu:nanoseconds:cpu:nanoseconds\",\"labelSelector\":${selector},\"spanSelector\":[\"${span}\"],\"start\":${START_MS},\"end\":${END_MS}}" \
    "${PYRO_URL}/querier.v1.QuerierService/SelectMergeSpanProfile"
}

# 2. Check LabelValues per tenant
ORG_A_SVCS="$(query_services org-a)"
ORG_B_SVCS="$(query_services org-b)"
DEF_SVCS="$(query_services default)"

echo "[check:org-a:LabelValues] ${ORG_A_SVCS}"
echo "[check:org-b:LabelValues] ${ORG_B_SVCS}"
echo "[check:default:LabelValues] ${DEF_SVCS}"

[[ "$(echo "${ORG_A_SVCS}" | jq -c '.names | sort')" == '["svc-org-a"]' ]]
[[ "$(echo "${ORG_B_SVCS}" | jq -c '.names | sort')" == '["svc-org-b"]' ]]
[[ "$(echo "${DEF_SVCS}" | jq -c '.names | sort')" == '["svc-default"]' ]]

# 3. Check SelectMergeSpanProfile cross-tenant & span isolation
A_SPAN_A="$(query_span_profile org-a '"{service_name=\"svc-org-a\"}"' aaaaaaaaaaaaaaaa)"
A_SPAN_B="$(query_span_profile org-a '"{service_name=~\".+\"}"' bbbbbbbbbbbbbbbb)"
B_SPAN_B="$(query_span_profile org-b '"{service_name=\"svc-org-b\"}"' bbbbbbbbbbbbbbbb)"
B_SPAN_A="$(query_span_profile org-b '"{service_name=~\".+\"}"' aaaaaaaaaaaaaaaa)"

echo "[check:org-a:span_id_A] ${A_SPAN_A}"
echo "[check:org-a:span_id_B] ${A_SPAN_B}"
echo "[check:org-b:span_id_B] ${B_SPAN_B}"
echo "[check:org-b:span_id_A] ${B_SPAN_A}"

# Non-empty flamegraphs must have total > 0 and their own function name
[[ "$(echo "${A_SPAN_A}" | jq -r '(.flamegraph.total // 0) | tonumber > 0')" == "true" ]]
[[ "$(echo "${A_SPAN_A}" | jq -r '.flamegraph.names | index("func_org_a") != null')" == "true" ]]
[[ "$(echo "${A_SPAN_B}" | jq -r '(.flamegraph.total // 0) | tonumber == 0')" == "true" ]]

[[ "$(echo "${B_SPAN_B}" | jq -r '(.flamegraph.total // 0) | tonumber > 0')" == "true" ]]
[[ "$(echo "${B_SPAN_B}" | jq -r '.flamegraph.names | index("func_org_b") != null')" == "true" ]]
[[ "$(echo "${B_SPAN_A}" | jq -r '(.flamegraph.total // 0) | tonumber == 0')" == "true" ]]

echo ">>> E2E Pyroscope 2.5.1 multi-tenancy test PASSED!"
