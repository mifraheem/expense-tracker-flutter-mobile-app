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
    // llama-3.3-70b-versatile was shut down on 2026-08-16; this is Groq's
    // recommended replacement.
    model: Deno.env.get("GROQ_MODEL") ?? "openai/gpt-oss-120b",
    fallbacks: undefined as string[] | undefined,
    extra: { reasoning_effort: "low" } as Record<string, unknown>,
  },
  {
    name: "openrouter",
    url: "https://openrouter.ai/api/v1/chat/completions",
    key: keys.openrouter,
    // Free models all share one allowance (50 requests a day, 1000 after
    // buying $10 of credits once), so pick by quality: GLM 5.3 first, then
    // OpenRouter itself falls back down `models` when one is busy.
    model: Deno.env.get("OPENROUTER_MODEL") ?? "z-ai/glm-5.3:free",
    fallbacks: ["google/gemma-4-31b-it:free", "nvidia/nemotron-3.5-super-vl:free"],
    // Reasoning models can spend the whole reply on thinking and return no
    // content; keep the thinking short and out of the reply.
    extra: { reasoning: { effort: "low", exclude: true } },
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
          ...(p.fallbacks ? { models: [p.model, ...p.fallbacks] } : {}),
          messages,
          temperature: 0.1,
          max_tokens: 2000,
          ...p.extra,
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
