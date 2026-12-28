# Server API

The server is a small Cloudflare Worker ([`Server/src/index.ts`](../Server/src/index.ts)) that sits between the apps and Claude. You send it a task name and some text. It adds the prompt for that task and the Claude API key, calls Claude, and returns Claude's reply unchanged.

| Endpoint | What it does |
|---|---|
| [`POST /claude`](#post-claude) | Run a task: check a message, label a correction, explain a word, write or grade practice |
| [`POST /action`](#post-action) | Report what the user did with a saved check |
| [`POST /feedback`](#post-feedback) | Report that the user marked a saved check as wrong |
| [`POST /delete`](#post-delete) | Delete everything saved from a device |
| [`GET /privacy`](#get-privacy) | The privacy policy, as a web page |

The examples use these placeholders. To get real values, deploy your own copy ([Running it yourself](../README.md#running-it-yourself)).

```bash
BASE_URL="https://your-worker.example.workers.dev"
APP_TOKEN="your-app-token"
DEVICE_ID="$(uuidgen)"   # make this once, then keep reusing it
```

## Headers

| Header | Needed for | Value |
|---|---|---|
| `x-app-token` | every `POST` | The server's `APP_TOKEN` secret |
| `x-device-id` | every `POST` | A random UUID that identifies this device. Daily limits, saved checks and deletion all go by it. |
| `content-type` | `POST` with a body | `application/json` (recommended, not enforced) |
| `x-share` | optional, `/claude` only | Exactly `1` to save the request (see [What gets saved](#what-gets-saved)). Any other value means don't save. |

Make the device ID once and store it. It is case-sensitive: the same UUID in upper and lower case counts as two devices.

The app token is one shared password, not a per-user login. Keep it out of public code.

## `POST /claude`

### Request

Every field except `maxTokens` is required.

| Field | Type | Allowed values |
|---|---|---|
| `task` | string | `check`, `tag`, `word`, `grade`, `drill`, `drill-grade` |
| `user` | string | The text for the task, 1 to 5,000 characters (UTF-16 units, so most emoji count as 2) |
| `schema` | object | A JSON Schema that Claude's answer must follow |
| `effort` | string | `low`, `medium`, `high` |
| `model` | string | `claude-sonnet-5-5`, `claude-haiku-5-5` |
| `maxTokens` | number | A positive whole number. Defaults to 2,000. Anything above 4,000 is lowered to 4,000. |

### Tasks

`user` is plain text, laid out the way each prompt expects. The server doesn't check the layout. These are the layouts and settings the apps use:

| Task | What it does | `user` | Answer fields | Model, effort, `maxTokens` |
|---|---|---|---|---|
| `check` | Checks a message | The message. For a polite or formal message, put `[tone: polite]` or `[tone: formal]` on its own line first. | `verdict`, `corrected`, `changes[{from, to, reason}]`, `native_version` | Sonnet, low, 4000 |
| `tag` | Labels a correction for the journal | `Tone:`, `Original:`, `Corrected:`, `Changes:` (a numbered list), with an optional list of existing point names first | `topic`, `labels[{type, point}]` | Haiku, low, 2000 |
| `word` | Explains a word | `Word: 订 = book / reserve` | `meaning`, `how_to_use`, `pairings[]`, `examples[{chinese, english}]`, `watch_out[{word, meaning, note}]` | Sonnet, medium, 4000 |
| `grade` | Grades a second try at a past mistake | `ORIGINAL:`, `SAVED FIX:`, `TONE:`, `ANSWER:`, one per line | `verdict`, `reason`, `corrected` | Sonnet, medium, 2000 |
| `drill` | Writes practice situations | `Weak points:`, then a numbered list, each with `Their mistake: … → fixed: …` | `drills[{point, situation, example}]` | Sonnet, low, 3000 |
| `drill-grade` | Grades an answer to a drill | `SITUATION:`, `POINT:`, `EXAMPLE:`, `ANSWER:`, one per line | `verdict`, `reason`, `corrected`, `native`, `tip` | Sonnet, medium, 2000 |

Verdicts:

- `check`: `natural`, `not_natural`, `error`, `unclear`
- `grade` and `drill-grade`: `correct`, `not_natural`, `error`, `different`, `unclear`

The full schemas and the code that builds each `user` text are in [`ClaudeClient.swift`](../Keyboard/ClaudeClient.swift). The prompts are in [`Keyboard/`](../Keyboard).

### Example

```json
{
  "task": "check",
  "user": "我昨天不去学校",
  "effort": "low",
  "maxTokens": 4000,
  "model": "claude-sonnet-5-5",
  "schema": {
    "type": "object",
    "properties": {
      "verdict": { "type": "string", "enum": ["natural", "not_natural", "error", "unclear"] },
      "corrected": { "type": "string" },
      "changes": {
        "type": "array",
        "items": {
          "type": "object",
          "properties": {
            "from": { "type": "string" },
            "to": { "type": "string" },
            "reason": { "type": "string" }
          },
          "required": ["from", "to", "reason"],
          "additionalProperties": false
        }
      },
      "native_version": { "type": "string" }
    },
    "required": ["verdict", "corrected", "changes", "native_version"],
    "additionalProperties": false
  }
}
```

### Response

`200` with Claude's [Messages API](https://platform.claude.com/docs/en/api/messages) reply. Shortened:

```json
{
  "id": "msg_…",
  "type": "message",
  "role": "assistant",
  "model": "claude-sonnet-5-5",
  "content": [
    {
      "type": "text",
      "text": "{\"verdict\":\"error\",\"corrected\":\"我昨天没去学校\",\"changes\":[{\"from\":\"不去\",\"to\":\"没去\",\"reason\":\"Use 没, not 不, to negate a past action (yesterday).\"}],\"native_version\":\"我昨天没去学校\"}"
    }
  ],
  "stop_reason": "end_turn",
  "usage": { "input_tokens": 14, "output_tokens": 87 }
}
```

To read the answer:

1. **Check `stop_reason`.** `refusal` means Claude declined, and `max_tokens` means the answer was cut off. Both arrive as `200`, and the JSON may be missing or incomplete.
2. **Find the first block in `content` with `type: "text"`.** Don't assume it's the first block.
3. **Parse its `text` as JSON.** It's a string, so it needs a second parse.

`model` is the model that actually answered. If Sonnet declines a request, the server asks for a fallback model, so this can differ from the one you sent. Haiku has no fallback.

If the request was saved, the response also has an `x-check-id` header. Use that ID with `/action`. If saving fails, you still get the answer, just without the header.

## `POST /action`

Records what the user did after a saved request. It only works with an `x-check-id` that the same device received.

| Field | Type | Allowed values |
|---|---|---|
| `checkId` | string | The `x-check-id` from `/claude` |
| `action` | string | `replace` (used the correction), `undo` (put the original back), `native` (used the native version) |

```json
{ "checkId": "3f0c8e52-6d0b-4b53-9a53-0f6f1f1f2a10", "action": "replace" }
```

Response: `200` with `{"ok":true}`. Only the latest action is kept, so `undo` after `replace` overwrites it.

## `POST /feedback`

Records that the user thinks a saved answer is wrong (the 👎 button). It's stored apart from `/action`, so neither one overwrites the other.

| Field | Type | Allowed values |
|---|---|---|
| `checkId` | string | The `x-check-id` from `/claude` |
| `feedback` | string or null | `wrong` (no reason given), `already_fine` (the message didn't need a fix), `wrong_meaning` (the fix changes the meaning), `still_off` (the fix isn't right either), `bad_reason` (the explanation is wrong or confusing), `missed` (it said natural but there's a mistake), or `null` to take it back |

```json
{ "checkId": "3f0c8e52-6d0b-4b53-9a53-0f6f1f1f2a10", "feedback": "already_fine" }
```

Response: `200` with `{"ok":true}`. Only the latest feedback is kept.

## `POST /delete`

Deletes every saved request from the device in `x-device-id`, right away. It takes no body.

```bash
curl -X POST "$BASE_URL/delete" \
  -H "x-app-token: $APP_TOKEN" \
  -H "x-device-id: $DEVICE_ID"
```

Response: `200` with `{"ok":true}`, even if nothing was saved.

The server also records the device ID and time, so that copies already pulled into the developer's dataset get removed the next time it syncs. Daily request counts are kept. After a delete, the app switches to a new device ID.

## `GET /privacy`

Returns the privacy policy as HTML. No headers needed.

## Rate limits

Limits are per UTC day and reset at 00:00 UTC.

| Limit | Requests per day |
|---|---|
| `check` requests, per device | 150 |
| All `/claude` requests, per device (including checks) | 500 |
| All `/claude` requests, every device together | 5,000 |

Over any limit, the server returns `429` with `{"error":"daily_limit"}`. There's no `Retry-After` header, and nothing says which limit was hit.

- **Counted:** every `/claude` request that passes the field checks, even if Claude then fails.
- **Refused requests:** one refused for a device's own limit still counts toward that device's 500, but not toward the shared 5,000.
- **Not counted:** requests rejected by the token, device ID or field checks, and calls to `/action`, `/feedback` and `/delete`.

Once a device has used its 150 checks, its other tasks still work until it reaches 500. Stop sending checks at that point, because refused ones use up the 500.

## Errors

Errors are JSON: `{"error": "…"}`. The one exception is an unexpected crash, which returns a `500` that isn't JSON.

| Status | `error` | Cause | What to do |
|---|---|---|---|
| 400 | `Missing device ID. Update the app.` | `x-device-id` is missing or isn't 36 characters of hex digits and hyphens | Send a UUID |
| 400 | `The request wasn't valid JSON` | The body isn't a JSON object | Fix the body |
| 400 | `Unknown task: …` | `task` isn't on the list | Use a listed task |
| 400 | `Model not allowed: …` | `model` isn't on the list | Use a listed model |
| 400 | `Effort not allowed: …` | `effort` isn't on the list | Use `low`, `medium` or `high` |
| 400 | `Message missing or too long` | `user` is empty, not a string, or over 5,000 characters | Shorten or add the text |
| 400 | `Missing schema` | `schema` is missing or isn't an object | Send a schema |
| 400 | `maxTokens must be a positive whole number` | `maxTokens` is zero, negative, a fraction or not a number | Fix it, or leave it out |
| 400 | `Unknown action` | `/action` has no `checkId`, or `action` isn't on the list | Fix the field |
| 400 | `Unknown feedback` | `/feedback` has no `checkId`, or `feedback` is missing or isn't on the list | Fix the field |
| 400 | `400 …` | Claude rejected the request, usually because of an invalid `schema` | Read the message and fix the request |
| 401 | `Wrong app token` | `x-app-token` is missing or wrong | Check the token |
| 404 | `Not found` | Wrong path or method. A trailing slash counts as a wrong path. | Check the URL |
| 404 | `Check not found` | `/action` or `/feedback` got a `checkId` that doesn't exist, was deleted, or belongs to another device | Check the ID and `x-device-id` |
| 429 | `daily_limit` | Over a [daily limit](#rate-limits) | Wait until 00:00 UTC |
| 502 | A connection or timeout message, such as `Request timed out.` (wording varies) | The server couldn't reach Claude, or Claude took longer than 28 seconds | Try again |
| 502 | `Couldn't reach Claude` | Something else failed during the call | Try again |
| 502 | `The server's Claude key was rejected` | The server's `ANTHROPIC_API_KEY` is wrong or expired | Whoever runs the server needs to replace it |
| Other | Starts with the status, such as `529 …` | Claude's own error, passed on with its status. `429` means Claude's rate limit and `529` means it's overloaded. | Wait, then try again |

Claude's errors can share a status with the server's own, so check the `error` text as well. For example, only `daily_limit` means the daily limit.

The server retries once by itself when Claude is unreachable, overloaded or rate-limited, as long as there's time left. A reply never takes much more than 28 seconds, so set your own timeout to 30 or more.

## What gets saved

Without `x-share: 1`, the server doesn't save the message or the answer. It does keep daily request counts for each device ID, because the limits need them.

With `x-share: 1`, it saves successful `check`, `grade` and `drill-grade` requests. `tag`, `word` and `drill` are never saved, and neither are failed requests.

| Saved | Details |
|---|---|
| ID and time | The `x-check-id`, and when it was saved (UTC) |
| Device ID | From `x-device-id` |
| Task, model, effort | The model is the one that actually answered |
| Prompt version | First 12 hex characters of the prompt's SHA-256, so it changes whenever the prompt does |
| **Your text** | The whole `user` field, exactly as sent |
| **Claude's answer** | The text of the reply, and its `stop_reason` |
| Duration | How long the Claude call took, in milliseconds |
| Action | The latest `/action`, and when it happened |
| Feedback | The latest `/feedback`, and when it happened |

Names, account details and IP addresses aren't saved, and Cloudflare's request logs are turned off. The text itself is saved as is, so anything personal in the message is saved too. **Only send `x-share: 1` if the user has agreed to it.**

Saved requests are kept until the device calls `/delete` or they're no longer needed. They can be used to test and train a correction model; the policy at `/privacy` has the details.

With or without sharing, the text goes to Anthropic's API to be answered.

## Full example

Check a message, read the check's ID, then report that the user accepted the fix. It needs `curl` and [`jq`](https://jqlang.org).

This sends `x-share: 1`, so **the message is saved**. The last step deletes it.

```bash
BASE_URL="https://your-worker.example.workers.dev"
APP_TOKEN="your-app-token"
DEVICE_ID="$(uuidgen)"

# 1. Check a message. Headers go to headers.txt, the reply to reply.json.
curl -sS --fail-with-body -X POST "$BASE_URL/claude" \
  -H "x-app-token: $APP_TOKEN" \
  -H "x-device-id: $DEVICE_ID" \
  -H "x-share: 1" \
  -H "content-type: application/json" \
  -D headers.txt -o reply.json \
  --data-binary @- <<'JSON'
{
  "task": "check",
  "user": "我昨天不去学校",
  "effort": "low",
  "maxTokens": 4000,
  "model": "claude-sonnet-5-5",
  "schema": {
    "type": "object",
    "properties": {
      "verdict": { "type": "string", "enum": ["natural", "not_natural", "error", "unclear"] },
      "corrected": { "type": "string" },
      "changes": {
        "type": "array",
        "items": {
          "type": "object",
          "properties": {
            "from": { "type": "string" },
            "to": { "type": "string" },
            "reason": { "type": "string" }
          },
          "required": ["from", "to", "reason"],
          "additionalProperties": false
        }
      },
      "native_version": { "type": "string" }
    },
    "required": ["verdict", "corrected", "changes", "native_version"],
    "additionalProperties": false
  }
}
JSON

# 2. Show the answer: the first text block, parsed as JSON.
jq '[.content[] | select(.type == "text")][0].text | fromjson' reply.json

# 3. Read the check's ID from the response headers.
CHECK_ID="$(awk 'tolower($1) == "x-check-id:" { print $2 }' headers.txt | tr -d '\r')"
echo "Check ID: $CHECK_ID"

# 4. Report that the user tapped Replace.
curl -sS -X POST "$BASE_URL/action" \
  -H "x-app-token: $APP_TOKEN" \
  -H "x-device-id: $DEVICE_ID" \
  -H "content-type: application/json" \
  -d "{\"checkId\": \"$CHECK_ID\", \"action\": \"replace\"}"

# 5. Clean up: delete what this example saved.
curl -sS -X POST "$BASE_URL/delete" \
  -H "x-app-token: $APP_TOKEN" \
  -H "x-device-id: $DEVICE_ID"
```

Step 2 prints something like this (the wording of `reason` varies):

```json
{
  "verdict": "error",
  "corrected": "我昨天没去学校",
  "changes": [
    {
      "from": "不去",
      "to": "没去",
      "reason": "Use 没, not 不, to negate a past action (yesterday)."
    }
  ],
  "native_version": "我昨天没去学校"
}
```

Steps 4 and 5 each print `{"ok":true}`.

## Known issues

**Limits and access**

- **Device IDs aren't verified.** Anyone with the app token can make up new IDs, so the per-device limits stop accidents, not abuse. The shared limit is the backstop.
- **The schema comes from the caller.** The server only checks that it's an object, so a caller with the token has some influence over what Claude writes, beyond the task's own prompt.

**Other**

- **Repeats are saved twice.** There's no way to mark a request as a retry, so sending a shared request again saves a second copy.
- **Browsers can't call it from another site.** There are no CORS headers, and `OPTIONS` returns `404`.
