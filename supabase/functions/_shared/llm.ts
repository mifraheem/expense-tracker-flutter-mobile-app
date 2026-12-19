// One small chat call against free, OpenAI-compatible providers: Groq first,
// OpenRouter's free models when Groq fails or is out of quota. The keys are
// the user's own, entered in the app (private.ai_keys, read with
// keysFor); a provider with no key is skipped.
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

export type AiKeys = { groq?: string | null; openrouter?: string | null };

/** The user's keys, read with the service-role client. */
export async function keysFor(
  admin: SupabaseClient,
  userId: string,
): Promise<AiKeys> {
  const { data } = await admin.rpc("ai_keys_for", { uid: userId });
  const row = Array.isArray(data) ? data[0] : data;
  return { groq: row?.groq_key, openrouter: row?.openrouter_key };
}

type Msg = { role: "system" | "user" | "assistant"; content: string };

const providers = (keys: AiKeys) => [
  {
    name: "groq",
    url: "https://api.groq.com/openai/v1/chat/completions",
    key: keys.groq,
    model: Deno.env.get("GROQ_MODEL") ?? "llama-3.3-70b-versatile",
  },
  {
    name: "openrouter",
    url: "https://openrouter.ai/api/v1/chat/completions",
    key: keys.openrouter,
    model: Deno.env.get("OPENROUTER_MODEL") ??
      "meta-llama/llama-3.3-70b-instruct:free",
  },
];

/** Returns the reply text. `json` asks the provider for a JSON object. */
export async function chat(
  keys: AiKeys,
  messages: Msg[],
  json = false,
): Promise<string> {
  const errors: string[] = [];
  for (const p of providers(keys)) {
    if (!p.key) continue;
    try {
      const res = await fetch(p.url, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${p.key}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          model: p.model,
          messages,
          temperature: 0.1,
          max_tokens: 800,
          ...(json ? { response_format: { type: "json_object" } } : {}),
        }),
        signal: AbortSignal.timeout(25_000),
      });
      if (!res.ok) {
        errors.push(`${p.name} ${res.status}`);
        continue;
      }
      const body = await res.json();
      const text = body?.choices?.[0]?.message?.content;
      if (typeof text === "string" && text.trim()) return text;
      errors.push(`${p.name} empty`);
    } catch (e) {
      errors.push(`${p.name} ${(e as Error).message}`);
    }
  }
  throw new AiError(errors.length ? errors.join("; ") : "no_keys");
}

export class AiError extends Error {}
