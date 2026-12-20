// Fixed-format readers for the banks we know (NayaPay, Meezan, Easypaisa).
// They run before any AI: exact amounts, no rate limits. Pure functions over
// the (already redacted) email text, so they are tested without a network.
//
//   a Reading  -> a draft straight away
//   "ignore"   -> a known sender's non-transaction mail (login, device,
//                 certificates, failed payments): no draft, no AI call
//   null       -> not understood: hand the email to the AI

export type Reading = {
  amount: number;
  direction: "in" | "out";
  merchant: string | null;
  account: string | null;
  category: string | null;
  /** ISO time with the Pakistan offset, or null when the email has none. */
  occurredAt: string | null;
  /** Same transaction, same key: a second copy of the email is skipped. */
  txnKey: string;
  /** Money moved between two of the user's own accounts. */
  transfer: boolean;
};

export function readBankEmail(
  from: string,
  subject: string,
  body: string,
): Reading | "ignore" | null {
  const sender = from.toLowerCase();
  const subj = subject.replace(/^\s*(fwd?|fw)\s*:\s*/i, "").trim();
  const text = `${subj}\n${body}`.replace(/\s+/g, " ");
  // A forwarded email's From is the user; the original sender is in the body.
  const is = (domain: string) =>
    sender.includes(domain) || text.toLowerCase().includes(`@${domain}`);
  if (is("nayapay.com")) return nayapay(subj, text);
  if (is("meezanbank.com")) return meezan(text);
  if (is("telenorbank.pk")) return easypaisa(text);
  return null;
}

// ------------------------------------------------------------------ NayaPay

function nayapay(subj: string, text: string): Reading | "ignore" | null {
  if (/revers|fail|declin|unsuccessful|refund/i.test(subj)) return "ignore";
  const head = subj.match(
    /You (got|received|spent|sent|paid) Rs\.? ?([\d,]+(?:\.\d+)?) (?:from|at|to) (.+)$/i,
  );
  const direction = head
    ? (/got|received/i.test(head[1]) ? "in" : "out")
    : /Amount Received/i.test(text)
    ? "in"
    : /Transaction Amount|Amount Sent/i.test(text)
    ? "out"
    : null;
  const amount = money(after(text, "Total Amount")) ??
    (head ? num(head[2]) : null);
  if (!direction || !amount) return null;

  const source = between(text, "Source Acc. Title", "Source Bank");
  const dest = between(text, "Destination Acc. Title", "Channel");
  const merchant = clean(
    between(text, "Merchant Details", "Channel") ??
      (head ? head[3] : null) ?? (direction === "in" ? source : dest),
  );
  const id = text.match(/Transaction ID (\S+)/)?.[1];
  const when = text.match(
    /(\d{1,2}) ([A-Z][a-z]{2}) (\d{4}),? (\d{1,2}):(\d{2}) ?([AP]M)/,
  );
  const occurredAt = when
    ? iso(when[3], when[2], when[1], hour12(when[4], when[6]), when[5])
    : null;
  return {
    amount,
    direction,
    merchant,
    account: "NayaPay",
    category: categoryOf(between(text, "Merchant Category", "Merchant Details")),
    occurredAt,
    txnKey: `nayapay:${id ?? `${direction}:${amount}:${occurredAt}`}`,
    transfer: !!source && !!dest && samePerson(source, dest),
  };
}

// ------------------------------------------------------------------- Meezan

function meezan(text: string): Reading | "ignore" | null {
  const m = text.match(
    /PKR ([\d,]+(?:\.\d+)?) (sent|received)\b(.*?)(?:from|to) your account \D*(\d{4})/i,
  );
  if (!m) {
    return /login|certificate|schedule of charges|account opening|e-?statement/i
        .test(text)
      ? "ignore"
      : null;
  }
  const direction = /received/i.test(m[2]) ? "in" : "out";
  const fee = money(after(text, "Fee:")) ?? 0;
  const amount = round2(num(m[1])! + (direction === "out" ? fee : 0));
  // "sent to NAME (MBL AC from your account", else the Beneficiary line,
  // which on a credit names the sender.
  const sentTo = m[3].match(/to (.+?)(?: \(|$)/i)?.[1];
  const benef = text.match(
    /Beneficiary Account(?: Title)? ?:(?: ?:)? ?(.+?) (?:Branch|Mode|Transaction)/i,
  )?.[1];
  const date = text.match(/Transaction Date ?: ?(\d{2})-([A-Za-z]{3})-(\d{4})/);
  const time = text.match(/Transaction Time ?: ?(\d{2}):(\d{2})/);
  const occurredAt = date
    ? iso(date[3], date[2], date[1], time?.[1] ?? "12", time?.[2] ?? "00")
    : null;
  return {
    amount,
    direction,
    merchant: clean(sentTo ?? benef?.split(/ AC#/i)[0] ?? null),
    account: `Meezan ••${m[4]}`,
    category: null,
    occurredAt,
    // Meezan alerts carry no transaction id.
    txnKey: `meezan:${direction}:${amount}:${date?.slice(1).join("-")}:${
      time?.slice(1).join(":")
    }`,
    transfer: false,
  };
}

// ---------------------------------------------------------------- Easypaisa

function easypaisa(text: string): Reading | "ignore" | null {
  const total = money(after(text, "Total"));
  if (!total) {
    return /device|registered|password|pin\b|otp|login/i.test(text)
      ? "ignore"
      : null;
  }
  const type = between(text, "Transaction Type", "Transaction ID") ?? "";
  if (/fail|unsuccessful|revers/i.test(text.slice(0, 200))) return "ignore";
  const direction = /receiv|incoming|credit/i.test(type) ? "in" : "out";
  const sender = between(text, "Sender Name", "Sender Number");
  const receiver = between(text, "Receiver Name", "Receiver Number");
  const id = text.match(/Transaction ID (\S+)/)?.[1];
  const w = text.match(
    /Date & Time (\d{2})-([A-Za-z]{3})-(\d{4}) (\d{2}):(\d{2})/,
  );
  const occurredAt = w ? iso(w[3], w[2], w[1], w[4], w[5]) : null;
  return {
    amount: total,
    direction,
    merchant: clean(
      (direction === "in" ? sender : receiver) ??
        type.replace(/^Easypaisa\s*/i, ""),
    ),
    account: "Easypaisa",
    category: /bundle|load|top ?up/i.test(type)
      ? "Mobile"
      : /bill/i.test(type)
      ? "Bills"
      : null,
    occurredAt,
    txnKey: `easypaisa:${id ?? `${direction}:${total}:${occurredAt}`}`,
    transfer: !!sender && !!receiver && samePerson(sender, receiver),
  };
}

// ------------------------------------------------------------------ helpers

const num = (s: string | undefined | null) => {
  const n = Number(String(s ?? "").replace(/,/g, ""));
  return n > 0 ? round2(n) : null;
};
const round2 = (n: number) => Math.round(n * 100) / 100;

/** The first "Rs. 1,234.56" / "PKR 1,234" in s. */
const money = (s: string | null) =>
  num(s?.match(/(?:Rs\.?|PKR) ?([\d,]+(?:\.\d+)?)/i)?.[1]);

/** Text after the first `label` (to the end). */
const after = (text: string, label: string) => {
  const i = text.indexOf(label);
  return i < 0 ? null : text.slice(i + label.length);
};

/** Text between two labels, trimmed; null when either is missing. */
function between(text: string, from: string, to: string): string | null {
  const s = after(text, from);
  if (s == null) return null;
  const j = s.indexOf(to);
  const v = (j < 0 ? "" : s.slice(0, j)).trim();
  return v && v.length <= 80 ? v : null;
}

/** Drops emoji, masked numbers and account codes; keeps a short name. */
function clean(s: string | null | undefined): string | null {
  if (!s) return null;
  const v = s
    .split(" ")
    .filter((w) => w && !/[\d•]|xxx/i.test(w))
    .join(" ")
    .replace(/[^\p{L}\p{N} .&'-]/gu, "")
    .trim();
  return v ? v.slice(0, 60) : null;
}

/** "Muhammad Ifrahim" and "MUHAMMAD IFRAHEEM" are the same person: letters
 *  only, vowels dropped, since bank spellings of one name differ. */
export function samePerson(a: string, b: string): boolean {
  const k = (s: string) => s.toLowerCase().replace(/[^a-z]/g, "").replace(/[aeiouy]/g, "");
  return k(a).length >= 4 && k(a) === k(b);
}

const MONTHS = "janfebmaraprmayjunjulaugsepoctnovdec";
function iso(y: string, mon: string, d: string, h: string, min: string) {
  const m = MONTHS.indexOf(mon.slice(0, 3).toLowerCase()) / 3 + 1;
  if (m < 1) return null;
  const p = (n: string | number) => String(n).padStart(2, "0");
  return `${y}-${p(m)}-${p(d)}T${p(h)}:${p(min)}:00+05:00`;
}

const hour12 = (h: string, ap: string) =>
  String((Number(h) % 12) + (ap.toUpperCase() === "PM" ? 12 : 0));

/** NayaPay's merchant category → an app category name (matched by name). */
function categoryOf(c: string | null): string | null {
  if (!c) return null;
  const rules: [RegExp, string][] = [
    [/grocer|supermarket/i, "Groceries"],
    [/restaurant|eating|food|fast food|bakery|cafe/i, "Food"],
    [/fuel|petrol|gas station|service station/i, "Fuel"],
    [/digital|stream|music|game|entertain/i, "Entertainment"],
    [/pharma|drug|medical|hospital|doctor/i, "Health"],
    [/telecom|utilit|bill/i, "Bills"],
    [/taxi|transport|ride|airline/i, "Transport"],
  ];
  return rules.find(([re]) => re.test(c))?.[1] ?? "Shopping";
}
