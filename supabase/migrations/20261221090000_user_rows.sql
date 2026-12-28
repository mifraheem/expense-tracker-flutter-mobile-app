-- Personal data sync: every row of the user's local tables (records,
-- categories, projects, payments, loan instalments, money accounts, recycle
-- bin), one row here each. Generic on purpose: `data` is the local row as
-- SQLite stores it (column name -> value), so a new local column needs no
-- change here, exactly like the backup format.
--
-- The app writes with upsert and reads rows newer than its cursor. A delete
-- is a tombstone (deleted = true, data null) so other devices learn of it.
-- updated_at is stamped by the server, never by the client.

create table public.user_rows (
  user_id uuid not null default auth.uid()
    references auth.users on delete cascade,
  tbl text not null check (tbl in (
    'records', 'categories', 'projects', 'project_payments',
    'loan_payments', 'money_accounts', 'trash')),
  id text not null check (length(id) between 1 and 64),
  data jsonb,
  deleted boolean not null default false,
  updated_at timestamptz not null default clock_timestamp(),
  primary key (user_id, tbl, id),
  check (deleted or data is not null),
  check (pg_column_size(data) < 64000)
);
create index user_rows_pull on public.user_rows (user_id, updated_at);

create or replace function public.user_rows_stamp()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := clock_timestamp();
  return new;
end;
$$;
create trigger user_rows_stamp before insert or update on public.user_rows
  for each row execute function public.user_rows_stamp();

alter table public.user_rows enable row level security;
revoke all on public.user_rows from anon, authenticated;
grant select, insert, update on public.user_rows to authenticated;
grant select, insert, update, delete on public.user_rows to service_role;

create policy user_rows_select on public.user_rows for select to authenticated
  using (user_id = (select auth.uid()));
create policy user_rows_insert on public.user_rows for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy user_rows_update on public.user_rows for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

alter publication supabase_realtime add table public.user_rows;
