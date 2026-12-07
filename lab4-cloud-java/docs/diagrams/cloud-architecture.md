# Diagrama sistemului în cloud (Lab 4)

GitHub poate desena diagramele Mermaid direct; în IntelliJ instalează pluginul „Mermaid” pentru previzualizare.

## Desfășurarea pe Azure (Opțiunea 2: 2 instanțe virtuale)

```mermaid
flowchart LR
    user([Client / browser / Postman])
    claude([Claude Desktop<br/>pe calculatorul tău])
    mcp[Server MCP Java<br/>lab4-mcp-server.jar<br/>stdio]

    subgraph azure[Azure - resource group pad-lab4-rg]
      subgraph vnet[VNet 10.10.0.0/16 - subnet app 10.10.1.0/24]
        subgraph edge[VM edge 10.10.1.4 - IP public + DNS - NSG: 80, 443]
          nginx[nginx :443 TLS<br/>:80 redirect + ACME<br/>blochează /admin/]
          proxy[Smart proxy :18080<br/>cache TTL, Round-Robin,<br/>retry, circuit breaker,<br/>token pe /api, /admin, /metrics]
        end
        subgraph data[VM data 10.10.1.5 - fără intrare din Internet]
          dwa[DW A :9011]
          dwb[DW B :9012]
          storage[(Storage :9020<br/>volum Docker<br/>warehouse.properties)]
        end
      end
    end

    user -- HTTPS :443 --> nginx
    claude -- stdin/stdout --> mcp
    mcp -- "HTTPS + Bearer token" --> nginx
    nginx --> proxy
    proxy -- rețea privată --> dwa
    proxy -- rețea privată --> dwb
    dwa --> storage
    dwb --> storage
```

## Același sistem pe Azure App Service (Web App for Containers)

```mermaid
flowchart LR
    user([Client / MCP])
    subgraph azure[Azure - resource group pad-lab4-rg]
      subgraph plan[App Service Plan Linux B1 - aceeași imagine ghcr.io/.../lab4-app:sha]
        proxy[pad-lab4-proxy-sufix<br/>public, HTTPS gestionat de Azure<br/>token, /admin 403]
        dwa[pad-lab4-dw-a-sufix<br/>backend 9011 dw-a]
        dwb[pad-lab4-dw-b-sufix<br/>backend 9012 dw-b]
        st[(pad-lab4-storage-sufix<br/>/home persistent)]
      end
      subnet[Subnet appsvc-integration 10.10.2.0/24<br/>VNet integration + service endpoint Microsoft.Web]
    end
    user -- "HTTPS *.azurewebsites.net" --> proxy
    proxy -- "HTTPS prin VNet" --> dwa
    proxy -- "HTTPS prin VNet" --> dwb
    dwa --> st
    dwb --> st
    plan -.- subnet
    internet([Internet]) -. "403 (restricții de acces)" .-> dwa
```

## CI/CD și infrastructură ca cod

```mermaid
flowchart LR
    dev([git push main]) --> ci[GitHub Actions<br/>mvn verify + terraform validate]
    ci -- teste OK --> img[docker build<br/>test în containere: healthy, UID 10001<br/>push ghcr.io/.../lab4-app:sha]
    img --> login[azure/login OIDC<br/>mediu protejat azure]
    login --> cd[deploy-vms: az vm run-command<br/>data, apoi edge, compose up --wait]
    login --> cdapp[deploy-app-service:<br/>imaginea :sha pe storage, dw-a, dw-b, proxy]
    cd --> smoke[smoke test HTTPS<br/>/health = SHA nou, 401 fără token,<br/>/metrics 401, /admin 403]
    cdapp --> smoke2[smoke test HTTPS App Service<br/>+ DW/storage 403 din Internet]

    boot[bootstrap.sh<br/>o singură dată] --> state[(RG tfstate:<br/>Storage Account + identitate CI)]
    tf[terraform apply] -- stare --> state
    tf --> az[Azure: RG, VNet, NSG,<br/>IP public + DNS, 2 VM, App Service,<br/>roluri VM + Website Contributor pentru CI]
    az --> ci2[cloud-init: Docker +<br/>compose + .env + Let's Encrypt]
```

## Fluxul unui apel MCP

```mermaid
sequenceDiagram
    participant U as Utilizator
    participant C as Claude Desktop
    participant M as Server MCP (Java)
    participant G as Gateway (nginx + smart proxy)
    participant D as DW A / DW B
    U->>C: "Ce comenzi sunt CREATED?"
    C->>M: tools/call list_orders {status: "CREATED"} (stdio, JSON-RPC)
    M->>G: GET /api/orders  (Authorization: Bearer ...)
    G->>D: GET /api/orders (Round-Robin, cache MISS)
    D-->>G: 200 [ ... ]
    G-->>M: 200 [ ... ]  (X-Cache: MISS)
    M-->>C: CallToolResult {total, returned, orders}
    C-->>U: răspuns în limbaj natural
```
