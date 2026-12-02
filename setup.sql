-- =====================================================================
-- QTPI Lab Hub: database setup
-- Run this ONCE in Supabase: SQL Editor -> New query -> paste -> Run.
-- It's safe to run again; it won't delete any data.
-- =====================================================================

-- >>> 1. Your email: you become the first lab editor. <<<
--        (Change it here if needed before running.)
create table if not exists public.invites (
  email       text primary key check (email = lower(email)),
  role        text not null default 'contributor' check (role in ('editor','contributor','viewer')),
  invited_at  timestamptz not null default now(),
  invited_by  uuid
);
insert into public.invites (email, role)
values (lower('chris.dlc.0216@gmail.com'), 'editor')
on conflict (email) do update set role = 'editor';

-- ---------------------------------------------------------------------
-- 2. People: only invited emails can create an account.
-- ---------------------------------------------------------------------
create table if not exists public.members (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  email      text not null,
  name       text,
  role       text not null default 'contributor' check (role in ('editor','contributor','viewer')),
  joined_at  timestamptz not null default now()
);

create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select role from public.members where user_id = auth.uid()
$$;
create or replace function public.is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.my_role() is not null, false)
$$;
create or replace function public.can_write() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.my_role() in ('editor','contributor'), false)
$$;
create or replace function public.is_editor() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.my_role() = 'editor', false)
$$;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare inv public.invites;
begin
  select * into inv from public.invites where email = lower(new.email);
  if not found then
    raise exception 'QTPI_NOT_INVITED: % has not been invited to QTPI Lab Hub', new.email;
  end if;
  insert into public.members (user_id, email, name, role)
  values (new.id, lower(new.email),
          coalesce(nullif(trim(new.raw_user_meta_data ->> 'name'), ''), split_part(new.email, '@', 1)),
          inv.role)
  on conflict (user_id) do nothing;
  return new;
end $$;

drop trigger if exists qtpi_on_auth_user_created on auth.users;
create trigger qtpi_on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

alter table public.invites enable row level security;
alter table public.members enable row level security;

drop policy if exists "editors manage invites" on public.invites;
create policy "editors manage invites" on public.invites
  for all to authenticated using (public.is_editor()) with check (public.is_editor());

drop policy if exists "members see members" on public.members;
create policy "members see members" on public.members
  for select to authenticated using (public.is_member());
drop policy if exists "editors update members" on public.members;
create policy "editors update members" on public.members
  for update to authenticated using (public.is_editor()) with check (public.is_editor());
drop policy if exists "editors remove members" on public.members;
create policy "editors remove members" on public.members
  for delete to authenticated using (public.is_editor() and user_id <> auth.uid());

-- Anyone can change their own display name (and nothing else).
create or replace function public.set_my_name(new_name text) returns void
language sql security definer set search_path = public as $$
  update public.members set name = nullif(trim(new_name), '') where user_id = auth.uid()
$$;

-- ---------------------------------------------------------------------
-- 3. Lab records. Each table stores a flexible JSON document per row,
--    so fields can be added later without database changes.
-- ---------------------------------------------------------------------
create or replace function public.qtpi_touch() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  if tg_op = 'UPDATE' then
    new.created_at := old.created_at;
    new.created_by := old.created_by;
  end if;
  return new;
end $$;

do $$
declare t text;
begin
  foreach t in array array['equipment','logs','projects','entries','datasets','refs','config'] loop
    execute format($f$
      create table if not exists public.%I (
        id          text primary key default gen_random_uuid()::text,
        data        jsonb not null default '{}'::jsonb,
        created_at  timestamptz not null default now(),
        created_by  uuid default auth.uid(),
        updated_at  timestamptz not null default now(),
        updated_by  uuid default auth.uid()
      )$f$, t);
    execute format('alter table public.%I enable row level security', t);
    execute format('drop trigger if exists qtpi_touch on public.%I', t);
    execute format('create trigger qtpi_touch before insert or update on public.%I for each row execute function public.qtpi_touch()', t);

    execute format('drop policy if exists "members read" on public.%I', t);
    execute format('create policy "members read" on public.%I for select to authenticated using (public.is_member())', t);
    execute format('drop policy if exists "writers add" on public.%I', t);
    execute format('drop policy if exists "writers change" on public.%I', t);
    execute format('drop policy if exists "writers remove" on public.%I', t);

    if t = 'config' then
      -- Lab structure (categories, ID prefix, locations): editors only.
      execute format('create policy "writers add" on public.%I for insert to authenticated with check (public.is_editor())', t);
      execute format('create policy "writers change" on public.%I for update to authenticated using (public.is_editor()) with check (public.is_editor())', t);
      execute format('create policy "writers remove" on public.%I for delete to authenticated using (public.is_editor())', t);
    elsif t = 'logs' then
      -- Service log: contributors add entries; only editors edit or remove them.
      execute format('create policy "writers add" on public.%I for insert to authenticated with check (public.can_write())', t);
      execute format('create policy "writers change" on public.%I for update to authenticated using (public.is_editor()) with check (public.is_editor())', t);
      execute format('create policy "writers remove" on public.%I for delete to authenticated using (public.is_editor())', t);
    else
      execute format('create policy "writers add" on public.%I for insert to authenticated with check (public.can_write())', t);
      execute format('create policy "writers change" on public.%I for update to authenticated using (public.can_write()) with check (public.can_write())', t);
      execute format('create policy "writers remove" on public.%I for delete to authenticated using (public.can_write())', t);
    end if;
  end loop;
end $$;

create index if not exists logs_created_at_idx on public.logs (created_at desc);

-- Signed notebook entries are locked for everyone but editors.
-- The signature's name and time are stamped by the server, so they can't be faked.
create or replace function public.qtpi_protect_entries() returns trigger
language plpgsql security definer set search_path = public as $$
declare was_signed boolean; now_signed boolean;
begin
  was_signed := tg_op <> 'INSERT' and jsonb_typeof(old.data -> 'signed') = 'object';
  if was_signed and not public.is_editor() then
    raise exception 'QTPI_LOCKED: This notebook entry is signed and locked. Ask a lab editor to unlock it.';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  now_signed := jsonb_typeof(new.data -> 'signed') = 'object';
  if now_signed and not was_signed then
    new.data := jsonb_set(new.data, '{signed}',
      jsonb_build_object('by', auth.uid(), 'at', floor(extract(epoch from now()) * 1000)));
  elsif now_signed and was_signed then
    new.data := jsonb_set(new.data, '{signed}', old.data -> 'signed');
  end if;
  return new;
end $$;
drop trigger if exists qtpi_protect_entries on public.entries;
create trigger qtpi_protect_entries
  before insert or update or delete on public.entries
  for each row execute function public.qtpi_protect_entries();

-- Default lab structure (only if none saved yet).
insert into public.config (id, data) values ('lab', '{
  "prefix": "QTPI",
  "categories": [
    {"code":"LAS","name":"Lasers"},{"code":"OPT","name":"Optics & optomechanics"},
    {"code":"ELE","name":"Electronics & drivers"},{"code":"RF","name":"RF & microwave"},
    {"code":"VAC","name":"Vacuum"},{"code":"MAG","name":"Magnetics & coils"},
    {"code":"DET","name":"Detectors & cameras"},{"code":"MEA","name":"Test & measurement"},
    {"code":"CMP","name":"Computers & DAQ"},{"code":"THM","name":"Thermal control"},
    {"code":"FAB","name":"Fabrication & 3D printing"},{"code":"GEN","name":"General"}],
  "locations": ["Optical table","Electronics bench","Vacuum station","Storage cabinet"]
}'::jsonb) on conflict (id) do nothing;

-- ---------------------------------------------------------------------
-- 4. File storage: private bucket, 50 MB per file (free-plan maximum).
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values ('lab-files', 'lab-files', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = 52428800;

drop policy if exists "qtpi members read files" on storage.objects;
create policy "qtpi members read files" on storage.objects
  for select to authenticated using (bucket_id = 'lab-files' and public.is_member());
drop policy if exists "qtpi writers upload files" on storage.objects;
create policy "qtpi writers upload files" on storage.objects
  for insert to authenticated with check (bucket_id = 'lab-files' and public.can_write());
drop policy if exists "qtpi editors delete files" on storage.objects;
create policy "qtpi editors delete files" on storage.objects
  for delete to authenticated using (bucket_id = 'lab-files' and public.is_editor());

-- ---------------------------------------------------------------------
-- 5. Live updates: everyone sees changes as they happen.
-- ---------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['equipment','logs','projects','entries','datasets','refs','config','members'] loop
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 6. Heartbeat: pinged every few days so the free project never pauses.
-- ---------------------------------------------------------------------
create or replace function public.heartbeat() returns text
language sql security definer set search_path = public as $$
  select 'ok:' || (select count(*) from public.config)::text
$$;
grant execute on function public.heartbeat() to anon, authenticated;

-- Done. You should see "Success. No rows returned".
