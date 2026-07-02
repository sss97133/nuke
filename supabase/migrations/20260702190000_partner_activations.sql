-- Partner activations — the inbound offer pipeline (L'Officiel Concierge).
--
-- The reversal (Skylar, 2026-07-02): stop scraping partners — the house sends
-- DEMAND BRIEFS ("we want wellness activations for the holidays"), partners
-- answer through a structured form, and the answer is a partner-asserted offer
-- with a validity window. Self-asserted supply is fresh by construction and
-- carries a responsible party. Nothing enters a client surface until the house
-- approves — the taste gate on inbound supply.
--
-- Lifecycle: submitted → approved (house) → live → expired/declined.
-- On approval the price claim lands in price_observations
-- (method 'partner_submission', bind ceiling = least(window_end, +90d)) —
-- a partner asserting their own price for exact dates IS a live confirmation,
-- so approved activations are bindable through the same single predicate.

-- The BELL — an outbound demand brief. Two cadences, one object:
--   seasonal ("wellness activations for the holidays", respond in days)
--   live     (a qualified client is browsing shopping NOW, respond in minutes)
-- The client is NEVER identified — the brief carries anonymized context only
-- (party size, window, interest). Secret-keeper discipline: partners compete
-- on the demand, not on the person.
create table if not exists public.demand_briefs (
  id uuid primary key default gen_random_uuid(),
  ref text unique not null,                  -- short slug used in form links / pings
  category text not null,
  ask text not null,                         -- what the house wants, in its voice
  context jsonb not null default '{}'::jsonb, -- anonymized: {party_size, window, interests}
  window_start date,
  window_end date,
  respond_by timestamptz,                    -- the fuse; null = standing brief
  cadence text not null default 'seasonal' check (cadence in ('seasonal','live')),
  sent_to jsonb not null default '[]'::jsonb, -- org_ids / channels pinged
  status text not null default 'open' check (status in ('draft','open','closed')),
  created_by uuid,
  created_at timestamptz not null default now()
);

alter table public.demand_briefs enable row level security;

comment on table public.demand_briefs is
  'The bell. A house ask sent to partners — seasonal (days) or live (a qualified client is on the app now; minutes). Anonymized context only; partners answer with partner_activations rows carrying demand_brief_ref.';

create table if not exists public.partner_activations (
  id uuid primary key default gen_random_uuid(),

  -- the partner. May be null at submission (unknown org) — the house resolves
  -- it at approval; approval REQUIRES a resolved org (enforced below).
  org_id uuid references public.organizations(id),
  org_name_submitted text not null,          -- what the partner typed, verbatim
  tenant_org_id uuid references public.organizations(id),   -- null = shared

  category text not null
    check (category in ('dining_nightlife','retail','experience','wellness',
                        'provisioning','transport','home_services','villa','other')),
  title text not null,
  description text,
  media jsonb not null default '[]'::jsonb,  -- partner-hosted image URLs
  capacity text,                             -- as asserted ("up to 12 guests")

  window_start date not null,
  window_end date not null check (window_end >= window_start),
  rate numeric check (rate is null or rate >= 0),
  rate_unit text default 'flat'
    check (rate_unit in ('per_week','per_night','per_day','per_hour','per_person','flat')),
  currency text not null default 'USD',

  contact_name text,
  contact_email text not null,
  contact_phone text,

  status text not null default 'submitted'
    check (status in ('submitted','approved','live','declined','expired')),
  submitted_via text not null default 'partner_form',
  demand_brief_ref text,                     -- which outbound ask this answers
  form_token text,                           -- the per-brief link token (attribution)

  -- the approval stamp; price_observation_id is minted at approval
  approved_by uuid,
  approved_at timestamptz,
  price_observation_id uuid references public.price_observations(id),

  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  -- an activation may not go live without a resolved partner org
  constraint activation_live_requires_org
    check (status not in ('approved','live') or org_id is not null)
);

create index if not exists partner_activations_status_idx
  on public.partner_activations (status, category);
create index if not exists partner_activations_window_idx
  on public.partner_activations (window_start, window_end) where status = 'live';

-- Deny-by-default: the intake edge function (service role) writes; the house
-- approves through the operator surface; clients read only LIVE rows through
-- the organ.
alter table public.partner_activations enable row level security;

comment on table public.partner_activations is
  'Partner-asserted offers answering house demand briefs. submitted → house approval (taste gate + org resolution) → live (price claim minted in price_observations, bindable) → expired. Nothing client-facing before approval.';
