# OpenClaw issue — по полям формы (копировать в каждое поле)

> **ОТПРАВЛЕНО:** https://github.com/openclaw/openclaw/issues/227169 (OPEN, label: bug)


Форма: https://github.com/openclaw/openclaw/issues/new?template=bug_report.yml
Заголовок: `[Bug]: thinkingFormat "qwen-chat-template" is ignored for non-vllm providers (reasoning leaks into chat)`

---

## Bug type (dropdown)
Behavior bug (incorrect output/state without crash)

## Beta release blocker (dropdown)
No

## Summary
`compat.thinkingFormat: "qwen-chat-template"` is honored only for provider `vllm`, so for a custom `openai-completions` provider (`routerai`) `thinkingDefault: "off"` has no effect and the model's reasoning leaks into the chat as English text.

## Steps to reproduce
1. Configure a custom OpenAI-compatible provider with `api: "openai-completions"` and a reasoning model that honours `chat_template_kwargs.enable_thinking` (tested: provider `routerai`, baseUrl `https://routerai.ru/api/v1`, model `xiaomi/mimo-v2.6-flash`).
2. On that model set `"reasoning": true`, `"compat": {"thinkingFormat": "qwen-chat-template", "supportedReasoningEfforts": ["low","medium","high"]}`, `"thinkingLevelMap": {"off": "off"}`.
3. Set `agents.defaults.thinkingDefault = "off"` (also `reasoningDefault`, `verboseDefault` = "off").
4. Start the gateway and send a task to the agent that requires a few tool calls (e.g. "status summary of OpenClaw").
5. Inspect the assistant message in the session transcript.

## Expected behavior
With `thinkingDefault: "off"` the request should not ask the model to think and the assistant message should contain only the user-facing answer. OpenClaw logs `agent model: routerai/xiaomi/mimo-v2.6-flash (thinking=off, fast=off)`.

Reference: the same model with `chat_template_kwargs: {"enable_thinking": false}` sent directly to the provider returns no reasoning.

## Actual behavior
The assistant message contains the model's reasoning as a regular text block, in English, followed by the tool calls:

```
content[0].type = "text"
content[0].text = "User asks for a current status summary of OpenClaw and what needs attention. Run status --deep, security audit, and automations list in parallel."
usage.reasoningTokens = 0
usage.output = 230
```

Observed in session `agent:automator:main`, model `xiaomi/mimo-v2.6-flash`, provider `routerai`, api `openai-completions`, at timestamp 1797499960218. `reasoningTokens = 0` shows the text came back inside `content`, not in a separate `reasoning` field.

## OpenClaw version
2026.12.12 (7ee53db)

## Operating system
Ubuntu 26.04.1 LTS, kernel 7.0.0-48-generic

## Install method
git-install (`~/.openclaw/git-install/openclaw/openclaw.mjs`), CLI wrapper script in `/usr/local/bin/openclaw`

## Model
routerai/xiaomi/mimo-v2.6-flash (also reproduced with routerai/deepseek/deepseek-v4-flash)

## Provider / routing chain
openclaw -> routerai (https://routerai.ru/api/v1, OpenAI-compatible aggregator, api: openai-completions) -> xiaomi/mimo-v2.6-flash

## Additional provider/model setup details
Provider is a custom OpenAI-compatible aggregator (RouterAI), not a built-in one. Model is declared with `reasoning: true` and the compat block below. No other overrides, no auth-profile tricks, no proxies in between.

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

RouterAI behaviour, verified with direct curl (same model, same key):

| request field | reasoning in response |
|---|---|
| (none) | present |
| `enable_thinking: false` (top level) | ignored — present |
| `reasoning_effort: "off"` | HTTP 400 `Invalid option` |
| `reasoning_effort: "none"` | empty |
| `reasoning: {"enabled": false}` | empty |
| `chat_template_kwargs: {"enable_thinking": false}` | **empty** |

## Logs
```
2026-12-18T11:44:23 agent model: routerai/xiaomi/mimo-v2.6-flash (thinking=off, fast=off)
2026-12-18T11:46:11 agent model: routerai/xiaomi/mimo-v2.6-flash (thinking=off, fast=off)
```

Assistant message in transcript (abridged):

```json
{
  "message": {
    "role": "assistant",
    "model": "xiaomi/mimo-v2.6-flash",
    "api": "openai-completions",
    "provider": "routerai",
    "usage": { "output": 230, "reasoningTokens": 0 },
    "content": [
      { "type": "text",
        "text": "User asks for a current status summary of OpenClaw and what needs attention. Run status --deep, security audit, and automations list in parallel." },
      { "type": "toolCall", "id": "..." }
    ]
  }
}
```

## Screenshots, recordings, and evidence
No screenshots. Evidence is the curl matrix above and the transcript excerpt.

## Impact and severity
Affected: any user of an OpenAI-compatible aggregator provider who sets `thinkingDefault: "off"` expecting no reasoning. Severity: medium — agents emit English reasoning into user-facing chat (Telegram), which is confusing and leaks internal prompt context. Frequency: intermittent (observed 3 times on this agent, on long-context tasks with several tool calls; short prompts are clean). Consequence: internal reasoning is shown to end users and the reply is contaminated.

## Additional information
Root cause from reading `dist/`:

`wrapVllmProviderStream` returns early unless the provider id is `vllm`:

```js
function wrapVllmProviderStream(e) {
  if (normalizeProviderId(e.provider) !== `vllm` ||
      e.model && e.model.api !== `openai-completions`) return;
  ...
}
```

So `compat.thinkingFormat: "qwen-chat-template"` — and the `chat_template_kwargs` injection it controls (`createVllmQwenThinkingWrapper` / `setChatTemplateDefaults`) — never runs for a custom provider such as `routerai`, even though the provider is `openai-completions` and the model declares the compat field.

Workaround that works: putting the params where `resolveModelExtraParamSources` reads them:

```json
{
  "agents": {
    "defaults": {
      "models": {
        "routerai/xiaomi/mimo-v2.6-flash": {
          "params": { "chat_template_kwargs": { "enable_thinking": false } }
        }
      }
    }
  }
}
```

Verified: `reasoningTokens: 0`, responses clean.

Note: the same `params` under `models.providers.routerai.models[].params` have no effect.

Ask: either apply `compat.thinkingFormat` for any `openai-completions` provider (not only `vllm`), or document that `agents.defaults.models[...].params` is the supported place for per-model extra params.

Related: #119959 — "If reasoning: true is set in the model config, it cannot be turned off afterward" (closed).
