-- Chronos: users/roles, alarm schedule, activity history and device sync.
--
-- Who can do what (enforced here with row level security, not just in the app):
--   active users     read + add/edit/delete alarms, read device settings (incl. the lab name)
--   superintendents  (profiles.can_approve) also approve or reject alarms; alarms they add
--                    or edit are approved straight away
--   administrators   also manage users (through the admin-users Edge Function), read/clear
--                    the history, rename the lab, change device settings and send commands
--   the clock        calls device_sync() with its own id + secret key (no user login)
--
-- Approval: an alarm added or edited by anyone who isn't a superintendent (including edits on
-- the clock's button panel) is 'pending' and does not ring until a superintendent approves it
-- with review_alarm(). Switching an alarm on/off keeps its approval. Rejected alarms stay
-- listed in the app with the reason, never ring, and go back to pending when edited.
--
-- Every alarm and settings change is written to public.history by triggers, so it is
-- recorded no matter which client made it.

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------------------------
-- Profiles (one per auth user)
-- ---------------------------------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  username text not null check (username ~ '^[A-Za-z0-9._-]{3,16}$'),
  full_name text not null default '' check (char_length(full_name) <= 60),
  role text not null default 'User' check (char_length(role) between 1 and 24),
  is_admin boolean not null default false,
  can_approve boolean not null default false, -- superintendent: approves alarms
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index profiles_username_lower on public.profiles (lower(username));

-- Creates the profile when an auth user is created. The very first user becomes the
-- administrator; everyone else starts as a plain user and the admin-users function sets the
-- role/admin flag right after creating them. (Metadata is deliberately not trusted for
-- is_admin, in case sign-ups are ever left enabled.)
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uname text := coalesce(nullif(new.raw_user_meta_data ->> 'username', ''),
                         split_part(new.email, '@', 1));
  first_user boolean := not exists (select 1 from public.profiles);
begin
  insert into public.profiles (id, username, full_name, role, is_admin)
  values (new.id, uname, coalesce(new.raw_user_meta_data ->> 'full_name', ''),
          case when first_user then 'Administrator' else 'User' end, first_user);
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

create function public.is_active_user() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active)
$$;

create function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active and is_admin)
$$;

create function public.can_approve() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active and can_approve)
$$;

-- Name/role recorded in history: the logged-in user, else whatever the device function set
-- ('panel' for button edits on the clock), else 'system'.
create function public.actor_name() returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select username from public.profiles where id = auth.uid()),
                  nullif(current_setting('chronos.actor', true), ''), 'system')
$$;

create function public.actor_role() returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select role from public.profiles where id = auth.uid()), '')
$$;

-- ---------------------------------------------------------------------------------------
-- History
-- ---------------------------------------------------------------------------------------
create table public.history (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  user_id uuid references auth.users (id) on delete set null,
  username text not null,
  role text not null default '',
  source text not null default 'app' check (source in ('app', 'panel', 'device', 'system')),
  action text not null
);
create index history_created_at on public.history (created_at desc);
create index history_username on public.history (lower(username), created_at desc);

create function public.add_history(p_action text, p_source text default 'app') returns void
language sql security definer set search_path = public as $$
  insert into public.history (user_id, username, role, source, action)
  values (auth.uid(), public.actor_name(), public.actor_role(),
          case when auth.uid() is null and public.actor_name() = 'panel' then 'panel'
               when auth.uid() is null then 'system' else p_source end,
          left(p_action, 200))
$$;
revoke all on function public.add_history(text, text) from public, anon, authenticated;

-- Called by the app for events that aren't table changes (log in / log out).
create function public.log_event(p_action text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_active_user() then raise exception 'not allowed' using errcode = '42501'; end if;
  perform public.add_history(left(p_action, 96), 'app');
end $$;
grant execute on function public.log_event(text) to authenticated;

create function public.clear_history() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'administrators only' using errcode = '42501'; end if;
  delete from public.history where true;
  perform public.add_history('Cleared the activity history', 'app');
end $$;
grant execute on function public.clear_history() to authenticated;

-- ---------------------------------------------------------------------------------------
-- Device settings (incl. the lab name shown on the clock), schedule revision
-- ---------------------------------------------------------------------------------------
create table public.device_settings (
  id smallint primary key default 1 check (id = 1),
  lab_name text not null default 'COMLAB 1'
    check (char_length(lab_name) between 1 and 10 and lab_name ~ '^[ -~]+$'),
  tz_minutes smallint not null default 480 check (tz_minutes between -720 and 840 and tz_minutes % 15 = 0),
  use_12h boolean not null default true,
  brightness smallint not null default 255 check (brightness between 1 and 255),
  volume smallint not null default 60 check (volume between 0 and 100),
  updated_at timestamptz not null default now()
);
insert into public.device_settings (id) values (1);

-- Bumped on any schedule/settings change; the clock re-downloads only when it moves.
create table public.sync_state (
  id smallint primary key default 1 check (id = 1),
  rev bigint not null default 1
);
insert into public.sync_state (id) values (1);

create function public.bump_rev() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.sync_state set rev = rev + 1 where id = 1;
  return null;
end $$;

-- ---------------------------------------------------------------------------------------
-- Alarms (max 20, matching the clock's slots)
-- ---------------------------------------------------------------------------------------
create table public.alarms (
  id uuid primary key default gen_random_uuid(),
  slot smallint not null unique check (slot between 1 and 20),
  enabled boolean not null default true,
  hour smallint not null check (hour between 0 and 23),
  minute smallint not null check (minute between 0 and 59),
  days smallint not null check (days between 0 and 127), -- bit 0 = Sunday ... bit 6 = Saturday
  duration smallint not null default 10 check (duration in (0, 5, 10, 15, 30)), -- 0 = until stopped
  chime smallint not null default 2 check (chime between 0 and 3),
  label text not null check (char_length(label) between 1 and 15 and label ~ '^[ -~]+$'),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reviewed_by text not null default '',
  reviewed_at timestamptz,
  review_note text not null default '' check (char_length(review_note) <= 100),
  updated_by text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (not enabled or days > 0)
);

-- Sets the approval status, picks the lowest free slot for new alarms, refuses duplicate
-- schedules, and stamps who changed it.
create function public.alarms_before() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  free_slot smallint;
  clash public.alarms;
  reviewing boolean := coalesce(current_setting('chronos.review', true), '') = 'on';
begin
  -- One writer at a time, so the slot pick and duplicate check below can't race.
  perform pg_advisory_xact_lock(hashtext('chronos_alarms'));

  -- Approval status is decided here; whatever a client sends for it is ignored.
  if reviewing and tg_op = 'UPDATE' and public.can_approve() then
    null; -- review_alarm() sets status/reviewed_* and changes nothing else
  elsif tg_op = 'INSERT'
     or row(old.hour, old.minute, old.days, old.duration, old.chime, old.label)
        is distinct from row(new.hour, new.minute, new.days, new.duration, new.chime, new.label) then
    if public.can_approve() then
      new.status := 'approved';
      new.reviewed_by := public.actor_name();
      new.reviewed_at := now();
    else
      new.status := 'pending';
      new.reviewed_by := '';
      new.reviewed_at := null;
    end if;
    new.review_note := '';
  else
    -- Only switched on/off (or nothing changed): the approval stays as it was.
    new.status := old.status;
    new.reviewed_by := old.reviewed_by;
    new.reviewed_at := old.reviewed_at;
    new.review_note := old.review_note;
  end if;

  -- Same schedule = same time on at least one shared day (whether on or off, approved or
  -- waiting). Declined so two alarms never ring over each other. Rejected alarms don't count.
  if new.status <> 'rejected' then
    select * into clash from public.alarms a
    where a.hour = new.hour and a.minute = new.minute
      and (a.days & new.days) <> 0
      and a.status <> 'rejected'
      and a.id <> coalesce(new.id, '00000000-0000-0000-0000-000000000000'::uuid)
      and not (tg_op = 'INSERT' and a.slot = new.slot and public.actor_name() = 'panel')
    limit 1;
    if found then
      raise exception 'Duplicate schedule: "%" already rings at % on %', clash.label,
        lpad(new.hour::text, 2, '0') || ':' || lpad(new.minute::text, 2, '0'),
        public.fmt_days(clash.days & new.days)
        using errcode = '23P01';
    end if;
  end if;

  if tg_op = 'INSERT' and new.slot is not null and public.actor_name() = 'panel' then
    null; -- the clock reports the exact slot that was edited on its panel
  elsif tg_op = 'INSERT' then
    select s into free_slot from generate_series(1, 20) s
    where not exists (select 1 from public.alarms a where a.slot = s)
    order by s limit 1;
    if free_slot is null then
      raise exception 'The maximum of 20 alarms is reached' using errcode = '23514';
    end if;
    new.slot := free_slot;
  else
    new.slot := old.slot; -- slots never move once assigned
  end if;
  new.updated_by := public.actor_name();
  new.updated_at := now();
  return new;
end $$;

create trigger alarms_before before insert or update on public.alarms
for each row execute function public.alarms_before();

create function public.fmt_days(mask int) returns text language sql immutable as $$
  select case
    when mask = 127 then 'Daily'
    when mask = 62 then 'Mon-Fri'
    when mask = 0 then 'no days'
    else (select string_agg(d, ',' order by i)
          from unnest(array['Sun','Mon','Tue','Wed','Thu','Fri','Sat']) with ordinality t(d, i)
          where mask & (1 << (i - 1)::int) <> 0)
  end
$$;

create function public.alarms_after() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  r public.alarms := coalesce(new, old);
  t text := lpad(r.hour::text, 2, '0') || ':' || lpad(r.minute::text, 2, '0');
  waiting text := case when r.status = 'pending' then ' - waiting for approval' else '' end;
begin
  if tg_op = 'INSERT' then
    perform public.add_history(format('Added alarm %s %s "%s"%s%s', t,
      public.fmt_days(new.days), new.label, case when new.enabled then '' else ' (off)' end,
      waiting));
  elsif tg_op = 'UPDATE' and coalesce(current_setting('chronos.review', true), '') = 'on'
        and old.status <> new.status then
    perform public.add_history(format('%s alarm %s %s "%s"%s',
      case when new.status = 'approved' then 'Approved' else 'Rejected' end, t,
      public.fmt_days(new.days), new.label,
      case when new.review_note <> '' then ': ' || new.review_note else '' end));
  elsif tg_op = 'DELETE' then
    perform public.add_history(format('Deleted alarm %s "%s"', t, old.label));
  elsif old.enabled <> new.enabled and old.hour = new.hour and old.minute = new.minute
        and old.days = new.days and old.label = new.label then
    perform public.add_history(format('Turned %s alarm %s "%s"',
      case when new.enabled then 'on' else 'off' end, t, new.label));
  elsif row(old.enabled, old.hour, old.minute, old.days, old.duration, old.chime, old.label)
        is distinct from
        row(new.enabled, new.hour, new.minute, new.days, new.duration, new.chime, new.label) then
    perform public.add_history(format('Edited alarm %s -> %s %s "%s"%s%s',
      lpad(old.hour::text, 2, '0') || ':' || lpad(old.minute::text, 2, '0'), t,
      public.fmt_days(new.days), new.label, case when new.enabled then '' else ' (off)' end,
      waiting));
  end if;
  return null;
end $$;

create trigger alarms_after after insert or update or delete on public.alarms
for each row execute function public.alarms_after();
create trigger alarms_rev after insert or update or delete on public.alarms
for each statement execute function public.bump_rev();

-- Superintendents approve or reject a waiting alarm (or change their mind later).
create function public.review_alarm(p_id uuid, p_approve boolean, p_note text default '')
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.can_approve() then
    raise exception 'Only a superintendent can approve alarms' using errcode = '42501';
  end if;
  perform set_config('chronos.review', 'on', true);
  update public.alarms set
    status = case when p_approve then 'approved' else 'rejected' end,
    reviewed_by = public.actor_name(),
    reviewed_at = now(),
    review_note = case when p_approve then '' else left(btrim(coalesce(p_note, '')), 100) end
  where id = p_id;
  if not found then
    raise exception 'That alarm no longer exists' using errcode = 'P0002';
  end if;
  perform set_config('chronos.review', '', true);
end $$;
revoke all on function public.review_alarm(uuid, boolean, text) from public, anon;
grant execute on function public.review_alarm(uuid, boolean, text) to authenticated;

create function public.settings_before() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.lab_name <> new.lab_name then
    perform public.add_history(format('Renamed lab %s to %s', old.lab_name, new.lab_name));
  end if;
  if old.tz_minutes <> new.tz_minutes then
    perform public.add_history(format('Set timezone to UTC%s%s:%s',
      case when new.tz_minutes < 0 then '-' else '+' end, abs(new.tz_minutes) / 60,
      lpad((abs(new.tz_minutes) % 60)::text, 2, '0')));
  end if;
  if old.use_12h <> new.use_12h then
    perform public.add_history('Set clock format to ' ||
      case when new.use_12h then '12-hour' else '24-hour' end);
  end if;
  if old.brightness <> new.brightness then
    perform public.add_history(format('Set brightness to %s', new.brightness));
  end if;
  if old.volume <> new.volume then
    perform public.add_history(format('Set volume to %s%%', new.volume));
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger settings_before before update on public.device_settings
for each row execute function public.settings_before();
create trigger settings_rev after update on public.device_settings
for each statement execute function public.bump_rev();

-- ---------------------------------------------------------------------------------------
-- Devices and one-shot commands
-- ---------------------------------------------------------------------------------------
-- Register the clock once from the SQL editor (the key must match CHRONOS_DEVICE_KEY):
--   insert into public.devices (id, name, key_hash)
--   values ('comlab-clock-1', 'Comlab clock', extensions.crypt('your-secret', extensions.gen_salt('bf')));
create table public.devices (
  id text primary key,
  name text not null default '',
  key_hash text not null,
  last_seen timestamptz,
  status jsonb not null default '{}'::jsonb
);

create table public.device_commands (
  id bigint generated always as identity primary key,
  command text not null check (command in ('beep', 'settime')),
  args jsonb not null default '{}'::jsonb,
  created_by text not null default '',
  created_at timestamptz not null default now(),
  taken_at timestamptz
);

create function public.commands_before() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.created_by := public.actor_name();
  if new.command = 'beep' then
    perform public.add_history('Tested the speaker');
  else
    perform public.add_history(format('Set the clock to %s', new.args ->> 'local'));
  end if;
  return new;
end $$;
create trigger commands_before before insert on public.device_commands
for each row execute function public.commands_before();

-- The clock's single check-in call (anon key + its own id/secret):
--   1. applies alarms edited on its button panel (p_alarms) and records rings etc. (p_events)
--   2. stores its status (time source, Wi-Fi, current brightness/volume...) for the app
--   3. hands over pending commands
--   4. returns the schedule (approved and waiting alarms; 'ap' says which may ring) and the
--      lab name when the revision moved past p_rev
create function public.device_sync(p_device_id text, p_key text, p_rev bigint,
                                   p_status jsonb default '{}'::jsonb,
                                   p_events jsonb default '[]'::jsonb,
                                   p_alarms jsonb default '[]'::jsonb)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  stored_hash text;
  a jsonb;
  e jsonb;
  cur_rev bigint;
  cmds jsonb;
  rejected boolean := false;
  result jsonb;
begin
  select key_hash into stored_hash from public.devices where id = p_device_id;
  if stored_hash is null or stored_hash <> crypt(p_key, stored_hash) then
    raise exception 'invalid device credentials' using errcode = '28000';
  end if;

  perform set_config('chronos.actor', 'panel', true);
  for a in select * from jsonb_array_elements(coalesce(p_alarms, '[]'::jsonb)) loop
    if (a ->> 'u')::boolean then
      -- A panel edit that breaks a rule (e.g. duplicates an alarm added in the app while the
      -- clock was offline) is skipped and recorded; the clock then gets the cloud's version.
      begin
        insert into public.alarms (slot, enabled, hour, minute, days, duration, chime, label)
        values ((a ->> 's')::smallint, (a ->> 'e')::boolean,
                (a ->> 'h')::smallint, (a ->> 'm')::smallint, (a ->> 'd')::smallint,
                (a ->> 'dur')::smallint, (a ->> 'c')::smallint, a ->> 'lb')
        on conflict (slot) do update set
          enabled = excluded.enabled, hour = excluded.hour, minute = excluded.minute,
          days = excluded.days, duration = excluded.duration, chime = excluded.chime,
          label = excluded.label;
      exception when exclusion_violation or check_violation then
        rejected := true;
        perform public.add_history(left('Panel edit rejected: ' || sqlerrm, 200));
      end;
    else
      delete from public.alarms where slot = (a ->> 's')::smallint;
    end if;
  end loop;

  perform set_config('chronos.actor', 'system', true);
  for e in select * from jsonb_array_elements(coalesce(p_events, '[]'::jsonb)) loop
    insert into public.history (created_at, username, role, source, action)
    values (case when (e ->> 't')::bigint > 1700000000 then to_timestamp((e ->> 't')::bigint) else now() end,
            coalesce(nullif(e ->> 'u', ''), 'system'), '',
            case when e ->> 'u' = 'panel' then 'panel' else 'device' end,
            left(coalesce(e ->> 'a', ''), 200));
  end loop;

  update public.devices set last_seen = now(),
    status = case when coalesce(p_status, '{}'::jsonb) = '{}'::jsonb then status else p_status end
  where id = p_device_id;

  -- (A data-modifying CTE must be its own statement, so commands are claimed here.)
  with taken as (
    update public.device_commands set taken_at = now()
    where taken_at is null and created_at > now() - interval '10 minutes'
    returning id, command, args)
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'c', command, 'a', args) order by id),
                  '[]'::jsonb)
  into cmds from taken;

  select rev into cur_rev from public.sync_state where id = 1;

  result := jsonb_build_object(
    'rev', cur_rev,
    'settings', (select jsonb_build_object('rev', (extract(epoch from updated_at) * 1000)::bigint,
                                           'tz', tz_minutes, 'h12', use_12h,
                                           'br', brightness, 'vol', volume)
                 from public.device_settings where id = 1),
    'cmds', cmds);

  -- Also resend the schedule after a rejected panel edit, so the clock drops its local copy.
  if cur_rev is distinct from p_rev or rejected then
    result := result
      || jsonb_build_object('lab', (select lab_name from public.device_settings where id = 1))
      || jsonb_build_object('alarms', coalesce((
           select jsonb_agg(jsonb_build_object('s', slot, 'e', enabled, 'h', hour,
                    'm', minute, 'd', days, 'dur', duration, 'c', chime, 'lb', label,
                    'by', left(updated_by, 16), 'ap', status = 'approved') order by slot)
           from public.alarms where status <> 'rejected'), '[]'::jsonb));
  end if;
  return result;
end $$;
revoke all on function public.device_sync(text, text, bigint, jsonb, jsonb, jsonb) from public;
grant execute on function public.device_sync(text, text, bigint, jsonb, jsonb, jsonb) to anon, authenticated;

-- ---------------------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.history enable row level security;
alter table public.device_settings enable row level security;
alter table public.sync_state enable row level security;
alter table public.alarms enable row level security;
alter table public.devices enable row level security;
alter table public.device_commands enable row level security;

-- Profiles are changed only by the admin-users Edge Function (service role).
create policy "read own profile or admin reads all" on public.profiles
  for select to authenticated using (id = auth.uid() or public.is_admin());

create policy "admins read history" on public.history
  for select to authenticated using (public.is_admin());

create policy "users read settings" on public.device_settings
  for select to authenticated using (public.is_active_user());
create policy "admins change settings" on public.device_settings
  for update to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "users read alarms" on public.alarms
  for select to authenticated using (public.is_active_user());
create policy "users add alarms" on public.alarms
  for insert to authenticated with check (public.is_active_user());
create policy "users edit alarms" on public.alarms
  for update to authenticated using (public.is_active_user()) with check (public.is_active_user());
create policy "users delete alarms" on public.alarms
  for delete to authenticated using (public.is_active_user());

create policy "admins read devices" on public.devices
  for select to authenticated using (public.is_admin());
revoke select on public.devices from anon, authenticated;
grant select (id, name, last_seen, status) on public.devices to authenticated;

create policy "admins send commands" on public.device_commands
  for insert to authenticated with check (public.is_admin());
create policy "admins read commands" on public.device_commands
  for select to authenticated using (public.is_admin());

-- Live updates in the app (alarm list and history). Device status is polled instead, since
-- realtime needs whole-row access and devices.key_hash is hidden from clients.
alter publication supabase_realtime add table public.alarms, public.history;
