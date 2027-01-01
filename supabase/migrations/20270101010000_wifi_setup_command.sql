-- "Change clock Wi-Fi" in the app: asks an online clock to open its setup network. The new
-- Wi-Fi password goes from the phone straight to the clock and is never stored here.
alter table public.device_commands drop constraint device_commands_command_check;
alter table public.device_commands add constraint device_commands_command_check
  check (command in ('beep', 'settime', 'wifisetup'));

create or replace function public.commands_before() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.created_by := public.actor_name();
  perform public.add_history(case new.command
    when 'beep' then 'Tested the speaker'
    when 'wifisetup' then 'Opened Wi-Fi setup on the clock'
    else format('Set the clock to %s', new.args ->> 'local') end);
  return new;
end $$;
