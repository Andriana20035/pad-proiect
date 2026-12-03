#!/usr/bin/env bash
# Afiseaza intrarea pentru claude_desktop_config.json (macOS/Linux).
#   bash mcp-server/scripts/print-claude-config.sh http://localhost:18080 [token]
set -euo pipefail
GATEWAY_URL="${1:-http://localhost:18080}"
API_TOKEN="${2:-}"
JAR="$(cd "$(dirname "$0")/.." && pwd)/target/lab4-mcp-server.jar"
[[ -f "$JAR" ]] || { echo "Lipseste $JAR. Ruleaza: mvn -pl mcp-server -am package" >&2; exit 1; }
JAVA="$(command -v java)"
TOKEN_LINE=""
[[ -n "$API_TOKEN" ]] && TOKEN_LINE=", \"API_TOKEN\": \"$API_TOKEN\""
cat <<JSON
{
  "mcpServers": {
    "lab4-orders": {
      "command": "$JAVA",
      "args": ["-jar", "$JAR"],
      "env": { "GATEWAY_URL": "$GATEWAY_URL"$TOKEN_LINE }
    }
  }
}
JSON
echo "macOS: ~/Library/Application Support/Claude/claude_desktop_config.json" >&2
