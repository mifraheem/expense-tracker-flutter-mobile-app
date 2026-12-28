// Bank emails → drafts.
//
// POST from Resend ("email.received", Svix-signed with RESEND_WEBHOOK_SECRET):
//   1. find the user by alias, fetch the body from Resend (RESEND_API_KEY);
//   2. Gmail's forwarding confirmation becomes a notice with its code;
//   3. anything else is masked (card/account numbers keep their last 4) and
//      stored in inbound_emails, then processed at once.
// POST {"retry": true} with x-retry-secret = RETRY_SECRET (the pg_cron job,
// every 30 min): processes up to 10 stored emails that are due.
//
// Processing: the fixed bank reader first (no AI), else the user's AI keys.
// AI failure → retry after 30 min, 1 h, 2 h, 4 h, 8 h; after the 6th try a
// "couldn't read" draft. A finished email loses its text; the row stays as a
// receipt so a second copy is skipped.
//
// Deploy with verify_jwt off: the signature and the secret are the auth.
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import { Webhook } from "npm:svix@1";
import { chat, keysFor } from "../_shared/llm.ts";
import { type Reading, readBankEmail } from "../_shared/bank_readers.ts";

const MAX_TRIES = 6;
const PAIR_WINDOW_MS = 20 * 60_000;

const log = (msg: string) => console.log(`[email-inbound] ${msg}`);
const reply = (msg: string, status = 200) => {
  log(msg);
  return new Response(msg, { status });
};

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("method", { status: 405 });
  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  const retrySecret = Deno.env.get("RETRY_SECRET");
  if (req.headers.has("x-retry-secret")) {
    if (!retrySecret || req.headers.get("x-retry-secret") !== retrySecret) {
      return new Response("forbidden", { status: 403 });
    }
    return reply(await retryDue(db));
  }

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
  if (event?.type !== "email.received") return reply(`ignored ${event?.type}`);
  const data = event.data ?? {};

  // Forwarded mail keeps the original To header; the alias can be in
  // received_for, to, cc or bcc, as strings or {email, name} objects.
  const blob = JSON.stringify([data.received_for, data.to, data.cc, data.bcc])
    .toLowerCase();
  const aliases = [
    ...new Set([...blob.matchAll(/([a-z0-9._+-]+)@/g)].map((m) => m[1])),
  ];
  if (aliases.length === 0) return reply("no recipient");
  const { data: inbox, error: lookupError } = await db
    .from("inboxes").select("user_id").in("alias", aliases).limit(1)
    .maybeSingle();
  if (lookupError) {
    console.error("[email-inbound] inbox lookup failed", lookupError.message);
    return new Response("lookup failed", { status: 500 }); // Resend retries
  }
  if (!inbox) return reply(`unknown alias among ${aliases.length}`);

  const sourceId = String(data.email_id);
  const { data: seen } = await db.from("inbound_emails").select("id")
    .eq("source_email_id", sourceId).maybeSingle();
  if (seen) return reply("already stored");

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
    return new Response(`resend ${res.status}`, { status: 502 }); // retried
  }
  const email = await res.json();
  const from = String(email.from ?? data.from ?? "");
  const subject = String(email.subject ?? data.subject ?? "");
  const text = bodyText(email);

  if (/forwarding-noreply@google\.com/i.test(from)) {
    const code = text.match(/\b\d{6,10}\b/)?.[0] ?? null;
    await db.from("email_drafts").insert({
      user_id: inbox.user_id,
      source_email_id: sourceId,
      kind: "notice",
      subject: subject.slice(0, 200),
      note: code ? `Gmail code ${code}` : null,
    });
    return reply("notice");
  }

  // Stored with numbers masked; it is processed right away, and the cron job
  // only sees it if that fails (next_try_at is pushed out first).
  const { data: row, error: storeError } = await db.from("inbound_emails")
    .insert({
      user_id: inbox.user_id,
      source_email_id: sourceId,
      from_addr: redact(from).slice(0, 200),
      subject: redact(subject).slice(0, 300),
      body: redact(text).slice(0, 20000),
      received_at: data.created_at ?? null,
      next_try_at: new Date(Date.now() + 30 * 60_000).toISOString(),
    })
    .select().single();
  if (storeError) {
    if (storeError.code === "23505") return reply("already stored");
    console.error("[email-inbound] store failed", storeError.message);
    return new Response("store failed", { status: 500 }); // Resend retries
  }
  return reply(await processEmail(db, row));
});

async function retryDue(db: SupabaseClient): Promise<string> {
  const { data: rows } = await db.from("inbound_emails").select()
    .eq("status", "pending").lte("next_try_at", new Date().toISOString())
    .order("next_try_at").limit(10);
  const out: string[] = [];
  for (const row of rows ?? []) {
    try {
      out.push(await processEmail(db, row));
    } catch (e) {
      // Left pending; the next run tries it again.
      out.push(`error ${(e as Error).message.slice(0, 100)}`);
    }
  }
  return `retry ${out.length}: ${out.join(", ")}`;
}

type Row = {
  id: string;
  user_id: string;
  source_email_id: string;
  from_addr: string;
  subject: string;
  body: string;
  received_at: string | null;
  attempts: number;
};

/** One stored email to a draft, or a later try. Returns the outcome. */
async function processEmail(db: SupabaseClient, row: Row): Promise<string> {
  const finish = (outcome: string) =>
    db.from("inbound_emails").update({
      status: "done",
      from_addr: null,
      subject: null,
      body: null,
      last_error: null,
    }).eq("id", row.id).then(() => outcome);

  const read = readBankEmail(row.from_addr, row.subject, row.body);
  if (read === "ignore") return finish("ignored (reader)");
  if (read) return finish(await saveDraft(db, row, read, "reader"));

  const keys = await keysFor(db, row.user_id);
  if (!keys.groq && !keys.openrouter) {
    await db.from("email_drafts").insert({
      user_id: row.user_id,
      source_email_id: row.source_email_id,
      kind: "notice",
      subject: row.subject,
      note: "Add an AI key in Settings to read this bank's emails",
    });
    return finish("no keys");
  }

  let parsed: any;
  try {
    parsed = JSON.parse(
      await chat(keys, [
        { role: "system", content: PROMPT },
        {
          role: "user",
          content: `From: ${row.from_addr}\nSubject: ${row.subject}\n\n${
            row.body.slice(0, 6000)
          }`,
        },
      ], true),
    );
  } catch (e) {
    const attempts = row.attempts + 1;
    const msg = (e as Error).message.slice(0, 200);
    if (attempts >= MAX_TRIES) {
      await db.from("email_drafts").insert({
        user_id: row.user_id,
        source_email_id: row.source_email_id,
        kind: "entry",
        merchant: row.subject || "Bank email",
        note: "Couldn't read · tap to fill in",
        occurred_at: row.received_at,
      });
      return finish(`unread after ${attempts} tries (${msg})`);
    }
    // 30 min, 1 h, 2 h, 4 h, 8 h; the cron job runs every 30 minutes.
    const wait = 30 * 60_000 * 2 ** (attempts - 1);
    await db.from("inbound_emails").update({
      attempts,
      last_error: msg,
      next_try_at: new Date(Date.now() + wait).toISOString(),
    }).eq("id", row.id);
    return `ai failed, try ${attempts} (${msg})`;
  }

  if (!parsed?.is_transaction) return finish("not a transaction (AI)");
  const amount = Number(parsed.amount);
  if (!(amount > 0) || !["in", "out"].includes(parsed.direction)) {
    return finish(`unreadable (AI): ${typeof parsed.amount}, ${parsed.direction}`);
  }
  return finish(
    await saveDraft(db, row, {
      amount: Math.round(amount * 100) / 100,
      direction: parsed.direction,
      merchant: str(parsed.merchant, 80),
      account: str(parsed.account, 40),
      category: str(parsed.category, 40),
      occurredAt: isoOrNull(parsed.date),
      txnKey: "",
      transfer: false,
    }, "ai", str(parsed.currency, 3)?.toUpperCase()),
  );
}

/**
 * Writes the draft. A move between the user's own accounts arrives as two
 * emails (a debit at one bank, a credit at the other); the side that knows
 * it is a transfer becomes a notice, and the other side's draft (same
 * amount within 20 minutes, opposite direction; the debit may carry a fee)
 * is dropped or never created.
 */
async function saveDraft(
  db: SupabaseClient,
  row: Row,
  r: Reading,
  via: string,
  currency = "PKR",
): Promise<string> {
  const at = r.occurredAt ?? row.received_at;
  const window = at
    ? {
      from: new Date(Date.parse(at) - PAIR_WINDOW_MS).toISOString(),
      to: new Date(Date.parse(at) + PAIR_WINDOW_MS).toISOString(),
    }
    : null;
  // ponytail: amount tolerance covers a bank fee up to Rs 100.
  const pairs = (q: any) =>
    q.eq("user_id", row.user_id).neq("direction", r.direction)
      .gte("amount", r.direction === "in" ? r.amount : r.amount - 100)
      .lte("amount", r.direction === "in" ? r.amount + 100 : r.amount)
      .gte("occurred_at", window!.from).lte("occurred_at", window!.to);

  if (!r.transfer && window) {
    const { data: t } = await pairs(
      db.from("email_drafts").select("id").eq("kind", "notice")
        .eq("suggested_category", "Transfer"),
    ).limit(1);
    if (t?.length) return `other side of a transfer (${via})`;
  }
  if (r.transfer && window) {
    await pairs(
      db.from("email_drafts").update({ status: "dismissed" })
        .eq("kind", "entry").eq("status", "pending"),
    );
  }

  const { error } = await db.from("email_drafts").insert({
    user_id: row.user_id,
    source_email_id: row.source_email_id,
    txn_key: r.txnKey || null,
    kind: r.transfer ? "notice" : "entry",
    amount: r.amount,
    currency,
    direction: r.direction,
    merchant: r.transfer ? "Moved between your accounts" : r.merchant,
    account: r.account,
    suggested_category: r.transfer ? "Transfer" : r.category,
    occurred_at: at,
    subject: row.subject?.slice(0, 200),
    note: r.transfer
      ? `${currency} ${r.amount.toLocaleString("en-US")} · ${r.account ?? ""} · tap to dismiss`
      : null,
  });
  if (error?.code === "23505") return `duplicate (${via})`;
  if (error) throw new Error(`insert failed: ${error.message}`);
  return `${r.transfer ? "transfer" : "draft"} (${via})`;
}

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
    .replace(/&amp;/g, "&")
    .replace(/\s+/g, " ")
    .trim();
}

/** Long digit runs (card, account, IBAN, CNIC, phone) keep only their last 4. */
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
