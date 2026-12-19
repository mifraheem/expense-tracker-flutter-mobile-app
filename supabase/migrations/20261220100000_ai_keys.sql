-- Each account's own AI keys (Groq first, OpenRouter as fallback), entered in
-- the app. Kept in the private schema, which the API does not expose: the app
-- can set or clear them through set_ai_keys and see only their last 4
-- characters through ai_keys_status. Only the Edge Functions (service role)
-- read them whole, through ai_keys_for.

create table private.ai_keys (
  user_id uuid primary key references auth.users on delete cascade,
  groq_key text,
  openrouter_key text,
  updated_at timestamptz not null default now()
);
revoke all on private.ai_keys from public, anon, authenticated;

-- null leaves a key as it is; '' clears it.
create or replace function public.set_ai_keys(groq text, openrouter text)
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  insert into private.ai_keys (user_id) values (uid) on conflict do nothing;
  update private.ai_keys set
    groq_key = case when groq is null then groq_key
                    else nullif(btrim(groq), '') end,
    openrouter_key = case when openrouter is null then openrouter_key
                          else nullif(btrim(openrouter), '') end,
    updated_at = now()
  where user_id = uid;
end;
$$;
revoke all on function public.set_ai_keys(text, text) from public, anon;
grant execute on function public.set_ai_keys(text, text) to authenticated;

create or replace function public.ai_keys_status()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'groq', (select right(k.groq_key, 4) from private.ai_keys k
             where k.user_id = auth.uid()),
    'openrouter', (select right(k.openrouter_key, 4) from private.ai_keys k
                   where k.user_id = auth.uid()));
$$;
revoke all on function public.ai_keys_status() from public, anon;
grant execute on function public.ai_keys_status() to authenticated;

create or replace function public.ai_keys_for(uid uuid)
returns table (groq_key text, openrouter_key text)
language sql stable security definer set search_path = '' as $$
  select k.groq_key, k.openrouter_key from private.ai_keys k
  where k.user_id = uid;
$$;
revoke all on function public.ai_keys_for(uuid)
  from public, anon, authenticated;
grant execute on function public.ai_keys_for(uuid) to service_role;
