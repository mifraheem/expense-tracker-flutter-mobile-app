// Ask Xpense: answers a question about the caller's money from a summary the
// app builds on the phone (totals by category, loans, recent entries). The
// server keeps nothing: no ledger lives here, and nothing is stored.
//
// verify_jwt stays on (the default): only signed-in users can call it.
// The AI keys are the caller's own (Settings → AI keys in the app).
import { createClient } from "npm:@supabase/supabase-js@2";
import { AiError, chat, keysFor } from "../_shared/llm.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};
const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

const SYSTEM = `You are Xpense, a short, friendly assistant inside a personal
finance app. Answer the user's question using ONLY the data summary given.
- Quote amounts exactly as they appear in the summary, with the currency.
- If the summary does not contain the answer, say so in one line and suggest
  where in the app to look (Activity, Money, Insights).
- Keep answers to 1-4 short sentences or a short list. No markdown headings.
- You cannot change data. If asked to add, edit or budget something, explain
  briefly how to do it in the app.`;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  let body: any;
  try {
    body = await req.json();
  } catch {
    return json(400, { error: "bad_json" });
  }
  const question = String(body?.question ?? "").trim().slice(0, 500);
  const context = String(body?.context ?? "").slice(0, 12_000);
  if (!question) return json(400, { error: "empty_question" });

  const url = Deno.env.get("SUPABASE_URL")!;
  const asUser = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
  });
  const { data: who } = await asUser.auth.getUser();
  if (!who?.user) return json(401, { error: "not_signed_in" });
  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const keys = await keysFor(admin, who.user.id);
  if (!keys.groq && !keys.openrouter) return json(200, { error: "no_keys" });

  try {
    const answer = await chat(keys, [
      { role: "system", content: SYSTEM },
      { role: "user", content: `Data summary:\n${context}\n\nQuestion: ${question}` },
    ]);
    return json(200, { answer: answer.trim() });
  } catch (e) {
    console.error("[ai-chat]", (e as Error).message);
    return json(200, {
      error: e instanceof AiError && /401|403/.test(e.message)
        ? "bad_keys"
        : "ai_unavailable",
    });
  }
});
