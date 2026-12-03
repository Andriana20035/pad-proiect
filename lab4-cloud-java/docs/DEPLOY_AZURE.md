# Desfășurarea în Azure, pas cu pas

Varianta aleasă: **Opțiunea 2 – migrarea proiectului în Cloud** (2 instanțe virtuale Azure), plus sarcinile adiționale **CI/CD** și **Automatizarea provizionării infrastructurii** (Terraform + cloud-init).

Numărul maxim de instanțe este M = 4 (storage, DW A, DW B, smart proxy). Folosim 2:

| VM | IP | Ce rulează | Acces |
|---|---|---|---|
| `pad-lab4-edge` | public + 10.10.1.4 | nginx :80 (reverse proxy) + smart proxy :18080 | HTTP 80 din Internet, SSH 22 |
| `pad-lab4-data` | 10.10.1.5 | storage :9020 + DW A :9011 + DW B :9012 | doar din edge (NSG) |

## 0. Ce îți trebuie

- Abonament **Azure for Students** (din GitHub Student Pack sau direct cu emailul universității).
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli), [Terraform](https://developer.hashicorp.com/terraform/install) ≥ 1.6, Git, o cheie SSH (`ssh-keygen -t ed25519`).
- Proiectul pus într-un repozitoriu GitHub (branch `main`).

## 1. Prima imagine Docker (CI)

1. `git push` pe `main`. Workflow-ul `.github/workflows/ci-cd.yml` rulează `mvn verify`, apoi publică imaginea `ghcr.io/<utilizator>/lab4-app:latest`.
2. Pe GitHub: **profilul tău → Packages → lab4-app → Package settings → Change visibility → Public**. VM-urile descarcă imaginea fără autentificare.

Job-ul `deploy` va fi sărit („secretele lipsesc”) până la pasul 4 – e normal.

## 2. Creează infrastructura (IaC)

```bash
az login
az account show --query id -o tsv          # subscription_id
curl ifconfig.me                            # IP-ul tău pentru allowed_ssh_cidr

cd infra/terraform
cp terraform.tfvars.example terraform.tfvars   # completează valorile
terraform init
terraform plan
terraform apply
```

La final Terraform afișează `gateway_url`, `ssh_edge`, `ssh_data_via_edge`.
cloud-init instalează Docker și pornește containerele (2–4 minute după `apply`).

> Dacă regiunea `westeurope` nu e permisă pentru abonamentul de student, încearcă `northeurope`, `swedencentral` sau `polandcentral` (vezi Azure Portal → Policy → „Allowed locations”).
> Dacă `Standard_B1s` nu e disponibil, folosește `Standard_B2s` sau `Standard_B1ms`.

## 3. Verificare

```bash
curl http://<edge_ip>/health
curl -H "Authorization: Bearer <api_token>" http://<edge_ip>/api/orders
curl -i -H "Authorization: Bearer <api_token>" http://<edge_ip>/api/orders/ORD-2001   # X-Cache, X-Backend
curl -X PUT -H "Authorization: Bearer <api_token>" "http://<edge_ip>/api/orders/ORD-2001?status=READY"
curl http://<edge_ip>/metrics
curl -i http://<edge_ip>/api/orders          # 401 fără token
curl -i -X POST http://<edge_ip>/admin/cache/invalidate   # 403, blocat de nginx
```

Pe VM-uri:

```bash
ssh azureuser@<edge_ip>  "docker compose -f /opt/lab4/docker-compose.yml ps"
ssh -J azureuser@<edge_ip> azureuser@10.10.1.5 "docker compose -f /opt/lab4/docker-compose.yml ps"
# jurnalul cloud-init, dacă ceva nu a pornit:
ssh azureuser@<edge_ip> "sudo tail -50 /var/log/cloud-init-output.log"
```

Test de avarie în cloud (failover): oprește DW A și vezi că răspunde DW B.

```bash
ssh -J azureuser@<edge_ip> azureuser@10.10.1.5 "cd /opt/lab4 && docker compose stop backend-a"
curl -i -H "Authorization: Bearer <api_token>" "http://<edge_ip>/api/orders?x=$RANDOM"   # X-Backend: dw-b
ssh -J azureuser@<edge_ip> azureuser@10.10.1.5 "cd /opt/lab4 && docker compose start backend-a"
```

## 4. Activează CD (deploy automat)

GitHub → repozitoriu → **Settings → Secrets and variables → Actions → New repository secret**:

| Secret | Valoare |
|---|---|
| `AZURE_EDGE_HOST` | IP-ul public al VM-ului edge |
| `AZURE_VM_USER` | `azureuser` |
| `AZURE_SSH_PRIVATE_KEY` | conținutul cheii private (ex. `~/.ssh/id_ed25519`) |
| `LAB4_API_TOKEN` | același token ca `api_token` din Terraform |

De acum, la fiecare push pe `main`: **build → teste → imagine Docker → deploy** pe ambele VM-uri → smoke test. Dacă un test pică, imaginea nu se publică și nimic nu se desfășoară.

## 5. Oprirea costurilor

```bash
cd infra/terraform
terraform destroy
```

Infrastructura se poate recrea oricând cu `terraform apply` (scenariul „disaster recovery” din cerință).

## Note de securitate

- Tokenul nu este în cod: Terraform îl primește din `terraform.tfvars` (ignorat de Git), CI din GitHub Secrets.
- Tokenul ajunge în `custom_data` al VM-ului (vizibil pentru cine are acces la abonament) – acceptabil pentru laborator; în producție s-ar folosi Azure Key Vault.
- VM-ul data are un IP public doar pentru ieșire (descărcarea imaginilor); NSG-ul blochează orice intrare din afara VM-ului edge.
- Parolele SSH sunt dezactivate; autentificare doar cu cheie.
