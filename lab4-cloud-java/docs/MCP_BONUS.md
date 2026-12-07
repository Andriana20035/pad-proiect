# Sarcina bonus: server MCP în Java

Serverul MCP este un **program de consolă nou** (`mcp-server/`), separat de gateway și de DW-uri.
Claude Desktop îl pornește ca proces copil și vorbește cu el prin **stdin/stdout** (JSON-RPC).
Pentru fiecare apel de instrument, serverul trimite **o cerere HTTP la gateway** (smart proxy-ul :18080 local, sau nginx :80 în Azure). Nu atinge niciodată DW A/B sau storage direct.

SDK: [MCP Java SDK](https://github.com/modelcontextprotocol/java-sdk) oficial, `io.modelcontextprotocol.sdk:mcp:2.0.1` (vine cu transportul stdio și Jackson 3).

## Fișierele

| Fișier | Rol |
|---|---|
| `OrdersMcpServer.java` | `main()`: creează transportul stdio, serverul MCP și cele 5 instrumente (nume, descriere, schemă JSON, handler) |
| `OrderTools.java` | Logica fiecărui instrument: validează argumentele și apelează gateway-ul |
| `GatewayClient.java` | Client HTTP (`java.net.http`): `GATEWAY_URL`, `API_TOKEN`, timeout 30 s, transformă 401/404/5xx în erori clare |
| `simplelogger.properties` | Logurile merg pe **stderr**; stdout e rezervat protocolului |
| `OrderToolsTest.java` | Teste cu un gateway fals (`HttpServer` din JDK) |

## Instrumentele

| Instrument | Cererea către gateway | Ce face |
|---|---|---|
| `list_orders(status?, limit?)` | `GET /api/orders` | Listează comenzile, filtru după status, doar primele `limit` (implicit 20, max 50) |
| `get_order(order_id)` | `GET /api/orders/{id}` | O comandă cu statusul ei |
| `update_order_status(order_id, status)` | `PUT /api/orders/{id}?status=X` | **Modifică date** – descrierea îi spune modelului să-l apeleze doar la cerere explicită |
| `get_warehouse_stats()` | `GET /api/stats` | Număr comenzi, versiunea modelului, nodul care a răspuns |
| `get_gateway_metrics()` | `GET /metrics` | Cache HIT/MISS, circuit breaker, latențe p50/p95/p99 (cere token când gateway-ul are token) |

Modelul nu vede codul: vede doar **numele**, **descrierea** și **schema de intrare** (`inputSchema`), plus adnotările `readOnlyHint` / `destructiveHint`.

## Cerințele din enunț și unde sunt respectate

- **SDK oficial MCP** – Java este pe lista SDK-urilor oficiale.
- **Program de consolă separat** – modulul Maven `mcp-server`, jar propriu.
- **Doar prin gateway, prin HTTP** – singurul cod de rețea e `GatewayClient`, cu baza `GATEWAY_URL`.
- **Fără secrete în cod** – tokenul vine din variabila de mediu `API_TOKEN` (setată în `claude_desktop_config.json`, care nu e în Git).
- **Nimic în afară de protocol pe stdout** – nu există `System.out.println`; logurile merg prin slf4j-simple pe `System.err`.

## Pornire locală

```bash
# 1. Pornește aplicația: în IntelliJ configurația „Lab 4 - toate serviciile”
#    (sau: docker compose up --build  -> gateway pe http://localhost:8080)
# 2. Construiește jar-ul serverului MCP
mvn -pl mcp-server -am package
# 3. (opțional) Testează-l fără Claude, cu MCP Inspector (necesită Node.js):
npx @modelcontextprotocol/inspector java -jar mcp-server/target/lab4-mcp-server.jar
```

## Înregistrarea în Claude Desktop

Pentru Java nu există `uv run mcp install`; intrarea se scrie în `claude_desktop_config.json`.
Scriptul o generează cu căile absolute corecte:

```powershell
# Windows
.\mcp-server\scripts\print-claude-config.ps1 -GatewayUrl http://localhost:18080
```
```bash
# macOS / Linux
bash mcp-server/scripts/print-claude-config.sh http://localhost:18080
```

Rezultatul arată așa (lipește-l în `%APPDATA%\Claude\claude_desktop_config.json` pe Windows sau `~/Library/Application Support/Claude/claude_desktop_config.json` pe macOS):

```json
{
  "mcpServers": {
    "lab4-orders": {
      "command": "C:\\Program Files\\Java\\jdk-17\\bin\\java.exe",
      "args": ["-jar", "C:\\Users\\tu\\lab4-cloud-java\\mcp-server\\target\\lab4-mcp-server.jar"],
      "env": { "GATEWAY_URL": "http://localhost:18080" }
    }
  }
}
```

Închide **complet** Claude Desktop (și din tray) și deschide-l din nou. Instrumentele apar în meniul de instrumente. Întrebări de test:

- „Ce comenzi avem și în ce status sunt?”
- „Arată-mi comanda ORD-2002.”
- „Marchează comanda ORD-2001 ca READY.” (Claude cere permisiunea – e un instrument care modifică date)
- „Sistemul e sănătos? Câte cereri au venit din cache?”

## Gateway-ul din cloud

Serverul rămâne pe calculatorul tău; se schimbă doar variabilele:

```json
"env": { "GATEWAY_URL": "https://<gateway_fqdn>", "API_TOKEN": "<api_token>" }
```

Testează mai întâi cu curl: `curl -H "Authorization: Bearer <token>" https://<gateway_fqdn>/api/orders`. (`gateway_fqdn` = `terraform output -raw gateway_fqdn`; serverul MCP cere un certificat valid, deci `tls_mode = "letsencrypt"`.)

| Ce vezi | Cauza probabilă | Ce faci |
|---|---|---|
| „Gateway-ul a răspuns 401” | `API_TOKEN` lipsă sau greșit | Pune același token ca `LAB4_API_TOKEN` din gateway |
| „nu poate fi contactat” | Gateway oprit / VM oprită / NSG | `curl https://<gateway_fqdn>/health`, verifică VM-ul în portal |
| Primul apel lent | containerele abia pornesc | repetă; timeout-ul e 30 s |

CORS nu contează aici: serverul MCP nu e un browser.

## Pregătire pentru susținere: modificări rapide

**1. Instrument nou** – de exemplu `count_orders_by_status`. În `OrderTools`:

```java
public String countByStatus() throws GatewayClient.GatewayException {
    String body = gateway.get("/api/orders");
    try {
        List<Map<String, Object>> orders = json.readValue(body, new TypeRef<List<Map<String, Object>>>() {});
        Map<String, Long> counts = orders.stream().collect(
                java.util.stream.Collectors.groupingBy(o -> String.valueOf(o.get("status")),
                        java.util.TreeMap::new, java.util.stream.Collectors.counting()));
        return json.writeValueAsString(counts);
    } catch (IOException e) {
        throw new GatewayClient.GatewayException("Raspuns neasteptat: " + body);
    }
}
```

În `OrdersMcpServer.toolSpecifications(...)`:

```java
SyncToolSpecification count = SyncToolSpecification.builder()
        .tool(Tool.builder("count_orders_by_status", Map.of("type", "object", "properties", Map.of()))
                .description("Cate comenzi exista pentru fiecare status.")
                .annotations(readOnly)
                .build())
        .callHandler((exchange, request) -> run(tools::countByStatus))
        .build();
return List.of(listOrders, getOrder, updateStatus, stats, metrics, count);
```

Apoi `mvn -pl mcp-server -am package` și repornește Claude Desktop.

**2. Parametru nou** – de exemplu `format` („json”/„xml”) la `get_order`: adaugă-l în `properties` din schemă, citește-l cu `string(request.arguments(), "format")` și trimite `Accept: application/xml` din `GatewayClient`.

**3. Altă adresă de gateway** – schimbi doar `GATEWAY_URL` în `claude_desktop_config.json`, codul rămâne același.
