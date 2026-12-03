// AI Quest Coach: suggests daily quests from what the player wants to work on.
// Runs as a Supabase Edge Function and calls the Google Gemini API.
//
// Secrets (Supabase dashboard > Edge Functions > Secrets):
//   GEMINI_API_KEY  required, from https://aistudio.google.com/apikey
//   GEMINI_MODEL    optional, defaults to gemini-flash-latest
//
// The caller must be signed in. Each user gets 10 suggestions a day (see use_ai_credit).

import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const REALMS = ["fitness", "health", "money", "study", "career", "mind", "social", "home"];
const UNITS = ["", "min", "hours", "steps", "glasses", "pages", "reps", "km"];
const XPS = [10, 20, 30, 50];
const DAILY_LIMIT = 10;

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

// Keep only short, plain strings from the player's input.
function clip(v: unknown, max: number): string {
  return typeof v === "string" ? v.replace(/[\u0000-\u001f]/g, " ").trim().slice(0, max) : "";
}
function list(v: unknown, n: number, max: number): string[] {
  return Array.isArray(v) ? v.map((x) => clip(x, max)).filter(Boolean).slice(0, n) : [];
}

// Turn whatever the model returned into safe quests the app understands.
function tidy(raw: unknown, realms: string[]) {
  const arr = Array.isArray(raw) ? raw : [];
  const allowed = realms.length ? realms : REALMS;
  return arr.slice(0, 5).map((q: Record<string, unknown>) => {
    const t = clip(q?.title, 80);
    let realm = clip(q?.realm, 20).toLowerCase();
    if (!allowed.includes(realm)) realm = allowed[0];
    let xp = Number(q?.xp);
    xp = XPS.reduce((a, b) => (Math.abs(b - xp) < Math.abs(a - xp) ? b : a), 20);
    let unit = clip(q?.unit, 10).toLowerCase();
    if (!UNITS.includes(unit)) unit = "";
    let target = Number(q?.target);
    if (!unit || !(target > 0) || target > 100000) { target = 0; unit = ""; }
    const why = clip(q?.why, 140);
    return { t, realm, xp, target: Math.round(target * 10) / 10, unit, why };
  }).filter((q) => q.t);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return reply({ error: "Use POST" }, 405);

  const key = Deno.env.get("GEMINI_API_KEY");
  if (!key) return reply({ error: "The AI coach isn't set up yet (missing GEMINI_API_KEY)." }, 503);

  // Who is asking? Use their own login so database rules apply to them.
  const auth = req.headers.get("Authorization") ?? "";
  // The app sends its publishable key as `apikey`; fall back to it if the runtime has no anon key.
  const anon = Deno.env.get("SUPABASE_ANON_KEY") || req.headers.get("apikey") || "";
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, anon, {
    global: { headers: { Authorization: auth } },
  });
  const { data: who } = await sb.auth.getUser();
  if (!who?.user) return reply({ error: "Sign in to use the AI coach." }, 401);

  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { return reply({ error: "Bad request" }, 400); }

  const wish = clip(body.wish, 300);
  const realms = list(body.realms, 8, 20).map((r) => r.toLowerCase()).filter((r) => REALMS.includes(r));
  const goals = list(body.goals, 6, 80);
  const have = list(body.have, 15, 80);
  const level = Math.max(1, Math.min(999, Number(body.level) || 1));
  if (!wish && !goals.length) return reply({ error: "Tell the coach what you want to work on." }, 400);

  // Daily limit, checked before calling the AI.
  const { data: credit, error: cErr } = await sb.rpc("use_ai_credit", { daily_limit: DAILY_LIMIT });
  if (cErr) return reply({ error: "Couldn't check your daily AI limit." }, 500);
  if (!credit?.ok) {
    return reply({ error: `You've used all ${DAILY_LIMIT} AI suggestions for today. Try again tomorrow!` }, 429);
  }

  const prompt = [
    "You are the quest coach in LifeQuesting, a game where players level up by completing small real-life daily quests.",
    "Suggest 3 to 5 NEW daily quests that are specific, doable in one day, safe, and encouraging.",
    "Each quest title is short (under 60 characters) and starts with a verb.",
    "Do not repeat quests the player already has. No medical, diet-restriction or risky advice.",
    `Allowed life areas (realm): ${(realms.length ? realms : REALMS).join(", ")}.`,
    "xp must be 10 (tiny), 20 (normal), 30 (hard) or 50 (very hard).",
    `If a quest has a measurable amount, set target and unit (unit is one of: ${UNITS.filter(Boolean).join(", ")}); otherwise target 0 and unit "".`,
    "why is one short friendly sentence on how it helps.",
    "",
    `Player level: ${level}.`,
    `What the player wants to work on: ${wish || "(not given)"}`,
    `Their big goals: ${goals.join("; ") || "(none)"}`,
    `Quests they already have: ${have.join("; ") || "(none)"}`,
  ].join("\n");

  const model = Deno.env.get("GEMINI_MODEL") || "gemini-flash-latest";
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`;
  const schema = {
    type: "OBJECT",
    properties: {
      quests: {
        type: "ARRAY",
        items: {
          type: "OBJECT",
          properties: {
            title: { type: "STRING" },
            realm: { type: "STRING" },
            xp: { type: "INTEGER" },
            target: { type: "NUMBER" },
            unit: { type: "STRING" },
            why: { type: "STRING" },
          },
          required: ["title", "realm", "xp", "target", "unit", "why"],
        },
      },
    },
    required: ["quests"],
  };

  let ai: Response;
  try {
    ai = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-goog-api-key": key },
      body: JSON.stringify({
        contents: [{ role: "user", parts: [{ text: prompt }] }],
        generationConfig: { temperature: 0.8, responseMimeType: "application/json", responseSchema: schema },
      }),
    });
  } catch {
    return reply({ error: "Couldn't reach the AI service. Try again in a moment." }, 502);
  }
  if (!ai.ok) {
    console.error("Gemini error", ai.status, await ai.text());
    return reply({ error: "The AI coach is busy right now. Try again in a moment." }, 502);
  }

  try {
    const out = await ai.json();
    const text = out?.candidates?.[0]?.content?.parts?.map((p: { text?: string }) => p.text ?? "").join("") ?? "";
    const quests = tidy(JSON.parse(text)?.quests, realms);
    if (!quests.length) return reply({ error: "The coach had no ideas this time. Try describing your goal differently." }, 502);
    return reply({ quests, used: credit.used, limit: credit.limit });
  } catch (e) {
    console.error("Parse error", e);
    return reply({ error: "The coach gave a confusing answer. Please try again." }, 502);
  }
});
