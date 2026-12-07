#!/usr/bin/env bash
# Colecteaza dovezile pentru Lab 4 in docs/lab4/evidence/ (jurnale reale, cu ora UTC).
# Ruleaza de pe calculatorul tau, din radacina repozitoriului, dupa "az login" si
# "terraform -chdir=infra/terraform init -backend-config=backend.hcl".
#
#   export LAB4_API_TOKEN=...            # acelasi ca api_token din terraform.tfvars
#   ./scripts/lab4-evidence.sh apply     # 01 terraform apply + 02 iesiri
#   ./scripts/lab4-evidence.sh public    # 03 adresa publica: HTTPS, token, /metrics, /admin, certificat
#   ./scripts/lab4-evidence.sh failover  # 04 oprirea DW A in cloud -> raspunde DW B, datele raman
#   ./scripts/lab4-evidence.sh push      # 05 deploy declansat de push (asteapta SHA-ul HEAD pe /health)
#   ./scripts/lab4-evidence.sh dr        # 06-08 terraform destroy + apply + verificare (disaster recovery)
#   ./scripts/lab4-evidence.sh appservice  # 09 Azure App Service: HTTPS, DW nepublice, failover dw-a -> dw-b
#   ./scripts/lab4-evidence.sh all       # apply, public, failover
set -euo pipefail
# Git Bash pe Windows: nu transforma "/subscriptions/..." in cai de fisier.
export MSYS_NO_PATHCONV=1

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Git Bash: terraform.exe are nevoie de o cale Windows (D:/...), nu /d/...
command -v cygpath >/dev/null 2>&1 && ROOT="$(cygpath -m "$ROOT")"
# curl.exe din Git Bash nu cunoaste /dev/null (MSYS_NO_PATHCONV): foloseste NUL
DEVNULL=/dev/null; command -v cygpath >/dev/null 2>&1 && DEVNULL=NUL
EV="$ROOT/docs/lab4/evidence"
TF=(terraform -chdir="$ROOT/infra/terraform")
mkdir -p "$EV"

ts()  { date -u +%Y-%m-%dT%H:%M:%SZ; }
hdr() { echo "# $1"; echo "# $(ts)  ($(git -C "$ROOT" rev-parse --short=12 HEAD 2>/dev/null || echo no-git))"; echo; }
out() { "${TF[@]}" output -raw "$1"; }
# Adresa principala: VM-urile daca exista (enable_vms), altfel App Service.
main_url() { out gateway_url 2>/dev/null || out app_service_url; }
token() { : "${LAB4_API_TOKEN:?export LAB4_API_TOKEN=... (acelasi ca in terraform.tfvars)}"; }
curl_opts() {
  c=(curl -sS --max-time 10)
  # Certificatul App Service este mereu valid; pe VM depinde de tls_mode.
  if out gateway_url >/dev/null 2>&1 && [ "$(out tls_mode)" != "letsencrypt" ]; then c+=(-k); fi
}
# Afiseaza comanda fara token (tokenul nu ajunge in jurnale).
run() {
  local t="${LAB4_API_TOKEN:-}"
  if [ -n "$t" ]; then echo "\$ ${*//$t/<token>}"; else echo "\$ $*"; fi
  "$@" 2>&1 || true; echo
}

wait_healthy() {
  local url; url="$(main_url)"; curl_opts
  echo "Astept $url/health (cloud-init: 3-6 minute)..."
  for i in $(seq 1 90); do
    if "${c[@]}" -f "$url/health" >/dev/null 2>&1; then echo "Gateway sus dupa ~$((i*10)) s"; return 0; fi
    sleep 10
  done
  echo "Gateway-ul nu a raspuns in 15 minute"; return 1
}

on_vm() {  # ruleaza o comanda pe VM prin Azure Run Command (fara SSH)
  az vm run-command invoke -g "$(out resource_group)" -n "$1" --command-id RunShellScript \
     --scripts "$2" --query 'value[0].message' -o tsv
}

cmd_apply() {
  local f="$EV/01-terraform-apply.log" start=$SECONDS
  { hdr "terraform apply"; "${TF[@]}" apply -auto-approve -no-color -input=false;
    echo; echo "# durata apply: $((SECONDS-start)) s"; } 2>&1 | tee "$f"
  { hdr "terraform output (fara valori sensibile)"; "${TF[@]}" output -no-color; } | tee "$EV/02-terraform-output.txt"
  wait_healthy | tee -a "$f"
}

cmd_public() {
  token; curl_opts
  local url fqdn; url="$(out gateway_url)"; fqdn="$(out gateway_fqdn)"
  {
    hdr "Adresa publica: $url"
    run "${c[@]}" -i "$url/health"
    echo "## API cu token (X-Backend alterneaza, X-Cache MISS apoi HIT)"
    for i in 1 2 3 4; do run "${c[@]}" -D - -o "$DEVNULL" -H "Authorization: Bearer $LAB4_API_TOKEN" "$url/api/orders/ORD-2001"; done
    echo "## Fara token -> 401"
    run "${c[@]}" -i "$url/api/orders"
    echo "## /metrics fara token -> 401 (topologia interna nu este publica)"
    run "${c[@]}" -i "$url/metrics"
    echo "## /admin/ din Internet -> 403 (blocat de nginx)"
    run "${c[@]}" -i -X POST -H "Authorization: Bearer $LAB4_API_TOKEN" "$url/admin/cache/invalidate"
    echo "## HTTP -> 301 catre HTTPS"
    run curl -sS -I --max-time 10 "http://$fqdn/health"
    echo "## Certificatul TLS"
    echo | openssl s_client -connect "$fqdn:443" -servername "$fqdn" 2>/dev/null \
      | openssl x509 -noout -subject -issuer -dates || true
    echo; echo "## Porturi: 22 pe data VM nu este accesibil din Internet (asteptat: timeout)"
    run timeout 5 bash -c "echo > /dev/tcp/$(out edge_public_ip)/9011"
  } | tee "$EV/03-public-endpoint.log"
}

cmd_failover() {
  token; curl_opts
  local url data; url="$(out gateway_url)"; data="$(out data_vm_name)"
  auth=(-H "Authorization: Bearer $LAB4_API_TOKEN")
  {
    hdr "Failover in cloud: oprirea DW A pe VM-ul $data"
    echo "## Scriere inainte de avarie"
    run "${c[@]}" -X PUT "${auth[@]}" "$url/api/orders/ORD-2001?status=READY"
    echo "## Starea containerelor"
    on_vm "$data" "cd /opt/lab4 && docker compose ps --format 'table {{.Service}}\t{{.Status}}'"
    echo; echo "## $(ts) docker compose stop backend-a"
    on_vm "$data" "cd /opt/lab4 && docker compose stop backend-a && docker compose ps --format 'table {{.Service}}\t{{.Status}}'"
    echo; echo "## 10 cereri distincte (fara cache) cat timp DW A este oprit -> X-Backend: dw-b"
    for i in $(seq 1 10); do
      "${c[@]}" -o "$DEVNULL" -D - "${auth[@]}" "$url/api/orders?probe=$RANDOM$i" \
        | grep -iE '^(HTTP/|x-backend|x-cache)' | tr -d '\r' | paste -sd' ' -
    done
    echo; echo "## Datele scrise inainte de avarie sunt citite prin DW B"
    run "${c[@]}" "${auth[@]}" "$url/api/orders/ORD-2001?fresh=$RANDOM"
    echo "## /metrics (cu token): circuitul/health pentru DW A"
    run "${c[@]}" "${auth[@]}" "$url/metrics"
    echo "## $(ts) docker compose start backend-a"
    on_vm "$data" "cd /opt/lab4 && docker compose start backend-a && sleep 5 && docker compose ps --format 'table {{.Service}}\t{{.Status}}'"
    echo; echo "## Dupa revenire: Round-Robin intre dw-a si dw-b"
    sleep 3
    for i in $(seq 1 6); do
      "${c[@]}" -o "$DEVNULL" -D - "${auth[@]}" "$url/api/orders?after=$RANDOM$i" \
        | grep -iE '^(HTTP/|x-backend)' | tr -d '\r' | paste -sd' ' -
    done
  } | tee "$EV/04-failover.log"
}

cmd_push() {
  curl_opts
  local url want before; url="$(main_url)"
  want="$(git -C "$ROOT" rev-parse --short=12 HEAD)"
  before="$("${c[@]}" "$url/health" || true)"
  {
    hdr "Deploy declansat de push"
    echo "Commit local HEAD: $want"
    echo "/health inainte:   $before"
    echo "(fa acum 'git push origin main' daca nu l-ai facut; astept pana la 15 minute)"
    local start=$SECONDS
    for i in $(seq 1 90); do
      now="$("${c[@]}" "$url/health" 2>/dev/null || true)"
      if grep -q "\"version\":\"$want\"" <<<"$now"; then
        echo "$(ts) /health dupa: $now"
        echo "Versiunea noua este live dupa $((SECONDS-start)) s de asteptare."
        echo "Rularea GitHub Actions: https://github.com/$(git -C "$ROOT" config --get remote.origin.url | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')/actions"
        return 0
      fi
      sleep 10
    done
    echo "Versiunea $want nu a aparut. Verifica rularea din GitHub Actions."; return 1
  } | tee "$EV/05-push-deploy.log"
}

cmd_dr() {
  token
  local start=$SECONDS rg; rg="$(out resource_group)"
  { hdr "terraform destroy"; "${TF[@]}" destroy -auto-approve -no-color -input=false;
    echo; echo "# durata destroy: $((SECONDS-start)) s"; } 2>&1 | tee "$EV/06-terraform-destroy.log"
  echo "Verificare: resource group-ul nu mai exista" | tee -a "$EV/06-terraform-destroy.log"
  az group exists -n "$rg" | tee -a "$EV/06-terraform-destroy.log"

  local s2=$SECONDS
  { hdr "terraform apply (recreare dupa destroy)"; "${TF[@]}" apply -auto-approve -no-color -input=false;
    echo; echo "# durata apply: $((SECONDS-s2)) s"; } 2>&1 | tee "$EV/07-terraform-reapply.log"
  wait_healthy | tee -a "$EV/07-terraform-reapply.log"

  curl_opts
  local url; url="$(main_url)"
  {
    hdr "Disaster recovery: rezumat"
    echo "Timp total destroy -> serviciu disponibil: $((SECONDS-start)) s"
    echo "Adresa publica (aceeasi FQDN dupa recreare): $url"
    run "${c[@]}" -i "$url/health"
    run "${c[@]}" -H "Authorization: Bearer $LAB4_API_TOKEN" "$url/api/orders"
    echo "Nota: datele storage sunt pe discul VM-ului data; dupa destroy se reiau datele initiale (limita documentata in ADR-002)."
  } | tee "$EV/08-dr-summary.log"
}

cmd_appservice() {
  token
  local url rg apps; url="$(out app_service_url)"; rg="$(out resource_group)"
  apps="$("${TF[@]}" output -json app_service_apps)"
  name() { jq -r --arg r "$1" '.[$r]' <<<"$apps"; }
  local c=(curl -sS --max-time 15) auth=(-H "Authorization: Bearer $LAB4_API_TOKEN")
  {
    hdr "Azure App Service: $url"
    echo "## Aplicatiile (un singur plan Linux, aceeasi imagine)"
    az webapp list -g "$rg" --query "[].{name:name, state:state, host:defaultHostName}" -o table
    echo; for r in proxy dw-a dw-b storage; do
      printf '%-8s %s\n' "$r" "$(az webapp config show -g "$rg" -n "$(name "$r")" --query '[linuxFxVersion, appCommandLine]' -o tsv | paste -sd' ' -)"
    done
    echo; run "${c[@]}" -i "$url/health"
    echo "## API cu token prin HTTPS (X-Backend alterneaza)"
    for i in 1 2 3 4; do
      "${c[@]}" -o "$DEVNULL" -D - "${auth[@]}" "$url/api/orders?probe=$RANDOM$i" | grep -iE '^(HTTP/|x-backend|x-cache)' | tr -d '\r' | paste -sd' ' -
    done
    echo; echo "## Fara token -> 401; /metrics -> 401; /admin -> 403; HTTP -> 301"
    printf '/api/orders fara token: %s\n' "$("${c[@]}" -o "$DEVNULL" -w '%{http_code}' "$url/api/orders")"
    printf '/metrics fara token:    %s\n' "$("${c[@]}" -o "$DEVNULL" -w '%{http_code}' "$url/metrics")"
    printf '/admin cu token:        %s\n' "$("${c[@]}" -o "$DEVNULL" -w '%{http_code}' -X POST "${auth[@]}" "$url/admin/cache/invalidate")"
    printf 'http://:                %s\n' "$(curl -s -o "$DEVNULL" -w '%{http_code}' "http://${url#https://}/health")"
    echo; echo "## DW si storage NU sunt accesibile din Internet (asteptat 403)"
    for r in dw-a dw-b storage; do
      printf '%-8s https://%s.azurewebsites.net/health -> %s\n' "$r" "$(name "$r")" \
        "$("${c[@]}" -o "$DEVNULL" -w '%{http_code}' "https://$(name "$r").azurewebsites.net/health")"
    done
    echo; echo "## Failover: $(ts) az webapp stop dw-a"
    az webapp stop -g "$rg" -n "$(name dw-a)"
    sleep 20
    for i in $(seq 1 8); do
      "${c[@]}" -o "$DEVNULL" -D - "${auth[@]}" "$url/api/orders?failover=$RANDOM$i" | grep -iE '^(HTTP/|x-backend)' | tr -d '\r' | paste -sd' ' -
    done
    echo; echo "## $(ts) az webapp start dw-a (revenire in rotatie dupa health check)"
    az webapp start -g "$rg" -n "$(name dw-a)"
    sleep 60
    for i in $(seq 1 6); do
      "${c[@]}" -o "$DEVNULL" -D - "${auth[@]}" "$url/api/orders?after=$RANDOM$i" | grep -iE '^(HTTP/|x-backend)' | tr -d '\r' | paste -sd' ' -
    done
  } 2>&1 | tee "$EV/09-app-service.log"
}

case "${1:-}" in
  appservice) cmd_appservice ;;
  apply) cmd_apply ;; public) cmd_public ;; failover) cmd_failover ;;
  push) cmd_push ;; dr) cmd_dr ;;
  all) cmd_apply; cmd_public; cmd_failover ;;
  *) sed -n '2,13p' "$0"; exit 2 ;;
esac
