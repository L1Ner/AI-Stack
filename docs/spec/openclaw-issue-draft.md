# Черновик issue для OpenClaw

> **ОТПРАВЛЕНО:** https://github.com/openclaw/openclaw/issues/227169 (OPEN, label: bug)


Репозиторий: https://github.com/openclaw/openclaw
Кнопка: **Issues → New issue**

Заголовок:

    [Bug]: thinkingFormat "qwen-chat-template" is ignored for non-vllm providers (reasoning leaks into chat)

Тело:

---

**Environment**

- OpenClaw: 2026.12.12 (7ee53db)
- Node: 24.x
- OS: Debian 13
- Provider: `routerai` (OpenAI-compatible aggregator, `api: openai-completions`)
- Model: `xiaomi/mimo-v2.6-flash`, `deepseek/deepseek-v4-flash`

**What happens**

With `agents.defaults.thinkingDefault = "off"` and the model marked
`reasoning: true`, the model's reasoning leaks into the chat as English
text. In the transcript the leaked text sits in `content[0].type = "text"`,
with `usage.reasoningTokens = 0`.

**Expected**

Reasoning should not be generated (or at least not sent to the user).

**What I tried (model config)**

```json
{
  "id": "xiaomi/mimo-v2.6-flash",
  "reasoning": true,
  "compat": {
    "thinkingFormat": "qwen-chat-template",
    "supportedReasoningEfforts": ["low", "medium", "high"]
  },
  "thinkingLevelMap": { "off": "off" }
}
```

`thinkingDefault: "off"` logs `thinking=off`, but the leak remains.

**Root cause (from reading dist/)**

`wrapVllmProviderStream` returns early unless the provider id is `vllm`:

```js
function wrapVllmProviderStream(e) {
  if (normalizeProviderId(e.provider) !== `vllm`) return;
  ...
}
```

So `compat.thinkingFormat: "qwen-chat-template"` — and the
`chat_template_kwargs.enable_thinking` injection it controls — never runs
for a custom provider such as `routerai`, even though the provider is
`openai-completions` and the model declares the compat field.

**Direct provider test (curl)**

| Request field | RouterAI result |
|---|---|
| (none) | reasoning present |
| `enable_thinking: false` (top level) | ignored, reasoning present |
| `reasoning_effort: "off"` | HTTP 400 `Invalid option` |
| `reasoning_effort: "none"` | reasoning empty |
| `chat_template_kwargs: {enable_thinking: false}` | **reasoning empty** |

So the provider does honour `chat_template_kwargs`, and the only thing
missing is that OpenClaw doesn't send it for non-`vllm` providers.

**Workaround that works**

Putting the params under `agents.defaults.models["provider/model"].params`
(where `resolveModelExtraParamSources` reads them) does reach the wire:

```json
{
  "agents": {
    "defaults": {
      "models": {
        "routerai/xiaomi/mimo-v2.6-flash": {
          "params": {
            "chat_template_kwargs": { "enable_thinking": false }
          }
        }
      }
    }
  }
}
```

Verified: `reasoningTokens: 0`, responses are clean.

**Ask**

Either:
1. apply `compat.thinkingFormat` for any `openai-completions` provider
   (not only `vllm`), or
2. document that `agents.defaults.models[...].params` is the supported
   place for per-model extra params, and that `models.providers.*.models[].params`
   is ignored.

**Related**

- #119959 — reasoning cannot be turned off once `reasoning: true` is set
