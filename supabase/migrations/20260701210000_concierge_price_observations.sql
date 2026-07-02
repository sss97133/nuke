-- P1 · PRICE INTEGRITY organ — the seasonal price model (L'Officiel Concierge).
--
-- Invariant #1 (FABLE_HANDOFF §2): a price may be SHOWN while stale; it may NEVER
-- be BOUND while stale. Many rows per entity — one per season window × observation.
-- The only bindable claim is the freshest non-superseded row whose window covers
-- the exact requested dates AND whose bind ceiling hasn't passed.
--
-- Case law (Villa Neo): properties stores a flat $120k/wk, but the live source is
-- seasonal — $120k summer / $185k high / $210k regatta / $360k holidays. A flat
-- scalar bound at Christmas is a $240k catastrophe. Fresh Sibarth/Elan pulls land
-- HERE, never as another flat scalar on properties.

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
  -- otherwise the claim is bindable strictly before this instant. Quote expiry
  -- and live re-ground at quote time both hang off this column.
  bindable_until timestamptz,

  is_superseded boolean not null default false,
  superseded_by uuid references public.price_observations(id),
  structured_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists price_observations_entity_window_idx
  on public.price_observations (entity_id, season_start, season_end)
  where not is_superseded;

create index if not exists price_observations_entity_type_idx
  on public.price_observations (entity_type, entity_id)
  where not is_superseded;

-- Deny-by-default: reads/writes go through the concierge-ground edge function
-- (service role) and ingest-observation. No anon or authenticated policies.
alter table public.price_observations enable row level security;

-- The single bindability predicate — the quote gate and ground() both call THIS,
-- so there is exactly one definition of "bindable" in the system.
create or replace function public.price_claim_bindable(
  p_observation_id uuid,
  p_start date,
  p_end date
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
  );
$$;

comment on table public.price_observations is
  'Seasonal price claims with source DNA. A price row is bindable only when non-superseded, within its bind ceiling, and its season window covers the exact requested dates (price_claim_bindable). Shown-while-stale is allowed; bound-while-stale is impossible.';
