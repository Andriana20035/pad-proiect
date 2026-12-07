#!/usr/bin/env bash
# HEALTHCHECK pentru toate rolurile imaginii: GET /health pe portul serviciului (HEALTH_PORT).
# Fara curl/wget (imaginea JRE nu le are): HTTP/1.1 minimal peste /dev/tcp din bash.
set -euo pipefail
port="${HEALTH_PORT:-18080}"
exec 3<>"/dev/tcp/127.0.0.1/${port}"
printf 'GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n' >&3
IFS= read -r -t 2 status <&3
exec 3<&-
[[ "$status" == HTTP/1.?" 200"* ]]
