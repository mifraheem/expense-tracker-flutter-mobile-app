-- Email queue: Resend only delivers. email-inbound stores each email here
-- (card and account numbers already masked) and answers Resend at once; the
-- bank reader, then the AI, turn it into a draft. An email the AI could not
-- read waits here and a 30-minute cron job retries it with a growing gap;
-- after 6 tries it becomes a "couldn't read" draft. Once done, the text is
-- deleted and only this receipt (for de-duplication) stays, for 30 days.

create table public.inbound_emails (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users on delete cascade,
  source_email_id text not null unique,
  from_addr text,
  subject text,
  body text,
  received_at timestamptz,
  status text not null default 'pending' check (status in ('pending', 'done')),
  attempts int not null default 0,
  next_try_at timestamptz not null default now(),
  last_error text,
  created_at timestamptz not null default now()
);
create index inbound_emails_due on public.inbound_emails (next_try_at)
  where status = 'pending';

-- Server-only: no policies, so no app user reads another's (or their own)
-- raw email.
alter table public.inbound_emails enable row level security;
revoke all on public.inbound_emails from anon, authenticated;
grant select, insert, update, delete on public.inbound_emails to service_role;

-- One draft per bank transaction, however many copies of its email arrive
-- (a re-forward, a Resend retry). Null keys (AI drafts) never clash.
alter table public.email_drafts add column txn_key text;
create unique index email_drafts_txn on public.email_drafts (user_id, txn_key);
grant delete on public.email_drafts to service_role;

-- ---------------------------------------------------------------- schedules

create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;

-- Every 30 minutes; the HTTP call happens only when an email is due, so an
-- idle run is one indexed lookup. The shared secret lives in Vault
-- ('email_retry_secret') and in the function's RETRY_SECRET, never in git.
select cron.schedule('email-retry', '*/30 * * * *', $$
  select net.http_post(
    url := 'https://yrkmrgnugzscryhnxizu.supabase.co/functions/v1/email-inbound',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-retry-secret', (select decrypted_secret from vault.decrypted_secrets
                         where name = 'email_retry_secret')),
    body := '{"retry": true}'::jsonb,
    timeout_milliseconds := 120000)
  where exists (select 1 from public.inbound_emails
                where status = 'pending' and next_try_at <= now());
$$);

-- 03:00 Pakistan time: finished receipts and drafts older than 30 days.
select cron.schedule('email-cleanup', '0 22 * * *', $$
  delete from public.inbound_emails
    where status = 'done' and created_at < now() - interval '30 days';
  delete from public.email_drafts
    where status <> 'pending' and created_at < now() - interval '30 days';
$$);
