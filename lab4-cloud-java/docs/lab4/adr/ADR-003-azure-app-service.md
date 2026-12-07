# ADR-003 – Același sistem pe Azure App Service (Web App for Containers)

- **Stare:** acceptată (Lab 4, tag `lab4-v1.0`)
- **Completează:** [ADR-002](ADR-002-azure-doua-vm-b1s.md) (VM-urile rămân sarcina de bază)

## Context

Pe VM-uri trebuie administrate sistemul de operare, Docker, nginx, certificatul TLS și actualizările. Sarcina adițională cere ca VM-urile să fie înlocuite cu containere într-un serviciu gestionat. Imaginea Docker există deja (aceeași pentru toate rolurile, non-root, cu `HEALTHCHECK`), deci serviciul trebuie doar să ruleze containere.

## Decizie

Sistemul rulează și pe **Azure App Service**: 4 aplicații *Web App for Containers* pe un singur **App Service Plan Linux B1**, toate din aceeași imagine GHCR. Rolul vine din *startup command* (`app_command_line`).

| Aplicație | Startup command | Acces |
|---|---|---|
| `<prefix>-proxy-<sufix>` | `proxy` | public, HTTPS gestionat de Azure (`*.azurewebsites.net`) |
| `<prefix>-dw-a-<sufix>` | `backend 9011 dw-a` | doar din subnet-ul aplicațiilor |
| `<prefix>-dw-b-<sufix>` | `backend 9012 dw-b` | doar din subnet-ul aplicațiilor |
| `<prefix>-storage-<sufix>` | `storage 9020` | doar din subnet-ul aplicațiilor; date în `/home` (persistent) |

Detalii:

- **Rețea:** toate aplicațiile au *VNet integration* într-un subnet delegat (`10.10.2.0/24`, service endpoint `Microsoft.Web`) și `vnet_route_all_enabled`. DW-urile și storage-ul au restricții de acces cu *default deny*, cu excepția acelui subnet. Din Internet răspund cu 403 (verificat în CD).
- **TLS:** HTTPS și certificat gestionate de Azure, `https_only`, TLS ≥ 1.2. Nu mai e nevoie de nginx sau Let's Encrypt. Apelurile proxy → DW → storage merg tot prin HTTPS.
- **`/admin`:** fără nginx în față, proxy-ul îl blochează singur (`LAB4_BLOCK_ADMIN=true` → 403). `/metrics` și `/api` cer token, ca pe VM-uri.
- **Sănătate:** `health_check_path = /health` pe fiecare aplicație; Always On activ.
- **CD:** același workflow, job `deploy-app-service`. Se autentifică prin OIDC, cu rolul *Website Contributor* doar pe resource group. Setează imaginea `:<sha>` pe storage → DW → proxy, apoi smoke test-ul așteaptă ca `https://<proxy>/health` să raporteze noul SHA.
- **Fără parole de publicare:** FTP și WebDeploy cu autentificare de bază sunt dezactivate; consola SCM refuză orice IP.

## Alternative

| Opțiune | De ce nu |
|---|---|
| Azure Container Instances | Fără TLS gestionat (ar fi trebuit tot nginx + certificat); fără health check și restart controlat ca la App Service; repornirea grupului schimbă IP-ul |
| App Service cu Docker Compose (multi-container) | Funcție *preview* aflată în retragere; înlocuită de sidecar-uri |
| Azure Container Apps | Potrivit, dar mediul (Log Analytics + environment) adaugă cost și resurse pentru un laborator |
| AKS | Disproporționat pentru 4 procese |
| Plan F1 (gratuit) | Nu are VNet integration și Always On, deci DW-urile și storage-ul ar fi fost publice |

## Compromisuri

| Compromis | Motiv / atenuare |
|---|---|
| Plan B1 plătit (aproximativ 13 USD/lună) cât timp există | `terraform destroy` după fiecare sesiune; `enable_app_service = false` îl oprește complet |
| Cele 4 JVM-uri împart 1,75 GB RAM | `-Xmx192m` pe fiecare aplicație |
| Storage-ul scrie în `/home` (Azure Storage montat), mai lent decât un disc local | Volum mic de date; rămâne un punct unic de eșec (ca în Lab 3). Varianta de producție: Azure Database for PostgreSQL |
| Restricția de acces se bazează pe subnet, nu pe identitate | DW-urile nu au IP public propriu; pentru producție: private endpoints + mTLS |
| Imaginea se descarcă din GHCR public | Registru privat (ACR) + managed identity cu rolul `AcrPull` |

## Consecințe

- **Două variante, același cod:** VM-uri (baza, control complet asupra rețelei) și App Service (gestionat, fără SSH, fără certificat de administrat). Ambele se activează din Terraform (`enable_vms`, `enable_app_service`).
- **Failover pe App Service:** `az webapp stop` pe `dw-a` lasă cererile să ajungă pe `dw-b` (circuit breaker-ul și health check-ul din Lab 3). Se demonstrează cu `scripts/lab4-evidence.sh appservice`.
