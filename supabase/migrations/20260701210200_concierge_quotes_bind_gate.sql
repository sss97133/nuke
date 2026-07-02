-- P1 · the darkroom quote + THE BIND GATE (L'Officiel Concierge).
--
-- The one thing this system cannot get wrong: a stale price can be SHOWN, never
-- BOUND. This gate lives at the DATA LAYER — no UI discipline, no edge-function
-- goodwill, no operator habit can move money against a quote unless every line
-- carries a live-confirmed price for the quote's exact dates, exact entity, and
-- the exact amount charged.
--
-- Adversarially reviewed 2026-07-01 (17 confirmed findings folded in). The gate:
--   1. fires on ENTRY into a payable status, AND on any change to dates or
--      line_items while payable (a bound quote is not freely mutable);
--   2. does NOT re-run freshness on payable→payable settlement transitions with
--      unchanged bind-fields (checkout_started → deposit_paid → paid records
--      money that already moved; blocking reality is not integrity);
--   3. verifies the MONEY, not just a pointer: each line's entity, unit rate,
--      currency must match its price observation exactly (price_claim_bindable),
--      amount = unit_rate × quantity, subtotal = Σ amounts,
--      total = subtotal + white_glove_fee, deposit ≤ total;
--   4. refuses money-fact writes (deposit_paid, stripe ids) outside payable
--      statuses — the state machine cannot be skipped by writing its outputs.
--
-- Existing rows (verified 2026-07-01, live DB): two legacy web-v0 test quotes
-- ('draft', 'checkout_started') — both conform to the vocabulary; the gate fires
-- only on future writes. All web-v0 checkout edge functions 404 in prod, so no
-- live writer breaks (verified by probe).

-- 1. The brief lands on the quote row; the need-tree is its decomposition.
alter table public.concierge_quotes
  add column if not exists brief jsonb,
  add column if not exists need_tree jsonb,
  add column if not exists price_status text not null default 'indicative'
    check (price_status in ('indicative', 'bindable', 'mixed', 'on_request'));

-- 2. Status vocabulary — adds 'assembling' (the darkroom state) + terminal states.
alter table public.concierge_quotes
  drop constraint if exists concierge_quotes_status_check;
alter table public.concierge_quotes
  add constraint concierge_quotes_status_check
  check (status in ('draft', 'assembling', 'proposed',
                    'checkout_started', 'deposit_paid', 'paid', 'confirmed',
                    'cancelled', 'expired'));

-- 3. THE GATE. The client never sees these errors; the app keeps them in
--    "confirming exact pricing now" until every line grounds. The exception is
--    a tripwire for broken writers, not UX.
create or replace function public.concierge_quotes_bind_gate()
returns trigger
language plpgsql as $$
declare
  payable constant text[] := array['checkout_started', 'deposit_paid', 'paid', 'confirmed'];
  li jsonb;
  n_lines int;
  sum_amounts numeric := 0;
  li_amount numeric;
  entering_payable boolean;
  bind_fields_changed boolean;
  money_fact_being_set boolean;
begin
  entering_payable := new.status = any (payable)
    and (tg_op = 'INSERT' or not (old.status = any (payable)));

  bind_fields_changed := tg_op = 'UPDATE'
    and (old.arrival_date    is distinct from new.arrival_date
      or old.departure_date  is distinct from new.departure_date
      or old.line_items      is distinct from new.line_items);

  -- 4. Money facts only exist inside the state machine. A writer cannot record
  --    a deposit or attach a Stripe intent while the quote is not payable.
  money_fact_being_set :=
    (tg_op = 'INSERT' and (coalesce(new.deposit_paid, false)
                           or new.stripe_payment_intent_id is not null
                           or new.stripe_checkout_session_id is not null))
    or (tg_op = 'UPDATE' and (
         (coalesce(new.deposit_paid, false) and not coalesce(old.deposit_paid, false))
      or (new.stripe_payment_intent_id is not null
          and new.stripe_payment_intent_id is distinct from old.stripe_payment_intent_id)
      or (new.stripe_checkout_session_id is not null
          and new.stripe_checkout_session_id is distinct from old.stripe_checkout_session_id)));

  if money_fact_being_set and not (new.status = any (payable)) then
    raise exception 'BIND BLOCKED: money facts (deposit/stripe) cannot be recorded on quote % in status %',
      new.id, new.status;
  end if;

  if new.status = any (payable) and (entering_payable or bind_fields_changed) then

    if new.arrival_date is null or new.departure_date is null then
      raise exception 'BIND BLOCKED: quote % has no exact dates — a price is only bindable for exact dates', new.id;
    end if;

    if new.line_items is null or jsonb_typeof(new.line_items) <> 'array' then
      raise exception 'BIND BLOCKED: quote % line_items is not an array', new.id;
    end if;

    n_lines := jsonb_array_length(new.line_items);
    if n_lines = 0 then
      raise exception 'BIND BLOCKED: quote % has no line items', new.id;
    end if;

    for li in select * from jsonb_array_elements(new.line_items) loop
      if coalesce(li ->> 'price_status', '') <> 'bindable' then
        raise exception 'BIND BLOCKED: line "%" is % — a price can be shown while stale, never bound',
          coalesce(li ->> 'title', li ->> 'name', '?'),
          coalesce(li ->> 'price_status', 'unpriced');
      end if;

      -- the money must be self-consistent before it is compared to the claim
      if (li ->> 'entity_id') is null
         or (li ->> 'unit_rate') is null
         or (li ->> 'quantity') is null
         or (li ->> 'amount') is null
         or (li ->> 'currency') is null
         or (li ->> 'price_observation_id') is null then
        raise exception 'BIND BLOCKED: line "%" is missing bind fields (entity_id/unit_rate/quantity/amount/currency/price_observation_id)',
          coalesce(li ->> 'title', li ->> 'name', '?');
      end if;

      li_amount := (li ->> 'amount')::numeric;
      if li_amount <> round((li ->> 'unit_rate')::numeric * (li ->> 'quantity')::numeric, 2) then
        raise exception 'BIND BLOCKED: line "%" amount % ≠ unit_rate × quantity',
          coalesce(li ->> 'title', li ->> 'name', '?'), li_amount;
      end if;

      -- the single bindability predicate: fresh + exact dates + exact entity +
      -- exact rate + exact currency (price_observations migration)
      if not public.price_claim_bindable(
               (li ->> 'price_observation_id')::uuid,
               new.arrival_date, new.departure_date,
               (li ->> 'entity_id')::uuid,
               (li ->> 'unit_rate')::numeric,
               li ->> 'currency') then
        raise exception 'BIND BLOCKED: line "%" has no live-confirmed price for % → % at its charged rate',
          coalesce(li ->> 'title', li ->> 'name', '?'),
          new.arrival_date, new.departure_date;
      end if;

      sum_amounts := sum_amounts + li_amount;
    end loop;

    -- the totals the client is charged must be exactly the sum of bound lines
    if new.subtotal is distinct from sum_amounts then
      raise exception 'BIND BLOCKED: quote % subtotal % ≠ Σ line amounts %', new.id, new.subtotal, sum_amounts;
    end if;
    if new.total is distinct from (sum_amounts + coalesce(new.white_glove_fee, 0)) then
      raise exception 'BIND BLOCKED: quote % total % ≠ subtotal + white-glove fee', new.id, new.total;
    end if;
    if new.deposit_amount is not null and (new.deposit_amount < 0 or new.deposit_amount > new.total) then
      raise exception 'BIND BLOCKED: quote % deposit % outside [0, total]', new.id, new.deposit_amount;
    end if;

    new.price_status := 'bindable';
  end if;

  return new;
end;
$$;

drop trigger if exists concierge_quotes_bind_gate on public.concierge_quotes;
create trigger concierge_quotes_bind_gate
  before insert or update on public.concierge_quotes
  for each row execute function public.concierge_quotes_bind_gate();

comment on trigger concierge_quotes_bind_gate on public.concierge_quotes is
  'Invariant #1: no payable entry, and no date/line mutation while payable, unless every line''s money matches a live price claim for the exact dates and entity (price_claim_bindable) and the totals are arithmetically exact. Money facts (deposit/stripe) are writable only inside payable statuses. Defense-in-depth: this is the layer that holds when everything above it fails.';
