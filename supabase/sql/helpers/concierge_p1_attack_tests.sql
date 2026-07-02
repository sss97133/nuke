-- P1 attack tests — every confirmed review finding as an executable assertion.
-- PASS = the gate behaves as designed (blocks the attack / allows the legit op).
\set ON_ERROR_STOP on

-- fixtures ──────────────────────────────────────────────────────────────────
insert into public.organizations (id) values
  ('00000000-0000-0000-0000-00000000000a');  -- "Villa Neo"

-- fresh HOLIDAY claim: $360k/wk, covers Dec 20 – Jan 5, live ceiling
insert into public.price_observations
  (id, entity_type, entity_id, season_label, season_start, season_end,
   rate, rate_unit, currency, source, method, observed_at, trust, bindable_until)
values
  ('00000000-0000-0000-0000-0000000000b1', 'villa', '00000000-0000-0000-0000-00000000000a',
   'holiday', '2026-12-18', '2027-01-06', 360000, 'per_week', 'USD',
   'operator:philippe', 'phone_confirm', now(), 'operator_confirmed', now() + interval '72 hours'),
-- fresh SUMMER claim: $120k/wk, summer window only
  ('00000000-0000-0000-0000-0000000000b2', 'villa', '00000000-0000-0000-0000-00000000000a',
   'summer', '2026-06-01', '2026-09-30', 120000, 'per_week', 'USD',
   'operator:philippe', 'phone_confirm', now(), 'operator_confirmed', now() + interval '72 hours');

-- T1 ✅ legit bind: holiday dates, holiday claim, exact money → ALLOWED
insert into public.concierge_quotes
  (id, arrival_date, departure_date, status, line_items, subtotal, white_glove_fee, total)
values
  ('00000000-0000-0000-0000-0000000000c1', '2026-12-20', '2026-12-27', 'checkout_started',
   '[{"title":"Villa Neo — holiday week","price_status":"bindable",
      "entity_id":"00000000-0000-0000-0000-00000000000a",
      "price_observation_id":"00000000-0000-0000-0000-0000000000b1",
      "unit_rate":360000,"quantity":1,"amount":360000,"currency":"USD"}]'::jsonb,
   360000, 5000, 365000);
select 'T1 PASS legit holiday bind allowed' as t;

-- T2 ⛔ the Villa Neo catastrophe: holiday dates, SUMMER claim → BLOCKED
do $$ begin
  insert into public.concierge_quotes
    (arrival_date, departure_date, status, line_items, subtotal, white_glove_fee, total)
  values ('2026-12-20', '2026-12-27', 'checkout_started',
    '[{"title":"Villa Neo","price_status":"bindable",
       "entity_id":"00000000-0000-0000-0000-00000000000a",
       "price_observation_id":"00000000-0000-0000-0000-0000000000b2",
       "unit_rate":120000,"quantity":1,"amount":120000,"currency":"USD"}]'::jsonb,
    120000, 5000, 125000);
  raise exception 'T2 FAIL: summer claim bound at Christmas';
exception when others then
  if sqlerrm like 'BIND BLOCKED%' then raise notice 'T2 PASS: %', sqlerrm;
  else raise; end if;
end $$;

-- T3 ⛔ stale amount, fresh pointer (finding 1/7/11): charge $120k against the
--       fresh $360k holiday claim → BLOCKED (rate mismatch)
do $$ begin
  insert into public.concierge_quotes
    (arrival_date, departure_date, status, line_items, subtotal, white_glove_fee, total)
  values ('2026-12-20', '2026-12-27', 'checkout_started',
    '[{"title":"Villa Neo","price_status":"bindable",
       "entity_id":"00000000-0000-0000-0000-00000000000a",
       "price_observation_id":"00000000-0000-0000-0000-0000000000b1",
       "unit_rate":120000,"quantity":1,"amount":120000,"currency":"USD"}]'::jsonb,
    120000, 5000, 125000);
  raise exception 'T3 FAIL: stale $120k amount bound against fresh $360k claim';
exception when others then
  if sqlerrm like 'BIND BLOCKED%' then raise notice 'T3 PASS: %', sqlerrm;
  else raise; end if;
end $$;

-- T4 ⛔ mutation-while-payable (finding 0/5/13): shift the bound T1 quote to
--       dates outside the claim window, status unchanged → BLOCKED
do $$ begin
  update public.concierge_quotes
     set arrival_date = '2027-03-01', departure_date = '2027-03-08'
   where id = '00000000-0000-0000-0000-0000000000c1';
  raise exception 'T4 FAIL: bound quote re-dated outside window with no re-check';
exception when others then
  if sqlerrm like 'BIND BLOCKED%' then raise notice 'T4 PASS: %', sqlerrm;
  else raise; end if;
end $$;

-- T5 ⛔ money-fact bypass (finding 6): deposit_paid on a draft → BLOCKED
do $$ begin
  update public.concierge_quotes set deposit_paid = true
   where status = 'draft';
  raise exception 'T5 FAIL: deposit recorded on a draft';
exception when others then
  if sqlerrm like 'BIND BLOCKED%' then raise notice 'T5 PASS: %', sqlerrm;
  else raise; end if;
end $$;

-- T6 ✅ settlement records reality (finding 2/12): expire the ceiling, then
--       checkout_started → deposit_paid with unchanged fields → ALLOWED
update public.price_observations set bindable_until = now() - interval '1 minute'
 where id = '00000000-0000-0000-0000-0000000000b1';
update public.concierge_quotes
   set status = 'deposit_paid', deposit_paid = true, deposit_amount = 100000,
       stripe_payment_intent_id = 'pi_test'
 where id = '00000000-0000-0000-0000-0000000000c1';
select 'T6 PASS settlement after ceiling expiry allowed (fields unchanged)' as t;

-- T7 ⛔ but a line swap during settlement re-fires the (now stale) check → BLOCKED
do $$ begin
  update public.concierge_quotes
     set line_items = jsonb_set(line_items, '{0,amount}', '359999'),
         subtotal = 359999, total = 364999
   where id = '00000000-0000-0000-0000-0000000000c1';
  raise exception 'T7 FAIL: line mutation on settled quote skipped re-validation';
exception when others then
  if sqlerrm like 'BIND BLOCKED%' then raise notice 'T7 PASS: %', sqlerrm;
  else raise; end if;
end $$;

-- T8 ⛔ flat-scalar-in-disguise (finding 9): year-wide BINDABLE window → CHECK violation
do $$ begin
  insert into public.price_observations
    (entity_type, entity_id, season_start, season_end, rate, source, method,
     observed_at, bindable_until)
  values ('villa', '00000000-0000-0000-0000-00000000000a',
          '2026-01-01', '2026-12-31', 120000, 'scraper', 'live_scrape',
          now(), now() + interval '72 hours');
  raise exception 'T8 FAIL: year-wide bindable window accepted';
exception when check_violation then
  raise notice 'T8 PASS: wide bindable window rejected';
end $$;

-- T9 ✅ same wide window as INDICATIVE (no ceiling) → ALLOWED (shown, never bound)
insert into public.price_observations
  (entity_type, entity_id, season_start, season_end, rate, source, method, observed_at)
values ('villa', '00000000-0000-0000-0000-00000000000a',
        '2026-01-01', '2026-12-31', 120000, 'scraper', 'live_scrape', now());
select 'T9 PASS wide indicative claim accepted' as t;

-- T10 ⛔ forged totals (finding B): amounts right, subtotal wrong → BLOCKED
do $$ begin
  insert into public.concierge_quotes
    (arrival_date, departure_date, status, line_items, subtotal, white_glove_fee, total)
  values ('2026-06-10', '2026-06-17', 'checkout_started',
    '[{"title":"Villa Neo — summer","price_status":"bindable",
       "entity_id":"00000000-0000-0000-0000-00000000000a",
       "price_observation_id":"00000000-0000-0000-0000-0000000000b2",
       "unit_rate":120000,"quantity":1,"amount":120000,"currency":"USD"}]'::jsonb,
    90000, 5000, 95000);
  raise exception 'T10 FAIL: forged subtotal accepted';
exception when others then
  if sqlerrm like 'BIND BLOCKED%' then raise notice 'T10 PASS: %', sqlerrm;
  else raise; end if;
end $$;

-- T11 ✅ enum values landed on user_observation_kind
select 'T11 PASS enum: ' || string_agg(e.enumlabel, ',') as t
from pg_enum e join pg_type t on t.oid = e.enumtypid
where t.typname = 'user_observation_kind'
  and e.enumlabel in ('service_price','availability','capacity')
having count(*) = 3;

-- T12 ✅ dependency_rules: global-rule dedup via nulls-not-distinct
insert into public.dependency_rules (trigger_need, implies_need) values ('villa_stay','housekeeping');
do $$ begin
  insert into public.dependency_rules (trigger_need, implies_need) values ('villa_stay','housekeeping');
  raise exception 'T12 FAIL: duplicate global rule accepted';
exception when unique_violation then
  raise notice 'T12 PASS: duplicate global rule rejected';
end $$;

select 'ALL ATTACK TESTS COMPLETED' as done;
