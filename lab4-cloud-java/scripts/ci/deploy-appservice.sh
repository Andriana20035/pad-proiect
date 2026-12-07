#!/usr/bin/env bash
# Deploy pe Azure App Service: fiecare aplicatie primeste imaginea cu tag-ul commit-ului.
# Ordinea: storage -> dw-a -> dw-b -> proxy (proxy-ul ultimul, cu LAB4_VERSION = versiunea noua).
# Necesita "az login" (in CI: OIDC, rol Website Contributor pe resource group).
#
# Folosire: deploy-appservice.sh <resource-group> <apps-json> <image> <version>
#   apps-json = iesirea "terraform output -json app_service_apps",
#               ex. {"proxy":"pad-lab4-proxy-1a2b3c","dw-a":"...","dw-b":"...","storage":"..."}
set -euo pipefail
RG="$1"; APPS="$2"; IMAGE="$3"; VERSION="$4"

app() {
  local name
  name="$(jq -er --arg r "$1" '.[$r]' <<<"$APPS")" || { echo "::error::lipseste aplicatia '$1' in AZURE_WEBAPPS"; exit 1; }
  echo "$name"
}

for role in storage dw-a dw-b proxy; do
  name="$(app "$role")"
  echo "==> $role ($name): $IMAGE"
  if [ "$role" = proxy ]; then
    az webapp config appsettings set -g "$RG" -n "$name" --settings "LAB4_VERSION=$VERSION" -o none
  fi
  az webapp config set -g "$RG" -n "$name" --linux-fx-version "DOCKER|$IMAGE" -o none
  az webapp config show -g "$RG" -n "$name" --query linuxFxVersion -o tsv
done
echo "Imaginea $IMAGE a fost setata pe toate cele 4 aplicatii; smoke test-ul verifica pornirea."
