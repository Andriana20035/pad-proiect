# Dovezi Lab 4

> **Stare: DE COMPLETAT.** Fișierele de mai jos se generează rulând infrastructura reală.
> Nu se completează manual: jurnalele sunt produse de `scripts/lab4-evidence.sh`, cu oră UTC și SHA-ul commit-ului.
> După ce sunt toate bifate, se comit și se pune tag-ul `lab4-v1.0` (vezi README, „Livrare”).

## Cum se generează

```bash
az login
terraform -chdir=infra/terraform init -backend-config=backend.hcl
export LAB4_API_TOKEN=...                 # același ca api_token din terraform.tfvars

./scripts/lab4-evidence.sh apply          # 01, 02
./scripts/lab4-evidence.sh public         # 03
./scripts/lab4-evidence.sh failover       # 04
# fă o modificare mică, commit, git push origin main, apoi:
./scripts/lab4-evidence.sh push           # 05
./scripts/lab4-evidence.sh appservice     # 09 (dacă enable_app_service = true)
./scripts/lab4-evidence.sh dr             # 06, 07, 08
```

## Lista de verificare

| # | Dovadă | Fișier | Cum se obține | ✔ |
|---|---|---|---|---|
| 1 | Jurnalul `terraform apply` (resurse create, durată, ieșiri) | `01-terraform-apply.log`, `02-terraform-output.txt` | `lab4-evidence.sh apply` | ☐ |
| 2 | Adresa publică HTTPS funcțională: `/health`, API cu token, 401 fără token, `/metrics` 401, `/admin` 403, redirect HTTP→HTTPS, emitentul certificatului | `03-public-endpoint.log` | `lab4-evidence.sh public` | ☐ |
| 3 | Testul de failover în cloud: DW A oprit → toate cererile pe `dw-b`, datele scrise înainte rămân; revenire la Round-Robin | `04-failover.log` | `lab4-evidence.sh failover` | ☐ |
| 4 | Deploy declanșat de un push: `/health` arată SHA-ul noului commit (VM și App Service) | `05-push-deploy.log` + `ci-green.png` | `lab4-evidence.sh push` | ☐ |
| 5 | Rulare CI **verde** pe `main`: toate joburile (test, terraform, imagine + test containere, deploy-vms, deploy-app-service) reușite | `ci-green.png` (+ link în tabelul de mai jos) | captură din GitHub → Actions | ☐ |
| 6 | Rulare CI **roșie**: un test pică → imaginea și deploy-ul NU rulează | `ci-red.png` (+ link) | Actions → *Lab4 CI-CD* → *Run workflow* → bifează `fail_tests` | ☐ |
| 7 | Azure App Service: aplicațiile, HTTPS, token, DW/storage 403 din Internet, failover `az webapp stop dw-a` | `09-app-service.log` + captură portal (`app-service.png`) | `lab4-evidence.sh appservice` | ☐ |
| 8 | Ciclul destroy → apply: resource group-ul dispare, apoi serviciul revine la aceeași adresă | `06-terraform-destroy.log`, `07-terraform-reapply.log`, `08-dr-summary.log` | `lab4-evidence.sh dr` | ☐ |

## Linkuri către rulările GitHub Actions

| Rulare | Link | Commit |
|---|---|---|
| Verde (push pe `main`, deploy) | _de completat_ | _de completat_ |
| Roșie (`fail_tests = true`) | _de completat_ | _de completat_ |

## Note

- Jurnalele nu conțin tokenul (scriptul îl înlocuiește cu `<token>`); IP-ul și numele DNS public sunt intenționat vizibile.
- Dacă faci mai multe cicluri `dr` în aceeași săptămână, pune `tls_mode = "letsencrypt-staging"`: Let's Encrypt emite cel mult 5 certificate identice pe săptămână.
- `.gitignore` permite explicit `docs/lab4/evidence/*.log`, deci jurnalele se comit.
