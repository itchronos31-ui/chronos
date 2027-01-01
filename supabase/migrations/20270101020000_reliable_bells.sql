-- Bells that can be relied on:
--   1. device_sync() returns the server time, so the clock always has a trusted time source.
--   2. Holidays (date ranges) and a "pause all bells" switch.
--   3. Changing an approved alarm no longer silences it: the approved version (alarms.live)
--      keeps ringing until a superintendent approves the change.

-- ---------------------------------------------------------------------------------------
-- Holidays and pause (managed by administrators and superintendents)
-- ---------------------------------------------------------------------------------------
create function public.can_manage_bells() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin() or public.can_approve()
$$;

create table public.holidays (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 40),
  start_date date not null check (start_date >= date '2024-01-01'),
  end_date date not null check (end_date < date '2100-01-01'),
  created_by text not null default '',
  created_at timestamptz not null default now(),
  check (end_date >= start_date)
);

create table public.bell_pause (
  id smallint primary key default 1 check (id = 1),
  paused boolean not null default false,
  updated_by text not null default '',
  updated_at timestamptz not null default now()
);
insert into public.bell_pause (id) values (1);

create function public.holidays_before() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(hashtext('chronos_holidays'));
  -- The clock stores 40 upcoming holidays (MAX_HOLIDAYS in config.h).
  if (select count(*) from public.holidays where end_date >= current_date - 1) >= 40 then
    raise exception 'The maximum of 40 upcoming holidays is reached' using errcode = '23514';
  end if;
  new.created_by := public.actor_name();
  return new;
end $$;
create trigger holidays_before before insert on public.holidays
for each row execute function public.holidays_before();

create function public.holidays_after() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  r public.holidays := coalesce(new, old);
begin
  perform public.add_history(format('%s holiday "%s" %s',
    case when tg_op = 'INSERT' then 'Added' else 'Removed' end, r.name,
    r.start_date || case when r.end_date > r.start_date then ' to ' || r.end_date else '' end));
  return null;
end $$;
create trigger holidays_after after insert or delete on public.holidays
for each row execute function public.holidays_after();
create trigger holidays_rev after insert or update or delete on public.holidays
for each statement execute function public.bump_rev();

create function public.bell_pause_before() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.paused <> new.paused then
    perform public.add_history(case when new.paused then 'Paused all bells' else 'Resumed the bells' end);
  end if;
  new.updated_by := public.actor_name();
  new.updated_at := now();
  return new;
end $$;
create trigger bell_pause_before before update on public.bell_pause
for each row execute function public.bell_pause_before();
create trigger bell_pause_rev after update on public.bell_pause
for each statement execute function public.bump_rev();

alter table public.holidays enable row level security;
alter table public.bell_pause enable row level security;
create policy "users read holidays" on public.holidays
  for select to authenticated using (public.is_active_user());
create policy "managers add holidays" on public.holidays
  for insert to authenticated with check (public.can_manage_bells());
create policy "managers delete holidays" on public.holidays
  for delete to authenticated using (public.can_manage_bells());
create policy "users read pause" on public.bell_pause
  for select to authenticated using (public.is_active_user());
create policy "managers change pause" on public.bell_pause
  for update to authenticated using (public.can_manage_bells()) with check (public.can_manage_bells());
grant select, insert, delete on public.holidays to authenticated;
grant select, update on public.bell_pause to authenticated;
alter publication supabase_realtime add table public.holidays, public.bell_pause;

-- ---------------------------------------------------------------------------------------
-- The approved version keeps ringing while a change waits
-- ---------------------------------------------------------------------------------------
-- {h, m, d, dur, c, lb, by, at}, or null when nothing else is ringing. Set by the trigger only.
alter table public.alarms add column live jsonb;

create function public.alarm_version(a public.alarms) returns jsonb
language sql stable set search_path = public as $$
  select jsonb_build_object('h', a.hour, 'm', a.minute, 'd', a.days, 'dur', a.duration,
                            'c', a.chime, 'lb', a.label, 'by', a.reviewed_by, 'at', a.reviewed_at)
$$;
revoke all on function public.alarm_version(public.alarms) from public, anon, authenticated;

create or replace function public.alarms_before() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  free_slot smallint;
  clash record;
  base jsonb;
  reviewing boolean := coalesce(current_setting('chronos.review', true), '') = 'on';
begin
  -- One writer at a time, so the slot pick and duplicate check below can't race.
  perform pg_advisory_xact_lock(hashtext('chronos_alarms'));

  -- Approval status is decided here; whatever a client sends for it is ignored.
  if reviewing and tg_op = 'UPDATE' and public.can_approve() then
    -- review_alarm() sets status/reviewed_*. Approving replaces the old version; rejecting a
    -- change keeps it; rejecting an approved alarm stops it.
    new.live := case when new.status = 'approved' or old.status = 'approved' then null
                     else old.live end;
  elsif tg_op = 'INSERT'
     or row(old.hour, old.minute, old.days, old.duration, old.chime, old.label)
        is distinct from row(new.hour, new.minute, new.days, new.duration, new.chime, new.label) then
    if tg_op = 'UPDATE' then
      base := case when old.status = 'approved' then public.alarm_version(old) else old.live end;
    end if;
    new.live := null;
    new.review_note := '';
    if public.can_approve() then
      new.status := 'approved';
      new.reviewed_by := public.actor_name();
      new.reviewed_at := now();
    elsif base is not null
          and base - 'by' - 'at' = public.alarm_version(new) - 'by' - 'at' then
      -- Changed back to what was already approved.
      new.status := 'approved';
      new.reviewed_by := coalesce(base ->> 'by', '');
      new.reviewed_at := (base ->> 'at')::timestamptz;
    else
      new.status := 'pending';
      new.reviewed_by := '';
      new.reviewed_at := null;
      new.live := base;
    end if;
  else
    -- Only switched on/off (or nothing changed): the approval stays as it was.
    new.status := old.status;
    new.reviewed_by := old.reviewed_by;
    new.reviewed_at := old.reviewed_at;
    new.review_note := old.review_note;
    new.live := old.live;
  end if;

  -- Same schedule = same time on at least one shared day (whether on or off, approved or
  -- waiting), including approved versions still ringing while their change waits. Declined so
  -- two alarms never ring over each other. Rejected versions don't count.
  if new.status <> 'rejected' then
    select v.label, v.days into clash
    from public.alarms a
    cross join lateral (
      select a.label, a.hour, a.minute, a.days where a.status <> 'rejected'
      union all
      select a.live ->> 'lb', (a.live ->> 'h')::smallint, (a.live ->> 'm')::smallint,
             (a.live ->> 'd')::smallint where a.live is not null
    ) v
    where v.hour = new.hour and v.minute = new.minute
      and (v.days & new.days) <> 0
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

-- ---------------------------------------------------------------------------------------
-- device_sync(): as before, plus
--   now      server time in ms (every reply)
--   paused, hol  [[start, end], ...] as yyyymmdd, sent with the schedule
--   alarms   an alarm with a waiting or rejected change is sent as its approved version, which
--            keeps ringing ('chg': true)
--   p_alarms 't': true = only switched on/off on the panel
-- ---------------------------------------------------------------------------------------
create or replace function public.device_sync(p_device_id text, p_key text, p_rev bigint,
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
    if coalesce((a ->> 't')::boolean, false) then
      update public.alarms set enabled = (a ->> 'e')::boolean where slot = (a ->> 's')::smallint;
    elsif (a ->> 'u')::boolean then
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
    'now', (extract(epoch from clock_timestamp()) * 1000)::bigint,
    'settings', (select jsonb_build_object('rev', (extract(epoch from updated_at) * 1000)::bigint,
                                           'tz', tz_minutes, 'h12', use_12h,
                                           'br', brightness, 'vol', volume)
                 from public.device_settings where id = 1),
    'cmds', cmds);

  -- Also resend the schedule after a rejected panel edit, so the clock drops its local copy.
  if cur_rev is distinct from p_rev or rejected then
    result := result
      || jsonb_build_object('lab', (select lab_name from public.device_settings where id = 1))
      || jsonb_build_object(
           'paused', (select paused from public.bell_pause where id = 1),
           'hol', coalesce((
             select jsonb_agg(jsonb_build_array(to_char(h.start_date, 'YYYYMMDD')::int,
                                                to_char(h.end_date, 'YYYYMMDD')::int)
                              order by h.start_date)
             from public.holidays h where h.end_date >= current_date - 1), '[]'::jsonb))
      || jsonb_build_object('alarms', coalesce((
           select jsonb_agg(jsonb_build_object('s', slot, 'e', enabled,
                    'h', coalesce((v ->> 'h')::int, hour), 'm', coalesce((v ->> 'm')::int, minute),
                    'd', coalesce((v ->> 'd')::int, days),
                    'dur', coalesce((v ->> 'dur')::int, duration),
                    'c', coalesce((v ->> 'c')::int, chime), 'lb', coalesce(v ->> 'lb', label),
                    'by', left(updated_by, 16), 'ap', status = 'approved' or v is not null,
                    'chg', v is not null) order by slot)
           from (select al.*, al.live as v from public.alarms al) x
           where status <> 'rejected' or v is not null), '[]'::jsonb));
  end if;
  return result;
end $$;

-- Make clocks fetch the schedule again, now with holidays.
update public.sync_state set rev = rev + 1 where id = 1;
