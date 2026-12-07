# ADR-002 – Migrarea în cloud: Azure, două VM-uri B1s, CD prin Run Command

- **Stare:** acceptată (Lab 4, tag `lab4-v1.0`)
- **Înlocuiește:** nimic; extinde [ADR-001](../../lab3/adr/ADR-001-java-http-proxy-cache-resilience.md)

## Context

Sistemul din Lab 3 are patru procese: storage, DW A, DW B și smart proxy. Pentru Lab 4 trebuie mutat în cloud (Opțiunea 2: între 2 și M = 4 instanțe virtuale), cu o adresă publică, reverse proxy, CI/CD și provizionare automată. Constrângerile reale:

- buget: abonament **Azure for Students** (100 USD credit, fără card), cu regiuni și dimensiuni de VM limitate prin politică;
- infrastructura trebuie distrusă după fiecare sesiune (`terraform destroy`) și recreată identic;
- gateway-ul este public, deci tokenul și metricile nu pot circula sau fi expuse oricui.

## Decizii

### 1. Furnizor: Azure

| Opțiune | Pentru | Contra |
|---|---|---|
| **Azure (ales)** | Azure for Students fără card, credit suficient; provider Terraform matur; Run Command și OIDC pentru GitHub disponibile nativ | Politici de regiune pe abonamentele de student |
| AWS | Free tier 12 luni (t2/t3.micro) | Cere card; AWS Academy are sesiuni limitate în timp și credențiale temporare, incomode pentru CI |
| GCP | e2-micro gratuit permanent | Cere card; o singură instanță gratuită |

### 2. Dimensiune: `Standard_B1s` (1 vCPU, 1 GiB RAM)

- Cea mai mică dimensiune care rulează 2–3 JVM-uri (heap implicit 25% din RAM ≈ 256 MiB fiecare).
- Burstable: sarcina este mică și intermitentă (demonstrație, teste), creditele CPU ajung.
- Cost: cea mai ieftină dimensiune de uz general (sub 10 USD/lună/VM la funcționare continuă, vezi calculatorul de prețuri Azure pentru regiunea aleasă); cu `destroy` după fiecare sesiune, consumul total pe semestru este de câțiva dolari.
- Ieșirea de urgență: `vm_size = "Standard_B1ms"` sau `Standard_B2s` (variabilă Terraform) dacă B1s nu e disponibil sau memoria nu ajunge.

### 3. Topologie: două VM-uri (nu 1, nu 4)

| VM | Rulează | Expus |
|---|---|---|
| `edge` | nginx (TLS) + smart proxy | 80/443 din Internet; 22 doar din IP-ul administratorului (opțional) |
| `data` | storage + DW A + DW B | 9011/9012 doar din `edge` (NSG), fără intrare din Internet |

- **De ce nu 1 VM:** cerința cere cel puțin 2 instanțe; în plus, separarea „zonă publică / zonă privată” este chiar scopul demonstrației (NSG, IP privat, jump host).
- **De ce nu 4 VM-uri:** dublează costul fără câștig de disponibilitate: DW A și DW B depind oricum de același storage (punct unic de eșec, ADR-001). Failover-ul DW A → DW B se demonstrează prin oprirea containerului, nu a VM-ului.
- Toate serviciile folosesc **aceeași imagine Docker**; rolul se alege prin argumente. Același `docker-compose` rulează local și în cloud.

### 4. Livrare continuă fără SSH public

Varianta inițială făcea deploy prin SSH din GitHub Actions; runner-ele GitHub nu au IP fix, deci portul 22 era deschis spre tot Internetul. Decizia finală:

- GitHub se autentifică în Azure prin **OIDC** (federated credential pe o identitate gestionată); nu există chei sau parole stocate în GitHub;
- deploy-ul rulează scriptul pe fiecare VM prin **`az vm run-command`** (planul de control Azure, HTTPS), deci nu mai există regulă SSH pentru CD;
- identitatea are rolul *Virtual Machine Contributor* **doar pe resource group-ul laboratorului**;
- federated credential-ul acceptă doar mediul GitHub `azure` (protejabil cu aprobări și restricție la `main`);
- jobul `deploy` **eșuează explicit** dacă lipsește configurația și se termină verde doar după un smoke test care verifică prin HTTPS că rulează exact versiunea (SHA) tocmai publicată.

### 5. TLS la marginea rețelei

- IP-ul public primește o etichetă DNS (`<eticheta>.<regiune>.cloudapp.azure.com`), stabilă între cicluri destroy/apply;
- nginx servește HTTPS cu certificat **Let's Encrypt** (HTTP-01, webroot, reînnoire prin cron); portul 80 servește doar provocarea ACME și redirect 301;
- până la emiterea certificatului (sau dacă Let's Encrypt eșuează) nginx folosește un certificat autosemnat temporar, deci tokenul nu circulă niciodată în clar.

### 6. Starea Terraform la distanță

Starea se păstrează într-un Storage Account Azure (backend `azurerm`, autentificare Entra ID, versionare blob), într-un resource group separat care supraviețuiește `terraform destroy`. `.terraform.lock.hcl` este comis.

## Compromisuri de securitate acceptate (laborator, nu producție)

| Compromis | De ce este acceptat | Ce s-ar face în producție |
|---|---|---|
| Tokenul API ajunge în `custom_data` al VM-ului și în `/opt/lab4/.env` | Vizibil doar pentru cine are acces la abonament / root pe VM | Azure Key Vault + managed identity pe VM |
| Token static partajat (nu OAuth/OIDC pentru clienți) | Un singur client (MCP / profesorul) | Entra ID / OAuth 2.0, tokenuri cu expirare |
| Trafic necriptat în VNet (edge → DW pe 9011/9012) | Rețea privată, NSG permite doar IP-ul edge | mTLS între servicii sau Private Link |
| VM-ul `data` are IP public pentru ieșire (descărcarea imaginilor) | Intrarea este blocată de NSG (`deny-everything-else`) | NAT Gateway sau Azure Firewall, fără IP public pe VM |
| Imaginea GHCR este publică | Codul este oricum public; evită credențiale pe VM | Registru privat (ACR) + managed identity (`AcrPull`) |
| Run Command rulează ca root pe VM | Doar identitatea CI, limitată la RG-ul laboratorului | Agent de deploy dedicat / pull-based GitOps |
| `/health` este public (afișează doar versiunea și numărul de DW) | Necesar pentru smoke test și monitorizare externă | La fel, eventual fără versiune |
| Storage = punct unic de eșec; datele se pierd la `destroy` | Moștenit din Lab 3, documentat | Serviciu gestionat (Azure Database / Cosmos DB) |

## Consecințe

- Adresa publică este HTTPS cu un nume DNS stabil; o rulare verde a pipeline-ului înseamnă un deploy verificat.
- Recrearea completă (destroy → apply → serviciu disponibil) durează câteva minute și nu cere modificări în GitHub, fiindcă identitatea CI, starea Terraform și numele DNS rămân aceleași.
- Același sistem rulează și pe Azure App Service, fără VM-uri de administrat: [ADR-003](ADR-003-azure-app-service.md).
- Rămân în afara scopului: baze de date gestionate și altă disponibilitate decât failover-ul între cele două DW-uri.
