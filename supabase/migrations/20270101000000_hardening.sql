-- Production hardening.

-- New accounts start INACTIVE (no access to anything) until an administrator creates or
-- activates them: the admin-users function activates the accounts it makes. So an account made
-- through a public sign-up gets nothing, even if sign-ups are left enabled.
--
-- Exception: while there is no administrator yet, the first @chronos.local account becomes the
-- administrator. (Using another CHRONOS_EMAIL_DOMAIN? Change the domain here as well.)
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uname text := coalesce(nullif(new.raw_user_meta_data ->> 'username', ''),
                         split_part(new.email, '@', 1));
  first_admin boolean;
begin
  -- One at a time, so two simultaneous sign-ups can't both become the administrator.
  perform pg_advisory_xact_lock(hashtext('chronos_first_admin'));
  first_admin := lower(new.email) like '%@chronos.local'
                 and not exists (select 1 from public.profiles where is_admin);
  insert into public.profiles (id, username, full_name, role, is_admin, active)
  values (new.id, uname, left(coalesce(new.raw_user_meta_data ->> 'full_name', ''), 60),
          case when first_admin then 'Administrator' else 'User' end, first_admin, first_admin);
  return new;
end $$;

-- Only the events the app really sends, so nobody can write made-up history entries.
create or replace function public.log_event(p_action text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_active_user() then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_action is null or p_action not in ('Logged in', 'Logged out', 'Changed own password') then
    raise exception 'unknown event' using errcode = '22023';
  end if;
  perform public.add_history(p_action, 'app');
end $$;
