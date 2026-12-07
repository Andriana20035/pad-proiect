# Lab 4 – scenariul prezentării (pas cu pas)

Durata: ~10–15 minute. Totul rulează deja în Azure (regiunea Sweden Central).

| Ce | Adresa |
|---|---|
| Gateway pe VM-uri (nginx + HTTPS) | https://pad4-df7339.swedencentral.cloudapp.azure.com |
| Același sistem pe Azure App Service | https://pad4-proxy-df7339.azurewebsites.net |
| GitHub Actions | https://github.com/Andriana20035/pad-proiect/actions |
| Resursele în portal | portal.azure.com → Resource groups → `pad4-rg` |

## 0. Înainte să intri (cu 5 minute înainte)

1. Deschide în browser cele 4 adrese de mai sus, fiecare în câte un tab.
   App Service „doarme” când nu e folosit: prima deschidere poate da 503 – reîncarcă după 30 s.
2. Deschide **Git Bash** (Start → scrie „Git Bash” → Enter) și rulează:

   ```bash
   cd "/d/AAnul VI/pad/pad-proiect/lab4-cloud-java"
   export T=$(grep -E '^api_token' infra/terraform/terraform.tfvars | sed -E 's/.*"(.*)".*/\1/')
   export G=https://pad4-df7339.swedencentral.cloudapp.azure.com
   export PATH="$PATH:/c/Program Files/Microsoft SDKs/Azure/CLI2/wbin"
   ```

   `T` = tokenul (nu îl afișa pe ecran), `G` = adresa gateway-ului.
3. Deschide **Claude Desktop** (pentru bonusul MCP, pasul 7).

## 1. Arhitectura (1 minut)

Deschide `docs/diagrams/cloud-architecture.md` și spune:

> „Internetul intră doar prin VM-ul **edge**: nginx face HTTPS (certificat Let's Encrypt) și trimite cererile la smart proxy-ul din Lab 3 (cache, Round-Robin, retry, circuit breaker). VM-ul **data** are cele 2 Data Warehouse-uri și storage-ul, într-o rețea privată – nu are porturi deschise spre Internet. Aceeași imagine Docker rulează și pe Azure App Service.”

## 2. Aplicația merge în cloud, prin HTTPS (2 minute)

În browser, tab-ul gateway-ului, adaugă `/health` la adresă → `{"proxy":true,"backends":2,"version":"..."}`.
Click pe lacătul din bara de adresă → certificatul e emis de **Let's Encrypt**.

În Git Bash:

```bash
# cu token: raspunde, X-backend arata ce DW a raspuns, X-cache MISS apoi HIT
for i in 1 2 3 4; do curl -s -o /dev/null -D - -H "Authorization: Bearer $T" "$G/api/orders?x=$i" | grep -iE "^HTTP|x-backend|x-cache"; done
# fara token -> 401;  /admin din Internet -> 403
curl -s -o /dev/null -w "%{http_code}\n" $G/api/orders
curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $T" $G/admin/cache/invalidate
```

Spune: „X-backend alternează între dw-a și dw-b – asta e Round-Robin.”

## 3. Failover: oprim un DW (2 minute)

```bash
az vm run-command invoke -g pad4-rg -n pad4-data --command-id RunShellScript --scripts 'cd /opt/lab4 && docker compose stop backend-a' --query "value[0].message" -o tsv
for i in 1 2 3 4 5; do curl -s -o /dev/null -D - -H "Authorization: Bearer $T" "$G/api/orders?y=$RANDOM" | grep -iE "^HTTP|x-backend"; done
```

Toate cererile reușesc (200) și răspunde doar `dw-b`. Apoi pornește-l la loc:

```bash
az vm run-command invoke -g pad4-rg -n pad4-data --command-id RunShellScript --scripts 'cd /opt/lab4 && docker compose start backend-a' --query "value[0].message" -o tsv
```

Spune: „Nu folosim SSH – portul 22 e închis. Comenzile ajung pe VM prin Azure (Run Command).”

## 4. Containere în serviciu cloud: App Service (1 minut)

Tab-ul App Service: adaugă `/health`. Spune: „Aceeași imagine Docker, 4 aplicații Web App for Containers; doar proxy-ul e public, DW-urile și storage-ul răspund 403 din Internet.”
Arată și `docs/lab4/evidence/09-app-service.log` (secțiunea Failover).

## 5. CI/CD (2 minute)

Tab-ul GitHub Actions → deschide rularea verde **„Merge pull request #9”**:
`build-and-test` → `docker-image` → `deploy-vms` + `deploy-app-service`.
Apoi rularea roșie **„Lab4 CI-CD #11”**: testele au picat, deploy-ul a fost **sărit** (gri).
Capturile sunt și în `docs/lab4/evidence/ci-green.png` și `ci-red.png`.

## 6. Modificare live (dacă profesorul cere)

Exemplu simplu, vizibil în `/health`. În `app/src/main/java/md/lab3/ProxyServer.java`, linia ~120, schimbă

```java
HttpUtil.send(ex,200,"{\"proxy\":true,\"backends\":"+backends.size()
```

în

```java
HttpUtil.send(ex,200,"{\"proxy\":true,\"team\":\"PAD\",\"backends\":"+backends.size()
```

Apoi în Git Bash (sau din VS Code: Source Control → Commit → Sync):

```bash
cd "/d/AAnul VI/pad/pad-proiect"
git switch main && git pull
git commit -am "demo: camp nou in /health" && git push
```

În ~5–6 minute GitHub Actions rulează testele și face deploy singur. Reîncarcă `$G/health` → apare `"team":"PAD"` și `version` = noul commit.
(Dacă `git push` pe `main` e refuzat: fă un branch + Pull Request și apasă **Merge**.)

## 7. Bonus: server MCP (2 minute)

Claude Desktop are deja configurat serverul `lab4-orders` (program Java separat, `mcp-server/`), legat la gateway-ul din cloud.
Închide Claude Desktop **complet** (click dreapta pe iconița lui de lângă ceas → Quit) și deschide-l din nou. Întreabă:

- „Ce comenzi avem și în ce status sunt?”
- „Arată-mi comanda ORD-2002.”
- „Câte cereri au venit din cache? Circuit breaker-ul e închis?”

**Rezervă (dacă Claude Desktop nu merge sau ai atins limita Claude):** în Git Bash rulează

```bash
bash mcp-server/scripts/demo-stdio.sh
```

Scriptul trimite serverului MCP exact mesajele pe care le trimite Claude (`initialize`, `tools/list`, `tools/call`) și afișează răspunsurile: lista celor 5 instrumente și comenzile citite din cloud.

Spune: „Serverul MCP vorbește cu Claude prin stdin/stdout și cu aplicația **doar prin gateway, prin HTTPS**, cu tokenul din variabila de mediu – nu e niciun secret în cod. Logurile merg pe stderr.” Detalii: `docs/MCP_BONUS.md`.

## 8. Infrastructura ca cod (1 minut)

Arată `infra/terraform/main.tf` și `appservice.tf`: „Totul (rețea, NSG, 2 VM-uri cu cloud-init, App Service) e creat de Terraform; starea e păstrată într-un Storage Account din Azure.” Dovada: `docs/lab4/evidence/01-terraform-apply.log`.

## După prezentare – obligatoriu

Șterge resursele, ca să nu se consume creditul Azure:

```bash
export PATH="$PATH:/c/Program Files/Microsoft SDKs/Azure/CLI2/wbin:$LOCALAPPDATA/Microsoft/WinGet/Packages/Hashicorp.Terraform_Microsoft.Winget.Source_8wekyb3d8bbwe"
cd "/d/AAnul VI/pad/pad-proiect/lab4-cloud-java/infra/terraform"
terraform destroy
```

(scrie `yes` când întreabă).
