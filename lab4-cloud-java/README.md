# Laboratorul 4 – Aplicația în cloud + server MCP (Java)

Continuarea laboratorului 3 (reverse proxy cu cache, Round-Robin, retry, circuit breaker, 2 DW-uri și storage comun).

| Sarcina | Nota | Unde |
|---|---|---|
| **Opțiunea 2 – Migrarea proiectului în Cloud** (2 VM Azure, reverse proxy, diagramă) | 8 | `deploy/`, `infra/terraform/`, `docs/diagrams/cloud-architecture.md` |
| **+ CI/CD** (teste → build → deploy doar dacă testele trec) | +1 | `.github/workflows/ci-cd.yml`, teste în `app/src/test`, `mcp-server/src/test` |
| **+ Automatizarea provizionării** (Terraform + cloud-init) | +1 | `infra/terraform/` |
| **Bonus: server MCP** în Java, SDK oficial | +1 | `mcp-server/`, `docs/MCP_BONUS.md` |

## Structura

```text
lab4-cloud-java/
├── pom.xml                      # proiect Maven părinte (deschide-l în IntelliJ)
├── app/                         # serviciile din Lab 3: storage, DW A/B, smart proxy (+ token Lab 4)
├── mcp-server/                  # BONUS: server MCP stdio -> HTTP -> gateway
├── deploy/edge, deploy/data     # docker-compose + nginx pentru cele 2 VM-uri
├── infra/terraform/             # Azure: RG, VNet, NSG, IP-uri, 2 VM + cloud-init
├── .github/workflows/ci-cd.yml  # CI/CD
├── docker-compose.yml           # aceeași topologie, local (http://localhost:8080)
├── Dockerfile                   # imaginea comună (rolul se alege prin argumente)
├── .run/                        # configurații de rulare IntelliJ
├── scripts/                     # scripturile de test din Lab 3
└── docs/                        # ghiduri, diagrame, documentația Lab 3 (docs/lab3)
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

- **Token la gateway** (`LAB4_API_TOKEN`): când e setat, `/api/*` și `/admin/*` cer `Authorization: Bearer <token>` sau `X-API-Key: <token>` (comparare în timp constant). `/health` și `/metrics` rămân publice. Fără variabilă, totul funcționează ca în Lab 3. Test: `GatewayAuthTest`.
- **nginx** în fața smart proxy-ului: reverse proxy public pe :80, generează `X-Correlation-Id` dacă lipsește și blochează `/admin/` din Internet.
- Proiect Maven **multi-modul**; imaginea Docker construită cu Maven.

## Local, cu Docker (aceeași topologie ca în cloud)

```bash
docker compose up --build
curl http://localhost:8080/api/orders
# cu token:
LAB4_API_TOKEN=secret docker compose up --build
curl -H "Authorization: Bearer secret" http://localhost:8080/api/orders
```

## În cloud

Pașii completi: **[docs/DEPLOY_AZURE.md](docs/DEPLOY_AZURE.md)**. Pe scurt:

```bash
git push origin main                      # CI: teste + imagine ghcr.io/<tu>/lab4-app
cd infra/terraform && cp terraform.tfvars.example terraform.tfvars   # completează
terraform init && terraform apply         # 2 VM configurate automat
# adaugă secretele AZURE_* în GitHub -> fiecare push pe main face deploy automat
terraform destroy                         # la final, ca să nu consumi credite
```

## Server MCP (bonus)

Ghid complet și pregătire pentru susținere: **[docs/MCP_BONUS.md](docs/MCP_BONUS.md)**.

```bash
mvn -pl mcp-server -am package
.\mcp-server\scripts\print-claude-config.ps1 -GatewayUrl http://localhost:18080   # Windows
```

## Limite cunoscute

- Storage rămâne punct unic de eșec (ca în Lab 3); datele stau pe un volum Docker al VM-ului data.
- Nu s-au realizat sarcinile „containere într-un serviciu cloud” (ACI/AKS) și „serviciu cloud gestionat” (DB/cache).
- Tokenul este un secret simplu partajat, nu OAuth.
