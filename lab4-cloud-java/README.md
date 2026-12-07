# Laboratorul 4 – Aplicația în cloud + server MCP (Java)

Continuarea laboratorului 3 (reverse proxy cu cache, Round-Robin, retry, circuit breaker, 2 DW-uri și storage comun).

| Sarcina | Nota | Unde |
|---|---|---|
| **Opțiunea 2 – Migrarea proiectului în Cloud** (2 VM Azure, reverse proxy, diagramă) | 8 | `deploy/`, `infra/terraform/`, `docs/diagrams/cloud-architecture.md` |
| **+ Containere într-un serviciu cloud: Azure App Service** (aceeași imagine, 4 Web App for Containers, DW/storage doar din VNet) | +1 | `infra/terraform/appservice.tf`, `scripts/ci/deploy-appservice.sh`, [ADR-003](docs/lab4/adr/ADR-003-azure-app-service.md) |
| **+ CI/CD** (teste → imagine testată în containere → deploy pe VM și App Service doar dacă testele trec) | +1 | `.github/workflows/lab4-ci-cd.yml` (în rădăcina repozitoriului), `scripts/ci/`, teste în `app/src/test`, `mcp-server/src/test` |
| **+ Automatizarea provizionării** (Terraform + cloud-init, stare la distanță) | +1 | `infra/terraform/`, `scripts/azure/` |
| Decizii de arhitectură / dovezi / răspuns la feedback | – | [`docs/lab4/adr/`](docs/lab4/adr/), [`docs/lab4/evidence/`](docs/lab4/evidence/README.md), [`docs/lab4/RASPUNS_OBSERVATII.md`](docs/lab4/RASPUNS_OBSERVATII.md) |
| **Bonus: server MCP** în Java, SDK oficial | +1 | `mcp-server/`, `docs/MCP_BONUS.md` |

## Structura

```text
lab4-cloud-java/
├── pom.xml                      # proiect Maven părinte (deschide-l în IntelliJ)
├── app/                         # serviciile din Lab 3: storage, DW A/B, smart proxy (+ token Lab 4)
├── mcp-server/                  # BONUS: server MCP stdio -> HTTP -> gateway
├── deploy/edge, deploy/data     # docker-compose + nginx (HTTPS) + tls.sh pentru cele 2 VM-uri
├── deploy/local/nginx.conf      # nginx doar HTTP, pentru docker-compose.yml local
├── docker/healthcheck.sh        # HEALTHCHECK-ul imaginii (toate rolurile)
├── infra/terraform/             # Azure: RG, VNet, NSG, IP + DNS, 2 VM + cloud-init, App Service, backend azurerm
├── scripts/azure/               # bootstrap (stare Terraform + identitate CI), configurare GitHub
├── scripts/ci/                  # test imagine in containere, deploy VM (Run Command) / App Service, smoke test
├── scripts/lab4-evidence.sh     # colectarea dovezilor în docs/lab4/evidence/
├── docker-compose.yml           # aceeași topologie, local (http://localhost:8080)
├── Dockerfile                   # imaginea comună (rolul se alege prin argumente)
├── .run/                        # configurații de rulare IntelliJ
├── scripts/                     # + scripturile de test din Lab 3
└── docs/                        # ghiduri, diagrame, docs/lab4 (ADR, dovezi), docs/lab3
```

## Deschiderea în IntelliJ IDEA

1. **File → Open…** → alege folderul `lab4-cloud-java` (sau fișierul `pom.xml`) → **Open as Project** → **Trust Project**.
2. IntelliJ importă automat cele 2 module Maven (`lab4-app`, `lab4-mcp-server`) și descarcă dependențele.
3. **File → Project Structure → Project SDK**: JDK 17 sau mai nou.
4. În lista de configurații (sus-dreapta) apar:
   - **Lab 4 - toate serviciile** – pornește Storage, DW A, DW B și Smart proxy;
   - **1 Storage**, **2 DW A**, **3 DW B**, **4 Smart proxy** – fiecare separat;
   - **5 MCP server (stdio)** – serverul MCP (de obicei îl pornește Claude Desktop, nu tu);
   - **mvn verify (toate testele)**.
5. Deschide http://127.0.0.1:18080/api/orders și http://127.0.0.1:18080/metrics.

Din terminal: `mvn verify` (build + toate testele), `mvn -pl mcp-server -am package` (jar-ul MCP).

## Ce s-a schimbat în aplicație față de Lab 3

- **Token la gateway** (`LAB4_API_TOKEN`): când e setat, `/api/*`, `/admin/*` și `/metrics` cer `Authorization: Bearer <token>` sau `X-API-Key: <token>` (comparare în timp constant). `/metrics` nu mai este public, fiindcă dezvăluie adresele interne ale DW-urilor și clienții activi. `/health` rămâne public și arată doar `version` (tag-ul imaginii) și numărul de DW. Fără variabilă, totul funcționează ca în Lab 3. Test: `GatewayAuthTest`.
- **nginx** în fața smart proxy-ului: în cloud HTTPS pe :443 (Let's Encrypt), :80 doar redirect + ACME; generează `X-Correlation-Id` dacă lipsește și blochează `/admin/` din Internet.
- **Imaginea Docker** rulează ca utilizator neprivilegiat (UID 10001) și are `HEALTHCHECK` (`docker/healthcheck.sh`, port per rol prin `HEALTH_PORT`).
- Proiect Maven **multi-modul**; imaginea Docker construită cu Maven.

## Local, cu Docker (aceeași topologie ca în cloud)

```bash
docker compose up --build
curl http://localhost:8080/api/orders
# cu token:
LAB4_API_TOKEN=secret docker compose up --build
curl -H "Authorization: Bearer secret" http://localhost:8080/api/orders
```

Local nu există TLS (`deploy/local/nginx.conf`, ascultă doar pe 127.0.0.1). Dacă ai un volum `warehouse-data` creat de o versiune veche a imaginii (care rula ca root), recreează-l: `docker compose down -v`.

## În cloud

Pașii completi: **[docs/DEPLOY_AZURE.md](docs/DEPLOY_AZURE.md)**. Pe scurt:

```bash
git push origin main                                   # CI: teste + imagine ghcr.io/<tu>/lab4-app
./scripts/azure/bootstrap.sh <owner>/<repo>            # o singură dată: stare Terraform + identitate CI (OIDC)
cd infra/terraform && cp terraform.tfvars.example terraform.tfvars   # completează
terraform init -backend-config=backend.hcl && terraform apply        # 2 VM + App Service, HTTPS
terraform output gateway_url app_service_url           # cele doua adrese publice
../../scripts/azure/gh-config.sh <owner>/<repo>        # variabile GitHub -> fiecare push pe main face deploy
terraform destroy                                      # la final, ca să nu consumi credite
```

## Livrare (tag `lab4-v1.0`)

După ce dovezile din [`docs/lab4/evidence/`](docs/lab4/evidence/README.md) sunt generate și comise:

```bash
git add -A && git commit -m "Lab 4: dovezi"
git tag -a lab4-v1.0 -m "Lab 4: aplicatia in cloud (Azure), CI/CD, Terraform, MCP"
git push origin main --tags
```

## Server MCP (bonus)

Ghid complet și pregătire pentru susținere: **[docs/MCP_BONUS.md](docs/MCP_BONUS.md)**.

```bash
mvn -pl mcp-server -am package
.\mcp-server\scripts\print-claude-config.ps1 -GatewayUrl http://localhost:18080   # Windows
```

## Limite cunoscute

- Storage rămâne punct unic de eșec (ca în Lab 3); datele stau pe un volum Docker al VM-ului data.
- Nu s-a realizat sarcina „serviciu cloud gestionat în locul unei dependențe” (de ex. Azure Database for PostgreSQL în locul storage-ului propriu); storage-ul rămâne un punct unic de eșec, și pe VM, și pe App Service.
- Tokenul este un secret simplu partajat, nu OAuth; ajunge în `custom_data` al VM-ului (vezi compromisurile din ADR-002).
- Traficul edge → DW din rețeaua privată nu este criptat (NSG permite doar VM-ul edge).
