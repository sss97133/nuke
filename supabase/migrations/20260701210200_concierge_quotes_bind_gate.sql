-- P1 · the darkroom quote + THE BIND GATE (L'Officiel Concierge).
--
-- The one thing this system cannot get wrong: a stale price can be SHOWN, never
-- BOUND. This gate lives at the DATA LAYER — no UI discipline, no edge-function
-- goodwill, no operator habit can move a quote into a payable state unless every
-- line item carries a live-confirmed price for the quote's exact dates.
--
-- Existing rows (verified 2026-07-01, live DB): two legacy web-v0 test quotes,
-- statuses 'draft' and 'checkout_started' — both conform to the vocabulary below;
-- the gate fires only on future transitions, so legacy rows are untouched.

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

-- 3. THE GATE. Payable transition requires, per line item:
--      price_status = 'bindable'  AND  price_observation_id → a claim that is
--      non-superseded, inside its bind ceiling, and whose season window covers
--      the quote's exact dates (price_claim_bindable — the single definition).
--    The client never sees this error; the app keeps them in "confirming exact
--    pricing now" until every line grounds. The exception is a tripwire, not UX.
create or replace function public.concierge_quotes_bind_gate()
returns trigger
language plpgsql as $$
declare
  payable constant text[] := array['checkout_started', 'deposit_paid', 'paid', 'confirmed'];
  li jsonb;
begin
  if new.status = any (payable)
     and (tg_op = 'INSERT' or old.status is distinct from new.status) then

    if new.arrival_date is null or new.departure_date is null then
      raise exception 'BIND BLOCKED: quote % has no exact dates — a price is only bindable for exact dates', new.id;
    end if;

    if coalesce(jsonb_array_length(new.line_items), 0) = 0 then
      raise exception 'BIND BLOCKED: quote % has no line items', new.id;
    end if;

    for li in select * from jsonb_array_elements(new.line_items) loop
      if coalesce(li ->> 'price_status', '') <> 'bindable' then
        raise exception 'BIND BLOCKED: line "%" is % — a price can be shown while stale, never bound',
          coalesce(li ->> 'title', li ->> 'name', '?'),
          coalesce(li ->> 'price_status', 'unpriced');
      end if;

      if (li ->> 'price_observation_id') is null
         or not public.price_claim_bindable(
               (li ->> 'price_observation_id')::uuid,
               new.arrival_date, new.departure_date) then
        raise exception 'BIND BLOCKED: line "%" has no live-confirmed price for % → %',
          coalesce(li ->> 'title', li ->> 'name', '?'),
          new.arrival_date, new.departure_date;
      end if;
    end loop;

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
  'Invariant #1: blocks any transition into a payable status unless every line item carries a bindable price claim valid for the quote''s exact dates. Defense-in-depth: this is the layer that holds when everything above it fails.';
