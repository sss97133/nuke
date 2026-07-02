-- P1 dry-run harness — throwaway PG17 container only. Mirrors the live shapes
-- the migrations touch (verified against prod information_schema 2026-07-01).
\set ON_ERROR_STOP on

-- ── stubs of pre-existing prod objects ─────────────────────────────────────
create table public.organizations (id uuid primary key default gen_random_uuid());

create type public.user_observation_kind as enum (
  'vendor_preference','brand_preference','purchase_cadence');

create table public.concierge_quotes (
  id uuid primary key default gen_random_uuid(),
  guest_name text, guest_email text, guest_phone text,
  request_summary text,
  arrival_date date, departure_date date, guest_count int,
  line_items jsonb default '[]'::jsonb,
  subtotal numeric, white_glove_fee numeric, total numeric,
  deposit_amount numeric, deposit_paid boolean default false,
  status text default 'draft',
  stripe_payment_intent_id text, stripe_checkout_session_id text,
  last_message_at timestamptz, chat_history jsonb default '[]'::jsonb,
  created_at timestamptz default now(), updated_at timestamptz default now()
);

-- the two legacy rows (shapes from live DB: draft w/ 2 lines; checkout_started w/ 0)
insert into public.concierge_quotes (line_items, subtotal, white_glove_fee, total, status)
values ('[{"name":"Villa","type":"villa","unit":"week","price":11100,"quantity":1},
          {"name":"Chef","type":"service","unit":"day","price":0,"quantity":1}]'::jsonb,
        11100, 1665, 12765, 'draft'),
       ('[]'::jsonb, 10, 1.50, 11.50, 'checkout_started');
