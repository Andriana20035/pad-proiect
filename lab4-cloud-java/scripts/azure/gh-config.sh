#!/usr/bin/env bash
# Configureaza variabilele GitHub Actions pentru job-ul "deploy" din valorile reale
# (identitatea OIDC creata de bootstrap.sh + iesirile "terraform output").
# Ruleaza DUPA "terraform apply". Necesita: az login, gh auth login, terraform init facut.
#
# Folosire:  ./scripts/azure/gh-config.sh <owner/repo>
set -euo pipefail
# Git Bash pe Windows: nu transforma "/subscriptions/..." in cai de fisier.
export MSYS_NO_PATHCONV=1

REPO="${1:?Folosire: $0 <owner/repo>}"
PREFIX="${PREFIX:-pad-lab4}"
GH_ENVIRONMENT="${GH_ENVIRONMENT:-azure}"
TF_DIR="$(cd "$(dirname "$0")/../../infra/terraform" && pwd)"
# Git Bash: terraform.exe are nevoie de o cale Windows (D:/...), nu /d/...
command -v cygpath >/dev/null 2>&1 && TF_DIR="$(cygpath -m "$TF_DIR")"
TF=(terraform -chdir="$TF_DIR")

CLIENT_ID="$(az identity show -n "${PREFIX}-github-deploy" -g "${PREFIX}-tfstate-rg" --query clientId -o tsv)"
TENANT_ID="$(az account show --query tenantId -o tsv)"
SUB_ID="$(az account show --query id -o tsv)"

setvar() { echo "  $1=$2"; gh variable set "$1" --repo "$REPO" --body "$2"; }

echo "==> Environment GitHub: $GH_ENVIRONMENT"
gh api -X PUT "repos/$REPO/environments/$GH_ENVIRONMENT" --silent

OUT="$("${TF[@]}" output -json)"
o() { jq -r --arg k "$1" '.[$k].value // empty | if type == "object" then tojson else . end' <<<"$OUT"; }

echo "==> Variabile de repozitoriu"
setvar AZURE_CLIENT_ID       "$CLIENT_ID"
setvar AZURE_TENANT_ID       "$TENANT_ID"
setvar AZURE_SUBSCRIPTION_ID "$SUB_ID"
setvar AZURE_RESOURCE_GROUP  "$(o resource_group)"

if [ -n "$(o gateway_url)" ]; then
  echo "--> VM-uri (enable_vms = true)"
  setvar AZURE_EDGE_VM    "$(o edge_vm_name)"
  setvar AZURE_DATA_VM    "$(o data_vm_name)"
  setvar LAB4_GATEWAY_URL "$(o gateway_url)"
  if [ "$(o tls_mode)" = "letsencrypt" ]; then setvar LAB4_CURL_INSECURE false; else setvar LAB4_CURL_INSECURE true; fi
  setvar DEPLOY_VMS true
else
  setvar DEPLOY_VMS false
fi

if [ -n "$(o app_service_url)" ]; then
  echo "--> Azure App Service (enable_app_service = true)"
  setvar AZURE_WEBAPPS        "$(o app_service_apps)"
  setvar LAB4_APP_SERVICE_URL "$(o app_service_url)"
  setvar DEPLOY_APP_SERVICE true
else
  setvar DEPLOY_APP_SERVICE false
fi

echo "==> Secretul LAB4_API_TOKEN (acelasi ca api_token din terraform.tfvars)"
if [ -n "${LAB4_API_TOKEN:-}" ]; then
  gh secret set LAB4_API_TOKEN --repo "$REPO" --body "$LAB4_API_TOKEN"
else
  gh secret set LAB4_API_TOKEN --repo "$REPO"   # cere valoarea interactiv, nu apare in istoric
fi
echo "Gata. Urmatorul push pe main face deploy automat."
