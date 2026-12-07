#!/usr/bin/env bash
# Demo MCP fara Claude: trimite mesaje JSON-RPC pe stdin catre serverul MCP (exact ce face
# Claude Desktop) si afiseaza raspunsurile. Necesita GATEWAY_URL si API_TOKEN.
# Folosire (Git Bash, din lab4-cloud-java):  bash mcp-server/scripts/demo-stdio.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${GATEWAY_URL:=https://pad4-df7339.swedencentral.cloudapp.azure.com}"
: "${API_TOKEN:=$(grep -E '^api_token' infra/terraform/terraform.tfvars | sed -E 's/.*"(.*)".*/\1/')}"
export GATEWAY_URL API_TOKEN
{
  echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"demo","version":"1"}}}'
  echo '{"jsonrpc":"2.0","method":"notifications/initialized"}'
  echo '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'; sleep 2
  echo '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_orders","arguments":{}}}'; sleep 2
  echo '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_order","arguments":{"order_id":"ORD-2002"}}}'; sleep 2
  echo '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"get_warehouse_stats","arguments":{}}}'; sleep 2
  sleep 5
} | java -jar mcp-server/target/lab4-mcp-server.jar 2>/dev/null | while IFS= read -r line; do
  if [[ "$line" == *'"serverInfo"'* ]]; then echo "== initialize: OK"
  elif [[ "$line" == *'"inputSchema"'* ]]; then
    echo "== tools/list (instrumentele vazute de model):"
    grep -oE '"name":"[a-z_]+"' <<<"$line" | sed 's/"name"://' | tr '\n' ' '; echo
  else echo "== raspuns:"; echo "$line" | cut -c1-400
  fi
done
