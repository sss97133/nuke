-- Pricing v2 foundation: hedonic, mileage/condition/channel-aware valuation in Postgres (shadow until promoted).
--
-- Owner direction 2026-12-01 (Skylar): "Pricing is fundamental ... we're just kind of doing like a median thing";
-- a high-mileage, rough Suburban must not read as underpriced. Layer 1 = equation below; layer 2 = condition index.
--
--   log V_i = base_i + gamma_platform + gamma_channel(ch, band) + gamma_running(state) + beta_cond * c_eff
--   base_i  = weighted median over point-in-time comps j (same model family, body class, |year diff| <= 6) of
--             lp_j - gamma_platform(j) - gamma_nosale(j) + b_time(family) * (t_i - t_j) + b_mi(family) * (lmi_i - lmi_j)
--   b_* are fitted per family on cell-demeaned (family x model year) data and shrunk to make, then global:
--             b_family = (n * b_raw + k * b_parent) / (n + k)
-- Every number lands from a fit function over ledger rows, with run_id, n and cutoff. Nothing here is typed in.
-- Nothing in this migration changes what any reader shows: pricing_config.active_estimate_model starts at 'v1'.
-- Rollback: supabase/rollbacks/20261201233000_pricing_v2_foundation_down.sql (drops only objects created here).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- ── config (one row per key; every change is also logged to pricing_runs) ──────────────────────────────
CREATE TABLE IF NOT EXISTS public.pricing_config (
  key text PRIMARY KEY,
  value text NOT NULL,
  set_at timestamptz NOT NULL DEFAULT now(),
  set_by text NOT NULL,
  reason text
);
INSERT INTO public.pricing_config (key, value, set_by, reason) VALUES
  ('active_estimate_model', 'v1', 'migration 20261201233000', 'v2 is shadow until it beats live v1 out of time'),
  ('active_v2_run', '', 'migration 20261201233000', 'run_id of the promoted v2 fit; blank = none'),
  ('deal_min_confidence', '0.6', 'migration 20261201233000', 'owner rule 2026-12-01: flag only at confidence >= 0.6')
ON CONFLICT (key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.pricing_runs (
  run_id text PRIMARY KEY,
  kind text NOT NULL,                 -- load | fit | backtest | calibrate | channel | score | promote | condition
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  params jsonb NOT NULL DEFAULT '{}'::jsonb,
  result jsonb
);

-- ── which channel a listing source sells through (a classification rule row, not a number) ─────────────
CREATE TABLE IF NOT EXISTS public.pricing_channel_map (
  source text PRIMARY KEY,
  channel text NOT NULL CHECK (channel IN ('auction', 'private_marketplace', 'dealer_marketplace')),
  method text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.pricing_channel_map (source, channel, method) VALUES
  ('facebook_marketplace', 'private_marketplace', 'rule: peer-to-peer classified, seller sets ask'),
  ('facebook',             'private_marketplace', 'rule: peer-to-peer classified, seller sets ask'),
  ('craigslist',           'private_marketplace', 'rule: peer-to-peer classified, seller sets ask'),
  ('ksl',                  'private_marketplace', 'rule: peer-to-peer classified, seller sets ask'),
  ('offerup',              'private_marketplace', 'rule: peer-to-peer classified, seller sets ask'),
  ('classiccars',          'dealer_marketplace',  'rule: listing marketplace, mostly dealer asks'),
  ('jamesedition',         'dealer_marketplace',  'rule: listing marketplace, dealer asks'),
  ('hemmings',             'dealer_marketplace',  'rule: listing marketplace, mostly dealer asks'),
  ('autotrader',           'dealer_marketplace',  'rule: listing marketplace, mostly dealer asks'),
  ('ebay-motors',          'dealer_marketplace',  'rule: listing marketplace, ask or buy-it-now'),
  ('Beverly Hills Car Club','dealer_marketplace', 'rule: dealer inventory'),
  ('bringatrailer', 'auction', 'rule: online auction'), ('bat', 'auction', 'rule: online auction'),
  ('cars-and-bids', 'auction', 'rule: online auction'), ('cars_and_bids', 'auction', 'rule: online auction'),
  ('pcarmarket', 'auction', 'rule: online auction'), ('PCARMARKET', 'auction', 'rule: online auction'),
  ('collecting-cars', 'auction', 'rule: online auction'), ('collecting_cars', 'auction', 'rule: online auction'),
  ('mecum', 'auction', 'rule: live auction'), ('barrett-jackson', 'auction', 'rule: live auction'),
  ('bonhams', 'auction', 'rule: live auction'), ('gooding', 'auction', 'rule: live auction'),
  ('broad-arrow', 'auction', 'rule: live auction'), ('rmsothebys', 'auction', 'rule: live auction'),
  ('rm-sothebys', 'auction', 'rule: live auction')
ON CONFLICT (source) DO NOTHING;

-- ── retire stale v1-bulk estimates without touching them (append-only supersession) ────────────────────
CREATE TABLE IF NOT EXISTS public.nuke_estimate_supersessions (
  estimate_id uuid PRIMARY KEY REFERENCES public.nuke_estimates(id) ON DELETE CASCADE,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  model_version text,
  reason text NOT NULL,
  run_id text NOT NULL,
  superseded_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS nuke_estimate_supersessions_vehicle_idx ON public.nuke_estimate_supersessions (vehicle_id);

-- ── point-in-time sale/no-sale ledger the model prices from (derived from auction_events, keyed back to it) ──
CREATE TABLE IF NOT EXISTS public.pricing_v2_sales (
  auction_event_id uuid PRIMARY KEY REFERENCES public.auction_events(id) ON DELETE CASCADE,  -- origin row
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  family_id uuid NOT NULL,            -- mv_model_family_names.family_id (no LIKE matching: a Suburban is not a 1500 pickup)
  make_l text NOT NULL,
  model_l text NOT NULL,
  year int NOT NULL,
  body_class text,
  platform text NOT NULL,             -- auction_events.source
  is_sold boolean NOT NULL,
  price_usd numeric NOT NULL,         -- sold: hammer_price; no-sale: high_bid (a lower bound), USD at sale-date fx
  lp double precision NOT NULL,       -- ln(price_usd)
  event_at timestamptz NOT NULL,      -- auction_events.auction_end_date
  t_years double precision NOT NULL,  -- event_at in years since epoch
  mileage int,
  lmi double precision,               -- ln(1 + miles) at listing; null when unknown or TMU
  run_id text NOT NULL,
  loaded_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS pricing_v2_sales_family_idx ON public.pricing_v2_sales (family_id, year, event_at);
CREATE INDEX IF NOT EXISTS pricing_v2_sales_vehicle_idx ON public.pricing_v2_sales (vehicle_id);
CREATE INDEX IF NOT EXISTS pricing_v2_sales_event_at_idx ON public.pricing_v2_sales (event_at);

-- ── fitted terms ─────────────────────────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.pricing_v2_coefficients (
  run_id text NOT NULL,
  scope text NOT NULL,                -- global | make | family | platform | outcome | channel | running | condition
  scope_key text NOT NULL,
  term text NOT NULL,
  beta double precision NOT NULL,     -- shrunk value used for pricing
  beta_raw double precision,          -- unshrunk estimate
  n int NOT NULL,
  k_shrink double precision,
  meta jsonb NOT NULL DEFAULT '{}'::jsonb,
  computed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, scope, scope_key, term)
);

CREATE TABLE IF NOT EXISTS public.pricing_v2_calibration (
  run_id text NOT NULL,
  level text NOT NULL,                -- L0 (>=3 comps within 3 model years) | L1 (wider)
  comp_band text NOT NULL,            -- 3-5 | 6-14 | 15-39 | 40+
  n int NOT NULL,
  q10 double precision NOT NULL,      -- residual quantiles of log(actual / predicted) on the calibration window
  q90 double precision NOT NULL,
  within20 double precision NOT NULL, -- share of calibration sales within +-20 %: the published confidence
  mdape double precision NOT NULL,
  computed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, level, comp_band)
);

CREATE TABLE IF NOT EXISTS public.pricing_v2_backtest (
  run_id text NOT NULL,
  auction_event_id uuid NOT NULL REFERENCES public.auction_events(id) ON DELETE CASCADE,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  split text NOT NULL,                -- calib | oot
  platform text NOT NULL,
  event_at timestamptz NOT NULL,
  level text,
  n_comps int,
  actual_lp double precision NOT NULL,
  pred_lp_base double precision,      -- layer 1 without condition terms
  pred_lp double precision,           -- with running/condition terms (after calibration)
  running_state text,
  c_eff double precision,
  scored_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, auction_event_id)
);

CREATE TABLE IF NOT EXISTS public.pricing_channel_adjustments (
  run_id text NOT NULL,
  channel text NOT NULL,
  band text NOT NULL,                 -- by the cell's auction hammer median: a<10k | b10-25k | c25-60k | d60k+
  gap_log double precision NOT NULL,  -- median over family x model-year cells of (median ln ask - median ln hammer)
  ratio double precision NOT NULL,
  n_cells int NOT NULL,
  n_asks int NOT NULL,
  n_hammers int NOT NULL,
  method text NOT NULL,
  computed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, channel, band)
);

-- ── layer 2: per-vehicle condition index (an inference; cites its origin rows, holds no photo key) ───────
CREATE TABLE IF NOT EXISTS public.vehicle_condition_index (
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  run_id text NOT NULL,
  as_of timestamptz NOT NULL DEFAULT now(),
  running_state text,                 -- running | project | non_running | parts_car | null (unknown)
  photo_badness double precision,     -- 0..1, mean over condition zones of max(severity * confidence)
  photo_zone_coverage double precision, -- distinct exterior/interior/mechanical zones seen / 12
  text_condition double precision,    -- evidence_features_current.f_condition (-1 bad .. +1 good)
  c_eff double precision,             -- standardized, coverage-weighted condition signal (0 = segment-typical)
  n_sources int NOT NULL DEFAULT 0,
  citations jsonb NOT NULL DEFAULT '[]'::jsonb,  -- [{table, id, field, value, url}] origin rows
  PRIMARY KEY (vehicle_id, run_id)
);

-- ── v2 estimates (one row per vehicle per run; v1 rows in nuke_estimates are untouched) ─────────────────
CREATE TABLE IF NOT EXISTS public.nuke_estimates_v2 (
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  run_id text NOT NULL,
  as_of timestamptz NOT NULL,
  family_id uuid,
  level text,
  n_comps int,
  value_auction numeric,              -- auction hammer equivalent (BaT basis)
  value_low numeric,
  value_high numeric,
  confidence numeric,                 -- backtested share of sales within +-20 % at this level and comp depth
  channel text,
  channel_band text,
  channel_ratio double precision,
  value_channel numeric,              -- what this car is worth in the channel it is listed in
  value_channel_low numeric,
  value_channel_high numeric,
  mileage_used int,
  running_state text,
  c_eff double precision,
  terms jsonb NOT NULL DEFAULT '{}'::jsonb,
  comp_event_ids uuid[] NOT NULL DEFAULT '{}',  -- cited auction_events.id, highest weight first
  computed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (vehicle_id, run_id)
);
CREATE INDEX IF NOT EXISTS nuke_estimates_v2_run_idx ON public.nuke_estimates_v2 (run_id);

ALTER TABLE public.pricing_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pricing_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pricing_channel_map ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.nuke_estimate_supersessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pricing_v2_sales ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pricing_v2_coefficients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pricing_v2_calibration ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pricing_v2_backtest ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pricing_channel_adjustments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_condition_index ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.nuke_estimates_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pricing_config, public.pricing_runs, public.pricing_channel_map, public.nuke_estimate_supersessions,
  public.pricing_v2_sales, public.pricing_v2_coefficients, public.pricing_v2_calibration, public.pricing_v2_backtest,
  public.pricing_channel_adjustments, public.vehicle_condition_index, public.nuke_estimates_v2 FROM anon, authenticated;
GRANT SELECT ON public.pricing_config, public.pricing_runs, public.pricing_channel_map, public.nuke_estimate_supersessions,
  public.pricing_v2_coefficients, public.pricing_v2_calibration, public.pricing_channel_adjustments,
  public.nuke_estimates_v2, public.vehicle_condition_index TO authenticated;
CREATE POLICY pricing_read_authenticated ON public.pricing_config FOR SELECT TO authenticated USING (true);
CREATE POLICY pricing_read_authenticated ON public.pricing_runs FOR SELECT TO authenticated USING (true);
CREATE POLICY pricing_read_authenticated ON public.pricing_channel_map FOR SELECT TO authenticated USING (true);
CREATE POLICY pricing_read_authenticated ON public.nuke_estimate_supersessions FOR SELECT TO authenticated USING (true);
CREATE POLICY pricing_read_authenticated ON public.pricing_v2_coefficients FOR SELECT TO authenticated USING (true);
CREATE POLICY pricing_read_authenticated ON public.pricing_v2_calibration FOR SELECT TO authenticated USING (true);
CREATE POLICY pricing_read_authenticated ON public.pricing_channel_adjustments FOR SELECT TO authenticated USING (true);
CREATE POLICY pricing_read_authenticated ON public.nuke_estimates_v2 FOR SELECT TO authenticated USING (true);
CREATE POLICY pricing_read_authenticated ON public.vehicle_condition_index FOR SELECT TO authenticated USING (true);

-- ── helpers ───────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.pricing_family_of(p_make text, p_model text)
RETURNS uuid LANGUAGE sql STABLE SET search_path = public AS $fn$
  SELECT f.family_id FROM public.mv_model_family_names f
  WHERE f.make_l = lower(btrim(p_make)) AND f.model_l = lower(btrim(p_model)) LIMIT 1
$fn$;

CREATE OR REPLACE FUNCTION public.pricing_comp_band(p_n int)
RETURNS text LANGUAGE sql IMMUTABLE AS $fn$
  SELECT CASE WHEN p_n < 6 THEN '3-5' WHEN p_n < 15 THEN '6-14' WHEN p_n < 40 THEN '15-39' ELSE '40+' END
$fn$;

CREATE OR REPLACE FUNCTION public.pricing_price_band(p_value numeric)
RETURNS text LANGUAGE sql IMMUTABLE AS $fn$
  SELECT CASE WHEN p_value < 10000 THEN 'a<10k' WHEN p_value < 25000 THEN 'b10-25k'
              WHEN p_value < 60000 THEN 'c25-60k' ELSE 'd60k+' END
$fn$;

-- ── loader: one source per call so each statement stays small ────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.pricing_v2_load_sales(p_run text, p_source text, p_since timestamptz DEFAULT NULL)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '300s' AS $fn$
DECLARE v_n int;
BEGIN
  INSERT INTO public.pricing_v2_sales AS s (auction_event_id, vehicle_id, family_id, make_l, model_l, year, body_class,
         platform, is_sold, price_usd, lp, event_at, t_years, mileage, lmi, run_id)
  SELECT ae.id, ae.vehicle_id, f.family_id, f.make_l, f.model_l, v.year, upper(v.canonical_body_style),
         ae.source, (ae.outcome = 'sold'), x.usd, ln(x.usd), ae.auction_end_date,
         extract(epoch FROM ae.auction_end_date) / 31557600.0,
         m.miles, CASE WHEN m.miles IS NOT NULL THEN ln(1 + m.miles) END, p_run
  FROM public.auction_events ae
  JOIN public.vehicles v ON v.id = ae.vehicle_id AND v.deleted_at IS NULL AND v.year BETWEEN 1885 AND 2030
  JOIN public.mv_model_family_names f ON f.make_l = lower(btrim(v.make)) AND f.model_l = lower(btrim(v.model))
       AND f.family_id IS NOT NULL
  CROSS JOIN LATERAL (SELECT (CASE WHEN ae.outcome = 'sold' THEN ae.hammer_price ELSE ae.high_bid END)
         * CASE WHEN coalesce(ae.currency_code, 'USD') = 'USD' THEN 1 ELSE ae.fx_to_usd END AS usd) x
  LEFT JOIN LATERAL (SELECT CASE WHEN lm.mileage_unit = 'km' THEN round(lm.mileage_at_listing * 0.621371)::int
                                 ELSE lm.mileage_at_listing END AS miles
                     FROM public.auction_event_listing_mileage lm
                     WHERE lm.auction_event_id = ae.id AND lm.retired_at IS NULL AND NOT coalesce(lm.mileage_tmu, false)
                       AND lm.mileage_at_listing BETWEEN 0 AND 2000000
                     LIMIT 1) m ON true
  WHERE ae.source = p_source
    AND ae.duplicate_of IS NULL
    AND ae.outcome IN ('sold', 'reserve_not_met', 'bid_to')
    AND ae.auction_end_date IS NOT NULL AND ae.auction_end_date <= now()
    AND NOT coalesce(ae.charity_lot, false)
    AND NOT coalesce(ae.price_basis_conflict, false)
    AND x.usd BETWEEN 500 AND 100000000
    AND (p_since IS NULL OR ae.updated_at >= p_since)
  ON CONFLICT (auction_event_id) DO UPDATE SET
    family_id = excluded.family_id, year = excluded.year, body_class = excluded.body_class, is_sold = excluded.is_sold,
    price_usd = excluded.price_usd, lp = excluded.lp, event_at = excluded.event_at, t_years = excluded.t_years,
    mileage = excluded.mileage, lmi = excluded.lmi, run_id = excluded.run_id, loaded_at = now()
  WHERE (s.price_usd, s.is_sold, s.event_at, s.family_id, s.mileage) IS DISTINCT FROM
        (excluded.price_usd, excluded.is_sold, excluded.event_at, excluded.family_id, excluded.mileage);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;

-- ── fit: platform, no-sale, time and mileage terms with shrinkage, on sales before p_cutoff ───────────
CREATE OR REPLACE FUNCTION public.pricing_v2_fit(p_run text, p_cutoff timestamptz)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '600s' SET work_mem = '256MB' AS $fn$
DECLARE v_res jsonb; k_plat constant double precision := 200; k_fam constant double precision := 50; k_make constant double precision := 50;
BEGIN
  DELETE FROM public.pricing_v2_coefficients WHERE run_id = p_run;
  INSERT INTO public.pricing_runs (run_id, kind, params) VALUES (p_run, 'fit', jsonb_build_object('cutoff', p_cutoff))
  ON CONFLICT (run_id) DO UPDATE SET started_at = now(), params = excluded.params, finished_at = NULL, result = NULL;

  CREATE TEMP TABLE _s ON COMMIT DROP AS
  SELECT s.*, split_part(s.make_l, ' ', 1) AS mk
  FROM public.pricing_v2_sales s
  WHERE s.event_at < p_cutoff AND s.event_at >= p_cutoff - interval '8 years';

  -- 1) platform premiums (sold only), relative to BaT, from family x model-year cell residuals
  CREATE TEMP TABLE _d ON COMMIT DROP AS
  SELECT _s.*, lp - avg(lp) OVER (PARTITION BY family_id, year) AS r, count(*) OVER (PARTITION BY family_id, year) AS cn
  FROM _s WHERE is_sold;
  WITH base AS (SELECT avg(r) AS rb FROM _d WHERE cn >= 2 AND platform = 'bat'),
  p AS (SELECT platform, avg(r) - coalesce((SELECT rb FROM base), 0) AS g, count(*) AS n FROM _d WHERE cn >= 2 GROUP BY platform)
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, beta_raw, n, k_shrink)
  SELECT p_run, 'platform', platform, 'gamma', CASE WHEN platform = 'bat' THEN 0 ELSE g * n / (n + k_plat) END, g, n, k_plat FROM p;

  -- 2) no-sale high bid vs hammer, same cells, after platform
  WITH a AS (
    SELECT s.is_sold, s.lp - coalesce(c.beta, 0) - avg(s.lp - coalesce(c.beta, 0)) OVER (PARTITION BY s.family_id, s.year) AS r,
           count(*) FILTER (WHERE s.is_sold) OVER (PARTITION BY s.family_id, s.year) AS ns,
           count(*) FILTER (WHERE NOT s.is_sold) OVER (PARTITION BY s.family_id, s.year) AS nn
    FROM _s s LEFT JOIN public.pricing_v2_coefficients c ON c.run_id = p_run AND c.scope = 'platform' AND c.scope_key = s.platform)
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, beta_raw, n)
  SELECT p_run, 'outcome', 'no_sale', 'gamma',
         coalesce(avg(r) FILTER (WHERE NOT is_sold) - avg(r) FILTER (WHERE is_sold), 0),
         avg(r) FILTER (WHERE NOT is_sold) - avg(r) FILTER (WHERE is_sold), count(*) FILTER (WHERE NOT is_sold)
  FROM a WHERE ns >= 1 AND nn >= 1;

  -- 3) time trend per family (sold, platform-adjusted), shrunk to make, then global
  CREATE TEMP TABLE _t ON COMMIT DROP AS
  SELECT d.family_id, d.mk, d.year, d.lmi,
         (d.lp - coalesce(c.beta, 0)) - avg(d.lp - coalesce(c.beta, 0)) OVER w AS y,
         d.t_years - avg(d.t_years) OVER w AS x
  FROM _d d LEFT JOIN public.pricing_v2_coefficients c ON c.run_id = p_run AND c.scope = 'platform' AND c.scope_key = d.platform
  WHERE d.cn >= 2 WINDOW w AS (PARTITION BY d.family_id, d.year);
  WITH g AS (SELECT regr_slope(y, x) b, count(*) n FROM _t),
  m AS (SELECT mk, regr_slope(y, x) b, count(*) n FROM _t GROUP BY mk HAVING count(*) >= 10),
  ms AS (SELECT m.mk, (m.n * coalesce(m.b, g.b, 0) + k_make * coalesce(g.b, 0)) / (m.n + k_make) b, m.b raw, m.n FROM m, g),
  f AS (SELECT family_id, min(mk) mk, regr_slope(y, x) b, count(*) n FROM _t GROUP BY family_id HAVING count(*) >= 5)
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, beta_raw, n, k_shrink)
  SELECT p_run, 'global', 'all', 'b_time', coalesce(g.b, 0), g.b, g.n, NULL FROM g
  UNION ALL SELECT p_run, 'make', ms.mk, 'b_time', ms.b, ms.raw, ms.n, k_make FROM ms
  UNION ALL SELECT p_run, 'family', f.family_id::text, 'b_time',
         (f.n * coalesce(f.b, ms.b, g.b, 0) + k_fam * coalesce(ms.b, g.b, 0)) / (f.n + k_fam), f.b, f.n, k_fam
  FROM f CROSS JOIN g LEFT JOIN ms ON ms.mk = f.mk;

  -- 4) mileage elasticity per family on log(1+miles), after platform and time, shrunk to make then global
  CREATE TEMP TABLE _m ON COMMIT DROP AS
  WITH tt AS (
    SELECT t.family_id, t.mk, t.year, t.lmi,
           t.y - coalesce(cf.beta, cm.beta, cg.beta) * t.x AS y2
    FROM _t t
    LEFT JOIN public.pricing_v2_coefficients cf ON cf.run_id = p_run AND cf.scope = 'family' AND cf.scope_key = t.family_id::text AND cf.term = 'b_time'
    LEFT JOIN public.pricing_v2_coefficients cm ON cm.run_id = p_run AND cm.scope = 'make' AND cm.scope_key = t.mk AND cm.term = 'b_time'
    LEFT JOIN public.pricing_v2_coefficients cg ON cg.run_id = p_run AND cg.scope = 'global' AND cg.term = 'b_time'
    WHERE t.lmi IS NOT NULL)
  SELECT family_id, mk, y2 - avg(y2) OVER w AS y, lmi - avg(lmi) OVER w AS x, count(*) OVER w AS cn
  FROM tt WINDOW w AS (PARTITION BY family_id, year);
  WITH mm AS (SELECT * FROM _m WHERE cn >= 2),
  g AS (SELECT regr_slope(y, x) b, count(*) n FROM mm),
  m AS (SELECT mk, regr_slope(y, x) b, count(*) n FROM mm GROUP BY mk HAVING count(*) >= 10),
  ms AS (SELECT m.mk, (m.n * coalesce(m.b, g.b, 0) + k_make * coalesce(g.b, 0)) / (m.n + k_make) b, m.b raw, m.n FROM m, g),
  f AS (SELECT family_id, min(mk) mk, regr_slope(y, x) b, count(*) n FROM mm GROUP BY family_id HAVING count(*) >= 5)
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, beta_raw, n, k_shrink)
  SELECT p_run, 'global', 'all', 'b_mi', coalesce(g.b, 0), g.b, g.n, NULL FROM g
  UNION ALL SELECT p_run, 'make', ms.mk, 'b_mi', ms.b, ms.raw, ms.n, k_make FROM ms
  UNION ALL SELECT p_run, 'family', f.family_id::text, 'b_mi',
         (f.n * coalesce(f.b, ms.b, g.b, 0) + k_fam * coalesce(ms.b, g.b, 0)) / (f.n + k_fam), f.b, f.n, k_fam
  FROM f CROSS JOIN g LEFT JOIN ms ON ms.mk = f.mk;

  SELECT jsonb_build_object('rows', (SELECT count(*) FROM _s), 'sold', (SELECT count(*) FROM _d),
           'coefficients', (SELECT jsonb_object_agg(scope || ':' || term, n) FROM (SELECT scope, term, count(*) n
             FROM public.pricing_v2_coefficients WHERE run_id = p_run GROUP BY 1, 2) z),
           'global', (SELECT jsonb_object_agg(scope || ':' || scope_key || ':' || term, round(beta::numeric, 4))
             FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope IN ('global', 'platform', 'outcome'))) INTO v_res;
  UPDATE public.pricing_runs SET finished_at = now(), result = v_res WHERE run_id = p_run;
  RETURN v_res;
END $fn$;

-- term lookup with family -> make -> global fallback
CREATE OR REPLACE FUNCTION public.pricing_v2_term(p_run text, p_family uuid, p_make_l text, p_term text)
RETURNS double precision LANGUAGE sql STABLE SET search_path = public AS $fn$
  SELECT coalesce(
    (SELECT beta FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope = 'family' AND scope_key = p_family::text AND term = p_term),
    (SELECT beta FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope = 'make' AND scope_key = split_part(p_make_l, ' ', 1) AND term = p_term),
    (SELECT beta FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope = 'global' AND scope_key = 'all' AND term = p_term),
    0)
$fn$;

-- ── layer 1 base: point-in-time comps, each adjusted to the subject, weighted median ───────────────────
CREATE OR REPLACE FUNCTION public.pricing_v2_base(p_run text, p_family uuid, p_make_l text, p_year int, p_body text,
    p_lmi double precision, p_as_of timestamptz, p_exclude_vehicle uuid)
RETURNS TABLE (level text, n_comps int, n_close int, lp_base double precision, comp_ids uuid[], b_mi double precision, b_time double precision)
LANGUAGE sql STABLE SET search_path = public AS $fn$
  WITH k AS (
    SELECT public.pricing_v2_term(p_run, p_family, p_make_l, 'b_mi') AS b_mi,
           public.pricing_v2_term(p_run, p_family, p_make_l, 'b_time') AS b_time,
           coalesce((SELECT beta FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope = 'outcome' AND scope_key = 'no_sale'), 0) AS g_ns,
           extract(epoch FROM p_as_of) / 31557600.0 AS t0),
  c AS (
    SELECT s.auction_event_id, s.is_sold, abs(s.year - p_year) AS dy,
           s.lp - coalesce(pc.beta, 0) - CASE WHEN s.is_sold THEN 0 ELSE k.g_ns END
             + k.b_time * (k.t0 - s.t_years)
             + CASE WHEN p_lmi IS NOT NULL AND s.lmi IS NOT NULL THEN k.b_mi * (p_lmi - s.lmi) ELSE 0 END AS lp_adj,
           (CASE abs(s.year - p_year) WHEN 0 THEN 1.0 WHEN 1 THEN 0.8 WHEN 2 THEN 0.5 WHEN 3 THEN 0.3 ELSE 0.1 END)
             * exp(-(k.t0 - s.t_years) / 2.0)
             * CASE WHEN s.is_sold THEN 1.0 ELSE 0.5 END
             * CASE WHEN p_body IS NULL OR s.body_class IS NULL THEN 0.7 WHEN s.body_class = p_body THEN 1.0 ELSE 0 END
             * CASE WHEN p_lmi IS NOT NULL AND s.lmi IS NULL THEN 0.7 ELSE 1.0 END AS w
    FROM public.pricing_v2_sales s
    CROSS JOIN k
    LEFT JOIN public.pricing_v2_coefficients pc ON pc.run_id = p_run AND pc.scope = 'platform' AND pc.scope_key = s.platform
    WHERE s.family_id = p_family AND s.year BETWEEN p_year - 6 AND p_year + 6
      AND s.event_at < p_as_of AND s.event_at >= p_as_of - interval '6 years'
      AND s.vehicle_id IS DISTINCT FROM p_exclude_vehicle),
  top AS (SELECT * FROM c WHERE w > 0 ORDER BY w DESC LIMIT 80),
  wm AS (SELECT lp_adj, sum(w) OVER (ORDER BY lp_adj ROWS UNBOUNDED PRECEDING) AS cw, sum(w) OVER () AS tw FROM top),
  agg AS (SELECT count(*)::int n, count(*) FILTER (WHERE is_sold AND dy <= 3)::int n_close,
                 (array_agg(auction_event_id ORDER BY w DESC))[1:25] ids FROM top)
  SELECT CASE WHEN agg.n_close >= 3 THEN 'L0' WHEN agg.n >= 3 THEN 'L1' END,
         agg.n, agg.n_close,
         CASE WHEN agg.n >= 3 THEN (SELECT lp_adj FROM wm WHERE cw >= tw / 2 ORDER BY lp_adj LIMIT 1) END,
         agg.ids, k.b_mi, k.b_time
  FROM agg, k
$fn$;

-- ── backtest: score sold events in [p_from, p_to) point-in-time (comps strictly before the sale) ───────
CREATE OR REPLACE FUNCTION public.pricing_v2_backtest_batch(p_run text, p_split text, p_from timestamptz, p_to timestamptz, p_limit int DEFAULT 2000)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '600s' AS $fn$
DECLARE v_n int;
BEGIN
  INSERT INTO public.pricing_v2_backtest (run_id, auction_event_id, vehicle_id, split, platform, event_at, level, n_comps, actual_lp, pred_lp_base)
  SELECT p_run, t.auction_event_id, t.vehicle_id, p_split, t.platform, t.event_at, b.level, b.n_comps, t.lp,
         b.lp_base + coalesce(pc.beta, 0)
  FROM (SELECT s.* FROM public.pricing_v2_sales s
        WHERE s.is_sold AND s.event_at >= p_from AND s.event_at < p_to
          AND NOT EXISTS (SELECT 1 FROM public.pricing_v2_backtest x WHERE x.run_id = p_run AND x.auction_event_id = s.auction_event_id)
        ORDER BY s.auction_event_id LIMIT p_limit) t
  CROSS JOIN LATERAL public.pricing_v2_base(p_run, t.family_id, t.make_l, t.year, t.body_class, t.lmi, t.event_at, t.vehicle_id) b
  LEFT JOIN public.pricing_v2_coefficients pc ON pc.run_id = p_run AND pc.scope = 'platform' AND pc.scope_key = t.platform;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;

-- ── layer 2: condition index from origin rows already in the ledger (no new photo reading here) ───────
CREATE OR REPLACE FUNCTION public.pricing_condition_index_build(p_run text, p_vehicle_ids uuid[] DEFAULT NULL)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '600s' SET work_mem = '256MB' AS $fn$
DECLARE v_n int;
BEGIN
  INSERT INTO public.pricing_runs (run_id, kind, params) VALUES (p_run, 'condition', jsonb_build_object('scoped', p_vehicle_ids IS NOT NULL))
  ON CONFLICT (run_id) DO NOTHING;
  WITH rc AS (
    SELECT DISTINCT ON (r.vehicle_id) r.vehicle_id, r.running_condition::text AS state,
           jsonb_build_object('table', 'vehicle_running_condition', 'field', r.source_field, 'value', r.running_condition::text,
                              'quote', left(r.cited_phrase, 200), 'url', r.source_url, 'run_id', r.run_id) AS cite
    FROM public.vehicle_running_condition r
    WHERE r.retired_at IS NULL AND (p_vehicle_ids IS NULL OR r.vehicle_id = ANY (p_vehicle_ids))
    ORDER BY r.vehicle_id, r.set_at DESC),
  so AS (
    SELECT z.vehicle_id, avg(z.zmax) AS badness, count(*) AS zones,
           jsonb_agg(jsonb_build_object('table', 'surface_observations', 'id', z.top_id, 'zone', z.zone, 'label', z.label,
                                        'severity_x_conf', round(z.zmax::numeric, 3)) ORDER BY z.zmax DESC) AS cites
    FROM (SELECT DISTINCT ON (o.vehicle_id, o.zone) o.vehicle_id, o.zone, o.label, o.id AS top_id,
                 coalesce(o.severity, 0.5) * coalesce(o.confidence, 0.5) AS zmax
          FROM public.surface_observations o
          WHERE o.observation_type = 'condition' AND (p_vehicle_ids IS NULL OR o.vehicle_id = ANY (p_vehicle_ids))
          ORDER BY o.vehicle_id, o.zone, coalesce(o.severity, 0.5) * coalesce(o.confidence, 0.5) DESC) z
    GROUP BY z.vehicle_id),
  cov AS (
    SELECT o.vehicle_id, least(1.0, count(DISTINCT o.zone)::double precision / 12) AS coverage
    FROM public.surface_observations o
    WHERE o.observation_type = 'zone_classify' AND o.zone ~ '^(ext_|int_|mech_)'
      AND o.vehicle_id IN (SELECT vehicle_id FROM so)
    GROUP BY o.vehicle_id),
  tx AS (
    SELECT e.vehicle_id, e.f_condition, e.n_condition,
           (SELECT jsonb_agg(c) FROM jsonb_array_elements(e.citations) c WHERE c->>'f' = 'condition') AS cites
    FROM public.evidence_features_current e
    WHERE e.n_condition > 0 AND (p_vehicle_ids IS NULL OR e.vehicle_id = ANY (p_vehicle_ids))),
  ids AS (SELECT vehicle_id FROM rc UNION SELECT vehicle_id FROM so UNION SELECT vehicle_id FROM tx)
  INSERT INTO public.vehicle_condition_index (vehicle_id, run_id, running_state, photo_badness, photo_zone_coverage,
         text_condition, c_eff, n_sources, citations)
  SELECT i.vehicle_id, p_run, rc.state, so.badness, coalesce(cov.coverage, least(1.0, so.zones / 12.0)), tx.f_condition,
         -- c_eff: higher = better condition; photo badness enters scaled by coverage; missing pieces count as 0 (typical)
         coalesce(-so.badness * coalesce(cov.coverage, least(1.0, so.zones / 12.0)) * 2, 0) + coalesce(tx.f_condition * 0.5, 0),
         (rc.vehicle_id IS NOT NULL)::int + (so.vehicle_id IS NOT NULL)::int + (tx.vehicle_id IS NOT NULL)::int,
         coalesce(CASE WHEN rc.cite IS NOT NULL THEN jsonb_build_array(rc.cite) END, '[]'::jsonb)
           || coalesce(so.cites, '[]'::jsonb) || coalesce(tx.cites, '[]'::jsonb)
  FROM ids i
  LEFT JOIN rc ON rc.vehicle_id = i.vehicle_id
  LEFT JOIN so ON so.vehicle_id = i.vehicle_id
  LEFT JOIN cov ON cov.vehicle_id = i.vehicle_id
  LEFT JOIN tx ON tx.vehicle_id = i.vehicle_id
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET running_state = excluded.running_state, photo_badness = excluded.photo_badness,
    photo_zone_coverage = excluded.photo_zone_coverage, text_condition = excluded.text_condition, c_eff = excluded.c_eff,
    n_sources = excluded.n_sources, citations = excluded.citations, as_of = now();
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;

-- ── calibrate on the calib split: running/condition terms, then residual intervals and confidence ─────
CREATE OR REPLACE FUNCTION public.pricing_v2_calibrate(p_run text, p_condition_run text)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '300s' AS $fn$
DECLARE v_res jsonb; k_run constant double precision := 50; k_cond constant double precision := 200;
BEGIN
  DELETE FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope IN ('running', 'condition');
  DELETE FROM public.pricing_v2_calibration WHERE run_id = p_run;
  UPDATE public.pricing_v2_backtest b SET running_state = ci.running_state, c_eff = ci.c_eff
  FROM public.vehicle_condition_index ci
  WHERE b.run_id = p_run AND ci.run_id = p_condition_run AND ci.vehicle_id = b.vehicle_id;

  WITH res AS (SELECT actual_lp - pred_lp_base AS e, running_state FROM public.pricing_v2_backtest
               WHERE run_id = p_run AND split = 'calib' AND pred_lp_base IS NOT NULL),
  base AS (SELECT avg(e) m FROM res WHERE running_state IS NULL OR running_state = 'running'),
  g AS (SELECT running_state, avg(e) - (SELECT m FROM base) AS g, count(*) n FROM res
        WHERE running_state IN ('project', 'non_running', 'parts_car') GROUP BY 1)
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, beta_raw, n, k_shrink)
  SELECT p_run, 'running', running_state, 'gamma', g * n / (n + k_run), g, n, k_run FROM g;

  WITH res AS (
    SELECT b.actual_lp - b.pred_lp_base - coalesce(c.beta, 0) AS e, b.c_eff
    FROM public.pricing_v2_backtest b
    LEFT JOIN public.pricing_v2_coefficients c ON c.run_id = p_run AND c.scope = 'running' AND c.scope_key = b.running_state
    WHERE b.run_id = p_run AND b.split = 'calib' AND b.pred_lp_base IS NOT NULL AND b.c_eff IS NOT NULL AND b.c_eff <> 0),
  s AS (SELECT regr_slope(e, c_eff) b, count(*) n FROM res)
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, beta_raw, n, k_shrink)
  SELECT p_run, 'condition', 'all', 'beta_cond', coalesce(b, 0) * n / (n + k_cond), b, n, k_cond FROM s;

  UPDATE public.pricing_v2_backtest b SET pred_lp = b.pred_lp_base
       + coalesce((SELECT beta FROM public.pricing_v2_coefficients c WHERE c.run_id = p_run AND c.scope = 'running' AND c.scope_key = b.running_state), 0)
       + coalesce(b.c_eff, 0) * coalesce((SELECT beta FROM public.pricing_v2_coefficients c WHERE c.run_id = p_run AND c.scope = 'condition' AND c.term = 'beta_cond'), 0)
  WHERE b.run_id = p_run AND b.pred_lp_base IS NOT NULL;

  INSERT INTO public.pricing_v2_calibration (run_id, level, comp_band, n, q10, q90, within20, mdape)
  SELECT p_run, level, coalesce(band, 'all'), count(*),
         percentile_cont(0.1) WITHIN GROUP (ORDER BY e),
         percentile_cont(0.9) WITHIN GROUP (ORDER BY e),
         avg((abs(exp(e) - 1) <= 0.2)::int),
         percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(exp(-e) - 1))
  FROM (SELECT level, public.pricing_comp_band(n_comps) AS band, actual_lp - pred_lp AS e
        FROM public.pricing_v2_backtest
        WHERE run_id = p_run AND split = 'calib' AND pred_lp IS NOT NULL AND level IS NOT NULL) z
  GROUP BY GROUPING SETS ((level, band), (level))
  HAVING count(*) >= 30;

  SELECT jsonb_build_object('running', (SELECT jsonb_object_agg(scope_key, jsonb_build_object('beta', round(beta::numeric, 4), 'n', n))
           FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope = 'running'),
         'condition', (SELECT jsonb_build_object('beta', round(beta::numeric, 4), 'raw', round(beta_raw::numeric, 4), 'n', n)
           FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope = 'condition'),
         'calibration', (SELECT jsonb_agg(jsonb_build_object('level', level, 'band', comp_band, 'n', n, 'within20', round(within20::numeric, 3),
           'mdape', round(mdape::numeric, 4))) FROM public.pricing_v2_calibration WHERE run_id = p_run)) INTO v_res;
  UPDATE public.pricing_runs SET result = coalesce(result, '{}'::jsonb) || jsonb_build_object('calibrate', v_res) WHERE run_id = p_run;
  RETURN v_res;
END $fn$;

-- ── channel: what an ask in a marketplace channel is worth relative to the auction value ──────────────
-- Learned from family x model-year cells holding both asks and hammers (same-car pairs are too rare: 22 VIN pairs, 2026-12-01).
CREATE OR REPLACE FUNCTION public.pricing_v2_fit_channel(p_run text, p_hammer_since timestamptz)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '600s' SET work_mem = '256MB' AS $fn$
DECLARE v_res jsonb;
BEGIN
  DELETE FROM public.pricing_channel_adjustments WHERE run_id = p_run;
  WITH asks AS (
    SELECT f.family_id, v.year, cm.channel, ln(v.asking_price) AS la
    FROM public.vehicles v
    JOIN public.pricing_channel_map cm ON cm.source = coalesce(v.platform_source, v.discovery_source) AND cm.channel <> 'auction'
    JOIN public.mv_model_family_names f ON f.make_l = lower(btrim(v.make)) AND f.model_l = lower(btrim(v.model)) AND f.family_id IS NOT NULL
    WHERE v.deleted_at IS NULL AND v.asking_price BETWEEN 500 AND 3000000 AND v.year IS NOT NULL
      AND (v.sale_price IS NULL OR v.sale_price <> v.asking_price)),
  ham AS (
    SELECT s.family_id, s.year, s.lp - coalesce(pc.beta, 0) AS lh
    FROM public.pricing_v2_sales s
    LEFT JOIN public.pricing_v2_coefficients pc ON pc.run_id = p_run AND pc.scope = 'platform' AND pc.scope_key = s.platform
    WHERE s.is_sold AND s.event_at >= p_hammer_since),
  ac AS (SELECT family_id, year, channel, count(*) na, percentile_cont(0.5) WITHIN GROUP (ORDER BY la) mla FROM asks GROUP BY 1, 2, 3 HAVING count(*) >= 3),
  hc AS (SELECT family_id, year, count(*) nh, percentile_cont(0.5) WITHIN GROUP (ORDER BY lh) mlh FROM ham GROUP BY 1, 2 HAVING count(*) >= 3),
  j AS (SELECT ac.channel, public.pricing_price_band(exp(hc.mlh)::numeric) AS band, ac.mla - hc.mlh AS d, ac.na, hc.nh
        FROM ac JOIN hc USING (family_id, year))
  INSERT INTO public.pricing_channel_adjustments (run_id, channel, band, gap_log, ratio, n_cells, n_asks, n_hammers, method)
  SELECT p_run, channel, coalesce(band, 'all'), percentile_cont(0.5) WITHIN GROUP (ORDER BY d),
         exp(percentile_cont(0.5) WITHIN GROUP (ORDER BY d)), count(*), sum(na), sum(nh),
         'median over family x model-year cells (>=3 asks, >=3 BaT-basis hammers since ' || p_hammer_since::date || ') of median ln ask - median ln hammer'
  FROM j GROUP BY GROUPING SETS ((channel, band), (channel));
  SELECT jsonb_object_agg(channel || ':' || band, jsonb_build_object('ratio', round(ratio::numeric, 3), 'cells', n_cells, 'asks', n_asks))
    INTO v_res FROM public.pricing_channel_adjustments WHERE run_id = p_run;
  UPDATE public.pricing_runs SET result = coalesce(result, '{}'::jsonb) || jsonb_build_object('channel', v_res) WHERE run_id = p_run;
  RETURN v_res;
END $fn$;

-- ── score current vehicles (as of now) into nuke_estimates_v2 ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.pricing_v2_score_vehicles(p_run text, p_condition_run text, p_vehicle_ids uuid[])
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '300s' AS $fn$
DECLARE v_n int;
BEGIN
  IF coalesce(array_length(p_vehicle_ids, 1), 0) > 5000 THEN RAISE EXCEPTION 'max 5000 vehicles per call'; END IF;
  INSERT INTO public.nuke_estimates_v2 AS e (vehicle_id, run_id, as_of, family_id, level, n_comps, value_auction, value_low,
         value_high, confidence, channel, channel_band, channel_ratio, value_channel, value_channel_low, value_channel_high,
         mileage_used, running_state, c_eff, terms, comp_event_ids)
  SELECT v.id, p_run, now(), fam.family_id, b.level, b.n_comps,
         round(exp(lp)::numeric), round(exp(lp + cal.q10)::numeric), round(exp(lp + cal.q90)::numeric),
         round(cal.within20::numeric, 3),
         ch.channel, pricing_price_band(exp(lp)::numeric), coalesce(ca.ratio, 1),
         round((exp(lp) * coalesce(ca.ratio, 1))::numeric), round((exp(lp + cal.q10) * coalesce(ca.ratio, 1))::numeric),
         round((exp(lp + cal.q90) * coalesce(ca.ratio, 1))::numeric),
         mi.miles, ci.running_state, ci.c_eff,
         jsonb_build_object('lp_base', round(b.lp_base::numeric, 4), 'b_mi', round(b.b_mi::numeric, 4), 'b_time', round(b.b_time::numeric, 4),
           'gamma_running', round(g_run::numeric, 4), 'beta_cond', round(b_cond::numeric, 4), 'c_eff', ci.c_eff,
           'n_close', b.n_close, 'comp_band', pricing_comp_band(b.n_comps), 'condition_run', p_condition_run,
           'channel_band_ratio_source', CASE WHEN ca.ratio IS NULL THEN 'none (auction or unmapped source)' ELSE 'pricing_channel_adjustments' END),
         coalesce(b.comp_ids, '{}')
  FROM public.vehicles v
  CROSS JOIN LATERAL (SELECT public.pricing_family_of(v.make, v.model) AS family_id) fam
  CROSS JOIN LATERAL (SELECT CASE WHEN v.mileage BETWEEN 1 AND 2000000 THEN v.mileage END AS miles) mi
  CROSS JOIN LATERAL public.pricing_v2_base(p_run, fam.family_id, lower(btrim(v.make)), v.year, upper(v.canonical_body_style),
         CASE WHEN mi.miles IS NOT NULL THEN ln(1 + mi.miles) END, now(), v.id) b
  LEFT JOIN public.vehicle_condition_index ci ON ci.vehicle_id = v.id AND ci.run_id = p_condition_run
  CROSS JOIN LATERAL (SELECT
       coalesce((SELECT beta FROM public.pricing_v2_coefficients c WHERE c.run_id = p_run AND c.scope = 'running' AND c.scope_key = ci.running_state), 0) AS g_run,
       coalesce((SELECT beta FROM public.pricing_v2_coefficients c WHERE c.run_id = p_run AND c.scope = 'condition' AND c.term = 'beta_cond'), 0) AS b_cond) k
  CROSS JOIN LATERAL (SELECT b.lp_base + k.g_run + coalesce(ci.c_eff, 0) * k.b_cond AS lp) l
  CROSS JOIN LATERAL (SELECT c.q10, c.q90, c.within20 FROM public.pricing_v2_calibration c
                      WHERE c.run_id = p_run AND c.level = b.level AND c.comp_band IN (pricing_comp_band(b.n_comps), 'all')
                      ORDER BY (c.comp_band = 'all') LIMIT 1) cal
  LEFT JOIN public.pricing_channel_map ch ON ch.source = coalesce(v.platform_source, v.discovery_source)
  LEFT JOIN public.pricing_channel_adjustments ca ON ca.run_id = p_run AND ca.channel = ch.channel
       AND ca.band = pricing_price_band(exp(l.lp)::numeric)
  WHERE v.id = ANY (p_vehicle_ids) AND fam.family_id IS NOT NULL AND v.year IS NOT NULL AND b.lp_base IS NOT NULL
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET as_of = excluded.as_of, family_id = excluded.family_id, level = excluded.level,
    n_comps = excluded.n_comps, value_auction = excluded.value_auction, value_low = excluded.value_low, value_high = excluded.value_high,
    confidence = excluded.confidence, channel = excluded.channel, channel_band = excluded.channel_band, channel_ratio = excluded.channel_ratio,
    value_channel = excluded.value_channel, value_channel_low = excluded.value_channel_low, value_channel_high = excluded.value_channel_high,
    mileage_used = excluded.mileage_used, running_state = excluded.running_state, c_eff = excluded.c_eff, terms = excluded.terms,
    comp_event_ids = excluded.comp_event_ids, computed_at = now();
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;

-- next batch for a scheduled job: active asks first, then everything else in the feed without a row for this run
CREATE OR REPLACE FUNCTION public.pricing_v2_score_next(p_limit int DEFAULT 2000)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '300s' AS $fn$
DECLARE v_run text; v_cond text; v_ids uuid[]; v_n int;
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v2_run';
  SELECT value INTO v_cond FROM public.pricing_config WHERE key = 'scoring_condition_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;
  SELECT array_agg(id) INTO v_ids FROM (
    SELECT v.id FROM public.vehicles v
    WHERE v.deleted_at IS NULL AND v.year IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = v.id AND e.run_id = v_run
                      AND e.computed_at > now() - interval '7 days')
      AND NOT EXISTS (SELECT 1 FROM public.pricing_v2_skips k WHERE k.vehicle_id = v.id AND k.run_id = v_run
                      AND k.skipped_at > now() - interval '7 days')
    ORDER BY (v.is_for_sale OR v.sale_status = 'for_sale') DESC, v.updated_at DESC
    LIMIT p_limit) q;
  IF v_ids IS NULL THEN RETURN 0; END IF;
  v_n := public.pricing_v2_score_vehicles(v_run, v_cond, v_ids);
  INSERT INTO public.pricing_v2_skips (vehicle_id, run_id)
  SELECT i, v_run FROM unnest(v_ids) i
  WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run)
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET skipped_at = now();
  RETURN v_n;
END $fn$;

CREATE TABLE IF NOT EXISTS public.pricing_v2_skips (
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE, run_id text NOT NULL, skipped_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (vehicle_id, run_id)
);
ALTER TABLE public.pricing_v2_skips ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pricing_v2_skips FROM anon, authenticated;

INSERT INTO public.pricing_config (key, value, set_by, reason) VALUES
  ('scoring_v2_run', '', 'migration 20261201233000', 'run the scheduled scorer uses; blank = idle'),
  ('scoring_condition_run', '', 'migration 20261201233000', 'condition index run the scorer joins')
ON CONFLICT (key) DO NOTHING;

REVOKE ALL ON FUNCTION public.pricing_v2_load_sales(text, text, timestamptz), public.pricing_v2_fit(text, timestamptz),
  public.pricing_v2_backtest_batch(text, text, timestamptz, timestamptz, int), public.pricing_condition_index_build(text, uuid[]),
  public.pricing_v2_calibrate(text, text), public.pricing_v2_fit_channel(text, timestamptz),
  public.pricing_v2_score_vehicles(text, text, uuid[]), public.pricing_v2_score_next(int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pricing_v2_load_sales(text, text, timestamptz), public.pricing_v2_fit(text, timestamptz),
  public.pricing_v2_backtest_batch(text, text, timestamptz, timestamptz, int), public.pricing_condition_index_build(text, uuid[]),
  public.pricing_v2_calibrate(text, text), public.pricing_v2_fit_channel(text, timestamptz),
  public.pricing_v2_score_vehicles(text, text, uuid[]), public.pricing_v2_score_next(int) TO service_role;

COMMIT;
