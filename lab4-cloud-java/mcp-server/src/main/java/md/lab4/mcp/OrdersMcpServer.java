package md.lab4.mcp;

import io.modelcontextprotocol.json.McpJsonDefaults;
import io.modelcontextprotocol.json.McpJsonMapper;
import io.modelcontextprotocol.server.McpServer;
import io.modelcontextprotocol.server.McpServerFeatures.SyncToolSpecification;
import io.modelcontextprotocol.server.McpSyncServer;
import io.modelcontextprotocol.server.transport.StdioServerTransportProvider;
import io.modelcontextprotocol.spec.McpSchema.CallToolResult;
import io.modelcontextprotocol.spec.McpSchema.ServerCapabilities;
import io.modelcontextprotocol.spec.McpSchema.Tool;
import io.modelcontextprotocol.spec.McpSchema.ToolAnnotations;
import java.util.List;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

/**
 * Server MCP pentru aplicatia de comenzi (Lab 3/Lab 4).
 *
 * Gazda (Claude Desktop) porneste acest program ca proces copil si comunica prin stdin/stdout.
 * Fiecare apel de instrument devine o cerere HTTP catre gateway (smart proxy-ul :18080 sau
 * gateway-ul din cloud). Pe stdout nu se scrie nimic altceva: logurile merg pe stderr (slf4j-simple).
 */
public final class OrdersMcpServer {

    private static final Logger log = LoggerFactory.getLogger(OrdersMcpServer.class);

    private OrdersMcpServer() {}

    public static void main(String[] args) {
        McpJsonMapper json = McpJsonDefaults.getMapper();
        GatewayClient gateway = GatewayClient.fromEnvironment();
        OrderTools tools = new OrderTools(gateway, json);

        StdioServerTransportProvider transport = new StdioServerTransportProvider(json);

        McpSyncServer server = McpServer.sync(transport)
                .serverInfo("lab4-orders", "1.0.0")
                .instructions("Instrumente pentru comenzile din depozit (Data Warehouse). "
                        + "Datele vin din gateway-ul aplicatiei, prin HTTP.")
                .capabilities(ServerCapabilities.builder().tools(false).build())
                .tools(toolSpecifications(tools))
                .build();

        log.info("Serverul MCP 'lab4-orders' a pornit pe stdio; gateway = {}", gateway.baseUrl());
        Runtime.getRuntime().addShutdownHook(new Thread(server::close));
        // Transportul stdio foloseste fire de executie proprii: procesul ramane activ cat timp gazda il tine deschis.
    }

    /** Definitiile instrumentelor: numele, descrierea si schema sunt tot ce vede modelul. */
    static List<SyncToolSpecification> toolSpecifications(OrderTools tools) {
        ToolAnnotations readOnly = ToolAnnotations.builder().readOnlyHint(true).build();
        ToolAnnotations writes = ToolAnnotations.builder().readOnlyHint(false).destructiveHint(false).build();

        SyncToolSpecification listOrders = SyncToolSpecification.builder()
                .tool(Tool.builder("list_orders", Map.of(
                                "type", "object",
                                "properties", Map.of(
                                        "status", Map.of("type", "string",
                                                "description", "Optional. Doar comenzile cu acest status, de ex. CREATED, PENDING, READY."),
                                        "limit", Map.of("type", "integer", "minimum", 1, "maximum", OrderTools.MAX_LIMIT,
                                                "description", "Cate comenzi sa intoarca (implicit " + OrderTools.DEFAULT_LIMIT + ").")),
                                "additionalProperties", false))
                        .description("Listeaza comenzile din depozit, optional filtrate dupa status. "
                                + "Intoarce totalul si primele rezultate, cu orderId si status.")
                        .annotations(readOnly)
                        .build())
                .callHandler((exchange, request) -> run(() -> tools.listOrders(
                        string(request.arguments(), "status"), integer(request.arguments(), "limit"))))
                .build();

        SyncToolSpecification getOrder = SyncToolSpecification.builder()
                .tool(Tool.builder("get_order", Map.of(
                                "type", "object",
                                "properties", Map.of(
                                        "order_id", Map.of("type", "string", "pattern", "^[A-Za-z0-9_-]{1,64}$",
                                                "description", "Id-ul comenzii, de ex. ORD-2001 (vezi list_orders).")),
                                "required", List.of("order_id"),
                                "additionalProperties", false))
                        .description("Intoarce o singura comanda dupa id, cu statusul ei curent.")
                        .annotations(readOnly)
                        .build())
                .callHandler((exchange, request) -> run(() -> tools.getOrder(string(request.arguments(), "order_id"))))
                .build();

        SyncToolSpecification updateStatus = SyncToolSpecification.builder()
                .tool(Tool.builder("update_order_status", Map.of(
                                "type", "object",
                                "properties", Map.of(
                                        "order_id", Map.of("type", "string", "pattern", "^[A-Za-z0-9_-]{1,64}$",
                                                "description", "Id-ul comenzii, de ex. ORD-2001."),
                                        "status", Map.of("type", "string", "pattern", "^[A-Za-z_]{1,32}$",
                                                "description", "Noul status, de ex. READY, SHIPPED, CANCELLED.")),
                                "required", List.of("order_id", "status"),
                                "additionalProperties", false))
                        .description("MODIFICA DATE: schimba statusul unei comenzi (daca id-ul nu exista, comanda este creata). "
                                + "Apeleaza doar cand utilizatorul cere clar aceasta schimbare.")
                        .annotations(writes)
                        .build())
                .callHandler((exchange, request) -> run(() -> tools.updateOrderStatus(
                        string(request.arguments(), "order_id"), string(request.arguments(), "status"))))
                .build();

        SyncToolSpecification stats = SyncToolSpecification.builder()
                .tool(Tool.builder("get_warehouse_stats", Map.of("type", "object", "properties", Map.of()))
                        .description("Statistici despre depozit: numarul de comenzi, versiunea modelului si nodul DW care a raspuns.")
                        .annotations(readOnly)
                        .build())
                .callHandler((exchange, request) -> run(tools::getStats))
                .build();

        SyncToolSpecification metrics = SyncToolSpecification.builder()
                .tool(Tool.builder("get_gateway_metrics", Map.of("type", "object", "properties", Map.of()))
                        .description("Starea gateway-ului: cereri, cache HIT/MISS, retry, starea DW-urilor "
                                + "(circuit breaker) si latentele p50/p95/p99. Util cand utilizatorul intreaba daca sistemul e sanatos.")
                        .annotations(readOnly)
                        .build())
                .callHandler((exchange, request) -> run(tools::getGatewayMetrics))
                .build();

        return List.of(listOrders, getOrder, updateStatus, stats, metrics);
    }

    @FunctionalInterface
    interface ToolCall {
        String call() throws GatewayClient.GatewayException;
    }

    /** Ruleaza instrumentul; o eroare devine rezultat cu isError=true, pe care modelul il poate citi. */
    static CallToolResult run(ToolCall call) {
        try {
            return CallToolResult.builder().addTextContent(call.call()).isError(false).build();
        } catch (GatewayClient.GatewayException e) {
            log.warn("Instrumentul a esuat: {}", e.getMessage());
            return CallToolResult.builder().addTextContent(e.getMessage()).isError(true).build();
        } catch (RuntimeException e) {
            log.error("Eroare neasteptata in instrument", e);
            return CallToolResult.builder().addTextContent("Eroare interna: " + e.getMessage()).isError(true).build();
        }
    }

    static String string(Map<String, Object> args, String name) {
        Object value = args == null ? null : args.get(name);
        return value == null ? null : value.toString();
    }

    static Integer integer(Map<String, Object> args, String name) {
        Object value = args == null ? null : args.get(name);
        if (value instanceof Number n) return n.intValue();
        if (value instanceof String s && !s.isBlank()) {
            try { return Integer.parseInt(s.trim()); } catch (NumberFormatException ignored) { return null; }
        }
        return null;
    }
}
