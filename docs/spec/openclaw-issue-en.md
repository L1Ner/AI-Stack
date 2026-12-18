# Issue for OpenClaw — ready to paste (English)

> **ОТПРАВЛЕНО:** https://github.com/openclaw/openclaw/issues/227169 (OPEN, label: bug)


**Where:** https://github.com/openclaw/openclaw/issues/new

---

## Title

```
[Bug]: thinkingFormat "qwen-chat-template" is ignored for non-vllm providers (reasoning leaks into chat)
```

---

## Body

### Environment

- OpenClaw: **2026.12.12** (7ee53db)
- OS: Ubuntu 26.04.1 LTS, kernel 7.0.0
- Provider: `routerai` — OpenAI-compatible aggregator
  (`baseUrl: https://routerai.ru/api/v1`, `api: openai-completions`)
- Models: `xiaomi/mimo-v2.6-flash`, `deepseek/deepseek-v4-flash`

### What happens

With `agents.defaults.thinkingDefault = "off"` and the model marked
`reasoning: true`, the model's reasoning leaks into the chat as English
text. In the transcript the leaked text is in `content[0].type = "text"`,
with `usage.reasoningTokens = 0`.

Example (assistant message, `content[0]`):

```
User asks for a current status summary of OpenClaw and what needs
attention. Run status --deep, security audit, and automations list
in parallel.
```

### Expected

No reasoning in the chat — or at least not delivered to the user.

### What I configured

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

plus

```json
"agents": { "defaults": { "thinkingDefault": "off",
                          "reasoningDefault": "off",
                          "verboseDefault": "off" } }
```

The log shows `thinking=off`, but the leak remains.

### Root cause (from reading `dist/`)

`wrapVllmProviderStream` returns early unless the provider id is `vllm`:

```js
function wrapVllmProviderStream(e) {
  if (normalizeProviderId(e.provider) !== `vllm` ||
      e.model && e.model.api !== `openai-completions`) return;
  ...
}
```

So `compat.thinkingFormat: "qwen-chat-template"` — and the
`chat_template_kwargs.enable_thinking` injection it controls
(`createVllmQwenThinkingWrapper` / `setChatTemplateDefaults`) — never runs
for a custom provider such as `routerai`, even though:

- the provider is `openai-completions`,
- the model declares `compat.thinkingFormat: "qwen-chat-template"`.

### Provider behaviour (direct curl tests against RouterAI)

| Request field | Result |
|---|---|
| (none) | reasoning present |
| `enable_thinking: false` (top level) | ignored — reasoning present |
| `reasoning_effort: "off"` | HTTP 400 `Invalid option` |
| `reasoning_effort: "none"` | reasoning empty |
| `reasoning: {"enabled": false}` | reasoning empty |
| `chat_template_kwargs: {"enable_thinking": false}` | **reasoning empty** ✓ |

So the provider does honour `chat_template_kwargs`; the only missing piece
is that OpenClaw does not send it for non-`vllm` providers.

### Workaround that works

Params placed under `agents.defaults.models["<provider>/<model>"].params`
(where `resolveModelExtraParamSources` reads them) do reach the wire:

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

Note: the same `params` placed under
`models.providers.routerai.models[].params` have **no effect** — that
location is not read for extra params.

### Ask

Either:

1. apply `compat.thinkingFormat` for any `openai-completions` provider
   (not only `vllm`), or
2. document that `agents.defaults.models[...].params` is the supported
   place for per-model extra params (and that
   `models.providers.*.models[].params` is ignored).

### Related

- #119959 — "If reasoning: true is set in the model config, it cannot be
  turned off afterward" (closed)
