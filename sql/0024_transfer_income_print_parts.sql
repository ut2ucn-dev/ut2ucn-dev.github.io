-- Stage 24:
--   1. A subscription follows the child: the lessons left on it can be
--      moved to another course/group (transfer_subscription), with or
--      without an extra payment when the new price per lesson is higher.
--   2. Money is counted when it is received: a subscription brings its
--      whole price on the day it is bought, a lesson taken from it brings
--      nothing more. (Before, every lesson taken from a subscription was
--      counted as money received that day.)
--   3. Cash and card are counted separately (studio_report_summary);
--      lessons paid with a certificate are shown apart: that money came
--      in when the certificate was sold.
--   4. Print data: up to 10 printers per model, each with up to 10
--      filaments (a model printed in parts and assembled).
--
-- Compatible with the apps already installed: they keep working; an old
-- app editing a model's print data replaces its parts with the single
-- printer/filament it knows.
--
-- Run once in Supabase → SQL Editor, after 0001-0023. One transaction.

begin;

-- ---------------------------------------------------------------------
-- 1. Subscription transfer
-- ---------------------------------------------------------------------

alter table public.subscriptions drop constraint if exists subscriptions_status_check;
alter table public.subscriptions add constraint subscriptions_status_check
  check (status = any (array['active', 'completed', 'cancelled', 'transferred']));

alter table public.subscriptions
  add column if not exists transferred_from uuid references public.subscriptions(id) on delete set null,
  add column if not exists surcharge_amount numeric not null default 0,
  add column if not exists surcharge_method text;
alter table public.subscriptions drop constraint if exists subscriptions_surcharge_check;
alter table public.subscriptions add constraint subscriptions_surcharge_check
  check (surcharge_amount >= 0 and (surcharge_method is null or surcharge_method in ('card', 'cash')));

comment on column public.subscriptions.transferred_from is
  'Set on a subscription made by transfer_subscription(): the one whose remaining lessons it carries. Its price is not new money; surcharge_amount is.';

-- Moves the lessons left on a subscription to another course (another
-- group/format of the child). The old subscription is closed as
-- "transferred"; a new one on p_course carries the same lessons at the
-- same value per lesson, plus p_surcharge if the parents paid extra
-- because the new course costs more. Usable from p_date.
create or replace function public.transfer_subscription(
  p_subscription_id uuid,
  p_course text,
  p_surcharge numeric default 0,
  p_surcharge_method text default null,
  p_date date default null
) returns public.subscriptions
language plpgsql
as $function$
declare
  v_old public.subscriptions;
  v_new public.subscriptions;
  v_surcharge numeric := round(coalesce(p_surcharge, 0), 2);
  v_per_lesson numeric;
begin
  if not public.is_admin() then
    raise exception 'Лише адміністратор може переносити абонементи.';
  end if;
  if coalesce(trim(p_course), '') = '' then
    raise exception 'Оберіть курс, на який переносите абонемент.';
  end if;
  if v_surcharge < 0 then
    raise exception 'Доплата не може бути від''ємною.';
  end if;
  if v_surcharge > 0 and (p_surcharge_method is null or p_surcharge_method not in ('card', 'cash')) then
    raise exception 'Вкажіть, як внесено доплату: картка чи готівка.';
  end if;

  select * into v_old from public.subscriptions where id = p_subscription_id for update;
  if not found then
    raise exception 'Абонемент не знайдено.';
  end if;
  if v_old.status <> 'active' or v_old.remaining_lessons <= 0 then
    raise exception 'Переносити можна лише активний абонемент, у якому лишилися заняття.';
  end if;

  v_per_lesson := case when v_old.total_lessons > 0 then v_old.total_price / v_old.total_lessons else 0 end;

  update public.subscriptions
    set remaining_lessons = 0, status = 'transferred'
    where id = v_old.id;

  insert into public.subscriptions (
    student_id, course, total_lessons, remaining_lessons, status, total_price,
    purchased_by, purchased_at, payment_method,
    transferred_from, surcharge_amount, surcharge_method
  ) values (
    v_old.student_id, trim(p_course), v_old.remaining_lessons, v_old.remaining_lessons, 'active',
    round(v_per_lesson * v_old.remaining_lessons + v_surcharge, 2),
    auth.uid(), coalesce(p_date, current_date)::timestamp at time zone 'UTC', v_old.payment_method,
    v_old.id, v_surcharge, case when v_surcharge > 0 then p_surcharge_method end
  )
  returning * into v_new;

  return v_new;
end;
$function$;

revoke all on function public.transfer_subscription(uuid, text, numeric, text, date) from public, anon;
grant execute on function public.transfer_subscription(uuid, text, numeric, text, date) to authenticated, service_role;

-- ---------------------------------------------------------------------
-- 2-3. Money received, by method
-- ---------------------------------------------------------------------
-- report_paid is now the list of money received (it keeps its columns, so
-- the installed apps show the right list; "kind" says what it was):
--   lesson       — a lesson (or ВПП) paid by card or cash, on the lesson's date
--   subscription — a subscription bought, whole price, on the purchase date
--   surcharge    — extra paid when a subscription moved to a dearer course
-- payment_method is null when nobody recorded how a subscription was paid.

create or replace view public.report_paid as
  select la.id, la.lesson_id, la.student_id, la.owner_id, la.payment_method, la.amount, la.marked_at,
         l.date as lesson_date, l.course, l.theme, s.name as student_name,
         'lesson'::text as kind, null::uuid as subscription_id
    from public.lesson_attendance la
    join public.lessons l on l.id = la.lesson_id
    join public.students s on s.id = la.student_id
    where la.status in ('present', 'excused') and la.payment_method in ('card', 'cash')
      and public.is_superadmin()
  union all
  select sub.id, null::uuid, sub.student_id, sub.purchased_by, sub.payment_method, sub.total_price, sub.purchased_at,
         (sub.purchased_at at time zone 'UTC')::date, sub.course,
         'Абонемент, ' || sub.total_lessons || ' зан.', s.name,
         'subscription', sub.id
    from public.subscriptions sub
    join public.students s on s.id = sub.student_id
    where sub.transferred_from is null and sub.status <> 'cancelled' and sub.total_price > 0
      and public.is_superadmin()
  union all
  select sub.id, null::uuid, sub.student_id, sub.purchased_by, sub.surcharge_method, sub.surcharge_amount, sub.purchased_at,
         (sub.purchased_at at time zone 'UTC')::date, sub.course,
         'Доплата при перенесенні абонемента', s.name,
         'surcharge', sub.id
    from public.subscriptions sub
    join public.students s on s.id = sub.student_id
    where sub.transferred_from is not null and sub.surcharge_amount > 0 and sub.status <> 'cancelled'
      and public.is_superadmin();

-- Lessons paid with a certificate: not money received in the period.
create or replace view public.report_certificates as
  select la.id, la.lesson_id, la.student_id, la.owner_id, la.amount, la.marked_at,
         l.date as lesson_date, l.course, l.theme, s.name as student_name
    from public.lesson_attendance la
    join public.lessons l on l.id = la.lesson_id
    join public.students s on s.id = la.student_id
    where la.status in ('present', 'excused') and la.payment_method = 'certificate'
      and public.is_superadmin();

-- Lessons taken from subscriptions: no new money, shown for information.
create or replace view public.report_subscription_used as
  select la.id, la.lesson_id, la.student_id, la.owner_id, la.amount, la.subscription_id, la.marked_at,
         l.date as lesson_date, l.course, l.theme, s.name as student_name
    from public.lesson_attendance la
    join public.lessons l on l.id = la.lesson_id
    join public.students s on s.id = la.student_id
    where la.status = 'present' and la.payment_method = 'subscription'
      and public.is_superadmin();

grant select on public.report_certificates, public.report_subscription_used to authenticated, service_role;
revoke all on public.report_certificates, public.report_subscription_used from anon;

-- The summary keeps its old columns (paid_* is now money received) and
-- adds the split by method, certificates and subscription lessons.
drop function if exists public.studio_report_summary(date, date);
create function public.studio_report_summary(p_from date, p_to date)
returns table (
  paid_total numeric, paid_count integer,
  debt_total numeric, debt_count integer,
  unused_subscription_lessons integer, unused_subscription_count integer,
  unused_excused_total numeric, unused_excused_count integer,
  income_cash numeric, income_card numeric, income_unknown numeric,
  income_lessons numeric, income_subscriptions numeric, income_surcharges numeric,
  certificate_total numeric, certificate_count integer,
  subscription_used_total numeric, subscription_used_count integer
)
language plpgsql
stable
as $function$
begin
  paid_total := 0; paid_count := 0; debt_total := 0; debt_count := 0;
  unused_subscription_lessons := 0; unused_subscription_count := 0;
  unused_excused_total := 0; unused_excused_count := 0;
  income_cash := 0; income_card := 0; income_unknown := 0;
  income_lessons := 0; income_subscriptions := 0; income_surcharges := 0;
  certificate_total := 0; certificate_count := 0;
  subscription_used_total := 0; subscription_used_count := 0;
  if not public.is_superadmin() then
    return next;
    return;
  end if;

  select coalesce(sum(p.amount), 0), count(*),
         coalesce(sum(p.amount) filter (where p.payment_method = 'cash'), 0),
         coalesce(sum(p.amount) filter (where p.payment_method = 'card'), 0),
         coalesce(sum(p.amount) filter (where p.payment_method is null), 0),
         coalesce(sum(p.amount) filter (where p.kind = 'lesson'), 0),
         coalesce(sum(p.amount) filter (where p.kind = 'subscription'), 0),
         coalesce(sum(p.amount) filter (where p.kind = 'surcharge'), 0)
    into paid_total, paid_count, income_cash, income_card, income_unknown,
         income_lessons, income_subscriptions, income_surcharges
    from public.report_paid p
    where p.lesson_date between p_from and p_to;

  select coalesce(sum(d.price_amount), 0), count(*)
    into debt_total, debt_count
    from public.report_debt d
    where d.lesson_date between p_from and p_to;

  select coalesce(sum(u.remaining_lessons), 0), count(*)
    into unused_subscription_lessons, unused_subscription_count
    from public.report_unused_subscriptions u;

  select coalesce(sum(e.amount), 0), count(*)
    into unused_excused_total, unused_excused_count
    from public.report_unused_excused e;

  select coalesce(sum(c.amount), 0), count(*)
    into certificate_total, certificate_count
    from public.report_certificates c
    where c.lesson_date between p_from and p_to;

  select coalesce(sum(u.amount), 0), count(*)
    into subscription_used_total, subscription_used_count
    from public.report_subscription_used u
    where u.lesson_date between p_from and p_to;

  return next;
end;
$function$;

grant execute on function public.studio_report_summary(date, date) to authenticated, service_role;

-- ---------------------------------------------------------------------
-- 4. Print data in parts
-- ---------------------------------------------------------------------
-- works.print_parts: [{"printer_id": uuid|null, "minutes": n,
--                      "filaments": [{"filament_id": uuid|null, "weight_g": n}, ...]}, ...]
-- Up to 10 parts, up to 10 filaments each. The old columns stay as a
-- summary (total weight, total time, first printer, first filament), so
-- lists and the installed apps keep showing them.

alter table public.works add column if not exists print_parts jsonb;
alter table public.works drop constraint if exists works_print_parts_check;
alter table public.works add constraint works_print_parts_check
  check (print_parts is null or (jsonb_typeof(print_parts) = 'array' and jsonb_array_length(print_parts) between 1 and 10));

alter table public.work_costs add column if not exists items jsonb;

create or replace function public.works_sync_print_parts()
returns trigger
language plpgsql
as $function$
declare
  v_part jsonb;
  v_fil jsonb;
  v_weight numeric := 0;
  v_minutes numeric := 0;
begin
  if new.print_parts is not null
     and (tg_op = 'INSERT' or new.print_parts is distinct from old.print_parts) then
    if jsonb_typeof(new.print_parts) <> 'array' or jsonb_array_length(new.print_parts) not between 1 and 10 then
      raise exception 'Можна вказати від 1 до 10 принтерів.';
    end if;
    for v_part in select * from jsonb_array_elements(new.print_parts) loop
      if jsonb_typeof(v_part -> 'filaments') <> 'array' or jsonb_array_length(v_part -> 'filaments') not between 1 and 10 then
        raise exception 'Для кожного принтера вкажіть від 1 до 10 пластиків.';
      end if;
      if coalesce((v_part ->> 'minutes')::numeric, 0) < 0 then
        raise exception 'Час друку не може бути від''ємним.';
      end if;
      v_minutes := v_minutes + coalesce((v_part ->> 'minutes')::numeric, 0);
      for v_fil in select * from jsonb_array_elements(v_part -> 'filaments') loop
        if coalesce((v_fil ->> 'weight_g')::numeric, 0) < 0 then
          raise exception 'Вага не може бути від''ємною.';
        end if;
        v_weight := v_weight + coalesce((v_fil ->> 'weight_g')::numeric, 0);
      end loop;
    end loop;
    new.weight_g := v_weight;
    new.print_minutes := v_minutes;
    new.printer_id := nullif(new.print_parts -> 0 ->> 'printer_id', '')::uuid;
    new.filament_id := nullif(new.print_parts -> 0 -> 'filaments' -> 0 ->> 'filament_id', '')::uuid;
  elsif tg_op = 'UPDATE' and new.print_parts is not null
     and new.print_parts is not distinct from old.print_parts
     and (new.weight_g is distinct from old.weight_g
          or new.print_minutes is distinct from old.print_minutes
          or new.printer_id is distinct from old.printer_id
          or new.filament_id is distinct from old.filament_id) then
    -- An app that only knows one printer/filament changed the summary:
    -- its single part replaces the parts.
    new.print_parts := null;
  end if;
  return new;
end;
$function$;

drop trigger if exists trg_works_sync_print_parts on public.works;
create trigger trg_works_sync_print_parts
  before insert or update on public.works
  for each row execute function public.works_sync_print_parts();

create or replace function public.compute_work_cost()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_parts jsonb;
  v_part jsonb;
  v_fil jsonb;
  v_printer record;
  v_price numeric;
  v_tariff numeric;
  v_waste numeric;
  v_hours numeric;
  v_weight numeric;
  v_part_material numeric;
  v_part_electricity numeric;
  v_part_depreciation numeric;
  v_material numeric := 0;
  v_electricity numeric := 0;
  v_depreciation numeric := 0;
  v_fils jsonb;
  v_items jsonb := '[]'::jsonb;
  v_first boolean := true;
  v_first_fil boolean := true;
  v_first_price numeric;
  v_first_power numeric;
  v_first_dep numeric;
begin
  if tg_op = 'UPDATE'
     and new.weight_g is not distinct from old.weight_g
     and new.print_minutes is not distinct from old.print_minutes
     and new.printer_id is not distinct from old.printer_id
     and new.filament_id is not distinct from old.filament_id
     and new.print_parts is not distinct from old.print_parts then
    return new;
  end if;

  if new.weight_g is null and new.print_minutes is null and new.print_parts is null then
    delete from public.work_costs where work_id = new.id;
    return new;
  end if;

  select electricity_tariff, filament_waste_percent into v_tariff, v_waste from public.studio_settings limit 1;
  v_waste := coalesce(v_waste, 0);

  -- One printer + one filament (old data, old apps) is a single part.
  v_parts := coalesce(new.print_parts, jsonb_build_array(jsonb_build_object(
    'printer_id', new.printer_id, 'minutes', new.print_minutes,
    'filaments', jsonb_build_array(jsonb_build_object('filament_id', new.filament_id, 'weight_g', new.weight_g)))));

  for v_part in select * from jsonb_array_elements(v_parts) loop
    select power_watts, depreciation_per_hour into v_printer
      from public.printers where id = nullif(v_part ->> 'printer_id', '')::uuid;
    if v_first then
      v_first := false;
      v_first_power := v_printer.power_watts;
      v_first_dep := v_printer.depreciation_per_hour;
    end if;
    v_hours := coalesce((v_part ->> 'minutes')::numeric, 0) / 60.0;
    v_part_electricity := round(v_hours * coalesce(v_printer.power_watts, 0) / 1000.0 * coalesce(v_tariff, 0), 2);
    v_part_depreciation := round(v_hours * coalesce(v_printer.depreciation_per_hour, 0), 2);
    v_part_material := 0;
    v_fils := '[]'::jsonb;
    for v_fil in select * from jsonb_array_elements(coalesce(v_part -> 'filaments', '[]'::jsonb)) loop
      select price_per_kg into v_price from public.filaments where id = nullif(v_fil ->> 'filament_id', '')::uuid;
      if v_first_fil then
        v_first_fil := false;
        v_first_price := v_price;
      end if;
      v_weight := coalesce((v_fil ->> 'weight_g')::numeric, 0);
      v_fils := v_fils || jsonb_build_object(
        'filament_id', v_fil -> 'filament_id', 'weight_g', v_weight,
        'material_cost', round(v_weight * (1 + v_waste / 100.0) * coalesce(v_price, 0) / 1000.0, 2));
      v_part_material := v_part_material + round(v_weight * (1 + v_waste / 100.0) * coalesce(v_price, 0) / 1000.0, 2);
    end loop;
    v_items := v_items || jsonb_build_object(
      'printer_id', v_part -> 'printer_id', 'minutes', coalesce((v_part ->> 'minutes')::numeric, 0),
      'electricity_cost', v_part_electricity, 'depreciation_cost', v_part_depreciation,
      'material_cost', v_part_material, 'filaments', v_fils);
    v_material := v_material + v_part_material;
    v_electricity := v_electricity + v_part_electricity;
    v_depreciation := v_depreciation + v_part_depreciation;
  end loop;

  insert into public.work_costs (
    work_id, weight_g, waste_percent, price_per_kg, print_minutes, power_watts, electricity_tariff,
    depreciation_per_hour, material_cost, electricity_cost, depreciation_cost, total_cost, computed_at, items
  ) values (
    new.id, new.weight_g, v_waste, v_first_price, new.print_minutes, v_first_power, v_tariff,
    v_first_dep, v_material, v_electricity, v_depreciation,
    v_material + v_electricity + v_depreciation, now(), v_items
  )
  on conflict (work_id) do update set
    weight_g = excluded.weight_g,
    waste_percent = excluded.waste_percent,
    price_per_kg = excluded.price_per_kg,
    print_minutes = excluded.print_minutes,
    power_watts = excluded.power_watts,
    electricity_tariff = excluded.electricity_tariff,
    depreciation_per_hour = excluded.depreciation_per_hour,
    material_cost = excluded.material_cost,
    electricity_cost = excluded.electricity_cost,
    depreciation_cost = excluded.depreciation_cost,
    total_cost = excluded.total_cost,
    computed_at = excluded.computed_at,
    items = excluded.items;

  return new;
end;
$function$;

drop trigger if exists trg_compute_work_cost on public.works;
create trigger trg_compute_work_cost
  after insert or update of weight_g, print_minutes, printer_id, filament_id, print_parts on public.works
  for each row execute function public.compute_work_cost();

-- The models report gets the parts and the per-part costs.
create or replace view public.report_print_costs as
  select w.id as work_id, w.lesson_id, w.student_id, w.owner_id,
         coalesce((w.printed_at at time zone 'Europe/Kyiv')::date, l.date) as print_date,
         l.date as lesson_date, l.course, l.theme, s.name as student_name,
         w.weight_g, w.print_minutes, w.printer_id, w.filament_id,
         p.name as printer_name, f.material as filament_material, f.color as filament_color,
         wc.material_cost, wc.electricity_cost, wc.depreciation_cost, wc.total_cost,
         w.print_parts, wc.items as cost_items
    from public.works w
    join public.lessons l on l.id = w.lesson_id
    left join public.students s on s.id = w.student_id
    left join public.printers p on p.id = w.printer_id
    left join public.filaments f on f.id = w.filament_id
    left join public.work_costs wc on wc.work_id = w.id
    where w.printed and public.is_admin();

-- Existing models: fill in the per-part costs from what is already
-- computed (one printer, one filament); nothing else changes.
update public.work_costs wc set items = jsonb_build_array(jsonb_build_object(
    'printer_id', w.printer_id, 'minutes', coalesce(w.print_minutes, 0),
    'electricity_cost', wc.electricity_cost, 'depreciation_cost', wc.depreciation_cost,
    'material_cost', wc.material_cost,
    'filaments', jsonb_build_array(jsonb_build_object('filament_id', w.filament_id, 'weight_g', coalesce(w.weight_g, 0), 'material_cost', wc.material_cost))))
  from public.works w
  where w.id = wc.work_id and wc.items is null;

commit;

notify pgrst, 'reload schema';
