#!/usr/bin/env bash
# Проверка сетевой доступности того, что нужно appstack.
set -uo pipefail
check() {
  local name="$1" url="$2" code
  code=$(curl -s -o /dev/null -m 12 -w '%{http_code}' "$url" 2>/dev/null)
  if [[ "$code" == "000" ]]; then printf '  ✗ %-34s нет ответа\n' "$name"
  else printf '  ✓ %-34s HTTP %s\n' "$name" "$code"; fi
}
echo "Сеть:"
check "api.telegram.org"        "https://api.telegram.org"
check "registry.npmjs.org"      "https://registry.npmjs.org/-/ping"
check "github.com"              "https://github.com"
check "objects.githubusercontent" "https://objects.githubusercontent.com"
check "registry-1.docker.io"    "https://registry-1.docker.io/v2/"
check "ollama.com"              "https://ollama.com"
echo "Провайдеры моделей:"
check "Timeweb AI"              "https://api.timeweb.ai/v1/models"
check "RouterAI"                "https://routerai.ru/api/v1/models"
check "OpenRouter"              "https://openrouter.ai/api/v1/models"
check "OpenAI"                  "https://api.openai.com/v1/models"
check "Anthropic"               "https://api.anthropic.com/v1/models"
check "Groq"                    "https://api.groq.com/openai/v1/models"
check "Google Gemini"           "https://generativelanguage.googleapis.com"
