-- P1 · PRICE INTEGRITY organ — the seasonal price model (L'Officiel Concierge).
--
-- Invariant #1 (FABLE_HANDOFF §2): a price may be SHOWN while stale; it may NEVER
-- be BOUND while stale. Many rows per entity — one per season window × observation.
-- The only bindable claim is a non-superseded row inside its bind ceiling whose
-- window covers the exact requested dates, for the exact entity, at the exact rate
-- and currency the client is being charged (price_claim_bindable — the single
-- definition of "bindable" in the system).
--
-- Case law (Villa Neo): properties stores a flat $120k/wk, but the live source is
-- seasonal — $120k summer / $185k high / $210k regatta / $360k holidays. A flat
-- scalar bound at Christmas is a $240k catastrophe. Fresh Sibarth/Elan pulls land
-- HERE, never as another flat scalar on properties.
--
-- Cross-season stays (e.g. Dec 15 → Jan 5 spanning high + holiday): no single
-- scraped seasonal row covers them, BY DESIGN. They bind via a quote-specific
-- operator observation (method 'operator_quote'/'phone_confirm') whose window is
-- exactly the stay and whose rate is the price the villa agent confirmed — which
-- is the concierge's actual job. Anything less renders "confirming exact pricing."

create table if not exists public.price_observations (
  id uuid primary key default gen_random_uuid(),

  -- what is priced (villas live in properties; services in organizations)
  entity_type text not null
    check (entity_type in ('villa', 'organization', 'service', 'experience')),
  entity_id uuid not null,

  -- the season window the rate is valid FOR. Explicit dates per season-year;
  -- recurrence = new observations each year, never implied by the model.
  season_label text,                 -- 'summer' | 'high' | 'regatta' | 'holiday' | …
  season_start date not null,
  season_end date not null check (season_end >= season_start),

  rate numeric not null check (rate >= 0),
  rate_unit text not null default 'per_week'
    check (rate_unit in ('per_week', 'per_night', 'per_day', 'per_hour', 'flat')),
  currency text not null default 'USD',

  -- source DNA (house grammar, mirrors user_observations)
  source text not null,              -- 'sibarth.com' | 'operator:philippe' | …
  method text not null,              -- 'live_scrape' | 'operator_quote' | 'phone_confirm' | …
  observed_at timestamptz not null,
  trust text not null default 'unverified',
  confidence_score numeric,

  -- THE BIND CEILING. null = indicative-only forever (e.g. a directory price);
  -- otherwise the claim is bindable strictly before this instant.
  bindable_until timestamptz,

  is_superseded boolean not null default false,
  superseded_by uuid references public.price_observations(id),
  structured_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),

  -- A BINDABLE claim may not be the flat-scalar bug in disguise: a year-wide
  -- "season" with a long ceiling would bind Christmas at the summer rate.
  -- Wide windows are welcome as INDICATIVE (bindable_until null) — shown, never bound.
  constraint price_obs_bindable_window_sane
    check (bindable_until is null or (season_end - season_start) <= 185),
  -- "Live-confirmed" means recently confirmed: a bind ceiling cannot be minted
  -- far beyond its own observation.
  constraint price_obs_bindable_ceiling_sane
    check (bindable_until is null or bindable_until <= observed_at + interval '90 days')
);

create index if not exists price_observations_entity_window_idx
  on public.price_observations (entity_id, season_start, season_end)
  where not is_superseded;

create index if not exists price_observations_entity_type_idx
  on public.price_observations (entity_type, entity_id)
  where not is_superseded;

-- Deny-by-default: reads/writes go through the concierge-ground edge function
-- (service role) and ingest-observation. No anon or authenticated policies.
-- Future non-service-role writers must ship their own policies deliberately.
alter table public.price_observations enable row level security;

-- The single bindability predicate — the quote gate and ground() both call THIS.
-- A claim is bindable for a line only if it is fresh AND covers the exact dates
-- AND belongs to the exact entity being sold AND its rate/currency are exactly
-- what the client will be charged per unit. A fresh $360k claim attached to a
-- stale $120k line fails here; so does a claim borrowed from a cheaper entity.
create or replace function public.price_claim_bindable(
  p_observation_id uuid,
  p_start date,
  p_end date,
  p_entity_id uuid,
  p_unit_rate numeric,
  p_currency text
) returns boolean
language sql stable as $$
  select exists (
    select 1
    from public.price_observations o
    where o.id = p_observation_id
      and not o.is_superseded
      and o.bindable_until is not null
      and now() < o.bindable_until
      and o.season_start <= p_start
      and o.season_end >= p_end
      and o.entity_id = p_entity_id
      and o.rate = p_unit_rate
      and o.currency = p_currency
  );
$$;

comment on table public.price_observations is
  'Seasonal price claims with source DNA. Bindable only when non-superseded, inside the bind ceiling, window covering the exact dates, for the exact entity at the exact rate/currency charged (price_claim_bindable). Shown-while-stale is allowed; bound-while-stale is impossible.';
