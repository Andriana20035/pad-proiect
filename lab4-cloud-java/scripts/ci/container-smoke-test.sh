#!/usr/bin/env bash
# Testeaza imaginea Docker INAINTE de publicare (job-ul docker-image din CI):
#   storage + DW A + DW B + proxy din aceeasi imagine, cu aceleasi restrictii ca in cloud
#   (read-only, fara capabilitati, LAB4_BLOCK_ADMIN ca pe App Service), apoi verifica:
#   - toate containerele ajung "healthy" (HEALTHCHECK-ul imaginii);
#   - procesul ruleaza ca UID 10001, nu root;
#   - /health raporteaza versiunea; /api cere token; /metrics cere token; /admin 403.
# Folosire: container-smoke-test.sh <imagine> <versiune>
set -euo pipefail
IMAGE="${1:?imagine}"; VERSION="${2:?versiune}"
NET="lab4-ci-$$"; TOKEN="ci-token-$$"; PORT=18080
names=(lab4-ci-storage lab4-ci-dw-a lab4-ci-dw-b lab4-ci-proxy)
harden=(--read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges:true)

cleanup() {
  for n in "${names[@]}"; do docker rm -f "$n" >/dev/null 2>&1 || true; done
  docker volume rm -f "$NET-data" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
}
fail() {
  echo "::error title=Container smoke test::$*"
  for n in "${names[@]}"; do echo "----- logs $n"; docker logs --tail 40 "$n" 2>&1 || true; done
  exit 1
}
trap cleanup EXIT

docker network create "$NET" >/dev/null
docker volume create "$NET-data" >/dev/null
docker run -d --name lab4-ci-storage --network "$NET" "${harden[@]}" -v "$NET-data:/app/data" \
  -e LAB3_DATA_FILE=/app/data/warehouse.properties -e HEALTH_PORT=9020 "$IMAGE" storage 9020 >/dev/null
for dw in a b; do
  port=$([ "$dw" = a ] && echo 9011 || echo 9012)
  docker run -d --name "lab4-ci-dw-$dw" --network "$NET" "${harden[@]}" \
    -e LAB3_STORAGE_URL=http://lab4-ci-storage:9020 -e HEALTH_PORT="$port" "$IMAGE" backend "$port" "dw-$dw" >/dev/null
done
docker run -d --name lab4-ci-proxy --network "$NET" "${harden[@]}" -p "127.0.0.1:$PORT:18080" \
  -e LAB3_BACKENDS=http://lab4-ci-dw-a:9011,http://lab4-ci-dw-b:9012 -e LAB4_API_TOKEN="$TOKEN" \
  -e LAB4_VERSION="$VERSION" -e LAB4_BLOCK_ADMIN=true -e HEALTH_PORT=18080 "$IMAGE" proxy >/dev/null

echo "==> Astept HEALTHCHECK-ul tuturor containerelor"
for n in "${names[@]}"; do
  for i in $(seq 1 45); do
    state="$(docker inspect -f '{{.State.Health.Status}}' "$n" 2>/dev/null || echo missing)"
    [ "$state" = healthy ] && { echo "    $n: healthy"; break; }
    [ "$i" = 45 ] && fail "$n nu a devenit healthy (stare: $state)"
    sleep 2
  done
done

uid="$(docker exec lab4-ci-proxy id -u)"
[ "$uid" = 10001 ] || fail "containerul ruleaza ca UID $uid, nu 10001"
echo "    UID in container: $uid (non-root)"

base="http://127.0.0.1:$PORT"
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
curl -fsS "$base/health" | grep -q "\"version\":\"$VERSION\"" || fail "/health nu raporteaza versiunea $VERSION"
[ "$(code -H "Authorization: Bearer $TOKEN" "$base/api/orders")" = 200 ] || fail "/api/orders cu token != 200"
[ "$(code -X PUT -H "Authorization: Bearer $TOKEN" "$base/api/orders/ORD-2001?status=READY")" = 200 ] || fail "PUT prin DW -> storage != 200"
[ "$(code "$base/api/orders")" = 401 ] || fail "/api/orders fara token != 401"
[ "$(code "$base/metrics")" = 401 ]    || fail "/metrics fara token != 401"
[ "$(code -X POST -H "Authorization: Bearer $TOKEN" "$base/admin/cache/invalidate")" = 403 ] || fail "/admin nu este blocat (LAB4_BLOCK_ADMIN)"
echo "Container smoke test OK: $IMAGE"
