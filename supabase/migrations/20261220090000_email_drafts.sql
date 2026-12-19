-- Email agent: a private forwarding address per account, and the entries the
-- agent drafts from bank emails sent to it. Every row belongs to one user and
-- RLS lets each user see only their own.

-- ---------------------------------------------------------------- inboxes

-- One forwarding alias per user: <alias>@<inbox domain>. The domain is not
-- stored; the email function matches on the alias alone.
create table public.inboxes (
  user_id uuid primary key references auth.users on delete cascade,
  alias text not null unique check (alias ~ '^[a-z0-9]{6,20}$'),
  created_at timestamptz not null default now()
);

alter table public.inboxes enable row level security;
revoke all on public.inboxes from anon, authenticated;
grant select on public.inboxes to authenticated;
create policy inboxes_select_own on public.inboxes
  for select to authenticated using (user_id = (select auth.uid()));

-- Returns the caller's alias, creating it on first call. Random 10-character
-- alias so addresses cannot be guessed from one another.
create or replace function public.my_inbox_alias()
returns text language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  a text;
begin
  if uid is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  select i.alias into a from public.inboxes i where i.user_id = uid;
  while a is null loop
    begin
      a := 'x' || substr(md5(gen_random_uuid()::text), 1, 9);
      insert into public.inboxes (user_id, alias) values (uid, a);
    exception when unique_violation then
      -- An alias clash, or a second call that created the row first.
      select i.alias into a from public.inboxes i where i.user_id = uid;
    end;
  end loop;
  return a;
end;
$$;
revoke all on function public.my_inbox_alias() from public, anon;
grant execute on function public.my_inbox_alias() to authenticated;

-- ---------------------------------------------------------------- drafts

-- kind 'entry': a money movement read from a bank email, waiting for the user
-- to add a purpose; it becomes a record on the phone, never here.
-- kind 'notice': an email worth showing as is (Gmail's forwarding
-- confirmation code), with no amount.
create table public.email_drafts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users on delete cascade,
  kind text not null default 'entry' check (kind in ('entry', 'notice')),
  status text not null default 'pending'
    check (status in ('pending', 'done', 'dismissed')),
  -- Amount as written in the email (major units); the app converts it with
  -- its currency's decimals. Null for notices.
  amount numeric(16, 2) check (amount is null or amount > 0),
  currency text,
  direction text check (direction in ('in', 'out')),
  merchant text,
  account text,
  suggested_category text,
  occurred_at timestamptz,
  subject text,
  note text,
  source_email_id text not null unique,
  created_at timestamptz not null default now()
);

create index email_drafts_user_status on public.email_drafts (user_id, status);

alter table public.email_drafts enable row level security;
revoke all on public.email_drafts from anon, authenticated;
grant select on public.email_drafts to authenticated;
-- Users only ever change the status (confirm or dismiss); the agent writes
-- everything else with the service role.
grant update (status) on public.email_drafts to authenticated;
create policy email_drafts_select_own on public.email_drafts
  for select to authenticated using (user_id = (select auth.uid()));
create policy email_drafts_update_own on public.email_drafts
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- New drafts reach the app live.
alter publication supabase_realtime add table public.email_drafts;
