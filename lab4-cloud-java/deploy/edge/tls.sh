#!/usr/bin/env bash
# Certificatul TLS al gateway-ului public (VM edge). Ruleaza ca root din /opt/lab4.
#   tls.sh selfsigned  -> certificat temporar autosemnat, doar daca nu exista niciunul (nginx porneste pe 443)
#   tls.sh issue       -> obtine certificat Let's Encrypt (HTTP-01, webroot) si reincarca nginx
#   tls.sh renew       -> reinnoire (din cron); nu face nimic daca certificatul e inca valabil > 30 zile
# Variabile din .env: TLS_DOMAIN, TLS_MODE (letsencrypt | letsencrypt-staging | selfsigned), TLS_EMAIL.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
set -a; . ./.env; set +a

DOMAIN="${TLS_DOMAIN:-localhost}"
MODE="${TLS_MODE:-letsencrypt}"
CERTBOT_IMAGE="certbot/certbot:v2.11.0"
mkdir -p tls certbot-www letsencrypt

certbot() {
  docker run --rm \
    -v "$PWD/letsencrypt:/etc/letsencrypt" \
    -v "$PWD/certbot-www:/var/www/certbot" \
    "$CERTBOT_IMAGE" "$@"
}

install_cert() {
  local live="letsencrypt/live/$DOMAIN"
  [ -s "$live/fullchain.pem" ] || return 0
  install -m 0644 "$(readlink -f "$live/fullchain.pem")" tls/fullchain.pem
  install -m 0600 "$(readlink -f "$live/privkey.pem")" tls/privkey.pem
  docker compose exec -T nginx nginx -s reload >/dev/null 2>&1 || true
  echo "TLS: certificat Let's Encrypt instalat pentru $DOMAIN"
}

case "${1:-}" in
  selfsigned)
    if [ -s tls/fullchain.pem ] && [ -s tls/privkey.pem ]; then exit 0; fi
    openssl req -x509 -nodes -newkey rsa:2048 -days 30 \
      -subj "/CN=$DOMAIN" -addext "subjectAltName=DNS:$DOMAIN" \
      -keyout tls/privkey.pem -out tls/fullchain.pem 2>/dev/null
    chmod 0600 tls/privkey.pem
    echo "TLS: certificat autosemnat temporar pentru $DOMAIN"
    ;;
  issue)
    extra=()
    case "$MODE" in
      selfsigned) echo "TLS_MODE=selfsigned: raman pe certificatul autosemnat"; exit 0 ;;
      letsencrypt-staging) extra+=(--staging) ;;
    esac
    if [ -n "${TLS_EMAIL:-}" ]; then extra+=(--email "$TLS_EMAIL"); else extra+=(--register-unsafely-without-email); fi
    # --keep-until-expiring: un al doilea "issue" nu cere certificat nou (nu consuma limita Let's Encrypt).
    if certbot certonly --webroot -w /var/www/certbot -d "$DOMAIN" \
         --agree-tos --non-interactive --keep-until-expiring "${extra[@]}"; then
      install_cert
    else
      echo "AVERTISMENT: Let's Encrypt a esuat; gateway-ul ramane pe certificatul autosemnat." >&2
    fi
    ;;
  renew)
    [ "$MODE" = "selfsigned" ] && exit 0
    certbot renew --webroot -w /var/www/certbot --quiet
    install_cert
    ;;
  *)
    echo "Folosire: $0 selfsigned | issue | renew" >&2; exit 2 ;;
esac
