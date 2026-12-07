#!/usr/bin/env bash
# Pregatirea unica (o singura data per abonament), INAINTE de primul "terraform apply".
# Creeaza un resource group separat, care NU este sters de "terraform destroy":
#   1) Storage Account + container "tfstate"  -> backend la distanta pentru starea Terraform
#   2) User-assigned managed identity + federated credential pentru GitHub Actions (OIDC)
#      -> CD face deploy prin "az vm run-command", fara SSH public si fara parole/chei in GitHub.
#
# Folosire:  ./scripts/azure/bootstrap.sh <owner/repo> [location]
#   ex.:     ./scripts/azure/bootstrap.sh ion-popescu/lab4-cloud-java westeurope
# Necesita: az login (cont cu rol Owner pe abonament, cazul Azure for Students).
set -euo pipefail
# Git Bash pe Windows: nu transforma "/subscriptions/..." in cai de fisier.
export MSYS_NO_PATHCONV=1

REPO="${1:?Folosire: $0 <owner/repo> [location]}"
LOCATION="${2:-westeurope}"
PREFIX="${PREFIX:-pad-lab4}"
STATE_RG="${PREFIX}-tfstate-rg"
GH_ENVIRONMENT="${GH_ENVIRONMENT:-azure}"
HERE="$(cd "$(dirname "$0")" && pwd)"
TF_DIR="$HERE/../../infra/terraform"

SUB_ID="$(az account show --query id -o tsv)"
TENANT_ID="$(az account show --query tenantId -o tsv)"
ME="$(az ad signed-in-user show --query id -o tsv)"
# Nume stabil si unic global (3-24 caractere, doar litere mici si cifre).
SUFFIX="$(printf '%s' "$SUB_ID" | sha1sum | cut -c1-8)"
SA_NAME="$(printf '%s' "${PREFIX//-/}tf${SUFFIX}" | cut -c1-24)"

echo "==> Resource group pentru stare: $STATE_RG ($LOCATION)"
az group create -n "$STATE_RG" -l "$LOCATION" --tags project=pad-lab4 purpose=tfstate -o none

echo "==> Storage account: $SA_NAME"
az storage account create -n "$SA_NAME" -g "$STATE_RG" -l "$LOCATION" \
  --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 \
  --allow-blob-public-access false --allow-shared-key-access false -o none
SA_ID="$(az storage account show -n "$SA_NAME" -g "$STATE_RG" --query id -o tsv)"
az role assignment create --assignee-object-id "$ME" --assignee-principal-type User \
  --role "Storage Blob Data Contributor" --scope "$SA_ID" -o none 2>/dev/null || true
az storage account blob-service-properties update --account-name "$SA_NAME" -g "$STATE_RG" \
  --enable-versioning true -o none

echo "==> Container tfstate (asteptam propagarea rolului, pana la ~2 minute)"
for _ in $(seq 1 12); do
  if az storage container create --name tfstate --account-name "$SA_NAME" --auth-mode login -o none 2>/dev/null; then
    break
  fi
  sleep 10
done

cat > "$TF_DIR/backend.hcl" <<EOF
resource_group_name  = "$STATE_RG"
storage_account_name = "$SA_NAME"
container_name       = "tfstate"
key                  = "lab4.tfstate"
use_azuread_auth     = true
EOF
echo "    scris: infra/terraform/backend.hcl"

echo "==> Identitate pentru GitHub Actions (OIDC): ${PREFIX}-github-deploy"
az identity create -n "${PREFIX}-github-deploy" -g "$STATE_RG" -l "$LOCATION" -o none
CLIENT_ID="$(az identity show -n "${PREFIX}-github-deploy" -g "$STATE_RG" --query clientId -o tsv)"
PRINCIPAL_ID="$(az identity show -n "${PREFIX}-github-deploy" -g "$STATE_RG" --query principalId -o tsv)"
az identity federated-credential create --name "github-${GH_ENVIRONMENT}" \
  --identity-name "${PREFIX}-github-deploy" --resource-group "$STATE_RG" \
  --issuer "https://token.actions.githubusercontent.com" \
  --subject "repo:${REPO}:environment:${GH_ENVIRONMENT}" \
  --audiences "api://AzureADTokenExchange" -o none 2>/dev/null || echo "    (federated credential exista deja)"
# Repozitoriile noi trimit subiectul cu ID-uri imutabile: repo:<owner>@<id>/<repo>@<id>:environment:<env>
if command -v gh >/dev/null 2>&1; then
  IDS="$(gh api "repos/$REPO" --jq '"\(.owner.login)@\(.owner.id)/\(.name)@\(.id)"' 2>/dev/null || true)"
  [ -n "$IDS" ] && az identity federated-credential create --name "github-${GH_ENVIRONMENT}-ids" \
    --identity-name "${PREFIX}-github-deploy" --resource-group "$STATE_RG" \
    --issuer "https://token.actions.githubusercontent.com" \
    --subject "repo:${IDS}:environment:${GH_ENVIRONMENT}" \
    --audiences "api://AzureADTokenExchange" -o none 2>/dev/null || true
fi

cat <<EOF

Gata. Pasii urmatori:

1) In infra/terraform/terraform.tfvars adauga:
     deploy_principal_id = "$PRINCIPAL_ID"
   (Terraform ii da rolul "Virtual Machine Contributor" DOAR pe resource group-ul laboratorului.)

2) terraform -chdir=infra/terraform init -backend-config=backend.hcl

3) GitHub -> Settings -> Environments -> New environment "$GH_ENVIRONMENT"
   (optional: Deployment branches = main, Required reviewers = tu).
   Variabile (Settings -> Secrets and variables -> Actions -> Variables):
     AZURE_CLIENT_ID       = $CLIENT_ID
     AZURE_TENANT_ID       = $TENANT_ID
     AZURE_SUBSCRIPTION_ID = $SUB_ID
   Sau automat, cu GitHub CLI:  ./scripts/azure/gh-config.sh $REPO
EOF
