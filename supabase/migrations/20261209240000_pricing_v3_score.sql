-- pricing v3 scoring (shadow): evidence-aware conformal segments, pessimistic prior for unobserved condition,
-- value-of-information, and a for-sale scorer into nuke_estimates_v2 under the v3 run id (20261209240000).
--
-- WHY. Owner direction 2026-12-09 (relayed): (3) what a listing does not show is probably worse, more so in private
-- channels, so a deal must clear the range AFTER a pessimistic prior on unobserved condition, and thin evidence must
-- lower confidence; (4) each estimate names the missing fact that would most narrow it; (6) stated intervals must
-- match realised coverage. Interim measure (2026-12-09 9:50 AM AST, 1,600 out-of-time lots): v3 base MdAPE 0.2480
-- vs live v2 0.2780 on the same lots.
--
-- WHAT.
-- 1. pricing_v3_calibrate (replaced): conformal segments now d<disp tercile>|p<price band>|<evidence class>, stored
--    at three levels (d|p|e, d|p, all) so a sparse cell falls back to its parent.
-- 2. pricing_v3_interval(run, disp, lp, class): the most specific stored segment for a prediction.
-- 3. pricing_v3_report (replaced): same out-of-time report, using the fallback lookup.
-- 4. pricing_v3_score_vehicles(run, ids): v3 estimate for current vehicles into nuke_estimates_v2 (run_id = v3 run).
--    value_channel_low is computed from the pessimistic estimate: in non-auction channels the evidence gamma is
--    multiplied by pricing_config.adverse_private_mult (default 1.5, owner to decide) and thin listings take the
--    segment's q25 instead of the median for what they did not show. terms carry every layer and its evidence, plus
--    voi_fact / voi_width_gain (the missing fact that would most narrow the interval).
-- 5. pricing_v3_score_next + cron 'pricing-v3-score' (for-sale vehicles only, clear minutes). Shadow only: the feed
--    keeps reading pricing_config.active_v2_run until a promotion PR.
-- REVERT: supabase/rollbacks/20261209240000_pricing_v3_score_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

INSERT INTO public.pricing_config (key, value, set_by, reason) VALUES
  ('scoring_v3_run', 'v3-exp-20261209', 'migration 20261209240000', 'v3 shadow run scored for for-sale vehicles by cron pricing-v3-score'),
  ('adverse_private_mult', '1.5', 'migration 20261209240000',
   'multiplier on the evidence (adverse-selection) gamma for non-auction channels in the pessimistic deal estimate; design assumption pending owner decision')
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.pricing_v3_segment(p_cut1 double precision, p_cut2 double precision, p_disp double precision,
    p_lp double precision, p_class text)
RETURNS text LANGUAGE sql IMMUTABLE AS $fn$
  SELECT CASE WHEN p_disp IS NULL OR p_disp <= p_cut1 THEN 'd1' WHEN p_disp <= p_cut2 THEN 'd2' ELSE 'd3' END || '|' ||
         CASE WHEN p_lp < ln(20000) THEN 'p1' WHEN p_lp < ln(75000) THEN 'p2' ELSE 'p3' END || '|' ||
         coalesce(p_class, 'thin')
$fn$;

-- most specific stored interval: d|p|e, else d|p, else all
CREATE OR REPLACE FUNCTION public.pricing_v3_interval(p_run text, p_segment text)
RETURNS public.pricing_v3_intervals LANGUAGE sql STABLE SET search_path = public AS $fn$
  SELECT i.* FROM public.pricing_v3_intervals i
  WHERE i.run_id = p_run AND i.segment IN (p_segment, split_part(p_segment, '|', 1) || '|' || split_part(p_segment, '|', 2), 'all')
  ORDER BY length(i.segment) DESC LIMIT 1
$fn$;

CREATE OR REPLACE FUNCTION public.pricing_v3_calibrate(p_run text, p_lambda double precision DEFAULT 100, p_passes int DEFAULT 5)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '300s' AS $fn$
DECLARE v_mu double precision; r record; nb double precision; p int; v_cut1 double precision; v_cut2 double precision; v_res jsonb;
        k_ev constant double precision := 100;
BEGIN
  DELETE FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope IN ('text', 'evidence', 'v3_bias');
  DELETE FROM public.pricing_v3_intervals WHERE run_id = p_run;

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

  INSERT INTO public.pricing_v2_coefficients (run_id, scope, scope_key, term, beta, beta_raw, n, k_shrink, meta)
  SELECT p_run, 'evidence', cls, 'gamma', g * n / (n + k_ev), g, n, k_ev,
         jsonb_build_object('rule', 'thin: <10 photos or <300 chars or no mileage; partial: <40 photos or <1500 chars; else full')
  FROM (SELECT b.evidence->>'class' cls, avg(c.e - c.fit) g, count(*) n
        FROM _v3cf c JOIN public.pricing_v3_backtest b ON b.run_id = p_run AND b.auction_event_id = c.auction_event_id
        GROUP BY 1) z WHERE cls IS NOT NULL;

  UPDATE public.pricing_v3_backtest b SET pred_lp = b.lp_base + v_mu
       + coalesce((SELECT sum(c.beta) FROM public.pricing_v2_coefficients c WHERE c.run_id = p_run AND c.scope = 'text' AND c.scope_key = ANY (b.feats)), 0)
       + coalesce((SELECT c.beta FROM public.pricing_v2_coefficients c WHERE c.run_id = p_run AND c.scope = 'evidence' AND c.scope_key = b.evidence->>'class'), 0)
  WHERE b.run_id = p_run AND b.lp_base IS NOT NULL;

  SELECT percentile_cont(1.0/3) WITHIN GROUP (ORDER BY disp), percentile_cont(2.0/3) WITHIN GROUP (ORDER BY disp)
  INTO v_cut1, v_cut2 FROM public.pricing_v3_backtest WHERE run_id = p_run AND split = 'calib' AND pred_lp IS NOT NULL;
  UPDATE public.pricing_v3_backtest b SET segment = public.pricing_v3_segment(v_cut1, v_cut2, b.disp, b.pred_lp, b.evidence->>'class')
  WHERE b.run_id = p_run AND b.pred_lp IS NOT NULL;

  INSERT INTO public.pricing_v3_intervals (run_id, segment, n, q05, q10, q25, q50, q75, q90, q95, within20, mdape)
  SELECT p_run,
         CASE WHEN GROUPING(seg_dp) = 1 THEN 'all' WHEN GROUPING(segment) = 1 THEN seg_dp ELSE segment END,
         count(*),
         percentile_cont(0.05) WITHIN GROUP (ORDER BY e), percentile_cont(0.10) WITHIN GROUP (ORDER BY e),
         percentile_cont(0.25) WITHIN GROUP (ORDER BY e), percentile_cont(0.50) WITHIN GROUP (ORDER BY e),
         percentile_cont(0.75) WITHIN GROUP (ORDER BY e), percentile_cont(0.90) WITHIN GROUP (ORDER BY e),
         percentile_cont(0.95) WITHIN GROUP (ORDER BY e),
         avg((abs(exp(-e) - 1) <= 0.2)::int), percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(exp(-e) - 1))
  FROM (SELECT segment, split_part(segment, '|', 1) || '|' || split_part(segment, '|', 2) AS seg_dp, actual_lp - pred_lp AS e
        FROM public.pricing_v3_backtest
        WHERE run_id = p_run AND split = 'calib' AND pred_lp IS NOT NULL) z
  GROUP BY GROUPING SETS ((seg_dp, segment), (seg_dp), ())
  HAVING count(*) >= 30;

  UPDATE public.pricing_runs SET params = params || jsonb_build_object('disp_cut1', v_cut1, 'disp_cut2', v_cut2) WHERE run_id = p_run;
  v_res := public.pricing_v3_report(p_run);
  UPDATE public.pricing_runs SET result = coalesce(result, '{}'::jsonb) || jsonb_build_object('calibrate', v_res) WHERE run_id = p_run;
  RETURN v_res;
END $fn$;

CREATE OR REPLACE FUNCTION public.pricing_v3_report(p_run text)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = public AS $fn$
  WITH o AS (
    SELECT b.*, i.segment seg_used, i.q05, i.q10, i.q25, i.q75, i.q90, i.q95, i.within20 conf, b.actual_lp - b.pred_lp e
    FROM public.pricing_v3_backtest b
    CROSS JOIN LATERAL public.pricing_v3_interval(p_run, b.segment) i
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
    'reliability', (SELECT jsonb_agg(jsonb_build_object('conf_band', cb, 'n', n, 'stated', st, 'realised', w20) ORDER BY cb)
                    FROM (SELECT width_bucket(conf, 0, 1, 10) cb, count(*) n, round(avg(conf)::numeric, 3) st,
                                 round(avg((abs(exp(-e) - 1) <= 0.2)::int)::numeric, 3) w20 FROM o GROUP BY 1) s),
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

CREATE OR REPLACE FUNCTION public.pricing_v3_score_vehicles(p_run text, p_vehicle_ids uuid[])
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '300s' AS $fn$
DECLARE v_n int; v_src text; v_cut1 double precision; v_cut2 double precision; v_mu double precision; v_mult double precision;
BEGIN
  IF coalesce(array_length(p_vehicle_ids, 1), 0) > 2000 THEN RAISE EXCEPTION 'max 2000 vehicles per call'; END IF;
  SELECT params->>'src_run', (params->>'disp_cut1')::double precision, (params->>'disp_cut2')::double precision
    INTO v_src, v_cut1, v_cut2 FROM public.pricing_runs WHERE run_id = p_run;
  IF v_cut1 IS NULL THEN RAISE EXCEPTION 'run % is not calibrated (pricing_v3_calibrate)', p_run; END IF;
  SELECT beta INTO v_mu FROM public.pricing_v2_coefficients WHERE run_id = p_run AND scope = 'v3_bias' AND scope_key = 'all';
  SELECT coalesce((SELECT value FROM public.pricing_config WHERE key = 'adverse_private_mult'), '1.5')::double precision INTO v_mult;

  INSERT INTO public.nuke_estimates_v2 AS e (vehicle_id, run_id, as_of, family_id, level, n_comps, value_auction, value_low,
         value_high, confidence, channel, channel_band, channel_ratio, value_channel, value_channel_low, value_channel_high,
         mileage_used, running_state, c_eff, terms, comp_event_ids)
  SELECT v.id, p_run, now(), fam.family_id, b.level, b.n_comps,
         round(exp(l.lp)::numeric), round(exp(l.lp + i.q10)::numeric), round(exp(l.lp + i.q90)::numeric),
         round(i.within20::numeric, 3),
         ch.channel, pricing_price_band(exp(l.lp)::numeric), coalesce(ca.ratio, 1),
         round((exp(l.lp) * coalesce(ca.ratio, 1))::numeric),
         round((exp(pe.lp_pess + i.q10) * coalesce(ca.ratio, 1))::numeric),
         round((exp(l.lp + i.q90) * coalesce(ca.ratio, 1))::numeric),
         mi.miles, NULL, NULL,
         jsonb_build_object('model', 'v3', 'lp_base', round(b.lp_base::numeric, 4), 'mu', round(v_mu::numeric, 4),
           'text', tx.terms, 'gamma_text', round(tx.g::numeric, 4), 'feats', ft.f,
           'evidence', jsonb_build_object('class', ev.cls, 'n_photos', ph.n, 'desc_len', ev.dl, 'has_mi', mi.miles IS NOT NULL,
             'gamma', round(ev.g::numeric, 4)),
           'pessimistic', jsonb_build_object('lp', round(pe.lp_pess::numeric, 4), 'adverse_mult', CASE WHEN coalesce(ch.channel, 'auction') = 'auction' THEN 1 ELSE v_mult END,
             'unobserved_shift', round(pe.unobs::numeric, 4)),
           'segment', i.segment, 'segment_query', sg.seg, 'interval_n', i.n, 'q10', round(i.q10::numeric, 4), 'q90', round(i.q90::numeric, 4),
           'disp', round(b.disp::numeric, 4), 'n_eff', round(b.n_eff::numeric, 1), 'top_jac', round(b.top_jac::numeric, 3), 'n_close', b.n_close,
           'voi_fact', vo.fact, 'voi_width_gain', round(vo.gain::numeric, 4),
           'channel_band_ratio_source', CASE WHEN ca.ratio IS NULL THEN 'none (auction or unmapped source)' ELSE 'pricing_channel_adjustments:' || v_src END),
         coalesce(b.comp_ids, '{}')
  FROM public.vehicles v
  CROSS JOIN LATERAL (SELECT public.pricing_family_of(v.make, v.model) AS family_id) fam
  CROSS JOIN LATERAL (SELECT CASE WHEN v.mileage BETWEEN 1 AND 2000000 AND v.mileage NOT IN (999999, 123456, 111111) THEN v.mileage END AS miles) mi
  CROSS JOIN LATERAL public.pricing_v3_base(v_src, fam.family_id, lower(btrim(v.make)), lower(btrim(v.model)), v.year, upper(v.canonical_body_style),
         CASE WHEN mi.miles IS NOT NULL THEN ln(1 + mi.miles) END, now(), v.id) b
  CROSS JOIN LATERAL (SELECT public.pricing_v3_text_features(coalesce(v.listing_title, v.bat_listing_title, v.title, '') || ' ' || coalesce(v.model, ''),
             coalesce(v.highlights, '') || ' ' || coalesce(v.modifications, '') || ' ' || coalesce(v.known_flaws, '') || ' ' || left(coalesce(v.description, ''), 4000)) AS f) ft
  CROSS JOIN LATERAL (SELECT coalesce(sum(c.beta), 0) g, coalesce(jsonb_object_agg(c.scope_key, round(c.beta::numeric, 4)) FILTER (WHERE c.scope_key IS NOT NULL), '{}') terms
                      FROM public.pricing_v2_coefficients c WHERE c.run_id = p_run AND c.scope = 'text' AND c.scope_key = ANY (ft.f)) tx
  LEFT JOIN LATERAL (SELECT count(*) n FROM (SELECT 1 FROM public.vehicle_images vi WHERE vi.vehicle_id = v.id LIMIT 200) z) ph ON true
  CROSS JOIN LATERAL (SELECT length(coalesce(v.description, '')) dl,
                             public.pricing_v3_evidence_class(ph.n::int, length(coalesce(v.description, '')), mi.miles IS NOT NULL) cls) ev0
  CROSS JOIN LATERAL (SELECT ev0.dl, ev0.cls, coalesce((SELECT beta FROM public.pricing_v2_coefficients c
                      WHERE c.run_id = p_run AND c.scope = 'evidence' AND c.scope_key = ev0.cls), 0) g) ev
  CROSS JOIN LATERAL (SELECT b.lp_base + coalesce(v_mu, 0) + tx.g + ev.g AS lp) l
  CROSS JOIN LATERAL (SELECT public.pricing_v3_segment(v_cut1, v_cut2, b.disp, l.lp, ev.cls) seg) sg
  CROSS JOIN LATERAL public.pricing_v3_interval(p_run, sg.seg) i
  LEFT JOIN public.pricing_channel_map ch ON ch.source = coalesce(v.platform_source, v.discovery_source)
  LEFT JOIN public.pricing_channel_adjustments ca ON ca.run_id = v_src AND ca.channel = ch.channel
       AND ca.band = pricing_price_band(exp(l.lp)::numeric)
  -- pessimistic: evidence gamma scaled up off-auction; thin listings take q25 for what they did not show
  CROSS JOIN LATERAL (SELECT CASE WHEN ev.cls = 'thin' THEN least(i.q25 - i.q50, 0) ELSE 0 END AS unobs) u
  CROSS JOIN LATERAL (SELECT l.lp + u.unobs
             + CASE WHEN coalesce(ch.channel, 'auction') <> 'auction' THEN (v_mult - 1) * least(ev.g, 0) ELSE 0 END AS lp_pess,
             u.unobs) pe
  -- value of information: the fact whose arrival moves the row to the narrowest sibling segment
  CROSS JOIN LATERAL (SELECT CASE WHEN mi.miles IS NULL THEN 'mileage'
                                  WHEN ev.cls = 'thin' THEN 'photos_and_description (frame, undercarriage, interior)'
                                  WHEN coalesce(b.top_jac, 0) < 0.5 THEN 'vin_or_exact_trim'
                                  WHEN ev.cls = 'partial' THEN 'more_photos (undercarriage, engine bay)'
                                  ELSE 'service_records' END AS fact,
                             greatest((i.q90 - i.q10) - coalesce((SELECT f.q90 - f.q10 FROM public.pricing_v3_interval(p_run,
                                  split_part(sg.seg, '|', 1) || '|' || split_part(sg.seg, '|', 2) || '|full') f), i.q90 - i.q10), 0) AS gain) vo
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

-- active asks only (the deal surface), most recently updated listing first; shadow until promotion
CREATE OR REPLACE FUNCTION public.pricing_v3_score_next(p_limit int DEFAULT 600)
RETURNS int LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_run text; v_ids uuid[]; v_n int;
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v3_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.pricing_runs WHERE run_id = v_run AND params ? 'disp_cut1') THEN RETURN 0; END IF;
  SELECT array_agg(id) INTO v_ids FROM (
    SELECT v.id FROM public.vehicles v
    -- idx_vehicles_active_asks (a deal needs an ask); a for_sale scan over all vehicles took 90 s
    WHERE v.is_for_sale IS TRUE AND v.deleted_at IS NULL AND v.asking_price IS NOT NULL AND v.asking_price > 0 AND v.year IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = v.id AND e.run_id = v_run
                      AND e.computed_at > now() - interval '7 days')
      AND NOT EXISTS (SELECT 1 FROM public.pricing_v2_skips k WHERE k.vehicle_id = v.id AND k.run_id = v_run
                      AND k.skipped_at > now() - interval '7 days')
    ORDER BY v.listing_updated_at DESC NULLS LAST
    LIMIT p_limit) q;
  IF v_ids IS NULL THEN RETURN 0; END IF;
  v_n := public.pricing_v3_score_vehicles(v_run, v_ids);
  INSERT INTO public.pricing_v2_skips (vehicle_id, run_id)
  SELECT i, v_run FROM unnest(v_ids) i
  WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run)
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET skipped_at = now();
  RETURN v_n;
END $fn$;

REVOKE ALL ON FUNCTION public.pricing_v3_segment(double precision, double precision, double precision, double precision, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.pricing_v3_interval(text, text), public.pricing_v3_score_vehicles(text, uuid[]),
  public.pricing_v3_score_next(int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pricing_v3_interval(text, text), public.pricing_v3_score_vehicles(text, uuid[]),
  public.pricing_v3_score_next(int) TO service_role;

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'pricing-v3-score';
    PERFORM cron.schedule(
      'pricing-v3-score',
      '24,54 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '180s'; SET lock_timeout = '5s'; SELECT public.pricing_v3_score_next(600) WHERE NOT public.auction_close_yield('pricing-v3-score');$cmd$
    );
  END IF;
END
$cron$;

commit;
