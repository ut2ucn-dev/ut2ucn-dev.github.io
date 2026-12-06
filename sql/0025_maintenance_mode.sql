-- Stage 25: «Система на обслуговуванні».
--
-- A superadmin switches maintenance mode on and off (Адміністрування).
-- While it is on:
--   * the site and the apps show a banner over the CRM to everyone but
--     superadmins, and nothing can be used there;
--   * the database itself refuses every change from anyone but a
--     superadmin, so nothing can be entered even from an app that wasn't
--     updated or a page left open. Reading is not blocked.
-- The parents' portal is not affected (it only reads; logging in there
-- keeps working).
-- Changes made without a signed-in user (Supabase SQL Editor, the
-- database's own triggers on sign-up) are not blocked either.
--
-- Run once in Supabase → SQL Editor, after 0001-0024. One transaction.

begin;

alter table public.studio_settings
  add column if not exists maintenance_mode boolean not null default false,
  add column if not exists maintenance_message text,
  add column if not exists maintenance_since timestamptz,
  add column if not exists maintenance_by uuid;

-- Everyone signed in may know whether the CRM is in maintenance
-- (studio_settings itself is readable by admins only).
create or replace function public.maintenance_status()
returns table (maintenance_mode boolean, maintenance_message text, maintenance_since timestamptz)
language sql
stable
security definer
set search_path = public
as $function$
  select coalesce(s.maintenance_mode, false), s.maintenance_message, s.maintenance_since
  from public.studio_settings s
  where s.id = true;
$function$;

revoke all on function public.maintenance_status() from public, anon;
grant execute on function public.maintenance_status() to authenticated, service_role;

create or replace function public.set_maintenance_mode(p_on boolean, p_message text default null)
returns void
language plpgsql
security definer
set search_path = public
as $function$
begin
  if not public.is_superadmin() then
    raise exception 'Лише суперадміністратор може вмикати й вимикати режим обслуговування.';
  end if;
  update public.studio_settings
    set maintenance_mode = coalesce(p_on, false),
        maintenance_message = case when coalesce(p_on, false) then nullif(trim(p_message), '') end,
        maintenance_since = case when coalesce(p_on, false) then now() end,
        maintenance_by = case when coalesce(p_on, false) then auth.uid() end,
        updated_at = now(),
        updated_by = auth.uid()
    where id = true;
end;
$function$;

revoke all on function public.set_maintenance_mode(boolean, text) from public, anon;
grant execute on function public.set_maintenance_mode(boolean, text) to authenticated, service_role;

-- The guard: one check per statement on every table the CRM writes to.
create or replace function public.guard_maintenance()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
begin
  if auth.uid() is not null
     and exists (select 1 from public.studio_settings where id = true and maintenance_mode)
     and not public.is_superadmin() then
    raise exception 'Система на обслуговуванні. Зміни тимчасово недоступні — спробуйте пізніше.'
      using errcode = 'P0001', hint = 'maintenance';
  end if;
  return null;
end;
$function$;

do $do$
declare
  t text;
begin
  foreach t in array array[
    'filaments', 'lesson_attendance', 'lessons', 'parent_accounts', 'parent_students', 'printers',
    'profiles', 'rate_cards', 'student_comments', 'students', 'studio_settings', 'subscriptions', 'works'
  ] loop
    execute format('drop trigger if exists trg_guard_maintenance on public.%I', t);
    execute format(
      'create trigger trg_guard_maintenance before insert or update or delete on public.%I
         for each statement execute function public.guard_maintenance()', t);
  end loop;
end
$do$;

commit;

notify pgrst, 'reload schema';
