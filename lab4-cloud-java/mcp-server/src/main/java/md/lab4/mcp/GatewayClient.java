package md.lab4.mcp;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;

/**
 * Clientul HTTP al serverului MCP. Vorbeste DOAR cu gateway-ul (smart proxy-ul din Lab 3),
 * niciodata direct cu DW A/B sau cu serviciul de stocare.
 */
public final class GatewayClient {

    /** Eroare pe care serverul MCP o transforma intr-un rezultat cu isError=true pentru model. */
    public static final class GatewayException extends Exception {
        public GatewayException(String message) { super(message); }
    }

    private final URI baseUrl;
    private final String apiToken;
    private final HttpClient http;
    private final Duration timeout;

    public GatewayClient(String baseUrl, String apiToken, Duration timeout) {
        String normalized = baseUrl.endsWith("/") ? baseUrl.substring(0, baseUrl.length() - 1) : baseUrl;
        this.baseUrl = URI.create(normalized);
        this.apiToken = (apiToken == null || apiToken.isBlank()) ? null : apiToken.trim();
        this.timeout = timeout;
        this.http = HttpClient.newBuilder()
                .version(HttpClient.Version.HTTP_1_1)
                .connectTimeout(Duration.ofSeconds(10))
                .build();
    }

    /** Configurarea vine din variabile de mediu: fara secrete in cod. */
    public static GatewayClient fromEnvironment() {
        String url = System.getenv().getOrDefault("GATEWAY_URL", "http://localhost:18080");
        String token = System.getenv("API_TOKEN");
        return new GatewayClient(url, token, Duration.ofSeconds(30)); // 30 s: acopera pornirea la rece in cloud
    }

    public URI baseUrl() { return baseUrl; }

    public String get(String pathAndQuery) throws GatewayException {
        return send("GET", pathAndQuery);
    }

    public String put(String pathAndQuery) throws GatewayException {
        return send("PUT", pathAndQuery);
    }

    private String send(String method, String pathAndQuery) throws GatewayException {
        HttpRequest.Builder builder = HttpRequest.newBuilder(URI.create(baseUrl + pathAndQuery))
                .timeout(timeout)
                .header("Accept", "application/json")
                .header("X-Correlation-Id", "mcp-" + java.util.UUID.randomUUID());
        if (apiToken != null) builder.header("Authorization", "Bearer " + apiToken);
        builder.method(method, HttpRequest.BodyPublishers.noBody());

        HttpResponse<String> response;
        try {
            response = http.send(builder.build(), HttpResponse.BodyHandlers.ofString());
        } catch (IOException e) {
            throw new GatewayException("Gateway-ul de la " + baseUrl + " nu poate fi contactat: " + e.getMessage());
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new GatewayException("Cererea catre gateway a fost intrerupta.");
        }

        int status = response.statusCode();
        if (status == 401 || status == 403) {
            throw new GatewayException("Gateway-ul a raspuns " + status + " pentru " + method + " " + pathAndQuery
                    + ". Verifica variabila API_TOKEN.");
        }
        if (status < 200 || status >= 300) {
            throw new GatewayException("Gateway-ul a raspuns " + status + " pentru " + method + " " + pathAndQuery
                    + ": " + response.body());
        }
        return response.body().isEmpty() ? "{\"status\":" + status + "}" : response.body();
    }
}
