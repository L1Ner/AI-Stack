# Ответ в issue #227169 (черновик)

> **ОПУБЛИКОВАНО** 2026-12-18 — комментарий в https://github.com/openclaw/openclaw/issues/227169


**Куда:** https://github.com/openclaw/openclaw/issues/227169
**Важно:** писать НЕ в issue (там бот-ревью), а **комментарием** внизу страницы.
Текст на английском.

---

## Комментарий

Thanks for the review — you're right, and my vLLM-only hypothesis was wrong.

I captured the actual wire traffic to settle it. I put a logging proxy in front
of the provider (`baseUrl` → `http://127.0.0.1:8898`) and sent a normal agent
turn with **all `params` removed** from both `models.providers.*.models[]`
and `agents.defaults.models[]`, leaving only `compat.thinkingFormat:
"qwen-chat-template"`.

**What OpenClaw actually sent** (from the proxy log):

```json
// model xiaomi/mimo-v2.6-flash (has compat.thinkingFormat)
{"chat_template_kwargs": {"enable_thinking": false},
 "thinking": {"type": "disabled"}}

// model qwen/qwen3.8-flash (has compat.thinkingFormat)
{"chat_template_kwargs": {"enable_thinking": false, "preserve_thinking": true}}

// model deepseek/deepseek-v4-flash (NO compat.thinkingFormat)
{"thinking": {"type": "disabled"}}
```

So the shared serializer **does** generate `chat_template_kwargs.enable_thinking`
for a custom `openai-completions` provider — no `vllm` restriction in play.
My "vLLM-only" root cause is disproved. The provider also receives
`thinking: {type: "disabled"}`.

**RouterAI accepts both controls** (direct curl, same model/key):

| request field | reasoning in response |
|---|---|
| none | present |
| `thinking: {"type": "disabled"}` | empty |
| `chat_template_kwargs: {"enable_thinking": false}` | empty |
| `enable_thinking: false` (top level) | ignored — present |

**What the failing turn actually looks like.** I re-read the transcript. The
leaked text is not a `reasoning` field — it is a regular `text` content block
placed before the tool calls:

```json
{"message": {"role": "assistant", "model": "xiaomi/mimo-v2.6-flash",
  "api": "openai-completions", "provider": "routerai",
  "stopReason": "toolUse",
  "usage": {"output": 230, "reasoningTokens": 0},
  "content": [
    {"type": "text", "text": "User asks for a current status summary of OpenClaw and what needs attention. Run status --deep, security audit, and automations list in parallel."},
    {"type": "toolCall", "id": "..."},
    {"type": "toolCall", "id": "..."}
  ]}}
```

I checked the streamed chunks of that provider call — there was no non-empty
`delta.reasoning`; the narration arrived as `delta.content`. In clean turns
with tool calls the message contains only `toolCall` blocks and no leading
`text`.

So the remaining question is why the model sometimes emits that planning
sentence as ordinary content even with both thinking controls disabled.

**Incoming response field names** (captured from the streamed response, same
turn shape: `tools_count=15`):

```
delta fields observed: ["content", "reasoning", "role", "tool_calls"]
non-empty delta.reasoning chunks: 0
```

i.e. the provider does emit a `reasoning` key in the delta, but it was empty in
these turns; the narration came through `delta.content`.

**Data I can still collect if useful:**
- full streamed chunks of a failing turn (currently only the stored transcript)
- a run with `--thinking off` forced on the session to see whether it changes
- the effective compat metadata as resolved at request time

Would a failing-turn capture with the raw streamed response help? If yes, I'll
instrument the proxy to keep it for the next occurrence and post it sanitized
(no credentials, no private content).

