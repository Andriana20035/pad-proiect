# Afiseaza intrarea pentru %APPDATA%\Claude\claude_desktop_config.json (Windows).
#   .\mcp-server\scripts\print-claude-config.ps1 -GatewayUrl http://localhost:18080 -ApiToken ""
param(
    [string]$GatewayUrl = "http://localhost:18080",
    [string]$ApiToken = ""
)
$jar = (Resolve-Path (Join-Path $PSScriptRoot "..\target\lab4-mcp-server.jar") -ErrorAction SilentlyContinue)
if (-not $jar) { throw "Nu exista mcp-server\target\lab4-mcp-server.jar. Ruleaza mai intai: mvn -pl mcp-server -am package" }
$java = (Get-Command java).Source
$envMap = [ordered]@{ GATEWAY_URL = $GatewayUrl }
if ($ApiToken) { $envMap.API_TOKEN = $ApiToken }
$config = [ordered]@{
    mcpServers = [ordered]@{
        "lab4-orders" = [ordered]@{
            command = $java
            args    = @("-jar", $jar.Path)
            env     = $envMap
        }
    }
}
$config | ConvertTo-Json -Depth 5
Write-Host ""
Write-Host "Fisierul de configurare: $env:APPDATA\Claude\claude_desktop_config.json" -ForegroundColor Yellow
