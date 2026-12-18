-- Mandarin Tutor cloud schema.
-- Learner data is private to the signed-in owner (row level security on every table).
-- Nothing here deletes data automatically: accounts are kept until the owner or an admin deletes them.
-- The administrator code is NOT in this file. Its hash is stored server-side in private.admin_secret.

create extension if not exists pgcrypto with schema extensions;

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table private.admin_secret (
  id int primary key default 1 check (id = 1),
  code_hash text not null
);
create table private.admin_attempts (
  id bigserial primary key,
  user_id uuid not null,
  at timestamptz not null default now(),
  ok boolean not null
);
create index admin_attempts_recent on private.admin_attempts (at desc);

-- Who is an administrator (set only by public.claim_admin).
create table public.admins (
  user_id uuid primary key references auth.users (id) on delete cascade,
  granted_at timestamptz not null default now()
);
alter table public.admins enable row level security;
create policy admins_read_own on public.admins for select to authenticated
  using (user_id = (select auth.uid()));

create table public.profiles (
  id uuid primary key,
  owner uuid not null references auth.users (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 60),
  learning_level text not null default 'Beginner' check (char_length(learning_level) <= 40),
  has_pin boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index profiles_owner on public.profiles (owner);
alter table public.profiles enable row level security;
create policy profiles_owner_all on public.profiles for all to authenticated
  using (owner = (select auth.uid())) with check (owner = (select auth.uid()));

-- One synced record (vocabulary item, study day, attempt, course state, milestone, ...).
create table public.learner_records (
  profile_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null check (kind in ('vocabulary','study_day','attempt','homework','course','milestone','setting')),
  record_id text not null check (char_length(record_id) between 1 and 120),
  payload jsonb not null check (pg_column_size(payload) < 65536),
  updated_at timestamptz not null,
  synced_at timestamptz not null default now(),
  deleted boolean not null default false,
  primary key (profile_id, kind, record_id)
);
create index learner_records_pull on public.learner_records (profile_id, synced_at);
alter table public.learner_records enable row level security;
create policy records_owner_all on public.learner_records for all to authenticated
  using (exists (select 1 from public.profiles p where p.id = profile_id and p.owner = (select auth.uid())))
  with check (exists (select 1 from public.profiles p where p.id = profile_id and p.owner = (select auth.uid())));

-- Aggregate numbers the app uploads so administrators can see statistics without reading learner content.
create table public.profile_stats (
  profile_id uuid primary key references public.profiles (id) on delete cascade,
  words_total int not null default 0,
  words_mastered int not null default 0,
  study_seconds bigint not null default 0,
  study_days int not null default 0,
  streak_days int not null default 0,
  lessons_done int not null default 0,
  attempts_total int not null default 0,
  attempts_correct int not null default 0,
  milestones int not null default 0,
  course_day int not null default 0,
  last_active timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.profile_stats enable row level security;
create policy stats_owner_all on public.profile_stats for all to authenticated
  using (exists (select 1 from public.profiles p where p.id = profile_id and p.owner = (select auth.uid())))
  with check (exists (select 1 from public.profiles p where p.id = profile_id and p.owner = (select auth.uid())));

-- Platform-wide settings everybody can read and only administrators can change (through admin_set_setting).
create table public.platform_settings (
  key text primary key check (key in ('ai_base_url','latest_version','update_message','update_url','announcement')),
  value text not null check (char_length(value) <= 500),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users (id) on delete set null
);
alter table public.platform_settings enable row level security;
create policy settings_read on public.platform_settings for select to anon, authenticated using (true);

insert into public.platform_settings (key, value) values
  ('ai_base_url', 'https://openrouter.ai/api/v1'),
  ('latest_version', '1.0.0'),
  ('update_message', ''),
  ('update_url', 'https://github.com/art-ship-it/mandarin-tutor'),
  ('announcement', '');

-- ---------------------------------------------------------------- functions

create function public.is_admin() returns boolean
language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.admins where user_id = (select auth.uid())); $$;

-- Becomes administrator when the code matches. Failed tries are limited per user and for everyone.
create function public.claim_admin(code text) returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  uid uuid := (select auth.uid());
  stored text;
begin
  if uid is null then raise exception 'sign in first' using errcode = '28000'; end if;
  if (select count(*) from private.admin_attempts where user_id = uid and not ok and at > now() - interval '1 hour') >= 5
     or (select count(*) from private.admin_attempts where not ok and at > now() - interval '1 hour') >= 30 then
    raise exception 'too many attempts, try again later' using errcode = 'P0001';
  end if;
  select code_hash into stored from private.admin_secret where id = 1;
  if stored is not null and extensions.crypt(code, stored) = stored then
    insert into private.admin_attempts (user_id, ok) values (uid, true);
    insert into public.admins (user_id) values (uid) on conflict do nothing;
    return true;
  end if;
  insert into private.admin_attempts (user_id, ok) values (uid, false);
  return false;
end $$;

create function public.revoke_my_admin() returns void
language sql security definer set search_path = ''
as $$ delete from public.admins where user_id = (select auth.uid()); $$;

-- Writes a batch of records, keeping the newer version of each one (last write wins).
create function public.sync_push(records jsonb) returns int
language plpgsql security invoker set search_path = ''
as $$
declare
  r jsonb;
  n int := 0;
begin
  if jsonb_typeof(records) <> 'array' or jsonb_array_length(records) > 500 then
    raise exception 'send at most 500 records at a time';
  end if;
  for r in select * from jsonb_array_elements(records) loop
    insert into public.learner_records as t (profile_id, kind, record_id, payload, updated_at, deleted)
    values ((r->>'profile_id')::uuid, r->>'kind', r->>'record_id', coalesce(r->'payload', '{}'::jsonb),
            least((r->>'updated_at')::timestamptz, now() + interval '1 day'), coalesce((r->>'deleted')::boolean, false))
    on conflict (profile_id, kind, record_id) do update
      set payload = excluded.payload, updated_at = excluded.updated_at,
          deleted = excluded.deleted, synced_at = now()
      where excluded.updated_at > t.updated_at;
    n := n + 1;
  end loop;
  return n;
end $$;

create function public.delete_my_account() returns void
language plpgsql security definer set search_path = ''
as $$
declare uid uuid := (select auth.uid());
begin
  if uid is null then raise exception 'sign in first' using errcode = '28000'; end if;
  delete from auth.users where id = uid;  -- cascades to profiles, records, stats, admin rows
end $$;

-- ---------------------------------------------------------------- administrator functions

create function public.admin_overview() returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'administrators only' using errcode = '42501'; end if;
  return jsonb_build_object(
    'accounts', (select count(*) from auth.users),
    'profiles', (select count(*) from public.profiles),
    'admins', (select count(*) from public.admins),
    'records', (select count(*) from public.learner_records),
    'study_seconds', (select coalesce(sum(study_seconds), 0) from public.profile_stats),
    'words_total', (select coalesce(sum(words_total), 0) from public.profile_stats)
  );
end $$;

create function public.admin_list_profiles()
returns table (profile_id uuid, owner uuid, owner_email text, display_name text, learning_level text, has_pin boolean,
               created_at timestamptz, words_total int, words_mastered int, study_seconds bigint, study_days int,
               streak_days int, lessons_done int, attempts_total int, attempts_correct int, milestones int,
               course_day int, last_active timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'administrators only' using errcode = '42501'; end if;
  return query
    select p.id, p.owner, u.email::text, p.display_name, p.learning_level, p.has_pin, p.created_at,
           coalesce(s.words_total, 0), coalesce(s.words_mastered, 0), coalesce(s.study_seconds, 0),
           coalesce(s.study_days, 0), coalesce(s.streak_days, 0), coalesce(s.lessons_done, 0),
           coalesce(s.attempts_total, 0), coalesce(s.attempts_correct, 0), coalesce(s.milestones, 0),
           coalesce(s.course_day, 0), s.last_active
    from public.profiles p
    join auth.users u on u.id = p.owner
    left join public.profile_stats s on s.profile_id = p.id
    order by p.created_at;
end $$;

create function public.admin_delete_profile(target uuid) returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'administrators only' using errcode = '42501'; end if;
  delete from public.profiles where id = target;
end $$;

create function public.admin_delete_account(target uuid) returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'administrators only' using errcode = '42501'; end if;
  if target = (select auth.uid()) then raise exception 'use delete_my_account for your own account'; end if;
  delete from auth.users where id = target;
end $$;

create function public.admin_set_setting(setting_key text, setting_value text) returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'administrators only' using errcode = '42501'; end if;
  if setting_key in ('ai_base_url', 'update_url') and setting_value !~ '^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[^ ]*)?$' then
    raise exception 'that must be an https:// address';
  end if;
  insert into public.platform_settings (key, value, updated_at, updated_by)
  values (setting_key, setting_value, now(), (select auth.uid()))
  on conflict (key) do update set value = excluded.value, updated_at = now(), updated_by = excluded.updated_by;
end $$;

-- Only signed-in users may call these (never anonymous or public callers).
revoke all on function public.is_admin() from public, anon;
revoke all on function public.claim_admin(text) from public, anon;
revoke all on function public.revoke_my_admin() from public, anon;
revoke all on function public.sync_push(jsonb) from public, anon;
revoke all on function public.delete_my_account() from public, anon;
revoke all on function public.admin_overview() from public, anon;
revoke all on function public.admin_list_profiles() from public, anon;
revoke all on function public.admin_delete_profile(uuid) from public, anon;
revoke all on function public.admin_delete_account(uuid) from public, anon;
revoke all on function public.admin_set_setting(text, text) from public, anon;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.claim_admin(text) to authenticated;
grant execute on function public.revoke_my_admin() to authenticated;
grant execute on function public.sync_push(jsonb) to authenticated;
grant execute on function public.delete_my_account() to authenticated;
grant execute on function public.admin_overview() to authenticated;
grant execute on function public.admin_list_profiles() to authenticated;
grant execute on function public.admin_delete_profile(uuid) to authenticated;
grant execute on function public.admin_delete_account(uuid) to authenticated;
grant execute on function public.admin_set_setting(text, text) to authenticated;
