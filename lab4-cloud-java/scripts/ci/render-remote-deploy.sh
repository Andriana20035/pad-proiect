#!/usr/bin/env bash
# Genereaza scriptul care ruleaza PE VM prin "az vm run-command invoke" (fara SSH).
# Fisierele de configurare sunt incluse in script (base64), deci VM-ul nu are nevoie de acces la Git.
#
# Folosire: render-remote-deploy.sh <data|edge> <image> <version>  > script.sh
# Scriptul generat se termina cu linia LAB4_DEPLOY_OK doar daca toti pasii au reusit
# (run-command raporteaza "Succeeded" chiar daca scriptul esueaza, de aceea CI cauta acest marcaj).
set -euo pipefail

ROLE="${1:?rol: data|edge}"
IMAGE="${2:?imagine}"
VERSION="${3:?versiune}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

case "$ROLE" in
  data) FILES=(docker-compose.yml) ;;
  edge) FILES=(docker-compose.yml nginx.conf tls.sh) ;;
  *) echo "rol necunoscut: $ROLE" >&2; exit 2 ;;
esac

cat <<EOF
#!/usr/bin/env bash
set -euo pipefail
exec 2>&1
cd /opt/lab4
EOF

for f in "${FILES[@]}"; do
  printf "echo '%s' | base64 -d > %s\n" "$(base64 -w0 "$ROOT/deploy/$ROLE/$f")" "$f"
done

cat <<EOF
chmod 0755 tls.sh 2>/dev/null || true
set_env() { if grep -q "^\$1=" .env; then sed -i "s#^\$1=.*#\$1=\$2#" .env; else echo "\$1=\$2" >> .env; fi; }
set_env IMAGE '${IMAGE}'
set_env LAB4_VERSION '${VERSION}'
docker compose pull --quiet
EOF

if [ "$ROLE" = "data" ]; then
  cat <<'EOF'
# Imaginea ruleaza acum ca UID 10001: datele scrise de versiunile vechi (root) trec la acest utilizator.
docker compose run --rm --no-deps --user 0 --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --entrypoint chown storage -R 10001:10001 /app/data
EOF
else
  cat <<'EOF'
./tls.sh selfsigned
EOF
fi

cat <<'EOF'
docker compose up -d --remove-orphans --wait --wait-timeout 180
EOF

if [ "$ROLE" = "edge" ]; then
  cat <<'EOF'
./tls.sh issue
EOF
fi

cat <<'EOF'
docker compose ps --format 'table {{.Service}}\t{{.Image}}\t{{.Status}}'
echo LAB4_DEPLOY_OK
EOF
