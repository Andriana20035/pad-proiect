# Desfășurarea în Azure, pas cu pas

Varianta aleasă: **Opțiunea 2 – migrarea proiectului în Cloud** (2 instanțe virtuale Azure), plus sarcinile adiționale **containere într-un serviciu de containere (Azure App Service)**, **CI/CD** și **Automatizarea provizionării infrastructurii** (Terraform + cloud-init). Justificarea alegerilor: [ADR-002](lab4/adr/ADR-002-azure-doua-vm-b1s.md) (VM-uri), [ADR-003](lab4/adr/ADR-003-azure-app-service.md) (App Service).

Ambele variante se creează cu același `terraform apply` și se pot activa separat:

| Variabilă Terraform | Implicit | Ce creează |
|---|---|---|
| `enable_vms` | `true` | 2 VM-uri B1s (edge: nginx HTTPS + proxy; data: storage + DW A + DW B) |
| `enable_app_service` | `true` | 1 App Service Plan Linux B1 + 4 aplicații Web App for Containers (proxy public; DW A, DW B și storage accesibile doar din VNet) |

### Varianta VM (sarcina de bază)

Numărul maxim de instanțe este M = 4 (storage, DW A, DW B, smart proxy). Folosim 2:

| VM | IP | Ce rulează | Acces |
|---|---|---|---|
| `pad-lab4-edge` | public (+ nume DNS) + 10.10.1.4 | nginx :80/:443 (HTTPS) + smart proxy :18080 | 80/443 din Internet; 22 doar din IP-ul tău (opțional) |
| `pad-lab4-data` | 10.10.1.5 | storage :9020 + DW A :9011 + DW B :9012 | doar din edge (NSG) |

### Varianta Azure App Service

| Aplicație | Rol | Acces |
|---|---|---|
| `pad-lab4-proxy-<sufix>` | smart proxy | public: `https://pad-lab4-proxy-<sufix>.azurewebsites.net` (TLS gestionat de Azure) |
| `pad-lab4-dw-a-<sufix>`, `pad-lab4-dw-b-<sufix>` | DW A, DW B | doar din subnet-ul aplicațiilor (din Internet: 403) |
| `pad-lab4-storage-<sufix>` | storage, date în `/home` (persistent) | doar din subnet-ul aplicațiilor |

Deploy-ul din GitHub Actions **nu folosește SSH** în nicio variantă: se autentifică în Azure prin OIDC, pe VM-uri rulează scriptul cu `az vm run-command`, iar pe App Service schimbă imaginea aplicațiilor.

## 0. Ce îți trebuie

- Abonament **Azure for Students**.
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli), [Terraform](https://developer.hashicorp.com/terraform/install) ≥ 1.6, Git, [GitHub CLI](https://cli.github.com/) (opțional, pentru pasul 4), o cheie SSH (`ssh-keygen -t ed25519`; Azure o cere la crearea VM-ului chiar dacă SSH rămâne închis).
- Proiectul într-un repozitoriu GitHub (branch `main`).

## 1. Prima imagine Docker (CI)

1. `git push` pe `main`. Workflow-ul `.github/workflows/lab4-ci-cd.yml` (în rădăcina repozitoriului `pad-proiect`; rulează doar când se schimbă ceva în `lab4-cloud-java/`) rulează testele și validarea Terraform, apoi publică `ghcr.io/<utilizator>/lab4-app:latest` și `:<sha>`.
2. Pe GitHub: **profilul tău → Packages → lab4-app → Package settings → Change visibility → Public** (VM-urile descarcă imaginea fără autentificare).

Joburile `deploy-vms` și `deploy-app-service` apar **skipped** (gri) până la pasul 4, fiindcă variabilele `DEPLOY_VMS` / `DEPLOY_APP_SERVICE` nu există încă. Nu apar verzi.

## 2. Pregătirea unică: starea Terraform și identitatea CI

```bash
az login
./scripts/azure/bootstrap.sh <owner>/<repo> westeurope
```

Scriptul creează resource group-ul `pad-lab4-tfstate-rg` (NU este șters de `terraform destroy`) cu:

- un Storage Account pentru starea Terraform și fișierul `infra/terraform/backend.hcl`;
- identitatea `pad-lab4-github-deploy` cu federated credential pentru `repo:<owner>/<repo>:environment:azure`.

La final afișează `deploy_principal_id` pentru pasul următor.

## 3. Creează infrastructura (IaC)

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars   # completează, inclusiv deploy_principal_id
terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

Sau, cu jurnal pentru dovezi: `./scripts/lab4-evidence.sh apply` (din rădăcină).

La final Terraform afișează:

- `gateway_url` (`https://<nume>.<regiune>.cloudapp.azure.com`): cloud-init instalează Docker, pornește containerele și obține certificatul Let's Encrypt (3–6 minute după `apply`);
- `app_service_url` (`https://pad-lab4-proxy-<sufix>.azurewebsites.net`): App Service descarcă imaginea și pornește cele 4 aplicații (2–5 minute la prima pornire).

> **Azure for Students și App Service:** dacă `apply` raportează lipsă de cotă pentru planul B1 în regiune, încearcă altă regiune (`location`) sau pune `enable_app_service = false` și folosește doar VM-urile. Planul F1 (gratuit) nu este acceptat, fiindcă nu are VNet integration și DW-urile ar fi publice.

> Dacă regiunea `westeurope` nu e permisă pentru abonament, încearcă `northeurope`, `swedencentral` sau `polandcentral` (Azure Portal → Policy → „Allowed locations”).
> Dacă `Standard_B1s` nu e disponibil, folosește `Standard_B1ms` sau `Standard_B2s`.

**Fișierul `.terraform.lock.hcl`** apare după primul `terraform init`. Comite-l. Ca să funcționeze și pe Windows, macOS și în CI (Linux):

```bash
terraform providers lock -platform=linux_amd64 -platform=windows_amd64 -platform=darwin_arm64 -platform=darwin_amd64
git add .terraform.lock.hcl && git commit -m "terraform: lock providers"
```

## 4. Activează CD (deploy automat)

Varianta automată (GitHub CLI):

```bash
gh auth login
export LAB4_API_TOKEN=<același ca api_token din terraform.tfvars>
./scripts/azure/gh-config.sh <owner>/<repo>
```

Varianta manuală: GitHub → repozitoriu → **Settings**:

1. **Environments → New environment → `azure`**. Recomandat: *Deployment branches* = `main`; opțional *Required reviewers*.
2. **Secrets and variables → Actions → Variables**:

| Variabilă | Valoare |
|---|---|
| `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID` | afișate de `bootstrap.sh` |
| `AZURE_RESOURCE_GROUP` | `terraform output -raw resource_group` |
| `AZURE_EDGE_VM`, `AZURE_DATA_VM` (doar VM) | `terraform output -raw edge_vm_name` / `data_vm_name` |
| `LAB4_GATEWAY_URL` | `terraform output -raw gateway_url` |
| `LAB4_CURL_INSECURE` | `false` (`true` doar cu `tls_mode = "selfsigned"` sau `letsencrypt-staging`) |
| `DEPLOY_VMS` | `true` (dacă `enable_vms = true`) |
| `AZURE_WEBAPPS` | `terraform output -json app_service_apps` (JSON pe o linie) |
| `LAB4_APP_SERVICE_URL` | `terraform output -raw app_service_url` |
| `DEPLOY_APP_SERVICE` | `true` (dacă `enable_app_service = true`) |

3. **Secrets → `LAB4_API_TOKEN`** = același token ca `api_token` din Terraform.

De acum, la fiecare push pe `main`: **teste → validare Terraform → imagine Docker testată în containere → GHCR → deploy pe VM-uri și pe App Service → smoke test**. Joburile de deploy:

- **eșuează** (roșu) dacă lipsește o variabilă sau secretul, dacă scriptul de pe VM nu se termină cu succes ori dacă smoke test-ul nu găsește noua versiune;
- se termină verde **doar** după ce `https://…/health` raportează SHA-ul commit-ului tocmai publicat, API-ul răspunde cu token, `/metrics` și `/api` refuză cereri fără token, `/admin` e blocat și HTTP redirecționează spre HTTPS;
- pe App Service verifică în plus că DW A, DW B și storage răspund **403** din Internet.

Dacă un test pică, imaginea nu se publică și nimic nu se desfășoară.

## 5. Verificare manuală

```bash
URL=$(terraform -chdir=infra/terraform output -raw gateway_url)
curl $URL/health                                                   # {"proxy":true,"backends":2,"version":"<sha>"}
curl -H "Authorization: Bearer <api_token>" $URL/api/orders
curl -i -H "Authorization: Bearer <api_token>" $URL/api/orders/ORD-2001   # X-Cache, X-Backend
curl -X PUT -H "Authorization: Bearer <api_token>" "$URL/api/orders/ORD-2001?status=READY"
curl -i $URL/metrics                                               # 401 fără token (cu token: 200)
curl -i $URL/api/orders                                            # 401 fără token
curl -i -X POST $URL/admin/cache/invalidate                        # 403, blocat de nginx
curl -I http://${URL#https://}/health                              # 301 -> https
```

Pe VM-uri, fără SSH (Run Command):

```bash
RG=$(terraform -chdir=infra/terraform output -raw resource_group)
az vm run-command invoke -g $RG -n pad-lab4-data --command-id RunShellScript \
  --scripts "cd /opt/lab4 && docker compose ps" --query 'value[0].message' -o tsv
az vm run-command invoke -g $RG -n pad-lab4-edge --command-id RunShellScript \
  --scripts "tail -50 /var/log/cloud-init-output.log" --query 'value[0].message' -o tsv
```

Test de avarie în cloud (failover) – automat, cu jurnal: `./scripts/lab4-evidence.sh failover`. Manual:

```bash
az vm run-command invoke -g $RG -n pad-lab4-data --command-id RunShellScript --scripts "cd /opt/lab4 && docker compose stop backend-a"
curl -i -H "Authorization: Bearer <api_token>" "$URL/api/orders?x=$RANDOM"   # X-Backend: dw-b
az vm run-command invoke -g $RG -n pad-lab4-data --command-id RunShellScript --scripts "cd /opt/lab4 && docker compose start backend-a"
```

Pe App Service, fără SSH:

```bash
terraform -chdir=infra/terraform output demo_commands     # comenzile gata completate
APP=$(terraform -chdir=infra/terraform output -raw app_service_url)
curl $APP/health
az webapp stop  -g $RG -n <pad-lab4-dw-a-sufix>          # failover: cererile ajung pe dw-b
curl -i -H "Authorization: Bearer <api_token>" "$APP/api/orders?x=$RANDOM"
az webapp start -g $RG -n <pad-lab4-dw-a-sufix>
az webapp log tail -g $RG -n <pad-lab4-proxy-sufix>      # jurnalul proxy-ului
```

Automat, cu jurnal: `./scripts/lab4-evidence.sh appservice`.

## 6. Oprirea costurilor și recrearea (disaster recovery)

```bash
terraform -chdir=infra/terraform destroy
terraform -chdir=infra/terraform apply
```

Sau, cu jurnal și cronometrare: `./scripts/lab4-evidence.sh dr`. Numele DNS, identitatea CI și starea Terraform rămân aceleași, deci variabilele din GitHub nu trebuie schimbate. Resource group-ul `pad-lab4-tfstate-rg` costă practic zero; îl ștergi la finalul semestrului cu `az group delete -n pad-lab4-tfstate-rg`.

## Note de securitate

- **HTTPS**: pe VM, certificat Let's Encrypt pentru numele DNS Azure, reînnoit automat (cron, `deploy/edge/tls.sh renew`), cu HSTS; portul 80 servește doar provocarea ACME și redirect 301. Pe App Service, certificatul `*.azurewebsites.net` este gestionat de Azure (`https_only`, TLS ≥ 1.2).
- **App Service**: DW-urile și storage-ul acceptă doar trafic din subnet-ul aplicațiilor (VNet integration + service endpoint); FTP/WebDeploy cu parolă sunt dezactivate, consola SCM refuză orice IP.
- **Fără SSH public**: CD folosește Run Command. SSH de administrare doar din `allowed_ssh_cidr` (sau deloc, dacă îl lași gol); `0.0.0.0/0` este refuzat de validarea Terraform.
- **Fără secrete de lungă durată în GitHub pentru Azure**: OIDC; identitatea poate doar administra VM-urile din `pad-lab4-rg` și doar din mediul `azure`.
- **`/metrics` cere token** (dezvăluie adresele interne și clienții activi); `/health` arată doar versiunea și numărul de DW.
- **Containerele rulează ca utilizator neprivilegiat** (UID 10001), cu rădăcina read-only, fără capabilități Linux, și au `HEALTHCHECK`; `docker compose up --wait` așteaptă să fie sănătoase. CI pornește imaginea în containere și verifică toate acestea înainte de publicare.
- Tokenul ajunge în `custom_data` și în `/opt/lab4/.env` (0600) – compromis acceptat, vezi ADR-002.
