package md.lab3;

import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;
import java.net.ServerSocket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.List;

/** Lab 4: gateway-ul public din cloud cere token pentru /api/*, /admin/* si /metrics; /health ramane liber. */
class GatewayAuthTest {
    private static int freePort() throws Exception {
        try (ServerSocket socket = new ServerSocket(0)) { return socket.getLocalPort(); }
    }

    @Test void apiRequiresTokenWhenConfigured() throws Exception {
        int a = freePort(), p = freePort();
        WarehouseStore store = new WarehouseStore();
        try (BackendServer dw = new BackendServer(a, "dw-a", store);
             ProxyServer proxy = new ProxyServer(p, List.of("http://127.0.0.1:" + a),
                     2000, 5000, 8, 600, 2, 300, "secret-token")) {
            dw.start(); proxy.start();
            HttpClient http = HttpClient.newHttpClient();
            String base = "http://127.0.0.1:" + p;

            HttpResponse<String> health = get(http, base + "/health", null);
            assertEquals(200, health.statusCode());
            assertTrue(health.body().contains("\"version\""), health.body());
            assertFalse(health.body().contains("127.0.0.1"), "/health nu dezvaluie adrese interne");
            assertEquals(401, get(http, base + "/api/orders", null).statusCode());
            // /metrics contine URL-urile DW si clientii activi: cere token
            assertEquals(401, get(http, base + "/metrics", null).statusCode());
            assertEquals(401, get(http, base + "/metrics", "Bearer wrong").statusCode());
            assertEquals(200, get(http, base + "/metrics", "Bearer secret-token").statusCode());
            assertEquals(401, get(http, base + "/api/orders", "Bearer wrong").statusCode());

            HttpResponse<String> ok = get(http, base + "/api/orders/ORD-2001", "Bearer secret-token");
            assertEquals(200, ok.statusCode());
            assertTrue(ok.body().contains("ORD-2001"));

            HttpRequest viaHeader = HttpRequest.newBuilder(URI.create(base + "/api/stats"))
                    .header("X-API-Key", "secret-token").timeout(Duration.ofSeconds(3)).GET().build();
            assertEquals(200, http.send(viaHeader, HttpResponse.BodyHandlers.ofString()).statusCode());
        }
    }

    @Test void noTokenConfiguredMeansOpenApi() throws Exception {
        int a = freePort(), p = freePort();
        WarehouseStore store = new WarehouseStore();
        try (BackendServer dw = new BackendServer(a, "dw-a", store);
             ProxyServer proxy = new ProxyServer(p, List.of("http://127.0.0.1:" + a),
                     2000, 5000, 8, 600, 2, 300, null)) {
            dw.start(); proxy.start();
            HttpClient http = HttpClient.newHttpClient();
            assertEquals(200, get(http, "http://127.0.0.1:" + p + "/api/orders", null).statusCode());
            assertEquals(200, get(http, "http://127.0.0.1:" + p + "/metrics", null).statusCode());
        }
    }

    private static HttpResponse<String> get(HttpClient http, String uri, String auth) throws Exception {
        HttpRequest.Builder b = HttpRequest.newBuilder(URI.create(uri)).timeout(Duration.ofSeconds(3)).GET();
        if (auth != null) b.header("Authorization", auth);
        return http.send(b.build(), HttpResponse.BodyHandlers.ofString());
    }
}
