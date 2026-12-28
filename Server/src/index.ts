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
//
// It also keeps a small database (D1, see schema.sql):
// - daily limits per device, so nobody can run up the bill
// - the "inbox": checks from devices that turned sharing on, with what the
//   user did next (Replace, Undo, Use native) and whether they tapped 👎.
//   Nothing is saved otherwise.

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
import privacyPage from "./privacy.html";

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

// Daily limits (per UTC day). A check is the main thing people do; "all"
// covers everything (checks, labels, word explanations, practice).
const LIMITS = { check: 150, all: 500 };
// Safety cap for everyone together, in case the app token ever leaks.
const EVERYONE_PER_DAY = 5000;

// Which requests go into the inbox (when sharing is on): the ones where the
// user wrote the text. Labels and word explanations are left out.
const LOGGED_TASKS = ["check", "grade", "drill-grade"];

// What the user can report doing after a check.
const ACTIONS = ["replace", "undo", "native"];

// What a 👎 can say. "wrong" = tapped 👎 without picking a reason;
// "missed" = 👎 on a ✓ (the keyboard said natural, but there's a mistake).
const FEEDBACK = ["wrong", "already_fine", "wrong_meaning", "still_off", "bad_reason", "missed"];

// A short fingerprint of each prompt. It changes whenever the prompt text
// changes, so every saved check says exactly which prompt answered it.
const PROMPT_VERSIONS: Record<string, string> = {};

// Settings stored in Cloudflare (not in the code). See wrangler.toml.
interface Env {
  ANTHROPIC_API_KEY: string; // the Claude key, only ever lives on the server
  APP_TOKEN: string;         // a password the apps send, so random visitors get turned away
  DB: D1Database;            // the database (wrangler.toml)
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
    // The privacy policy: a public page, no token needed (Apple links to it).
    if (request.method === "GET" && url.pathname === "/privacy") {
      return new Response(privacyPage, { headers: { "content-type": "text/html; charset=utf-8" } });
    }
    if (request.method !== "POST" || !["/claude", "/action", "/feedback", "/delete"].includes(url.pathname)) {
      return reply(404, { error: "Not found" });
    }
    if (request.headers.get("x-app-token") !== env.APP_TOKEN) {
      return reply(401, { error: "Wrong app token" });
    }
    // The anonymous ID the app made for this phone or Mac (a random UUID).
    const device = request.headers.get("x-device-id") ?? "";
    if (!/^[0-9A-Fa-f-]{36}$/.test(device)) {
      return reply(400, { error: "Missing device ID. Update the app." });
    }
    if (url.pathname === "/action") return recordAction(request, env, device);
    if (url.pathname === "/feedback") return recordFeedback(request, env, device);
    if (url.pathname === "/delete") return deleteDevice(env, device);

    const body = await readObject<AppRequest>(request);
    if (!body) return reply(400, { error: "The request wasn't valid JSON" });

    // Check every field before spending money on a Claude call.
    // (hasOwn: only names we listed, not ones built into JavaScript like "constructor".)
    const system = Object.hasOwn(PROMPTS, body.task) ? PROMPTS[body.task] : undefined;
    if (!system) return reply(400, { error: `Unknown task: ${body.task}` });
    if (!MODELS.includes(body.model)) return reply(400, { error: `Model not allowed: ${body.model}` });
    if (!EFFORTS.includes(body.effort)) return reply(400, { error: `Effort not allowed: ${body.effort}` });
    if (typeof body.user !== "string" || body.user.length === 0 || body.user.length > 5000) {
      return reply(400, { error: "Message missing or too long" });
    }
    if (typeof body.schema !== "object" || body.schema === null || Array.isArray(body.schema)) {
      return reply(400, { error: "Missing schema" });
    }
    const wanted = body.maxTokens ?? 2000;
    if (!Number.isInteger(wanted) || wanted < 1) {
      return reply(400, { error: "maxTokens must be a positive whole number" });
    }
    const maxTokens = Math.min(wanted, MAX_TOKENS);

    // Count this request, and stop if the device (or everyone) is over today's limit.
    const day = new Date().toISOString().slice(0, 10);
    if (!(await withinLimits(env, device, day, body.task === "check"))) {
      return reply(429, { error: "daily_limit" });
    }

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

    const started = Date.now();
    // One time limit for the whole call, retry included (the app gives up after 30 s).
    const options = { signal: AbortSignal.timeout(28_000) };
    let message: any;
    try {
      // On Sonnet, if Claude's safety filter declines a harmless text (it can
      // happen with jokes like 我想杀这个人), another model answers instead of
      // showing an error. Haiku has no such backup, so it's a plain request.
      message = body.model === "claude-sonnet-5-5"
        ? await client.beta.messages.create({
            ...params,
            betas: ["server-side-fallback-2026-07-01"],
            fallbacks: "default",
          } as any, options)
        : await client.messages.create(params as any, options);
    } catch (error) {
      if (error instanceof Anthropic.APIError) {
        // Claude refused OUR key. Not a 401, which would mean the app's token is wrong.
        if (error.status === 401) return reply(502, { error: "The server's Claude key was rejected" });
        // Pass Claude's error code on (e.g. 429 = too many requests, 529 = overloaded).
        return reply(error.status ?? 502, { error: error.message });
      }
      return reply(502, { error: "Couldn't reach Claude" });
    }

    // Save it to the inbox if this device turned sharing on, and send the
    // app the saved check's ID so it can report Replace / Undo / Use native.
    // If saving fails, the user still gets their answer, just without an ID.
    const headers: Record<string, string> = {};
    if (request.headers.get("x-share") === "1" && LOGGED_TASKS.includes(body.task)) {
      const id = crypto.randomUUID();
      const answer = (message.content as any[]).find((b) => b.type === "text")?.text ?? null;
      try {
        await env.DB.prepare(
          `INSERT INTO checks (id, created, device, task, model, prompt_version, effort, user, answer, stop_reason, ms)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
        ).bind(id, new Date().toISOString(), device, body.task, message.model ?? body.model,
               await promptVersion(body.task), body.effort, body.user, answer,
               message.stop_reason ?? null, Date.now() - started).run();
        headers["x-check-id"] = id;
      } catch {
        console.error("Couldn't save a shared check"); // shows in `npx wrangler tail`
      }
    }
    return reply(200, message, headers);
  },
};

// Reads the request's JSON. Returns null if it isn't a JSON object.
async function readObject<T>(request: Request): Promise<T | null> {
  try {
    const body = await request.json();
    return typeof body === "object" && body !== null ? (body as T) : null;
  } catch {
    return null;
  }
}

// Counts this request and says whether it's within today's limits.
// "INSERT … ON CONFLICT" makes a row the first time and adds 1 after that,
// in one step. The device's own limits come first: a request refused there
// never touches the shared count, so one device can't use up everyone's limit.
async function withinLimits(env: Env, device: string, day: string, isCheck: boolean): Promise<boolean> {
  const add = (who: string, kind: string) => env.DB.prepare(
    `INSERT INTO usage (device, day, kind, count) VALUES (?, ?, ?, 1)
     ON CONFLICT (device, day, kind) DO UPDATE SET count = count + 1
     RETURNING count`
  ).bind(who, day, kind);

  const statements = [add(device, "all")];
  if (isCheck) statements.push(add(device, "check"));
  const [all, check] = await env.DB.batch<{ count: number }>(statements);
  if (all.results[0].count > LIMITS.all) return false;
  if (check && check.results[0].count > LIMITS.check) return false;

  const everyone = await add("*", "all").first<number>("count");
  return (everyone ?? 0) <= EVERYONE_PER_DAY;
}

// POST /action {checkId, action}: the user tapped Replace, Undo or Use native
// after a saved check. Only the device that made the check can update it.
async function recordAction(request: Request, env: Env, device: string): Promise<Response> {
  const body = await readObject<{ checkId?: string; action?: string }>(request);
  if (!body) return reply(400, { error: "The request wasn't valid JSON" });
  if (typeof body.checkId !== "string" || !body.checkId || !ACTIONS.includes(body.action ?? "")) {
    return reply(400, { error: "Unknown action" });
  }
  const result = await env.DB.prepare(
    "UPDATE checks SET action = ?, action_at = ? WHERE id = ? AND device = ?"
  ).bind(body.action, new Date().toISOString(), body.checkId, device).run();
  if (result.meta.changes === 0) return reply(404, { error: "Check not found" });
  return reply(200, { ok: true });
}

// POST /feedback {checkId, feedback}: the user tapped 👎 on a saved check, or
// picked a reason. null takes it back. Kept apart from `action`, so tapping
// Replace after a 👎 doesn't erase it.
async function recordFeedback(request: Request, env: Env, device: string): Promise<Response> {
  const body = await readObject<{ checkId?: string; feedback?: string | null }>(request);
  if (!body) return reply(400, { error: "The request wasn't valid JSON" });
  const feedback = body.feedback;
  if (typeof body.checkId !== "string" || !body.checkId
      || feedback === undefined || (feedback !== null && !FEEDBACK.includes(feedback))) {
    return reply(400, { error: "Unknown feedback" });
  }
  const result = await env.DB.prepare(
    "UPDATE checks SET feedback = ?, feedback_at = ? WHERE id = ? AND device = ?"
  ).bind(feedback, feedback === null ? null : new Date().toISOString(), body.checkId, device).run();
  if (result.meta.changes === 0) return reply(404, { error: "Check not found" });
  return reply(200, { ok: true });
}

// POST /delete: "Delete my data" in the app's settings. Removes every saved
// check from this device, and notes the request so data.py removes them from
// the library on the Mac too. (Usage counts are only numbers, kept for the limits.)
async function deleteDevice(env: Env, device: string): Promise<Response> {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM checks WHERE device = ?").bind(device),
    env.DB.prepare("INSERT INTO deletions (device, at) VALUES (?, ?)").bind(device, new Date().toISOString()),
  ]);
  return reply(200, { ok: true });
}

async function promptVersion(task: string): Promise<string> {
  if (!PROMPT_VERSIONS[task]) {
    const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(PROMPTS[task]));
    PROMPT_VERSIONS[task] = [...new Uint8Array(hash)].slice(0, 6)
      .map((b) => b.toString(16).padStart(2, "0")).join("");
  }
  return PROMPT_VERSIONS[task];
}

function reply(status: number, data: unknown, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json", ...headers },
  });
}
