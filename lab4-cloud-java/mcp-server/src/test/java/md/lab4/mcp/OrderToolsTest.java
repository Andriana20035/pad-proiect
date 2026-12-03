package md.lab4.mcp;

import com.sun.net.httpserver.HttpServer;
import io.modelcontextprotocol.json.McpJsonDefaults;
import io.modelcontextprotocol.spec.McpSchema.CallToolResult;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;

import static org.junit.jupiter.api.Assertions.*;

/** Testeaza instrumentele contra unui gateway fals (HttpServer din JDK): fara Claude, fara cloud. */
class OrderToolsTest {

    private HttpServer fakeGateway;
    private final List<String> seen = new CopyOnWriteArrayList<>();
    private final List<String> authHeaders = new CopyOnWriteArrayList<>();
    private OrderTools tools;

    @BeforeEach
    void start() throws Exception {
        fakeGateway = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        fakeGateway.createContext("/", ex -> {
            String call = ex.getRequestMethod() + " " + ex.getRequestURI();
            seen.add(call);
            authHeaders.add(String.valueOf(ex.getRequestHeaders().getFirst("Authorization")));
            String body;
            int status = 200;
            if (call.equals("GET /api/orders")) {
                body = "[{\"orderId\":\"ORD-2001\",\"status\":\"CREATED\"},"
                        + "{\"orderId\":\"ORD-2002\",\"status\":\"PROCESSED\"},"
                        + "{\"orderId\":\"ORD-2003\",\"status\":\"CREATED\"}]";
            } else if (call.equals("GET /api/orders/ORD-2001")) {
                body = "{\"orderId\":\"ORD-2001\",\"status\":\"CREATED\"}";
            } else if (call.equals("PUT /api/orders/ORD-2001?status=READY")) {
                body = "{\"orderId\":\"ORD-2001\",\"status\":\"READY\"}";
            } else {
                status = 404;
                body = "{\"error\":\"not_found\"}";
            }
            byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
            ex.getResponseHeaders().set("Content-Type", "application/json");
            ex.sendResponseHeaders(status, bytes.length);
            try (var out = ex.getResponseBody()) { out.write(bytes); }
        });
        fakeGateway.start();
        String url = "http://127.0.0.1:" + fakeGateway.getAddress().getPort();
        tools = new OrderTools(new GatewayClient(url, "test-token", Duration.ofSeconds(5)), McpJsonDefaults.getMapper());
    }

    @AfterEach
    void stop() { fakeGateway.stop(0); }

    @Test
    void listOrdersFiltersByStatusAndLimits() throws Exception {
        String result = tools.listOrders("created", 1);
        Map<?, ?> parsed = McpJsonDefaults.getMapper().readValue(result, Map.class);
        assertEquals(2, ((Number) parsed.get("total")).intValue());
        assertEquals(1, ((Number) parsed.get("returned")).intValue());
        assertTrue(result.contains("ORD-2001"));
        assertFalse(result.contains("ORD-2002"));
        assertEquals(List.of("GET /api/orders"), seen);
    }

    @Test
    void sendsBearerTokenToGateway() throws Exception {
        tools.getOrder("ORD-2001");
        assertEquals("Bearer test-token", authHeaders.get(0));
    }

    @Test
    void updateUsesPutWithStatusQuery() throws Exception {
        String result = tools.updateOrderStatus("ORD-2001", "ready");
        assertTrue(result.contains("READY"));
        assertEquals(List.of("PUT /api/orders/ORD-2001?status=READY"), seen);
    }

    @Test
    void invalidIdNeverReachesGateway() {
        assertThrows(GatewayClient.GatewayException.class, () -> tools.getOrder("../admin"));
        assertTrue(seen.isEmpty());
    }

    @Test
    void gatewayErrorBecomesToolErrorResult() {
        CallToolResult result = OrdersMcpServer.run(() -> tools.getOrder("ORD-9999"));
        assertTrue(result.isError());
    }

    @Test
    void unreachableGatewayBecomesToolErrorResult() {
        OrderTools offline = new OrderTools(
                new GatewayClient("http://127.0.0.1:1", null, Duration.ofSeconds(2)), McpJsonDefaults.getMapper());
        CallToolResult result = OrdersMcpServer.run(offline::getStats);
        assertTrue(result.isError());
    }

    @Test
    void exposesFiveTools() {
        var names = OrdersMcpServer.toolSpecifications(tools).stream().map(s -> s.tool().name()).toList();
        assertEquals(List.of("list_orders", "get_order", "update_order_status",
                "get_warehouse_stats", "get_gateway_metrics"), names);
    }
}
