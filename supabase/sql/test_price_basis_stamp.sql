-- Contract for 20261201200000_price_basis_stamp (empty disposable PG17; dependencies stubbed, fixtures synthetic).
-- Asserts: a new sold BaT row is stamped hammer in the same statement; a live unsold row is not; an unknown
-- platform is not stamped 'unknown'; the producer dry run writes nothing; apply stamps and is revertible;
-- a second apply of the same row is a no-op; the migration is idempotent.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
    RAISE EXCEPTION 'Refusing fixtures outside an empty disposable PG17 database';
  END IF;
END $$;
SET statement_timeout = '60s';
SET lock_timeout = '3s';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE TYPE public.price_basis_t AS ENUM ('hammer','gross_incl_premium','net_to_owner','unknown');
CREATE TABLE public.platform_fee_schedule (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  platform text NOT NULL,
  role text NOT NULL,
  published_price_basis public.price_basis_t
);
INSERT INTO public.platform_fee_schedule (platform, role, published_price_basis)
VALUES ('bat','buyer','hammer'), ('mecum','buyer','hammer');
CREATE TABLE public.auction_events (
  id uuid PRIMARY KEY,
  source text,
  outcome text,
  winning_bid numeric,
  auction_end_date timestamptz,
  price_basis public.price_basis_t,
  hammer_price numeric,
  hammer_price_source text,
  hammer_price_confidence text,
  buyer_premium_amount numeric,
  buyer_premium_rate numeric,
  buyer_premium_source text,
  buyer_premium_confidence text,
  gross_price numeric,
  gross_price_source text,
  gross_price_confidence text,
  seller_fee_amount numeric,
  seller_fee_source text,
  seller_fee_confidence text,
  net_to_owner numeric,
  net_to_owner_source text,
  net_to_owner_confidence text,
  price_basis_run_id text
);
CREATE FUNCTION public.derive_price_components(p_platform text, p_price numeric, p_at timestamptz)
RETURNS TABLE (price_basis public.price_basis_t, hammer_price numeric, hammer_price_source text, hammer_price_confidence text,
  buyer_premium_amount numeric, buyer_premium_rate numeric, buyer_premium_source text, buyer_premium_confidence text,
  gross_price numeric, gross_price_source text, gross_price_confidence text,
  seller_fee_amount numeric, seller_fee_source text, seller_fee_confidence text,
  net_to_owner numeric, net_to_owner_source text, net_to_owner_confidence text)
LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  IF p_price IS NULL OR p_price <= 0 THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.platform_fee_schedule s WHERE s.platform = p_platform AND s.role = 'buyer') THEN
    price_basis := 'unknown'; hammer_price := NULL; RETURN NEXT; RETURN;
  END IF;
  price_basis := 'hammer';
  hammer_price := p_price;
  hammer_price_source := 'stub';
  hammer_price_confidence := 'reported';
  buyer_premium_amount := round(p_price * 0.05);
  buyer_premium_rate := 0.05;
  gross_price := p_price + buyer_premium_amount;
  RETURN NEXT;
END;
$$;

\ir ../migrations/20261201200000_price_basis_stamp.sql
\ir ../migrations/20261201200000_price_basis_stamp.sql

-- trigger: new sold BaT row is stamped
INSERT INTO public.auction_events (id, source, outcome, winning_bid, auction_end_date)
VALUES ('a0000000-0000-4000-8000-000000000001', 'bat', 'sold', 70500, '2024-06-01');
DO $$
DECLARE r public.auction_events%ROWTYPE;
BEGIN
  SELECT * INTO r FROM public.auction_events WHERE id = 'a0000000-0000-4000-8000-000000000001';
  ASSERT r.price_basis = 'hammer', 'sold BaT row stamped hammer';
  ASSERT r.hammer_price = 70500, 'hammer equals cited winning_bid on a hammer-basis platform';
  ASSERT r.price_basis_run_id = 'price_basis_stamp_v1', 'trigger uses the stable run id';
  ASSERT r.gross_price = 70500 + 3525, 'gross includes the stub premium';
END $$;

-- live / unsold is not stamped
INSERT INTO public.auction_events (id, source, outcome, winning_bid, auction_end_date)
VALUES ('a0000000-0000-4000-8000-000000000002', 'bat', 'live', 10000, now());
DO $$ BEGIN
  ASSERT (SELECT price_basis IS NULL AND hammer_price IS NULL FROM public.auction_events
           WHERE id = 'a0000000-0000-4000-8000-000000000002'), 'live row is not stamped';
END $$;

-- unknown platform is not stamped 'unknown'
INSERT INTO public.auction_events (id, source, outcome, winning_bid, auction_end_date)
VALUES ('a0000000-0000-4000-8000-000000000003', 'facebook', 'sold', 12000, '2024-06-01');
DO $$ BEGIN
  ASSERT (SELECT price_basis IS NULL AND hammer_price IS NULL FROM public.auction_events
           WHERE id = 'a0000000-0000-4000-8000-000000000003'), 'unknown platform not stamped';
END $$;

-- already-stamped row is left alone on a later winning_bid change (price_basis already set)
UPDATE public.auction_events SET winning_bid = 80000 WHERE id = 'a0000000-0000-4000-8000-000000000001';
DO $$ BEGIN
  ASSERT (SELECT hammer_price = 70500 AND winning_bid = 80000 FROM public.auction_events
           WHERE id = 'a0000000-0000-4000-8000-000000000001'), 'existing basis is not rewritten';
END $$;

-- catch-up producer: pre-existing sold row (insert as pending, then disable trigger path by setting outcome via
-- a direct update after... actually insert sold would fire trigger. Insert with price_basis already? No.
-- Temporarily drop when, or insert as 'unsold' then UPDATE outcome in a transaction... UPDATE OF outcome will fire.
-- So to test the producer, insert sold rows by disabling the trigger.
ALTER TABLE public.auction_events DISABLE TRIGGER trg_price_basis_stamp_v1;
INSERT INTO public.auction_events (id, source, outcome, winning_bid, auction_end_date)
VALUES
  ('a0000000-0000-4000-8000-000000000004', 'bat', 'sold', 50000, '2023-01-01'),
  ('a0000000-0000-4000-8000-000000000005', 'mecum', 'sold', 30000, '2023-02-01');
ALTER TABLE public.auction_events ENABLE TRIGGER trg_price_basis_stamp_v1;

DO $$
DECLARE rec jsonb;
BEGIN
  rec := public.price_basis_stamp_v1(true, 200, 'test-dry');
  ASSERT (rec->>'dry_run')::boolean AND (rec->>'eligible')::int = 2, 'dry run reports two eligible rows';
  ASSERT (SELECT count(*) FILTER (WHERE hammer_price IS NOT NULL) FROM public.auction_events
            WHERE id IN ('a0000000-0000-4000-8000-000000000004','a0000000-0000-4000-8000-000000000005')) = 0,
    'dry run writes no hammer_price';
  rec := public.price_basis_stamp_v1(false, 200, 'test-apply');
  ASSERT (rec->>'stamped')::int = 2, 'apply stamps both scheduled sold rows';
  ASSERT (SELECT hammer_price FROM public.auction_events WHERE id = 'a0000000-0000-4000-8000-000000000004') = 50000,
    'BaT catch-up stamped';
  rec := public.price_basis_stamp_v1(false, 200, 'test-apply-2');
  ASSERT (rec->>'stamped')::int = 0, 'second apply is a no-op';
  rec := public.price_basis_stamp_revert_v1('test-apply');
  ASSERT (rec->>'restored')::int = 2, 'revert restores both rows';
  ASSERT (SELECT price_basis IS NULL AND hammer_price IS NULL AND price_basis_run_id IS NULL
            FROM public.auction_events WHERE id = 'a0000000-0000-4000-8000-000000000004'),
    'reverted row has a null basis again';
  -- trigger-stamped row (id 1) is still stamped
  ASSERT (SELECT hammer_price FROM public.auction_events WHERE id = 'a0000000-0000-4000-8000-000000000001') = 70500,
    'revert is scoped to the run';
  ASSERT NOT has_function_privilege('anon', 'public.price_basis_stamp_v1(boolean,integer,text,text)', 'EXECUTE'),
    'anon cannot execute the producer';
END $$;
\echo price_basis_stamp: ok
