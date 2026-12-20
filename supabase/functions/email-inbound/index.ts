// Resend "email.received" webhook → an email draft for the account whose
// forwarding alias the email was sent to.
//
// 1. Verify the Svix signature on the raw body (RESEND_WEBHOOK_SECRET).
// 2. Find the user by alias (<alias>@<inbox domain>, domain ignored).
// 3. Fetch the body from Resend (webhooks carry metadata only).
// 4. Gmail's forwarding confirmation becomes a 'notice' with its code.
//    Anything else: strip card/account numbers, ask the AI to read it, and
//    store an 'entry' draft if it is a money movement.
//
// Deploy with verify_jwt off (Resend has no Supabase JWT); the signature is
// the authentication. Secrets: RESEND_API_KEY, RESEND_WEBHOOK_SECRET. The AI
// keys are the user's own (Settings → AI keys in the app).
import { createClient } from "npm:@supabase/supabase-js@2";
import { Webhook } from "npm:svix@1";
import { chat, keysFor } from "../_shared/llm.ts";

// The outcome is logged (never the email itself) so a missing draft can be
// explained from the function logs.
const ok = (msg: string) => {
  console.log(`[email-inbound] ${msg}`);
  return new Response(msg, { status: 200 });
};

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("method", { status: 405 });
  const raw = await req.text();

  let event: any;
  try {
    event = new Webhook(Deno.env.get("RESEND_WEBHOOK_SECRET")!).verify(raw, {
      "svix-id": req.headers.get("svix-id") ?? "",
      "svix-timestamp": req.headers.get("svix-timestamp") ?? "",
      "svix-signature": req.headers.get("svix-signature") ?? "",
    });
  } catch {
    return new Response("bad signature", { status: 401 });
  }
  if (event?.type !== "email.received") return ok(`ignored ${event?.type}`);
  const data = event.data ?? {};

  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  // Forwarded mail keeps the original To header; the alias can be in
  // received_for, to, cc or bcc, as strings or {email, name} objects.
  // Stringify them all and take every local part.
  const blob = JSON.stringify([
    data.received_for, data.to, data.cc, data.bcc,
  ]).toLowerCase();
  const aliases = [...new Set(
    [...blob.matchAll(/([a-z0-9._+-]+)@/g)].map((m) => m[1]),
  )];
  if (aliases.length === 0) return ok(`no recipient in ${blob.length} chars`);
  const { data: inbox, error: lookupError } = await db
    .from("inboxes").select("user_id").in("alias", aliases).limit(1)
    .maybeSingle();
  if (lookupError) {
    // A refused lookup is not "unknown": fail so Resend retries.
    console.error("[email-inbound] inbox lookup failed", lookupError.message);
    return new Response("lookup failed", { status: 500 });
  }
  if (!inbox) return ok(`unknown alias among ${aliases.length}`);

  const res = await fetch(
    `https://api.resend.com/emails/receiving/${data.email_id}`,
    { headers: { Authorization: `Bearer ${Deno.env.get("RESEND_API_KEY")}` } },
  );
  if (!res.ok) {
    console.error(
      "[email-inbound] fetching the email failed",
      res.status,
      (await res.text()).slice(0, 200),
    );
    // 5xx makes Resend retry the webhook later.
    return new Response(`resend ${res.status}`, { status: 502 });
  }
  const email = await res.json();
  const from = String(email.from ?? data.from ?? "");
  const subject = String(email.subject ?? data.subject ?? "");
  const text = bodyText(email);

  const base = {
    user_id: inbox.user_id,
    source_email_id: String(data.email_id),
    subject: subject.slice(0, 200),
  };

  if (/forwarding-noreply@google\.com/i.test(from)) {
    const code = text.match(/\b\d{6,10}\b/)?.[0] ?? null;
    await db.from("email_drafts").upsert(
      { ...base, kind: "notice", note: code ? `Gmail code ${code}` : null },
      { onConflict: "source_email_id", ignoreDuplicates: true },
    );
    return ok("notice");
  }

  const keys = await keysFor(db, inbox.user_id);
  if (!keys.groq && !keys.openrouter) {
    await db.from("email_drafts").upsert(
      { ...base, kind: "notice", note: "Add an AI key in Settings to read bank emails" },
      { onConflict: "source_email_id", ignoreDuplicates: true },
    );
    return ok("no keys");
  }
  let parsed: any;
  try {
    const reply = await chat(keys, [
      { role: "system", content: PROMPT },
      {
        role: "user",
        content: `From: ${redact(from)}\nSubject: ${redact(subject)}\n\n${
          redact(text).slice(0, 6000)
        }`,
      },
    ], true);
    parsed = JSON.parse(reply);
  } catch (e) {
    console.error("[email-inbound] ai failed", (e as Error).message);
    return new Response("ai unavailable", { status: 503 }); // Resend retries
  }
  if (!parsed?.is_transaction) return ok("not a transaction (AI)");
  const amount = Number(parsed.amount);
  if (!(amount > 0) || !["in", "out"].includes(parsed.direction)) {
    return ok(`unreadable: amount ${typeof parsed.amount}, direction ${parsed.direction}`);
  }

  const { error: insertError } = await db.from("email_drafts").upsert({
    ...base,
    kind: "entry",
    amount: Math.round(amount * 100) / 100,
    currency: str(parsed.currency, 3)?.toUpperCase() ?? null,
    direction: parsed.direction,
    merchant: str(parsed.merchant, 80),
    account: str(parsed.account, 40),
    suggested_category: str(parsed.category, 40),
    occurred_at: isoOrNull(parsed.date) ?? data.created_at ?? null,
  }, { onConflict: "source_email_id", ignoreDuplicates: true });
  if (insertError) {
    console.error("[email-inbound] insert failed", insertError.message);
    return new Response("insert failed", { status: 500 }); // Resend retries
  }
  return ok("draft");
});

const PROMPT = `You read one bank or payment notification email and extract the
money movement. Reply with one JSON object only:
{"is_transaction": boolean, "amount": number, "currency": "PKR",
 "direction": "in" | "out", "merchant": string, "account": string,
 "category": string, "date": "YYYY-MM-DD"}
- is_transaction is false for marketing, OTP, statements, login alerts.
- amount: the transaction amount exactly as written in the email, as a plain
  number with its decimals (e.g. "Rs. 5,261.17" -> 5261.17). Not a fee,
  balance, limit or any other figure in the email.
- direction "out" for purchases, debits, transfers sent, bill payments;
  "in" for credits, salary, refunds, transfers received.
- merchant: the shop or the person (for transfers), short.
- account: bank and the masked account or card ending if shown, e.g. "HBL ••07".
- category: one short word such as Food, Fuel, Groceries, Bills, Shopping,
  Transport, Health, Salary, Transfer, or "" if unclear.
- date: the transaction date if shown, else "".`;

/** Plain text of the email: the text part, else the HTML stripped. */
function bodyText(email: any): string {
  if (typeof email.text === "string" && email.text.trim()) return email.text;
  return String(email.html ?? "")
    .replace(/<(style|script)[\s\S]*?<\/\1>/gi, " ")
    .replace(/<[^>]+>/g, " ")
    .replace(/&nbsp;/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

/** Long digit runs (card, account, IBAN, CNIC) keep only their last 4. */
function redact(s: string): string {
  return s
    .replace(/\b[A-Z]{2}\d{2}[A-Z0-9]{10,30}\b/g, (m) => `IBAN ••${m.slice(-4)}`)
    .replace(/(?:\d[ -]?){8,}\d/g, (m) => `••${m.replace(/\D/g, "").slice(-4)}`);
}

const str = (v: unknown, max: number) =>
  typeof v === "string" && v.trim() ? v.trim().slice(0, max) : null;

const isoOrNull = (v: unknown) =>
  typeof v === "string" && /^\d{4}-\d{2}-\d{2}/.test(v)
    ? new Date(v).toISOString()
    : null;
