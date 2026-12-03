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
        subgraph edge[VM edge 10.10.1.4 - IP public - NSG: 80 + 22]
          nginx[nginx :80<br/>reverse proxy<br/>blochează /admin/]
          proxy[Smart proxy :18080<br/>cache TTL, Round-Robin,<br/>retry, circuit breaker, token]
        end
        subgraph data[VM data 10.10.1.5 - fără intrare din Internet]
          dwa[DW A :9011]
          dwb[DW B :9012]
          storage[(Storage :9020<br/>volum Docker<br/>warehouse.properties)]
        end
      end
    end

    user -- HTTP :80 --> nginx
    claude -- stdin/stdout --> mcp
    mcp -- "HTTP + Bearer token" --> nginx
    nginx --> proxy
    proxy -- rețea privată --> dwa
    proxy -- rețea privată --> dwb
    dwa --> storage
    dwb --> storage
```

## CI/CD și infrastructură ca cod

```mermaid
flowchart LR
    dev([git push main]) --> ci[GitHub Actions<br/>mvn verify<br/>teste app + mcp-server]
    ci -- teste OK --> img[docker build<br/>push ghcr.io/.../lab4-app:sha]
    img --> cd[deploy prin SSH<br/>edge + data via jump host<br/>docker compose pull/up]
    cd --> smoke[smoke test<br/>GET /health, GET /api/orders]

    tf[terraform apply] --> az[Azure: RG, VNet, NSG,<br/>IP public, 2 VM]
    az --> ci2[cloud-init: Docker +<br/>docker-compose.yml + .env]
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
