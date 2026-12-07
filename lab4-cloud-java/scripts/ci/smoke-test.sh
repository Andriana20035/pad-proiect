#!/usr/bin/env bash
# Verificarea publica dupa deploy. Esueaza (exit 1) daca:
#   - gateway-ul nu raspunde prin HTTPS, sau raspunde cu ALTA versiune decat cea desfasurata;
#   - /api/* nu functioneaza cu token sau functioneaza FARA token;
#   - /metrics este accesibil fara token; /admin/* este accesibil din Internet;
#   - HTTP nu redirectioneaza catre HTTPS.
# Folosire: LAB4_API_TOKEN=... smoke-test.sh <https://gateway> <versiune-asteptata>
set -euo pipefail
URL="${1%/}"; EXPECTED="$2"
: "${LAB4_API_TOKEN:?LAB4_API_TOKEN lipseste}"
c=(curl -sS --max-time 10)
[ "${CURL_INSECURE:-false}" = "true" ] && c+=(-k)
fail() { echo "::error title=Smoke test::$*"; exit 1; }
code() { "${c[@]}" -o /dev/null -w '%{http_code}' "$@"; }

ATTEMPTS="${SMOKE_ATTEMPTS:-40}"
echo "==> Astept versiunea $EXPECTED pe $URL/health"
live=false
for _ in $(seq 1 "$ATTEMPTS"); do
  body="$("${c[@]}" "$URL/health" 2>/dev/null || true)"
  if grep -q "\"version\":\"$EXPECTED\"" <<<"$body"; then live=true; echo "    $body"; break; fi
  sleep 3
done
$live || fail "versiunea $EXPECTED nu raspunde (ultimul raspuns: ${body:-niciunul})"

# Proxy-ul poate fi sus inaintea DW/storage (pe App Service repornesc separat): reincearca.
api=000
for _ in $(seq 1 30); do
  api="$(code -H "Authorization: Bearer $LAB4_API_TOKEN" "$URL/api/orders" || true)"
  [ "$api" = 200 ] && break; sleep 5
done
[ "$api" = 200 ] || fail "GET /api/orders cu token != 200 (ultimul cod: $api)"
[ "$(code "$URL/api/orders")" = 401 ] || fail "GET /api/orders fara token != 401"
[ "$(code "$URL/metrics")" = 401 ]    || fail "/metrics este public"
[ "$(code -X POST -H "Authorization: Bearer $LAB4_API_TOKEN" "$URL/admin/cache/invalidate")" = 403 ] || fail "/admin/ nu este blocat de nginx"
http_url="http://${URL#https://}"
[ "$(code "$http_url/health")" = 301 ] || fail "HTTP nu redirectioneaza catre HTTPS"
echo "Smoke test OK: $URL, versiunea $EXPECTED"
