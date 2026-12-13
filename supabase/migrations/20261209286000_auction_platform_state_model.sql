-- FIR-15: one platform-agnostic model for what happens to a vehicle around an auction.
--   auction_events        = the time-boxed event and its raw outcome (unchanged; source vocab stays as written)
--   auction_outcome_*     = normalized outcome vocabulary + per-source mapping rows (rules, not code)
--   auction_source_post_auction_rules = documented post-auction windows per house (cited)
--   vehicle_sale_events   = evidence-backed sales: auction, post-auction, private, voided
--   vehicle_market_state_log = append-only availability transitions (inferred / platform / owner-declared)
--   views                 = price facts every reader uses: sale price only from non-voided sale events,
--                           the high bid as its own figure, availability from the log
-- Schema only plus seed rule rows. NO backfill of existing vehicles or events here: a versioned producer with
-- a backup and revert follows, and needs the owner's go-ahead. Down: supabase/rollbacks/20261209286000_auction_platform_state_model_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- 1. Normalized outcomes ------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.auction_outcome_normalized (
  outcome text PRIMARY KEY,
  is_sale boolean NOT NULL,
  is_terminal boolean NOT NULL,
  note text NOT NULL
);
INSERT INTO public.auction_outcome_normalized (outcome, is_sale, is_terminal, note) VALUES
  ('sold',                true, true,  'Sold at auction (winning bid met reserve or no reserve).'),
  ('reserve_not_met',     false, true,  'Closed with bids below reserve. The high bid is demand, not a price.'),
  ('no_bids',             false, true,  'Closed with no bids.'),
  ('no_sale_unspecified', false, true,  'Closed unsold; the house states no bid evidence.'),
  ('withdrawn',           false, true,  'Seller or house pulled the lot before it closed.'),
  ('cancelled',           false, true,  'Auction cancelled by the house.'),
  ('live',                false, false, 'Open for bidding.'),
  ('scheduled',           false, false, 'Announced, not yet open.'),
  ('unknown',             false, false, 'The source value does not say; never treated as a sale or a no-sale.')
ON CONFLICT (outcome) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.auction_source_outcome_map (
  source text NOT NULL,
  raw_outcome text NOT NULL,
  outcome text NOT NULL REFERENCES public.auction_outcome_normalized (outcome),
  note text,
  PRIMARY KEY (source, raw_outcome)
);
-- Survey 2026-12-09 of auction_events: sources bat, mecum, cars_and_bids, barrett-jackson, bonhams, pcarmarket,
-- collecting-cars, hagerty, facebook_marketplace, Broad Arrow; raw outcomes sold, bid_to, reserve_not_met,
-- no_sale, cancelled, pending, live. price_kind and sale_type are NULL on all 629,730 rows.
INSERT INTO public.auction_source_outcome_map (source, raw_outcome, outcome, note)
SELECT s.source, m.raw_outcome, m.outcome, m.note
FROM (VALUES ('bat'), ('cars_and_bids'), ('mecum'), ('barrett-jackson'), ('bonhams'), ('pcarmarket'),
             ('collecting-cars'), ('hagerty'), ('Broad Arrow'), ('facebook_marketplace')) AS s(source)
CROSS JOIN (VALUES
  ('sold',            'sold',                'The house reports a sale.'),
  ('reserve_not_met', 'reserve_not_met',     'Bids below reserve.'),
  ('bid_to',          'reserve_not_met',     'Bid to $X, did not sell (BaT "bid to", Mecum "The Bid Goes On").'),
  ('no_sale',         'no_sale_unspecified', 'Unsold; sources without bid evidence.'),
  ('cancelled',       'cancelled',           'Auction cancelled.'),
  ('live',            'live',                'Open.'),
  ('upcoming',        'scheduled',           'Announced.'),
  ('pending',         'unknown',             'Ambiguous in the extractors: neither a result nor a live read.'),
  ('relisted',        'unknown',             'A relist is a transition to a new auction event, not an outcome of this one.')
) AS m(raw_outcome, outcome, note)
ON CONFLICT (source, raw_outcome) DO NOTHING;

CREATE OR REPLACE FUNCTION public.auction_outcome_normalize_v1(p_source text, p_raw text)
 RETURNS text LANGUAGE sql STABLE SET search_path TO 'public' AS $$
  SELECT coalesce((SELECT m.outcome FROM public.auction_source_outcome_map m
                    WHERE m.source = p_source AND m.raw_outcome = p_raw), 'unknown');
$$;

-- 2. Post-auction rules, one row per house that documents one -------------------------------------
CREATE TABLE IF NOT EXISTS public.auction_source_post_auction_rules (
  source text PRIMARY KEY,
  window_hours integer,
  mechanism text NOT NULL,
  who_may_deal text NOT NULL,
  runner_up_on_non_payment boolean,
  source_url text NOT NULL,
  observed_on date NOT NULL
);
INSERT INTO public.auction_source_post_auction_rules
  (source, window_hours, mechanism, who_may_deal, runner_up_on_non_payment, source_url, observed_on) VALUES
  ('bat', 72,
   'Reserve not met: seller has 24 h to offer the high bidder, the bidder 24 h to accept or counter, the seller a final 24 h. A deal is charged the normal buyer fee and the lot page is updated to the result.',
   'seller and high bidder only', NULL,
   'https://bringatrailer.com/2025/04/02/reserve-not-met-make-a-final-offer/', '2026-12-09'),
  ('mecum', 504,
   '"The Bid Goes On": Mecum keeps working an unsold lot for at least 21 days after the auction; registered bidders may place further bids.',
   'registered Mecum bidders via the Bid Goes On team', NULL,
   'https://www.mecum.com/bid-goes-on/', '2026-12-09'),
  ('cars_and_bids', NULL,
   'Reserve not met: Cars & Bids works with the high bidder and seller to agree a price; no fixed window is published. If a winner does not follow through, Cars & Bids works with the next-highest bidders.',
   'high bidder only (then next-highest bidders after a non-payment)', true,
   'https://carsandbids.com/faq/', '2026-12-09')
ON CONFLICT (source) DO NOTHING;

-- 3. Sale events: evidence-backed, never inferred from a bid ------------------------------------
CREATE TABLE IF NOT EXISTS public.vehicle_sale_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid NOT NULL,
  auction_event_id uuid,
  kind text NOT NULL CHECK (kind IN ('auction_sale', 'post_auction_sale', 'private_sale')),
  price numeric NOT NULL CHECK (price > 0),
  price_basis text NOT NULL CHECK (price_basis IN ('hammer', 'gross_incl_premium', 'final_bid', 'private_stated', 'unknown')),
  currency_code text NOT NULL DEFAULT 'USD' CHECK (currency_code ~ '^[A-Z]{3}$'),
  occurred_at timestamptz NOT NULL,
  source text NOT NULL,
  source_url text,
  evidence jsonb NOT NULL DEFAULT '{}'::jsonb,
  confidence smallint NOT NULL DEFAULT 50 CHECK (confidence BETWEEN 0 AND 100),
  declared_by text NOT NULL CHECK (declared_by IN ('platform', 'owner_declared', 'inferred')),
  status text NOT NULL DEFAULT 'confirmed' CHECK (status IN ('confirmed', 'voided')),
  voided_at timestamptz,
  void_reason text,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((status = 'voided') = (voided_at IS NOT NULL AND void_reason IS NOT NULL)),
  CHECK (kind <> 'auction_sale' OR auction_event_id IS NOT NULL),
  CHECK (kind <> 'private_sale' OR declared_by <> 'inferred')
);
CREATE INDEX IF NOT EXISTS vehicle_sale_events_vehicle_idx ON public.vehicle_sale_events (vehicle_id, occurred_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS vehicle_sale_events_one_confirmed_per_auction
  ON public.vehicle_sale_events (auction_event_id, kind) WHERE status = 'confirmed' AND auction_event_id IS NOT NULL;

-- 4. Availability transition log: append only ---------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vehicle_market_state_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid NOT NULL,
  from_state text CHECK (from_state IN ('not_for_sale', 'for_sale', 'in_auction', 'post_auction_offers', 'under_contract', 'sold')),
  to_state text NOT NULL CHECK (to_state IN ('not_for_sale', 'for_sale', 'in_auction', 'post_auction_offers', 'under_contract', 'sold')),
  cause_kind text NOT NULL CHECK (cause_kind IN ('auction_started', 'auction_closed', 'post_auction_window_opened', 'window_lapsed',
                                                   'sale_recorded', 'sale_voided', 'relisted', 'owner_declared', 'listing_seen', 'listing_gone')),
  cause_auction_event_id uuid,
  cause_sale_event_id uuid REFERENCES public.vehicle_sale_events (id) ON DELETE RESTRICT,
  source text NOT NULL,
  source_url text,
  observed_at timestamptz NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  confidence smallint NOT NULL DEFAULT 50 CHECK (confidence BETWEEN 0 AND 100),
  declared_by text NOT NULL CHECK (declared_by IN ('platform', 'owner_declared', 'inferred')),
  basis text
);
CREATE INDEX IF NOT EXISTS vehicle_market_state_log_vehicle_idx ON public.vehicle_market_state_log (vehicle_id, observed_at DESC, recorded_at DESC);

CREATE OR REPLACE FUNCTION public.vehicle_market_state_log_append_only()
 RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'vehicle_market_state_log is append only; record a new transition instead';
END; $$;
DROP TRIGGER IF EXISTS vehicle_market_state_log_no_change ON public.vehicle_market_state_log;
CREATE TRIGGER vehicle_market_state_log_no_change BEFORE UPDATE OR DELETE ON public.vehicle_market_state_log
  FOR EACH ROW EXECUTE FUNCTION public.vehicle_market_state_log_append_only();

ALTER TABLE public.auction_outcome_normalized ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.auction_source_outcome_map ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.auction_source_post_auction_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_sale_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_market_state_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.auction_outcome_normalized, public.auction_source_outcome_map, public.auction_source_post_auction_rules,
              public.vehicle_sale_events, public.vehicle_market_state_log FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.auction_outcome_normalized, public.auction_source_outcome_map,
              public.auction_source_post_auction_rules, public.vehicle_sale_events TO service_role;
GRANT SELECT, INSERT ON public.vehicle_market_state_log TO service_role;
GRANT SELECT ON public.auction_outcome_normalized, public.auction_source_outcome_map, public.auction_source_post_auction_rules TO anon, authenticated;

-- 5. Owner declaration RPC: owner only, appends to the log ----------------------------------------
CREATE OR REPLACE FUNCTION public.declare_market_state_v1(p_vehicle_id uuid, p_state text, p_basis text DEFAULT NULL)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_from text; v_id uuid;
BEGIN
  IF p_state NOT IN ('not_for_sale', 'for_sale') THEN
    RAISE EXCEPTION 'declare_market_state_v1: an owner declares not_for_sale or for_sale; sales go through sale events';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.user_id = auth.uid()) THEN
    RAISE EXCEPTION 'declare_market_state_v1: only the vehicle owner may declare its state';
  END IF;
  SELECT l.to_state INTO v_from FROM public.vehicle_market_state_log l
   WHERE l.vehicle_id = p_vehicle_id ORDER BY l.observed_at DESC, l.recorded_at DESC LIMIT 1;
  INSERT INTO public.vehicle_market_state_log (vehicle_id, from_state, to_state, cause_kind, source, observed_at, confidence, declared_by, basis)
  VALUES (p_vehicle_id, v_from, p_state, 'owner_declared', 'owner', now(), 90, 'owner_declared', p_basis)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('transition_id', v_id, 'from', v_from, 'to', p_state);
END; $$;
REVOKE ALL ON FUNCTION public.declare_market_state_v1(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.declare_market_state_v1(uuid, text, text) TO authenticated, service_role;

-- 6. Views every consumer reads --------------------------------------------------------------------
-- Sale price: only from confirmed (non-voided) sale events. Never a high bid.
CREATE OR REPLACE VIEW public.vehicle_sale_price_v1 WITH (security_invoker = true) AS
SELECT DISTINCT ON (s.vehicle_id)
       s.vehicle_id, s.id AS sale_event_id, s.price AS sale_price, s.currency_code, s.price_basis, s.kind,
       s.occurred_at AS sold_at, s.source, s.confidence
  FROM public.vehicle_sale_events s
 WHERE s.status = 'confirmed'
 ORDER BY s.vehicle_id, s.occurred_at DESC;

-- High bid: its own figure, from closed auctions whose normalized outcome is not a sale.
CREATE OR REPLACE VIEW public.vehicle_high_bid_v1 WITH (security_invoker = true) AS
SELECT DISTINCT ON (a.vehicle_id)
       a.vehicle_id, a.id AS auction_event_id, a.source, a.high_bid, a.total_bids, a.unique_bidders,
       a.auction_end_date AS ended_at,
       public.auction_outcome_normalize_v1(a.source, a.outcome) AS outcome
  FROM public.auction_events a
 WHERE a.high_bid > 0 AND a.auction_end_date IS NOT NULL AND a.auction_end_date < now()
   AND public.auction_outcome_normalize_v1(a.source, a.outcome) IN ('reserve_not_met', 'no_sale_unspecified')
 ORDER BY a.vehicle_id, a.auction_end_date DESC;

-- Availability: the latest transition. Rows with no log yet read as undeclared, not as a guess.
CREATE OR REPLACE VIEW public.vehicle_market_state_v1 WITH (security_invoker = true) AS
SELECT DISTINCT ON (l.vehicle_id)
       l.vehicle_id, l.to_state AS market_state, l.cause_kind, l.declared_by, l.observed_at, l.confidence, l.id AS transition_id
  FROM public.vehicle_market_state_log l
 ORDER BY l.vehicle_id, l.observed_at DESC, l.recorded_at DESC;

-- One read for price readers: a sale price only from a sale event; the ask; the high bid beside them.
CREATE OR REPLACE VIEW public.vehicle_price_facts_v1 WITH (security_invoker = true) AS
SELECT v.id AS vehicle_id,
       sp.sale_price, sp.sold_at, sp.kind AS sale_kind,
       v.asking_price,
       hb.high_bid, hb.outcome AS high_bid_outcome, hb.ended_at AS high_bid_ended_at,
       ms.market_state
  FROM public.vehicles v
  LEFT JOIN public.vehicle_sale_price_v1 sp ON sp.vehicle_id = v.id
  LEFT JOIN public.vehicle_high_bid_v1 hb ON hb.vehicle_id = v.id
  LEFT JOIN public.vehicle_market_state_v1 ms ON ms.vehicle_id = v.id;

-- Display: a lot still 'live' or 'pending' a day past its end is stale, not live.
CREATE OR REPLACE VIEW public.auction_event_display_v1 WITH (security_invoker = true) AS
SELECT a.id AS auction_event_id, a.vehicle_id, a.source, a.outcome AS raw_outcome,
       public.auction_outcome_normalize_v1(a.source, a.outcome) AS outcome,
       CASE WHEN a.outcome IN ('live', 'pending') AND a.auction_end_date < now() - interval '1 day' THEN 'stale_unknown'
            WHEN a.outcome IN ('live', 'pending') AND a.auction_end_date < now() - interval '15 minutes' THEN 'closing_unconfirmed'
            ELSE public.auction_outcome_normalize_v1(a.source, a.outcome) END AS display_state,
       a.high_bid, a.auction_end_date
  FROM public.auction_events a;

-- Re-check requests for stale lots: outcomes are re-read from the source, never guessed.
CREATE TABLE IF NOT EXISTS public.auction_recheck_requests (
  auction_event_id uuid PRIMARY KEY,
  source text NOT NULL,
  reason text NOT NULL,
  requested_at timestamptz NOT NULL DEFAULT now(),
  done_at timestamptz,
  result text
);
ALTER TABLE public.auction_recheck_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.auction_recheck_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.auction_recheck_requests TO service_role;

-- guardrail-allow(center-key-fk): vehicle_sale_events.vehicle_id: FK vehicle_sale_events_vehicle_fk is added below, NOT VALID with lock retries
-- guardrail-allow(center-key-fk): vehicle_market_state_log.vehicle_id: FK vehicle_market_state_log_vehicle_fk is added below, NOT VALID with lock retries
-- 7. Foreign keys to the two hot tables, added NOT VALID with short lock waits and retries (the new tables are empty,
-- so validating is instant; vehicles and auction_events take writes all day and a blocking DDL lock is not acceptable).
DO $fk$
DECLARE
  d record; i int; ok boolean;
BEGIN
  FOR d IN SELECT * FROM (VALUES
    ('vehicle_sale_events','vehicle_sale_events_vehicle_fk','FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) ON DELETE RESTRICT'),
    ('vehicle_sale_events','vehicle_sale_events_auction_fk','FOREIGN KEY (auction_event_id) REFERENCES public.auction_events (id) ON DELETE RESTRICT'),
    ('vehicle_market_state_log','vehicle_market_state_log_vehicle_fk','FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) ON DELETE RESTRICT'),
    ('vehicle_market_state_log','vehicle_market_state_log_auction_fk','FOREIGN KEY (cause_auction_event_id) REFERENCES public.auction_events (id) ON DELETE RESTRICT'),
    ('vehicle_market_state_log','vehicle_market_state_log_sale_fk','FOREIGN KEY (cause_sale_event_id) REFERENCES public.vehicle_sale_events (id) ON DELETE RESTRICT'),
    ('auction_recheck_requests','auction_recheck_requests_auction_fk','FOREIGN KEY (auction_event_id) REFERENCES public.auction_events (id) ON DELETE CASCADE')
  ) AS t(tbl, cname, def)
  LOOP
    IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = d.cname) THEN CONTINUE; END IF;
    ok := false;
    FOR i IN 1..20 LOOP
      BEGIN
        PERFORM set_config('lock_timeout', '1500ms', true);
        EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I %s NOT VALID', d.tbl, d.cname, d.def);
        ok := true; EXIT;
      EXCEPTION WHEN lock_not_available THEN
        PERFORM pg_sleep(1.5);
      END;
    END LOOP;
    IF NOT ok THEN RAISE EXCEPTION 'could not add % after 20 attempts; rerun the migration in a quieter moment', d.cname; END IF;
  END LOOP;
END $fk$;

COMMIT;
