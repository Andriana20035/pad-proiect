#!/usr/bin/env bash
# Ruleaza deploy-ul pe un VM prin Azure Run Command (fara SSH; necesita "az login").
# Folosire: run-on-vm.sh <resource-group> <vm-name> <data|edge> <image> <version>
set -euo pipefail
RG="$1"; VM="$2"; ROLE="$3"; IMAGE="$4"; VERSION="$5"
HERE="$(cd "$(dirname "$0")" && pwd)"

script="$(mktemp)"
bash "$HERE/render-remote-deploy.sh" "$ROLE" "$IMAGE" "$VERSION" > "$script"

echo "==> $VM ($ROLE): $IMAGE"
out="$(az vm run-command invoke -g "$RG" -n "$VM" --command-id RunShellScript \
        --scripts @"$script" --query 'value[0].message' -o tsv)"
rm -f "$script"
echo "$out"

if ! grep -q '^LAB4_DEPLOY_OK$' <<<"$out"; then
  echo "::error title=Deploy esuat pe $VM::scriptul nu s-a terminat cu LAB4_DEPLOY_OK (vezi jurnalul de mai sus)"
  exit 1
fi
