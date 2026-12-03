package md.lab4.mcp;

import io.modelcontextprotocol.json.McpJsonMapper;
import io.modelcontextprotocol.json.TypeRef;
import java.io.IOException;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * Logica instrumentelor, separata de SDK ca sa poata fi testata usor.
 * Fiecare metoda = un lucru pe care il cere un utilizator; fiecare face o cerere HTTP la gateway.
 */
public final class OrderTools {

    static final Pattern ORDER_ID = Pattern.compile("[A-Za-z0-9_-]{1,64}");
    static final Pattern STATUS = Pattern.compile("[A-Z_]{1,32}");
    static final int DEFAULT_LIMIT = 20;
    static final int MAX_LIMIT = 50;

    private final GatewayClient gateway;
    private final McpJsonMapper json;

    public OrderTools(GatewayClient gateway, McpJsonMapper json) {
        this.gateway = gateway;
        this.json = json;
    }

    /** GET /api/orders, apoi filtru dupa status si doar primele "limit" rezultate (nu toata colectia). */
    public String listOrders(String status, Integer limit) throws GatewayClient.GatewayException {
        int max = limit == null ? DEFAULT_LIMIT : Math.max(1, Math.min(MAX_LIMIT, limit));
        String wanted = (status == null || status.isBlank()) ? null : status.trim().toUpperCase(Locale.ROOT);

        String body = gateway.get("/api/orders");
        List<Map<String, Object>> orders;
        try {
            orders = json.readValue(body, new TypeRef<List<Map<String, Object>>>() {});
        } catch (IOException e) {
            throw new GatewayClient.GatewayException("Raspuns neasteptat de la gateway: " + body);
        }
        List<Map<String, Object>> filtered = orders.stream()
                .filter(o -> wanted == null || wanted.equals(String.valueOf(o.get("status"))))
                .toList();
        List<Map<String, Object>> page = filtered.stream().limit(max).toList();
        try {
            return json.writeValueAsString(Map.of(
                    "total", filtered.size(),
                    "returned", page.size(),
                    "orders", page));
        } catch (IOException e) {
            throw new GatewayClient.GatewayException("Nu am putut serializa rezultatul: " + e.getMessage());
        }
    }

    /** GET /api/orders/{id} */
    public String getOrder(String orderId) throws GatewayClient.GatewayException {
        return gateway.get("/api/orders/" + requireOrderId(orderId));
    }

    /** PUT /api/orders/{id}?status=X  (modifica date!) */
    public String updateOrderStatus(String orderId, String status) throws GatewayClient.GatewayException {
        String id = requireOrderId(orderId);
        String normalized = status == null ? "" : status.trim().toUpperCase(Locale.ROOT);
        if (!STATUS.matcher(normalized).matches()) {
            throw new GatewayClient.GatewayException(
                    "Status invalid: '" + status + "'. Foloseste litere mari si _, de ex. READY sau SHIPPED.");
        }
        return gateway.put("/api/orders/" + id + "?status=" + normalized);
    }

    /** GET /api/stats */
    public String getStats() throws GatewayClient.GatewayException {
        return gateway.get("/api/stats");
    }

    /** GET /metrics: starea gateway-ului (cache HIT/MISS, circuit breaker, latente). */
    public String getGatewayMetrics() throws GatewayClient.GatewayException {
        return gateway.get("/metrics");
    }

    private static String requireOrderId(String orderId) throws GatewayClient.GatewayException {
        String id = orderId == null ? "" : orderId.trim();
        if (!ORDER_ID.matcher(id).matches()) {
            throw new GatewayClient.GatewayException(
                    "Id de comanda invalid: '" + orderId + "'. Exemplu valid: ORD-2001.");
        }
        return id;
    }
}
