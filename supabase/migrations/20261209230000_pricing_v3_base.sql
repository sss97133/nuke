-- pricing v3 base: variant-aware comps, text spec/condition layer, evidence (adverse-selection) prior,
-- per-segment conformal intervals and a reliability table (20261209230000).
--
-- WHY. Owner (2026-12-09, "work on this a lot more"): beat the live v2 out of time, make confidence mean something,
-- and stop flagging bad cars as deals. In-DB experiments on a fixed 2,000-lot out-of-time sample (PROGRESS.md):
--   v2 base MdAPE 0.2799 -> weighting comps by model-token similarity (0.03 + jaccard)^3: 0.2453.
-- Residuals on the calibration split also move with title/description words (project -0.49, non-running -0.20,
-- rust -0.14, restored +0.13, ...). This file only adds a shadow run: nothing live reads it until a later
-- promotion that has to beat live v2 out of time.
--
-- WHAT (all service-role only; nothing is written by this file except one temporary cron and its config row).
-- 1. pricing_v3_text_features(title, description) -> text[]: spec/condition words, each a fixed regex (cited by
--    feature name on every scored row).
-- 2. pricing_v3_base(...): v2 comps (same family, year +-6, last 6 years, point in time) weighted additionally by
--    (0.03 + jaccard(model tokens))^3; returns level, counts, weighted median, comp dispersion, effective n,
--    best token match and the top comp ids (citations).
-- 3. pricing_v3_backtest: one row per scored sold lot (actual, v2 prediction, v3 base, features, evidence).
-- 4. pricing_v3_backtest_next(run): scores the next batch of the v2 backtest lots in md5 order up to the quotas
--    stored on the run; the temporary cron 'pricing-v3-backtest' calls it and unschedules itself when done.
-- 5. pricing_v3_calibrate(run): on the calib split fits text-feature gammas (shrunk backfitting) and evidence
--    gammas (thin / partial / full disclosure: the adverse-selection prior measured on sold lots), then stores
--    split-conformal residual quantiles per segment (comp dispersion tercile x price band) in
--    pricing_v3_intervals; returns the out-of-time reliability table (stated vs realised coverage).
-- REVERT: supabase/rollbacks/20261209230000_pricing_v3_base_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '115s';

CREATE OR REPLACE FUNCTION public.pricing_v3_text_features(p_title text, p_desc text)
RETURNS text[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $fn$
  WITH x AS (SELECT lower(coalesce(p_title, '')) t, lower(left(coalesce(p_desc, ''), 4000)) d)
  SELECT array_remove(ARRAY[
    CASE WHEN t ~ 'non-?running|not running|does(n''t| not) run|doesn.t start|won.t start|no engine'
           OR d ~ 'non-?running|not running|does(n''t| not) run|doesn.t start|won.t start|no engine' THEN 'nonrun' END,
    CASE WHEN t ~ '\mproject\M' THEN 'project_t' END,
    CASE WHEN d ~ '\mproject\M' THEN 'project_d' END,
    CASE WHEN t ~ 'barn find|barn-find' OR d ~ 'barn find|barn-find|sat for|stored for (many|several|decades)' THEN 'barnfind' END,
    CASE WHEN t ~ 'salvage|rebuilt title|branded title|bonded title|no title|parts car'
           OR d ~ 'salvage|rebuilt title|branded title|bonded title|no title|parts car' THEN 'salvage' END,
    CASE WHEN t ~ '\mtmu\M|true mileage unknown|exempt' OR d ~ '\mtmu\M|true mileage unknown|exempt' THEN 'tmu' END,
    CASE WHEN d ~ '\mrust' THEN 'rust' END,
    CASE WHEN d ~ '\mneeds\M' THEN 'needs' END,
    CASE WHEN t ~ 'patina' OR d ~ 'patina' THEN 'patina' END,
    CASE WHEN d ~ 'crack' THEN 'cracked' END,
    CASE WHEN d ~ '\mdent' THEN 'dent' END,
    CASE WHEN d ~ 'leak' THEN 'leak' END,
    CASE WHEN d ~ 'accident|collision|frame damage' THEN 'accident' END,
    CASE WHEN t ~ 'replica|tribute|\mclone\M|recreation|continuation' OR d ~ 'replica|tribute|\mclone\M|recreation|continuation' THEN 'replica' END,
    CASE WHEN t ~ 'kit car' OR d ~ 'kit car' THEN 'kitcar' END,
    CASE WHEN t ~ 'rat rod|hot rod|street rod' OR d ~ 'rat rod|hot rod|street rod' THEN 'ratrod' END,
    CASE WHEN d ~ 'rotisserie' THEN 'rotis' END,
    CASE WHEN t ~ 'concours|pebble beach|best in class' OR d ~ 'concours|pebble beach|best in class' THEN 'concours' END,
    CASE WHEN d ~ 'frame-off|frame off|body-off|nut.and.bolt' THEN 'frameoff' END,
    CASE WHEN t ~ 'restor' OR d ~ 'restor' THEN 'restored' END,
    CASE WHEN d ~ 'numbers.matching' THEN 'numbers' END,
    CASE WHEN t ~ 'survivor|unrestored' OR d ~ 'survivor|unrestored' THEN 'survivor' END,
    CASE WHEN d ~ 'one.owner|single.owner|original owner' THEN 'oneowner' END,
    CASE WHEN t ~ 'low.mile|\d{1,2},?\d{3} (original )?miles' OR d ~ 'low.mile|\d{1,2},?\d{3} (original )?miles' THEN 'lowmile' END,
    CASE WHEN d ~ 'service records|documented|window sticker|build sheet|marti report' THEN 'docs' END,
    CASE WHEN d ~ 'original paint' THEN 'origpaint' END,
    CASE WHEN d ~ 'repaint|refinished|resprayed' THEN 'repaint' END,
    CASE WHEN t ~ 'restomod|resto-mod|pro.touring|ls.swap|ls-powered|engine swap|swapped'
           OR d ~ 'restomod|resto-mod|pro.touring|ls.swap|ls-powered|engine swap|swapped' THEN 'restomod' END,
    CASE WHEN t ~ 'modified|aftermarket|custom' OR d ~ 'modified|aftermarket|custom' THEN 'modified' END,
    CASE WHEN t ~ 'lifted|lift kit' OR d ~ 'lifted|lift kit' THEN 'lifted' END,
    CASE WHEN d ~ 'manual (transmission|gearbox)|\d-speed manual|stick shift' THEN 'manual' END,
    CASE WHEN d ~ 'automatic transmission|\d-speed automatic' THEN 'automatic' END,
    CASE WHEN t ~ 'right.hand.drive|\mrhd\M' OR d ~ 'right.hand.drive|\mrhd\M' THEN 'rhd' END,
    CASE WHEN t ~ '\m(amg|gt3|gt2|rs|svt|ss|z28|z/28|gt500|gt350|hemi|cobra|turbo s|m3|m5)\M' THEN 'perf_trim' END,
    CASE WHEN t ~ '\m(sedan|4-door|four-door|wagon)\M' THEN 'body_practical' END
  ], NULL) FROM x
$fn$;

CREATE OR REPLACE FUNCTION public.pricing_v3_base(p_run text, p_family uuid, p_make_l text, p_model_l text, p_year int, p_body text,
    p_lmi double precision, p_as_of timestamptz, p_exclude_vehicle uuid)
RETURNS TABLE (level text, n_comps int, n_close int, lp_base double precision, disp double precision, n_eff double precision,
               top_jac double precision, comp_ids uuid[])
LANGUAGE sql STABLE SET search_path = public AS $fn$
  WITH k AS (
    SELECT public.pricing_v2_term(p_run, p_family, p_make_l, 'b_mi') AS b_mi,
           public.pricing_v2_term(p_run, p_family, p_make_l, 'b_time') AS b_time,
           coalesce((SELECT beta FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope = 'outcome' AND scope_key = 'no_sale'), 0) AS g_ns,
           extract(epoch FROM p_as_of) / 31557600.0 AS t0,
           string_to_array(coalesce(p_model_l, ''), ' ') AS tk),
  c0 AS (
    SELECT s.auction_event_id, s.is_sold, abs(s.year - p_year) AS dy,
           s.lp - coalesce(pc.beta, 0) - CASE WHEN s.is_sold THEN 0 ELSE k.g_ns END
             + k.b_time * (k.t0 - s.t_years)
             + CASE WHEN p_lmi IS NOT NULL AND s.lmi IS NOT NULL THEN k.b_mi * (p_lmi - s.lmi) ELSE 0 END AS lp_adj,
           (CASE abs(s.year - p_year) WHEN 0 THEN 1.0 WHEN 1 THEN 0.8 WHEN 2 THEN 0.5 WHEN 3 THEN 0.3 ELSE 0.1 END)
             * exp(-(k.t0 - s.t_years) / 2.0)
             * CASE WHEN s.is_sold THEN 1.0 ELSE 0.5 END
             * CASE WHEN p_body IS NULL OR s.body_class IS NULL THEN 0.7 WHEN s.body_class = p_body THEN 1.0 ELSE 0 END
             * CASE WHEN p_lmi IS NOT NULL AND s.lmi IS NULL THEN 0.7 ELSE 1.0 END AS w0,
           coalesce((SELECT count(*) FROM unnest(k.tk) a WHERE a = ANY (string_to_array(s.model_l, ' ')))::double precision
             / nullif((SELECT count(DISTINCT u) FROM unnest(k.tk || string_to_array(s.model_l, ' ')) u), 0), 0) AS jac
    FROM public.pricing_v2_sales s
    CROSS JOIN k
    LEFT JOIN public.pricing_v2_coefficients pc ON pc.run_id = p_run AND pc.scope = 'platform' AND pc.scope_key = s.platform
    WHERE s.family_id = p_family AND s.year BETWEEN p_year - 6 AND p_year + 6
      AND s.event_at < p_as_of AND s.event_at >= p_as_of - interval '6 years'
      AND s.vehicle_id IS DISTINCT FROM p_exclude_vehicle),
  c AS (SELECT *, w0 * power(0.03 + jac, 3) AS w FROM c0),
  top AS (SELECT * FROM c WHERE w > 0 ORDER BY w DESC LIMIT 80),
  wm AS (SELECT lp_adj, w, sum(w) OVER (ORDER BY lp_adj ROWS UNBOUNDED PRECEDING) AS cw, sum(w) OVER () AS tw FROM top),
  med AS (SELECT (SELECT lp_adj FROM wm WHERE cw >= tw / 2 ORDER BY lp_adj LIMIT 1) AS m),
  agg AS (SELECT count(*)::int n, count(*) FILTER (WHERE is_sold AND dy <= 3)::int n_close,
                 power(sum(w), 2) / nullif(sum(w * w), 0) AS n_eff, max(jac) AS top_jac,
                 (array_agg(auction_event_id ORDER BY w DESC))[1:25] ids FROM top)
  SELECT CASE WHEN agg.n_close >= 3 THEN 'L0' WHEN agg.n >= 3 THEN 'L1' END,
         agg.n, agg.n_close,
         CASE WHEN agg.n >= 3 THEN med.m END,
         (SELECT sum(w * abs(lp_adj - med.m)) / nullif(sum(w), 0) FROM wm),
         agg.n_eff, agg.top_jac, agg.ids
  FROM agg, med
$fn$;

-- the FK to vehicles needs SHARE ROW EXCLUSIVE on vehicles; long MV refreshes hold ACCESS SHARE (20261209220000):
-- take the lock first, each try waiting at most 5s, up to 12 tries.
DO $retry$
DECLARE i int;
BEGIN
  FOR i IN 1..12 LOOP
    BEGIN
      LOCK TABLE public.vehicles IN SHARE ROW EXCLUSIVE MODE;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(4);
    END;
  END LOOP;
  RAISE EXCEPTION 'pricing_v3_base: vehicles lock busy after 12 tries';
END
$retry$;

CREATE TABLE IF NOT EXISTS public.pricing_v3_backtest (
  run_id text NOT NULL,
  auction_event_id uuid NOT NULL REFERENCES public.auction_events(id) ON DELETE CASCADE,
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE CASCADE,
  split text NOT NULL,
  platform text,
  event_at timestamptz,
  actual_lp double precision NOT NULL,
  pred_lp_v2 double precision,            -- the v2 run's full prediction for the same lot (the bar to beat)
  level text,
  n_comps int,
  n_close int,
  n_eff double precision,
  disp double precision,
  top_jac double precision,
  lp_base double precision,               -- v3 comps base + platform gamma
  feats text[] NOT NULL DEFAULT '{}',
  evidence jsonb NOT NULL DEFAULT '{}'::jsonb,   -- {n_photos, desc_len, has_mi, has_vin, class}
  pred_lp double precision,               -- base + text + evidence gammas (set by pricing_v3_calibrate)
  segment text,
  comp_ids uuid[],
  scored_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, auction_event_id)
);
COMMENT ON TABLE public.pricing_v3_backtest IS
  'Shadow v3 out-of-time backtest rows (point in time comps). Compared against pred_lp_v2 on the same lots before any promotion.';

CREATE TABLE IF NOT EXISTS public.pricing_v3_intervals (
  run_id text NOT NULL,
  segment text NOT NULL,                  -- d<disp tercile>|<price band>, or 'all'
  n int NOT NULL,
  q05 double precision, q10 double precision, q25 double precision, q50 double precision,
  q75 double precision, q90 double precision, q95 double precision,
  within20 double precision,              -- calib share with |error| <= 20%: the stated confidence of this segment
  mdape double precision,
  computed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, segment)
);
COMMENT ON TABLE public.pricing_v3_intervals IS
  'Split-conformal residual quantiles (actual - predicted, log) per segment from the calib split of a v3 run.';

ALTER TABLE public.pricing_v3_backtest ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pricing_v3_intervals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pricing_v3_backtest, public.pricing_v3_intervals FROM PUBLIC, anon, authenticated;
DROP POLICY IF EXISTS pricing_read_authenticated ON public.pricing_v3_intervals;
CREATE POLICY pricing_read_authenticated ON public.pricing_v3_intervals FOR SELECT TO authenticated USING (true);
GRANT SELECT ON public.pricing_v3_intervals TO authenticated;

-- evidence completeness: what the listing let a buyer see (photos, words, mileage, VIN)
CREATE OR REPLACE FUNCTION public.pricing_v3_evidence_class(p_n_photos int, p_desc_len int, p_has_mi boolean)
RETURNS text LANGUAGE sql IMMUTABLE AS $fn$
  SELECT CASE WHEN coalesce(p_n_photos, 0) < 10 OR coalesce(p_desc_len, 0) < 300 OR NOT coalesce(p_has_mi, false) THEN 'thin'
              WHEN p_n_photos < 40 OR p_desc_len < 1500 THEN 'partial'
              ELSE 'full' END
$fn$;

CREATE OR REPLACE FUNCTION public.pricing_v3_backtest_next(p_run text, p_limit int DEFAULT 800)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_src text; v_q_calib int; v_q_oot int; v_n int := 0; v_split text; v_k int;
BEGIN
  SELECT params->>'src_run', (params->>'calib_max')::int, (params->>'oot_max')::int INTO v_src, v_q_calib, v_q_oot
  FROM public.pricing_runs WHERE run_id = p_run;
  IF v_src IS NULL THEN RETURN -1; END IF;
  FOREACH v_split IN ARRAY ARRAY['oot', 'calib'] LOOP
    INSERT INTO public.pricing_v3_backtest (run_id, auction_event_id, vehicle_id, split, platform, event_at, actual_lp, pred_lp_v2,
           level, n_comps, n_close, n_eff, disp, top_jac, lp_base, feats, evidence, comp_ids)
    SELECT p_run, t.auction_event_id, t.vehicle_id, v_split, s.platform, s.event_at, t.actual_lp, t.pred_lp,
           b.level, b.n_comps, b.n_close, b.n_eff, b.disp, b.top_jac, b.lp_base + coalesce(pc.beta, 0),
           public.pricing_v3_text_features(coalesce(v.listing_title, v.bat_listing_title, v.title, '') || ' ' || coalesce(v.model, ''),
             coalesce(v.highlights, '') || ' ' || coalesce(v.modifications, '') || ' ' || coalesce(v.known_flaws, '') || ' ' || left(coalesce(v.description, ''), 4000)),
           jsonb_build_object('n_photos', ph.n, 'desc_len', length(coalesce(v.description, '')), 'has_mi', s.lmi IS NOT NULL,
             'has_vin', length(coalesce(v.vin, '')) >= 11,
             'class', public.pricing_v3_evidence_class(ph.n::int, length(coalesce(v.description, '')), s.lmi IS NOT NULL)),
           b.comp_ids
    FROM (SELECT x.* FROM (SELECT * FROM public.pricing_v2_backtest
                           WHERE run_id = v_src AND split = v_split AND pred_lp_base IS NOT NULL
                           ORDER BY md5(auction_event_id::text)
                           LIMIT CASE v_split WHEN 'oot' THEN v_q_oot ELSE v_q_calib END) x
          WHERE NOT EXISTS (SELECT 1 FROM public.pricing_v3_backtest y WHERE y.run_id = p_run AND y.auction_event_id = x.auction_event_id)
          ORDER BY md5(x.auction_event_id::text) LIMIT p_limit - v_n) t
    JOIN public.pricing_v2_sales s ON s.auction_event_id = t.auction_event_id
    LEFT JOIN public.vehicles v ON v.id = t.vehicle_id
    LEFT JOIN LATERAL (SELECT count(*) n FROM (SELECT 1 FROM public.vehicle_images vi WHERE vi.vehicle_id = t.vehicle_id LIMIT 200) z) ph ON true
    CROSS JOIN LATERAL public.pricing_v3_base(v_src, s.family_id, s.make_l, s.model_l, s.year, s.body_class, s.lmi, s.event_at, s.vehicle_id) b
    LEFT JOIN public.pricing_v2_coefficients pc ON pc.run_id = v_src AND pc.scope = 'platform' AND pc.scope_key = s.platform;
    GET DIAGNOSTICS v_k = ROW_COUNT;
    v_n := v_n + v_k;
    EXIT WHEN v_n >= p_limit;
  END LOOP;
  IF v_n = 0 THEN
    UPDATE public.pricing_runs SET finished_at = coalesce(finished_at, now()) WHERE run_id = p_run;
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'pricing-v3-backtest';
  END IF;
  RETURN v_n;
END $fn$;

CREATE OR REPLACE FUNCTION public.pricing_v3_calibrate(p_run text, p_lambda double precision DEFAULT 100, p_passes int DEFAULT 5)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '300s' AS $fn$
DECLARE v_mu double precision; r record; nb double precision; p int; v_cut1 double precision; v_cut2 double precision; v_res jsonb;
        k_ev constant double precision := 100;
BEGIN
  DELETE FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope IN ('text', 'evidence', 'v3_bias');
  DELETE FROM public.pricing_v3_intervals WHERE run_id = p_run;

  -- text gammas: shrunk backfitting on calib residuals (actual - v3 base), centred
  CREATE TEMP TABLE IF NOT EXISTS _v3cf (auction_event_id uuid, e double precision, f text[], fit double precision) ON COMMIT DROP;
  TRUNCATE _v3cf;
  INSERT INTO _v3cf SELECT auction_event_id, actual_lp - lp_base, feats, 0 FROM public.pricing_v3_backtest
  WHERE run_id = p_run AND split = 'calib' AND lp_base IS NOT NULL;
  SELECT avg(e) INTO v_mu FROM _v3cf;
  UPDATE _v3cf SET e = e - v_mu;
  CREATE TEMP TABLE IF NOT EXISTS _v3co (f text, beta double precision, n int) ON COMMIT DROP;
  TRUNCATE _v3co;
  INSERT INTO _v3co SELECT u.feat, 0, count(*) FROM _v3cf, unnest(_v3cf.f) AS u(feat) GROUP BY u.feat HAVING count(*) >= 10;
  FOR p IN 1..p_passes LOOP
    FOR r IN SELECT f, beta FROM _v3co ORDER BY f LOOP
      SELECT coalesce(sum(e - fit + r.beta) / (count(*) + p_lambda), 0) INTO nb FROM _v3cf WHERE r.f = ANY (f);
      UPDATE _v3cf SET fit = fit + (nb - r.beta) WHERE r.f = ANY (f);
      UPDATE _v3co SET beta = nb WHERE _v3co.f = r.f;
    END LOOP;
  END LOOP;
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, n, k_shrink, meta)
  SELECT p_run, 'text', f, 'gamma', beta, n, p_lambda, jsonb_build_object('method', 'shrunk backfitting on calib residuals vs v3 base')
  FROM _v3co;
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, n)
  VALUES (p_run, 'v3_bias', 'all', 'mu', v_mu, (SELECT count(*) FROM _v3cf));

  -- evidence gammas (adverse selection measured on sold lots): residual after text, by disclosure class
  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, beta_raw, n, k_shrink)
  SELECT p_run, 'evidence', cls, 'gamma', g * n / (n + k_ev), g, n, k_ev
  FROM (SELECT b.evidence->>'class' cls, avg(c.e - c.fit) g, count(*) n
        FROM _v3cf c JOIN public.pricing_v3_backtest b ON b.run_id = p_run AND b.auction_event_id = c.auction_event_id
        GROUP BY 1) z WHERE cls IS NOT NULL;

  UPDATE public.pricing_v3_backtest b SET pred_lp = b.lp_base + v_mu
       + coalesce((SELECT sum(c.beta) FROM public.pricing_v2_coefficients c WHERE c.run_id = p_run AND c.scope = 'text' AND c.scope_key = ANY (b.feats)), 0)
       + coalesce((SELECT c.beta FROM public.pricing_v2_coefficients c WHERE c.run_id = p_run AND c.scope = 'evidence' AND c.scope_key = b.evidence->>'class'), 0)
  WHERE b.run_id = p_run AND b.lp_base IS NOT NULL;

  -- segments: comp dispersion tercile (cut on calib) x price band of the prediction
  SELECT percentile_cont(1.0/3) WITHIN GROUP (ORDER BY disp), percentile_cont(2.0/3) WITHIN GROUP (ORDER BY disp)
  INTO v_cut1, v_cut2 FROM public.pricing_v3_backtest WHERE run_id = p_run AND split = 'calib' AND pred_lp IS NOT NULL;
  UPDATE public.pricing_v3_backtest b SET segment =
       CASE WHEN b.disp IS NULL OR b.disp <= v_cut1 THEN 'd1' WHEN b.disp <= v_cut2 THEN 'd2' ELSE 'd3' END || '|' ||
       CASE WHEN b.pred_lp < ln(20000) THEN 'p1' WHEN b.pred_lp < ln(75000) THEN 'p2' ELSE 'p3' END
  WHERE b.run_id = p_run AND b.pred_lp IS NOT NULL;

  INSERT INTO public.pricing_v3_intervals (run_id, segment, n, q05, q10, q25, q50, q75, q90, q95, within20, mdape)
  SELECT p_run, coalesce(segment, 'all'), count(*),
         percentile_cont(0.05) WITHIN GROUP (ORDER BY e), percentile_cont(0.10) WITHIN GROUP (ORDER BY e),
         percentile_cont(0.25) WITHIN GROUP (ORDER BY e), percentile_cont(0.50) WITHIN GROUP (ORDER BY e),
         percentile_cont(0.75) WITHIN GROUP (ORDER BY e), percentile_cont(0.90) WITHIN GROUP (ORDER BY e),
         percentile_cont(0.95) WITHIN GROUP (ORDER BY e),
         avg((abs(exp(-e) - 1) <= 0.2)::int), percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(exp(-e) - 1))
  FROM (SELECT segment, actual_lp - pred_lp AS e FROM public.pricing_v3_backtest
        WHERE run_id = p_run AND split = 'calib' AND pred_lp IS NOT NULL) z
  GROUP BY GROUPING SETS ((segment), ())
  HAVING count(*) >= 30;

  UPDATE public.pricing_runs SET params = params || jsonb_build_object('disp_cut1', v_cut1, 'disp_cut2', v_cut2) WHERE run_id = p_run;
  v_res := public.pricing_v3_report(p_run);
  UPDATE public.pricing_runs SET result = coalesce(result, '{}'::jsonb) || jsonb_build_object('calibrate', v_res) WHERE run_id = p_run;
  RETURN v_res;
END $fn$;

-- out-of-time report: error vs v2 on the same lots, stated vs realised interval coverage, confidence reliability
CREATE OR REPLACE FUNCTION public.pricing_v3_report(p_run text)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = public AS $fn$
  WITH o AS (
    SELECT b.*, coalesce(i.segment, 'all') seg_used,
           coalesce(i.q05, a.q05) q05, coalesce(i.q10, a.q10) q10, coalesce(i.q25, a.q25) q25,
           coalesce(i.q75, a.q75) q75, coalesce(i.q90, a.q90) q90, coalesce(i.q95, a.q95) q95,
           coalesce(i.within20, a.within20) conf, b.actual_lp - b.pred_lp e
    FROM public.pricing_v3_backtest b
    JOIN public.pricing_v3_intervals a ON a.run_id = p_run AND a.segment = 'all'
    LEFT JOIN public.pricing_v3_intervals i ON i.run_id = p_run AND i.segment = b.segment
    WHERE b.run_id = p_run AND b.split = 'oot' AND b.pred_lp IS NOT NULL AND b.pred_lp_v2 IS NOT NULL)
  SELECT jsonb_build_object(
    'n_oot', (SELECT count(*) FROM o),
    'mdape_v2', (SELECT round(percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(exp(pred_lp_v2 - actual_lp) - 1))::numeric, 4) FROM o),
    'mdape_v3_base', (SELECT round(percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(exp(lp_base - actual_lp) - 1))::numeric, 4) FROM o),
    'mdape_v3', (SELECT round(percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(exp(pred_lp - actual_lp) - 1))::numeric, 4) FROM o),
    'mal_v2', (SELECT round(avg(abs(pred_lp_v2 - actual_lp))::numeric, 4) FROM o),
    'mal_v3', (SELECT round(avg(abs(pred_lp - actual_lp))::numeric, 4) FROM o),
    'within20_v2', (SELECT round(avg((abs(exp(pred_lp_v2 - actual_lp) - 1) <= 0.2)::int)::numeric, 3) FROM o),
    'within20_v3', (SELECT round(avg((abs(exp(pred_lp - actual_lp) - 1) <= 0.2)::int)::numeric, 3) FROM o),
    'coverage', (SELECT jsonb_build_object(
        'stated_50', round(avg((e BETWEEN q25 AND q75)::int)::numeric, 3),
        'stated_80', round(avg((e BETWEEN q10 AND q90)::int)::numeric, 3),
        'stated_90', round(avg((e BETWEEN q05 AND q95)::int)::numeric, 3)) FROM o),
    'by_segment', (SELECT jsonb_agg(jsonb_build_object('seg', seg_used, 'n', n, 'stated_conf', conf, 'realised_within20', w20,
                     'cov80', cov80, 'mdape_v3', md3, 'mdape_v2', md2) ORDER BY seg_used)
                   FROM (SELECT seg_used, count(*) n, round(max(conf)::numeric, 3) conf,
                                round(avg((abs(exp(-e) - 1) <= 0.2)::int)::numeric, 3) w20,
                                round(avg((e BETWEEN q10 AND q90)::int)::numeric, 3) cov80,
                                round(percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(exp(-e) - 1))::numeric, 4) md3,
                                round(percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(exp(pred_lp_v2 - actual_lp) - 1))::numeric, 4) md2
                         FROM o GROUP BY seg_used) s),
    'by_evidence', (SELECT jsonb_object_agg(cls, jsonb_build_object('n', n, 'mean_resid_v3', mr, 'mean_resid_v2', mr2))
                    FROM (SELECT evidence->>'class' cls, count(*) n, round(avg(e)::numeric, 3) mr,
                                 round(avg(actual_lp - pred_lp_v2)::numeric, 3) mr2 FROM o GROUP BY 1) s))
$fn$;

REVOKE ALL ON FUNCTION public.pricing_v3_text_features(text, text), public.pricing_v3_evidence_class(int, int, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.pricing_v3_base(text, uuid, text, text, int, text, double precision, timestamptz, uuid),
  public.pricing_v3_backtest_next(text, int), public.pricing_v3_calibrate(text, double precision, int),
  public.pricing_v3_report(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pricing_v3_base(text, uuid, text, text, int, text, double precision, timestamptz, uuid),
  public.pricing_v3_backtest_next(text, int), public.pricing_v3_calibrate(text, double precision, int),
  public.pricing_v3_report(text) TO service_role;

-- the shadow run and its temporary backtest driver (unschedules itself when the quotas are scored)
INSERT INTO public.pricing_runs (run_id, kind, params)
VALUES ('v3-exp-20261209', 'backtest', jsonb_build_object('src_run', 'v2-fit-20261201', 'calib_max', 8000, 'oot_max', 12000,
        'weight', '(0.03 + jaccard(model tokens))^3', 'why', 'shadow v3: variant-aware comps + text + evidence prior + conformal'))
ON CONFLICT (run_id) DO NOTHING;

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'pricing-v3-backtest';
    PERFORM cron.schedule(
      'pricing-v3-backtest',
      '2-59/4 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '180s'; SET lock_timeout = '5s'; SELECT public.pricing_v3_backtest_next('v3-exp-20261209', 800) WHERE NOT public.auction_close_yield('pricing-v3-backtest');$cmd$
    );
  END IF;
END
$cron$;

commit;
