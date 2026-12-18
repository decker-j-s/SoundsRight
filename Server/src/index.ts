// The AccuracyKeyboard server: a small program on Cloudflare that sits between
// the apps and Claude.
//
//   app ──► this server (adds the secret API key + the prompt) ──► Claude
//
// The app sends WHICH job it wants ("check", "tag", …) and the user's text.
// The server picks the prompt for that job itself, so the app can only ask for
// the jobs listed below — nobody can use this server as a free Claude for
// anything else. It returns Claude's reply unchanged, so the app reads it
// exactly like before.

import Anthropic from "@anthropic-ai/sdk";

// The prompts, built into the server when it's deployed. Same files the apps
// and check.py use (Keyboard/*.md), so there's still one source of truth.
// After changing a prompt: run `npm run deploy` again.
import checkPrompt from "../../Keyboard/prompt.md";
import tagPrompt from "../../Keyboard/tag-prompt.md";
import wordPrompt from "../../Keyboard/word-prompt.md";
import gradePrompt from "../../Keyboard/grade-prompt.md";
import drillPrompt from "../../Keyboard/drill-prompt.md";
import drillGradePrompt from "../../Keyboard/drill-grade-prompt.md";

const PROMPTS: Record<string, string> = {
  check: checkPrompt,
  tag: tagPrompt,
  word: wordPrompt,
  grade: gradePrompt,
  drill: drillPrompt,
  "drill-grade": drillGradePrompt,
};

// Only these settings are allowed, so a request can't pick an expensive model
// or ask for a huge answer.
const MODELS = ["claude-sonnet-5-5", "claude-haiku-5-5"];
const EFFORTS = ["low", "medium", "high"];
const MAX_TOKENS = 4000;

// Settings stored in Cloudflare (not in the code). See wrangler.toml.
interface Env {
  ANTHROPIC_API_KEY: string; // the Claude key, only ever lives on the server
  APP_TOKEN: string;         // a password the apps send, so random visitors get turned away
}

// What the app sends.
interface AppRequest {
  task: string;
  user: string;
  schema: Record<string, unknown>;
  effort: string;
  maxTokens: number;
  model: string;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (request.method !== "POST" || url.pathname !== "/claude") {
      return reply(404, { error: "Not found" });
    }
    if (request.headers.get("x-app-token") !== env.APP_TOKEN) {
      return reply(401, { error: "Wrong app token" });
    }

    let body: AppRequest;
    try {
      body = await request.json();
    } catch {
      return reply(400, { error: "The request wasn't valid JSON" });
    }

    // Check every field before spending money on a Claude call.
    const system = PROMPTS[body.task];
    if (!system) return reply(400, { error: `Unknown task: ${body.task}` });
    if (!MODELS.includes(body.model)) return reply(400, { error: `Model not allowed: ${body.model}` });
    if (!EFFORTS.includes(body.effort)) return reply(400, { error: `Effort not allowed: ${body.effort}` });
    if (typeof body.user !== "string" || body.user.length === 0 || body.user.length > 5000) {
      return reply(400, { error: "Message missing or too long" });
    }
    if (typeof body.schema !== "object" || body.schema === null) {
      return reply(400, { error: "Missing schema" });
    }
    const maxTokens = Math.min(Number(body.maxTokens) || 2000, MAX_TOKENS);

    const client = new Anthropic({
      apiKey: env.ANTHROPIC_API_KEY,
      timeout: 25_000, // the app gives up after 30 s, so stop before that
      maxRetries: 1,   // one automatic retry if Claude is briefly overloaded
    });

    const params = {
      model: body.model,
      max_tokens: maxTokens,
      // Prompt caching, same as before: re-sending the same prompt within
      // 5 minutes costs about 10% of the normal price.
      system: [{ type: "text" as const, text: system, cache_control: { type: "ephemeral" as const } }],
      messages: [{ role: "user" as const, content: body.user }],
      output_config: {
        effort: body.effort,
        format: { type: "json_schema", schema: body.schema },
      },
    };

    try {
      // On Sonnet, if Claude's safety filter declines a harmless text (it can
      // happen with jokes like 我想杀这个人), another model answers instead of
      // showing an error. Haiku has no such backup, so it's a plain request.
      const message = body.model === "claude-sonnet-5-5"
        ? await client.beta.messages.create({
            ...params,
            betas: ["server-side-fallback-2026-07-01"],
            fallbacks: "default",
          } as any)
        : await client.messages.create(params as any);
      return reply(200, message);
    } catch (error) {
      if (error instanceof Anthropic.APIError) {
        // Pass Claude's error code on (e.g. 429 = too many requests, 529 = overloaded).
        return reply(error.status ?? 502, { error: error.message });
      }
      return reply(502, { error: "Couldn't reach Claude" });
    }
  },
};

function reply(status: number, data: unknown): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json" },
  });
}
