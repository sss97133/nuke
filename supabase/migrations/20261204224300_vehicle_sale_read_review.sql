-- vehicle_sale_read_v1, review revision. 20261204213000 went live on 2026-12-04 21:19 UTC before five findings were
-- applied; this file carries them. Rule tables are unchanged apart from four new sale_read_params rows.
--
-- 1. MEMBERS ARE RE-READ AGAINST vehicles NOW. mv_family_sales is refreshed once a day (cron refresh-family-sales), so a
--    vehicle made private or deleted since the refresh stayed in the ladder's counts and in vehicle_sale_read_members
--    rows. Every member admitted to a window is now kept only while its vehicles row is public and undeleted at call
--    time, in sale_read_members_base (SECURITY DEFINER, gate written out, same rule for every caller).
-- 2. ONE SALE FACT. Amount, date, venue and page come from vehicle_price_facts in both readers; v1 took the amount
--    from the fold and the date from vehicle_price_facts. The fold supplies membership, and its own amount and date
--    are returned for comparison (sale.fold_usd, sale.fold_sold_on). The fold never stands in for the fact:
--      vehicle_price_facts does not admit the sale (sold_basis NULL: corrected to not sold, reserve not met, withdrawn)
--        while the fold still carries it      -> verdict unknown, unknowns carries sale_not_admitted
--      it admits the sale and withholds the amount (the price is marked untrusted; 161 of 1,500 sampled fold rows,
--        2026-12-04)                           -> verdict unknown, unknowns carries sale_amount_withheld
--      its amount disagrees with the fold's USD by more than 1% (0 of 1,338 sampled) -> not ranked against USD sales,
--        unknowns carries currency.
-- 3. REMARKS BELONG TO THE SOLD LISTING. Comments are bound to the sale's listing page (the sold vehicle_events row's
--    source_url, else the sale fact's page) through sale_read_url_key. The date window is used only when no page
--    resolves, and unknowns then carries remark_episode.
-- 4. GEARBOX. Automated words (F1, DCT, DSG, PDK, dual-clutch, Tiptronic, SMG, sequential, ...) are read before the
--    speed-count fallback in the label, in the order of gearbox() in scripts/market/family-price-index.py. The three
--    word lists are sale_read_params rows. sale_read_gearbox(text, text) is replaced by the five-argument form.
--    after_close is read against the sold event's end timestamp. When only the sale date is known it is true or false
--    for comments more than a day clear of that date and NULL otherwise, remarks.close_basis says sale_date_only and
--    unknowns carries close_instant; a guess counts only when it is known to precede the close. Each item carries
--    standing_bid, the highest bid on the listing at or before the comment, so a remark made mid-auction is read
--    against the bid it was made at.
-- 5. INDEX HELD. worth_now.index_held = the sale carried by family_price_index_read from its period to the newest
--    fitted period, when the series spans the sale: {mid, low, high, method, change, n, verdict, ...}. Null with
--    worth_now.index_held_reason (no_family | no_index | no_series | series_does_not_cover_sale | currency) otherwise.
--    A second figure by a second method beside rank held; never blended. worth_now.index_12m carries the fitted
--    12-month change. worth_now.index: fitted | change_only | unbuilt.
--
-- COST, measured on the live database 2026-12-04 (Porsche 911, the largest family: 14,508 members in the windows).
--   join to vehicles                           timed out at 10 s (hash plan)
--   by key, cold cache                         timed out at 10 s twice, then 5.1 s, then 0.17 s warm (58,049 buffers)
--   brand's public ids, index-only, cold       2.4 s for Porsche (61,818 ids, 3,079 pages read); 5.8 s for Chevrolet
--                                              (182,627 ids, 8,056 pages read)
-- Hence two paths in sale_read_members_base: by key below member_gate_index_min_n members in the window, by the
-- partial index idx_vehicles_public_cohort_probe at or above it, with a by-key read for any member the index does not
-- return. The rule is the same either way: a public, undeleted vehicles row now. The two-path statement run as a plain
-- read for the 911 (subject model year 1987): 14,505 of 14,508 members vouched for by the index, 1,391 keyed reads
-- (the trait span and the 3 the index missed), 1.4 s and 4.3 s in two runs.
--
-- REVERT. Re-run the function definitions of 20261204213000 (and drop sale_read_url_key and the five-argument
-- sale_read_gearbox). The four params rows are inert without these functions.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

INSERT INTO public.sale_read_params (param_key, value_num, value_text, note) VALUES
  ('gearbox_auto_pattern', NULL,
   'automat|\yf1\y|sequential|tiptronic|dual[- ]clutch|\ydsg\y|\ypdk\y|powerglide|hydra-?matic|torque-?flite|cruise-?o-?matic|select-?shift|\ycvt\y|paddle|semi-auto|\ysmg\y|\ydct\y|\yaod\y|turbo[- ]?hydra|e-?gear|selespeed',
   'automated gearbox words, read before any manual word in the transmission field and in the label (family-price-index.py AUTO)'),
  ('gearbox_manual_pattern', NULL,
   'manual|\ystick\y|\ygated\y|toploader|\yt-?5\y|\yt-?10\y|muncie|tremec|borg-?warner|\yzf\y|getrag|overdrive|\yh-?pattern',
   'manual gearbox words in the transmission field (family-price-index.py MAN)'),
  ('gearbox_label_manual_pattern', NULL,
   '\ymanual\y|\y[3-7]-speed\y|\ystick\y',
   'manual words in the recorded label, read only after no automated word matched'),
  ('member_gate_index_min_n', 3000, NULL,
   'a window with at least this many members reads the brand''s public vehicle ids off the partial index instead of one heap read a member')
ON CONFLICT (param_key) DO NOTHING;

-- The two-argument gearbox reader is the one finding 4 is about; nothing else calls it. sale_read_subject gains a
-- column, which CREATE OR REPLACE cannot do.
DROP FUNCTION IF EXISTS public.sale_read_gearbox(text, text);
DROP FUNCTION IF EXISTS public.sale_read_subject(uuid);

-- manual | automatic | NULL, in the order of gearbox() in scripts/market/family-price-index.py: the transmission field
-- first (automated words before manual ones, so "Six-Speed F1 Automated Manual" is automatic), then the label, where
-- the automated words are again read before the speed-count fallback ("7-Speed PDK" is not a manual). The three
-- patterns are sale_read_params rows (gearbox_auto_pattern, gearbox_manual_pattern, gearbox_label_manual_pattern).
CREATE OR REPLACE FUNCTION public.sale_read_gearbox(
  p_transmission text, p_label text, p_auto text, p_manual text, p_label_manual text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$
  SELECT CASE
    WHEN p_transmission ~* p_auto THEN 'automatic'
    WHEN public.classify_transmission(p_transmission) IN ('manual', 'automatic') THEN public.classify_transmission(p_transmission)
    WHEN p_transmission ~* p_manual THEN 'manual'
    WHEN p_label ~* p_auto THEN 'automatic'
    WHEN p_label ~* p_label_manual THEN 'manual'
    ELSE NULL
  END
$$;

-- A listing page's key: lower case, no scheme, no www, no query, no fragment, no trailing slash.
CREATE OR REPLACE FUNCTION public.sale_read_url_key(p_url text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$
  SELECT nullif(regexp_replace(rtrim(lower(split_part(split_part(btrim(p_url), '?', 1), '#', 1)), '/'), '^https?://(www[.])?', ''), '')
$$;

-- The subject as the ladder sees it. The sale (amount, date, basis, venue, page) is vehicle_price_facts' alone; the
-- fold supplies membership only (brand, family, recorded label, model year) and its own amount and date for
-- comparison. price is NULL when the fact does not admit the sale (sold_basis NULL) or withholds its amount.
-- No row when the caller cannot read the vehicle, it is deleted, or it sits in no named family of the fold.
CREATE OR REPLACE FUNCTION public.sale_read_subject(p_vehicle_id uuid)
RETURNS TABLE (vehicle_id uuid, brand text, family_key text, family text, phrase text, model text, model_year integer,
               price numeric, sold_on date, sold_basis text, venue text, venue_slug text, source_url text,
               fold_usd numeric, fold_sold_on date,
               gearbox text, variant text, common_words text[], skip_pattern text, trait_span integer)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $$
  WITH s AS (
    SELECT m.vehicle_id, m.brand, m.family_key, m.model, m.year, m.usd, m.sale_date, m.source, v.transmission
    FROM public.mv_family_sales m
    JOIN public.vehicles v ON v.id = m.vehicle_id AND v.deleted_at IS NULL
    WHERE m.vehicle_id = p_vehicle_id AND m.family_key <> 'other' AND m.year IS NOT NULL
  ), pf AS (
    SELECT f.sold_amount, f.sold_on, f.sold_basis, f.platform, f.source_url
    FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) f
    LIMIT 1
  ), prm AS (
    SELECT (SELECT value_text FROM public.sale_read_params WHERE param_key = 'variant_skip_pattern') AS skip,
           (SELECT value_text FROM public.sale_read_params WHERE param_key = 'gearbox_auto_pattern') AS g_auto,
           (SELECT value_text FROM public.sale_read_params WHERE param_key = 'gearbox_manual_pattern') AS g_manual,
           (SELECT value_text FROM public.sale_read_params WHERE param_key = 'gearbox_label_manual_pattern') AS g_label,
           (SELECT value_num FROM public.sale_read_params WHERE param_key = 'variant_min_n') AS minv,
           -- the widest year span of an active rung that holds a trait; traits are read only inside it
           coalesce((SELECT max(CASE r.year_hold WHEN 'any' THEN 1000 WHEN 'span' THEN r.year_span ELSE 0 END)
                     FROM public.sale_read_rungs r WHERE r.active AND (r.hold_gearbox OR r.hold_variant)), -1) AS span
  ), nm AS (
    SELECT n.matched, n.family
    FROM public.mv_model_family_names n, s
    WHERE n.model_l = lower(btrim(s.model)) AND n.family_id::text = s.family_key
    ORDER BY (n.make_l = lower(s.brand)) DESC, n.vehicles DESC NULLS LAST
    LIMIT 1
  ), cw AS (
    SELECT array_agg(q.w) AS words
    FROM (
      SELECT public.sale_read_label_variant(m.model, nm.matched, prm.skip) AS w
      FROM public.mv_family_sales m, s, nm, prm
      WHERE m.brand = s.brand AND m.family_key = s.family_key AND abs(m.year - s.year) <= prm.span
      GROUP BY 1
      HAVING count(*) >= (SELECT minv FROM prm)
    ) q
    WHERE q.w IS NOT NULL AND q.w <> ''
  )
  SELECT s.vehicle_id, s.brand, s.family_key, nm.family, nm.matched, s.model, s.year,
         CASE WHEN pf.sold_basis IS NOT NULL THEN pf.sold_amount END,
         CASE WHEN pf.sold_basis IS NOT NULL THEN pf.sold_on END,
         pf.sold_basis, s.source, pf.platform, pf.source_url, s.usd::numeric, s.sale_date,
         public.sale_read_gearbox(s.transmission, s.model, prm.g_auto, prm.g_manual, prm.g_label),
         (SELECT CASE WHEN z.lw IS NULL THEN NULL
                      WHEN z.lw = '' OR NOT (z.lw = ANY (coalesce(cw.words, '{}'))) THEN 'plain'
                      ELSE z.lw END
          FROM (SELECT public.sale_read_label_variant(s.model, nm.matched, prm.skip) AS lw) z),
         coalesce(cw.words, '{}'), prm.skip, prm.span
  FROM s
  CROSS JOIN prm
  LEFT JOIN pf ON true
  LEFT JOIN nm ON true
  LEFT JOIN cw ON true
$$;

-- Other dated sales of the family between two dates. SECURITY DEFINER with the public gate written out: the fold is a
-- materialized view refreshed once a day (cron refresh-family-sales), so a vehicle made private or deleted since the
-- refresh is still in it. Every member admitted to the window is kept only while its vehicles row is public and
-- undeleted now, the same rule for every caller, read one of two ways (see COST in the header):
--   by key      vehicles_pkey, one heap read a member. Used for every member of a window below member_gate_index_min_n.
--   by index    the brand's public, undeleted ids read index-only off idx_vehicles_public_cohort_probe when the window
--               holds member_gate_index_min_n members or more; a member the index does not return (its vehicles.make
--               is spelled differently, or it is hidden) is then read by key, so the rule is the same either way.
-- Gearbox class and label variant are derived only within p_trait_span model years of the subject (NULL outside it,
-- where no rung holds a trait); the transmission field is read by key there.
-- Returns nothing beyond what anon may already read from mv_family_sales and vehicles.transmission.
CREATE OR REPLACE FUNCTION public.sale_read_members_base(
  p_vehicle_id uuid, p_brand text, p_family_key text, p_phrase text, p_skip text, p_common text[], p_from date, p_to date,
  p_subject_year integer, p_trait_span integer)
RETURNS TABLE (vehicle_id uuid, model_year integer, model text, sold_on date, price numeric, venue text,
               gearbox text, variant text)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH prm AS MATERIALIZED (
    SELECT (SELECT value_text FROM public.sale_read_params WHERE param_key = 'gearbox_auto_pattern') AS g_auto,
           (SELECT value_text FROM public.sale_read_params WHERE param_key = 'gearbox_manual_pattern') AS g_manual,
           (SELECT value_text FROM public.sale_read_params WHERE param_key = 'gearbox_label_manual_pattern') AS g_label,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'price_floor_usd'), 1) AS floor_usd,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'member_gate_index_min_n'), 3000) AS ix_min
  ), mem AS MATERIALIZED (
    SELECT m.vehicle_id, m.year, m.model, m.sale_date, m.usd, m.source,
           coalesce(abs(m.year - p_subject_year) <= p_trait_span, false) AS in_span
    FROM public.mv_family_sales m, prm
    WHERE m.brand = p_brand AND m.family_key = p_family_key
      AND m.vehicle_id <> p_vehicle_id
      AND m.sale_date >= p_from AND m.sale_date <= p_to
      AND m.usd >= prm.floor_usd
  ), span AS MATERIALIZED (
    SELECT count(*) AS n, min(mem.year) AS y_lo, max(mem.year) AS y_hi FROM mem
  ), ix AS MATERIALIZED (
    SELECT v.id
    FROM public.vehicles v
    WHERE (SELECT span.n FROM span) >= (SELECT prm.ix_min FROM prm)
      AND lower(v.make) = lower(p_brand)
      AND v.year BETWEEN (SELECT span.y_lo FROM span) AND (SELECT span.y_hi FROM span)
      AND v.is_public AND v.deleted_at IS NULL
  )
  SELECT g.vehicle_id, g.year, g.model, g.sale_date, g.usd::numeric, g.source,
         CASE WHEN g.in_span THEN
           public.sale_read_gearbox(live.transmission, g.model, prm.g_auto, prm.g_manual, prm.g_label) END,
         CASE WHEN g.in_span THEN
           (SELECT CASE WHEN z.lw IS NULL THEN NULL
                        WHEN z.lw = '' OR NOT (z.lw = ANY (coalesce(p_common, '{}'))) THEN 'plain'
                        ELSE z.lw END
            FROM (SELECT public.sale_read_label_variant(g.model, p_phrase, p_skip) AS lw) z) END
  FROM (SELECT m.*, (ix.id IS NOT NULL) AS via_ix
        FROM mem m LEFT JOIN ix ON ix.id = m.vehicle_id) g
  CROSS JOIN prm
  LEFT JOIN LATERAL (
    SELECT v.transmission, true AS ok
    FROM public.vehicles v
    WHERE v.id = g.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND (g.in_span OR NOT g.via_ix)   -- no read at all for a member the index already vouched for outside the trait span
    OFFSET 0                            -- keeps this a per-row primary-key read
  ) live ON true
  WHERE g.via_ix OR live.ok
$$;

-- ------------------------------------------------------------------------------------------------ the read
CREATE OR REPLACE FUNCTION public.vehicle_sale_read(p_vehicle_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  pf            record;
  s             record;
  ev            record;
  v_as_of       timestamptz := now();
  v_today       date := (now() AT TIME ZONE 'UTC')::date;
  v_then_months integer;
  v_now_months  integer;
  v_then_from   date;
  v_then_to     date;
  v_now_from    date;
  v_price       numeric;
  v_sold_on     date;
  v_venue_slug  text;
  v_sale_url    text;
  v_basis       text;
  v_rankable    boolean := true;
  v_close_basis text;
  v_currency    text;
  v_rungs       jsonb := '[]'::jsonb;
  v_decide      jsonb;
  v_mid         jsonb;
  v_verdict     jsonb;
  v_rule        record;
  v_worth       jsonb;
  v_remarks     jsonb;
  v_idx         jsonb;
  v_idx_then    jsonb;
  v_idx_now     jsonb;
  v_idx_state   text := 'unbuilt';
  v_idx_held    jsonb;
  v_idx_reason  text;
  v_idx_12m     jsonb;
  v_flat        numeric;
  v_h_mid       numeric;
  v_h_low       numeric;
  v_h_high      numeric;
  v_unknowns    text[] := ARRAY['condition', 'knowledge_as_of'];
  v_close       timestamptz;
  v_ep_key      text;
  v_bound_by    text;
BEGIN
  -- one sale fact: amount, date, basis, venue and page all come from vehicle_price_facts. The fold never stands in.
  SELECT * INTO s FROM public.sale_read_subject(p_vehicle_id) LIMIT 1;
  IF s.vehicle_id IS NOT NULL THEN
    v_price := s.price; v_sold_on := s.sold_on; v_basis := s.sold_basis; v_venue_slug := s.venue_slug; v_sale_url := s.source_url;
  ELSE
    SELECT f.sold_amount, f.sold_on, f.sold_basis, f.platform, f.source_url INTO pf
    FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) f LIMIT 1;
    v_basis := pf.sold_basis; v_venue_slug := pf.platform; v_sale_url := pf.source_url;
    IF v_basis IS NOT NULL THEN v_price := pf.sold_amount; v_sold_on := pf.sold_on; END IF;
  END IF;
  IF v_price IS NULL OR v_sold_on IS NULL THEN
    -- sale_not_admitted: the fold still carries a sale that vehicle_price_facts no longer admits (corrected to not sold,
    -- reserve not met, withdrawn). sale_amount_withheld: an admitted sale whose amount the fact withholds.
    RETURN jsonb_build_object(
      'sale', CASE WHEN v_basis IS NOT NULL THEN jsonb_build_object(
                'price', NULL, 'currency', NULL, 'sold_on', v_sold_on, 'venue_slug', v_venue_slug, 'venue', s.venue,
                'event_id', NULL, 'page', v_sale_url, 'source', 'vehicle_price_facts', 'sold_basis', v_basis,
                'fold_usd', s.fold_usd, 'fold_sold_on', s.fold_sold_on) END,
      'verdict_then', jsonb_build_object('label', 'unknown', 'pct', NULL, 'rung_key', NULL, 'n', NULL, 'rule_id', NULL,
                                         'condition', 'unmeasured', 'condition_adjusted', false),
      'worth_now', NULL, 'rungs', '[]'::jsonb, 'remarks', NULL,
      'unknowns', to_jsonb(ARRAY['sale'] || CASE WHEN v_basis IS NOT NULL THEN ARRAY['sale_amount_withheld']
                                                 WHEN s.vehicle_id IS NOT NULL THEN ARRAY['sale_not_admitted']
                                                 ELSE ARRAY[]::text[] END));
  END IF;
  -- the fold is in USD, and so is every member of the ladder. The sale is called USD, and ranked, only while its amount
  -- agrees with the fold's; an amount that disagrees may be in another currency and is not ranked against USD sales.
  IF s.vehicle_id IS NOT NULL AND s.fold_usd IS NOT NULL AND abs(s.fold_usd - v_price) <= 0.01 * greatest(v_price, 1) THEN
    v_currency := 'USD';
  ELSE
    v_unknowns := array_append(v_unknowns, 'currency');
    v_rankable := false;
  END IF;
  IF s.vehicle_id IS NOT NULL AND s.fold_sold_on IS DISTINCT FROM v_sold_on THEN
    v_unknowns := array_append(v_unknowns, 'fold_sale_date_differs');
  END IF;

  SELECT e.id, e.ended_at, e.source_url INTO ev
  FROM public.vehicle_events e
  WHERE e.vehicle_id = p_vehicle_id AND e.event_status = 'sold'
    AND (e.ended_at AT TIME ZONE 'UTC')::date BETWEEN v_sold_on - 1 AND v_sold_on + 1
  ORDER BY ((e.ended_at AT TIME ZONE 'UTC')::time <> time '00:00') DESC, e.created_at DESC
  LIMIT 1;
  -- the close instant is the sold event's end timestamp. A midnight ended_at is a date, not an instant.
  IF ev.ended_at IS NOT NULL AND (ev.ended_at AT TIME ZONE 'UTC')::time <> time '00:00' THEN
    v_close := ev.ended_at;
    v_close_basis := 'event_end_timestamp';
  ELSE
    v_close_basis := 'sale_date_only';
    v_unknowns := array_append(v_unknowns, 'close_instant');
  END IF;

  SELECT value_num::integer INTO v_then_months FROM public.sale_read_params WHERE param_key = 'then_months';
  SELECT value_num::integer INTO v_now_months FROM public.sale_read_params WHERE param_key = 'now_months';
  v_then_months := coalesce(v_then_months, 36);
  v_now_months := coalesce(v_now_months, 36);
  v_then_to := v_sold_on - 1;
  v_then_from := (v_sold_on - make_interval(months => v_then_months))::date;
  v_now_from := (v_today - make_interval(months => v_now_months))::date;

  IF s.vehicle_id IS NULL THEN
    v_unknowns := array_append(v_unknowns, 'family');
  ELSIF v_rankable THEN
    IF s.gearbox IS NULL THEN v_unknowns := array_append(v_unknowns, 'gearbox'); END IF;
    IF s.variant IS NULL THEN v_unknowns := array_append(v_unknowns, 'label_variant'); END IF;

    WITH mem AS MATERIALIZED (
      SELECT b.* FROM public.sale_read_members_base(p_vehicle_id, s.brand, s.family_key, s.phrase, s.skip_pattern,
                                                    s.common_words, least(v_then_from, v_now_from), v_today,
                                                    s.model_year, s.trait_span) b
    ), rm AS (
      SELECT r.rung_key, m.price, m.sold_on,
             (m.sold_on >= v_then_from AND m.sold_on <= v_then_to) AS in_then,
             (m.sold_on >= v_now_from) AS in_now
      FROM public.sale_read_rungs r
      JOIN mem m ON public.sale_read_rung_holds(r.year_hold, r.year_span, r.hold_gearbox, r.hold_variant,
                                                s.model_year, s.gearbox, s.variant, m.model_year, m.gearbox, m.variant)
      WHERE r.active
    ), th AS (
      SELECT r.rung_key, r.rank, r.min_n, r.in_range, r.year_hold, r.year_span, r.hold_gearbox, r.hold_variant,
             count(rm.price) FILTER (WHERE rm.in_then) AS n_before,
             percentile_cont(0.25) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_then) AS p25_before,
             percentile_cont(0.50) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_then) AS p50_before,
             percentile_cont(0.75) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_then) AS p75_before,
             (count(rm.price) FILTER (WHERE rm.in_then AND rm.price < v_price)
              + 0.5 * count(rm.price) FILTER (WHERE rm.in_then AND rm.price = v_price))::numeric AS below,
             count(rm.price) FILTER (WHERE rm.in_now) AS n_now,
             percentile_cont(0.25) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_now) AS p25_now,
             percentile_cont(0.50) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_now) AS p50_now,
             percentile_cont(0.75) WITHIN GROUP (ORDER BY rm.price) FILTER (WHERE rm.in_now) AS p75_now,
             max(rm.sold_on) FILTER (WHERE rm.in_now) AS newest_now,
             array_agg(rm.price ORDER BY rm.price) FILTER (WHERE rm.in_now) AS now_prices
      FROM public.sale_read_rungs r
      LEFT JOIN rm ON rm.rung_key = r.rung_key
      WHERE r.active
      GROUP BY r.rung_key, r.rank, r.min_n, r.in_range, r.year_hold, r.year_span, r.hold_gearbox, r.hold_variant
    ), calc AS (
      SELECT th.*,
             (NOT th.hold_gearbox OR s.gearbox IS NOT NULL) AND (NOT th.hold_variant OR s.variant IS NOT NULL) AS traits_known,
             CASE WHEN th.n_before > 0 THEN round(100 * th.below / th.n_before, 1) END AS pct_then
      FROM th
    ), elig AS (
      SELECT c.*,
             (c.traits_known AND c.n_before >= c.min_n) AS eligible_then,
             (c.traits_known AND c.n_before >= c.min_n AND c.n_now >= c.min_n) AS eligible_now
      FROM calc c
    ), fin AS (
      SELECT e.*,
             CASE WHEN e.eligible_now THEN
               (SELECT round(percentile_cont(e.pct_then / 100.0) WITHIN GROUP (ORDER BY x.p)::numeric, -2)
                FROM unnest(e.now_prices) AS x(p)) END AS rank_held_now,
             (e.rank = (SELECT min(e2.rank) FROM elig e2 WHERE e2.eligible_then)) AS decides
      FROM elig e
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'rung_key', f.rung_key,
             'rank', f.rank,
             'label', concat_ws(' · ',
                        CASE f.year_hold WHEN 'exact' THEN s.model_year::text
                                         WHEN 'span' THEN (s.model_year - f.year_span)::text || '–' || (s.model_year + f.year_span)::text
                                         ELSE 'all years' END || ' ' || coalesce(s.family, s.model),
                        CASE WHEN f.hold_variant THEN CASE WHEN s.variant IS NULL THEN 'variant unknown'
                                                           WHEN s.variant = 'plain' THEN 'plain label'
                                                           ELSE upper(s.variant) END END,
                        CASE WHEN f.hold_gearbox THEN coalesce(s.gearbox, 'gearbox unknown') END),
             'predicate', concat_ws(' and ',
                        'family_key = ' || s.family_key,
                        CASE f.year_hold WHEN 'exact' THEN 'model year = ' || s.model_year
                                         WHEN 'span' THEN 'model year within ' || f.year_span || ' of ' || s.model_year END,
                        CASE WHEN f.hold_variant THEN 'label variant = ' || coalesce(s.variant, 'unknown')
                             || ' (first label word after "' || coalesce(s.phrase, '?') || '" when ' ||
                             (SELECT value_num::int FROM public.sale_read_params WHERE param_key = 'variant_min_n')
                             || '+ family sales within ' || s.trait_span || ' model years share it, else plain)' END,
                        CASE WHEN f.hold_gearbox THEN 'gearbox = ' || coalesce(s.gearbox, 'unknown')
                             || ' (transmission field, else label words; sale_read_gearbox)' END,
                        'vehicle public and undeleted now'),
             'min_n', f.min_n, 'in_range', f.in_range,
             'n_before', f.n_before, 'before_from', v_then_from, 'before_to', v_then_to,
             'p25_before', round(f.p25_before::numeric), 'p50_before', round(f.p50_before::numeric), 'p75_before', round(f.p75_before::numeric),
             'pct_then', f.pct_then,
             'n_now', f.n_now, 'now_from', v_now_from, 'newest_now', f.newest_now,
             'p25_now', round(f.p25_now::numeric), 'p50_now', round(f.p50_now::numeric), 'p75_now', round(f.p75_now::numeric),
             'rank_held_now', f.rank_held_now,
             'eligible_then', f.eligible_then, 'eligible_now', f.eligible_now,
             'decides', coalesce(f.decides, false)) ORDER BY f.rank), '[]'::jsonb)
    INTO v_rungs
    FROM fin f;
  END IF;

  SELECT r INTO v_decide FROM jsonb_array_elements(v_rungs) r WHERE (r->>'decides')::boolean LIMIT 1;
  IF v_decide IS NULL THEN
    v_verdict := jsonb_build_object('label', 'unknown', 'pct', NULL, 'rung_key', NULL, 'n', NULL, 'rule_id', NULL,
                                    'condition', 'unmeasured', 'condition_adjusted', false);
    v_unknowns := array_append(v_unknowns, 'verdict');
  ELSE
    SELECT vr.rule_id, vr.label INTO v_rule
    FROM public.sale_read_verdict_rules vr
    WHERE vr.active AND vr.pct_range @> (v_decide->>'pct_then')::numeric
    LIMIT 1;
    v_verdict := jsonb_build_object('label', coalesce(v_rule.label, 'unknown'), 'pct', (v_decide->>'pct_then')::numeric,
                                    'rung_key', v_decide->>'rung_key', 'n', (v_decide->>'n_before')::integer,
                                    'rule_id', v_rule.rule_id, 'condition', 'unmeasured', 'condition_adjusted', false);
  END IF;

  -- the like-for-like index beside rank held: the sale carried from its period to the newest fitted period.
  -- A separate figure by a separate method; never blended with rank held.
  IF s.vehicle_id IS NULL THEN
    v_idx_reason := 'no_family';
  ELSIF NOT v_rankable THEN
    v_idx_reason := 'currency';
  ELSE
    v_idx := public.family_price_index_read(s.brand, s.family_key);
    v_flat := coalesce((v_idx #>> '{floor,flat_within}')::numeric, 0.05);
    IF v_idx->'change' IS NOT NULL AND jsonb_typeof(v_idx->'change') = 'object' THEN
      v_idx_state := 'change_only';
      v_idx_12m := jsonb_build_object(
        'change', v_idx #> '{change,change_12m}', 'low', v_idx #> '{change,lo}', 'high', v_idx #> '{change,hi}',
        'verdict', v_idx #> '{change,verdict}', 'method', v_idx #> '{change,method}',
        'n_last12', v_idx #> '{change,n_last12}', 'n_prior12', v_idx #> '{change,n_prior12}',
        'repeat_sale_pairs', v_idx #> '{change,pairs}', 'fitted_at', v_idx->'fitted_at',
        'chip', (SELECT c FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_idx #> '{change,chips}') = 'array'
                                                         THEN v_idx #> '{change,chips}' ELSE '[]'::jsonb END) c
                 WHERE c->>'kind' = 'decade' AND c->>'key' = ((s.model_year / 10) * 10)::text || 's' LIMIT 1));
    END IF;
    SELECT p INTO v_idx_then FROM jsonb_array_elements(coalesce(v_idx->'series', '[]'::jsonb)) p
      WHERE (p->>'period_start')::date <= v_sold_on
        AND v_sold_on < ((p->>'period_start')::date + CASE WHEN v_idx->>'period_kind' = 'month' THEN interval '1 month' ELSE interval '3 months' END)
      ORDER BY (p->>'period_start')::date DESC LIMIT 1;
    SELECT p INTO v_idx_now FROM jsonb_array_elements(coalesce(v_idx->'series', '[]'::jsonb)) p
      WHERE (p->>'period_start')::date <= v_today
      ORDER BY (p->>'period_start')::date DESC LIMIT 1;
    IF v_idx_now IS NULL THEN
      v_idx_reason := CASE WHEN v_idx_state = 'change_only' THEN 'no_series' ELSE 'no_index' END;
    ELSIF v_idx_then IS NULL OR coalesce((v_idx_then->>'index_usd')::numeric, 0) <= 0 THEN
      v_idx_reason := 'series_does_not_cover_sale';
    ELSE
      v_idx_state := 'fitted';
      v_h_mid := round(v_price * (v_idx_now->>'index_usd')::numeric / (v_idx_then->>'index_usd')::numeric, -2);
      v_h_low := round(v_price * (v_idx_now->>'lo_usd')::numeric / nullif((v_idx_then->>'hi_usd')::numeric, 0), -2);
      v_h_high := round(v_price * (v_idx_now->>'hi_usd')::numeric / nullif((v_idx_then->>'lo_usd')::numeric, 0), -2);
      v_idx_held := jsonb_build_object(
        'mid', v_h_mid, 'low', v_h_low, 'high', v_h_high,
        'method', coalesce(v_idx #>> '{change,method}', 'hedonic_v1'),
        'change', round((v_idx_now->>'index_usd')::numeric / (v_idx_then->>'index_usd')::numeric - 1, 4),
        'n', (v_idx_now->>'n')::integer, 'n_then', (v_idx_then->>'n')::integer,
        'verdict', CASE WHEN v_h_low IS NULL OR v_h_high IS NULL THEN 'too few to tell'
                        WHEN v_h_low > v_price THEN 'up'
                        WHEN v_h_high < v_price THEN 'down'
                        WHEN v_h_low >= v_price * (1 - v_flat) AND v_h_high <= v_price * (1 + v_flat) THEN 'flat'
                        ELSE 'too few to tell' END,
        'period_then', v_idx_then->'period_start', 'period_now', v_idx_now->'period_start',
        'period_kind', v_idx->'period_kind', 'fitted_at', v_idx->'fitted_at',
        'interval', 'low = now low over then high, high = now high over then low',
        'reader', 'family_price_index_read');
    END IF;
  END IF;
  IF v_idx_held IS NULL THEN v_unknowns := array_append(v_unknowns, 'index_held'); END IF;

  SELECT r INTO v_mid FROM jsonb_array_elements(v_rungs) r WHERE (r->>'eligible_now')::boolean
    ORDER BY ((r->>'decides')::boolean) DESC, (r->>'rank')::integer LIMIT 1;
  IF v_mid IS NULL THEN
    v_worth := jsonb_build_object('low', NULL, 'mid', NULL, 'high', NULL, 'method', 'rank_held', 'as_of', v_as_of,
                                  'newest_sale_on', NULL, 'rungs_used', '[]'::jsonb, 'mid_rung_key', NULL,
                                  'index', v_idx_state, 'index_held', v_idx_held, 'index_held_reason', v_idx_reason,
                                  'index_12m', v_idx_12m);
    v_unknowns := array_append(v_unknowns, 'worth_now');
  ELSE
    SELECT jsonb_build_object(
             'low', min((r->>'rank_held_now')::numeric), 'mid', (v_mid->>'rank_held_now')::numeric,
             'high', max((r->>'rank_held_now')::numeric), 'method', 'rank_held', 'as_of', v_as_of,
             'newest_sale_on', max((r->>'newest_now')::date),
             'rungs_used', jsonb_agg(r->>'rung_key' ORDER BY (r->>'rank')::integer),
             'mid_rung_key', v_mid->>'rung_key',
             'index', v_idx_state, 'index_held', v_idx_held, 'index_held_reason', v_idx_reason,
             'index_12m', v_idx_12m)
    INTO v_worth
    FROM jsonb_array_elements(v_rungs) r
    WHERE (r->>'eligible_now')::boolean
      AND ((r->>'in_range')::boolean OR r->>'rung_key' = v_mid->>'rung_key'
           OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_rungs) q
                          WHERE (q->>'eligible_now')::boolean AND (q->>'in_range')::boolean));
  END IF;

  -- the lot's own price remarks, bound to the sale's listing episode: comments whose page is the sold event's page
  -- (else the sale fact's page). A resolved page with no comments of its own returns none. The date window is used
  -- only when no page resolves at all, and then it is said.
  v_ep_key := coalesce(public.sale_read_url_key(ev.source_url), public.sale_read_url_key(v_sale_url));
  IF v_ep_key IS NOT NULL THEN
    v_bound_by := 'source_url';
  ELSE
    v_bound_by := 'date_window';
    v_unknowns := array_append(v_unknowns, 'remark_episode');
  END IF;

  WITH prm AS (
    SELECT coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'remark_window_days_before'), 45)::integer AS d_before,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'remark_window_days_after'), 30)::integer AS d_after,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'guess_min_ratio'), 0.2) AS g_min,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'guess_max_ratio'), 5) AS g_max,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'remark_item_limit'), 12)::integer AS lim
  ), c AS MATERIALIZED (
    SELECT ac.id, ac.posted_at, coalesce(ac.is_seller, false) AS is_seller, ac.bid_amount, ac.analyzed_at,
           replace(ac.comment_text, '&amp;', '&') AS txt,
           -- with only a sale date, a comment within a day of it cannot be placed before or after the close
           CASE WHEN v_close IS NOT NULL THEN ac.posted_at > v_close
                WHEN (ac.posted_at AT TIME ZONE 'UTC')::date > v_sold_on + 1 THEN true
                WHEN (ac.posted_at AT TIME ZONE 'UTC')::date < v_sold_on - 1 THEN false
                ELSE NULL END AS after_close
    FROM public.auction_comments ac, prm
    WHERE ac.vehicle_id = p_vehicle_id
      AND CASE WHEN v_bound_by = 'source_url' THEN public.sale_read_url_key(ac.source_url) = v_ep_key
               ELSE ac.posted_at >= v_sold_on - prm.d_before AND ac.posted_at < v_sold_on + prm.d_after + 1 END
  ), hit AS (
    SELECT c.id, c.posted_at, c.is_seller, c.after_close, r.kind, r.stance, r.rule_id, c.txt,
           regexp_instr(c.txt, r.pattern, 1, 1, 0, 'i') AS at,
           CASE WHEN r.kind = 'guess' THEN regexp_match(c.txt, r.pattern, 'i') END AS g
    FROM c
    JOIN public.sale_read_remark_rules r ON r.active AND c.txt ~* r.pattern AND (r.requires IS NULL OR c.txt ~* r.requires)
    WHERE c.bid_amount IS NULL
  ), num AS (
    SELECT h.*,
           CASE WHEN h.g IS NOT NULL THEN replace(h.g[1], ',', '')::numeric * CASE WHEN replace(h.g[1], ',', '')::numeric < 1000 THEN 1000 ELSE 1 END END AS lo_raw,
           CASE WHEN h.g IS NOT NULL THEN replace(h.g[2], ',', '')::numeric * CASE WHEN replace(h.g[2], ',', '')::numeric < 1000 THEN 1000 ELSE 1 END END AS hi_raw
    FROM hit h
  ), item AS (
    SELECT DISTINCT ON (n.id) n.id, n.posted_at, n.is_seller, n.after_close, n.kind, n.rule_id, n.txt, n.at,
           least(n.lo_raw, n.hi_raw) AS lo, greatest(n.lo_raw, n.hi_raw) AS hi,
           CASE WHEN n.kind = 'remark' THEN n.stance
                WHEN v_price > greatest(n.lo_raw, n.hi_raw) THEN 'high'
                WHEN v_price < least(n.lo_raw, n.hi_raw) THEN 'low'
                ELSE 'fair' END AS stance
    FROM num n, prm
    WHERE n.kind = 'remark'
       OR (n.kind = 'guess' AND n.after_close IS FALSE AND NOT n.is_seller
           AND greatest(n.lo_raw, n.hi_raw) >= prm.g_min * v_price AND least(n.lo_raw, n.hi_raw) <= prm.g_max * v_price)
    ORDER BY n.id, (n.kind = 'remark') DESC, n.rule_id
  )
  SELECT jsonb_build_object(
           'n_comments', (SELECT count(*) FROM c WHERE c.bid_amount IS NULL),
           'n_bids', (SELECT count(*) FROM c WHERE c.bid_amount IS NOT NULL),
           'n_analysed', (SELECT count(*) FROM c WHERE c.bid_amount IS NULL AND c.analyzed_at IS NOT NULL),
           'method', 'phrase_rule',
           'bound_by', v_bound_by,
           'episode_page', v_ep_key,
           -- comments of this vehicle filed under another page: not read here, and counted so an empty read is not silent
           'n_on_other_pages', CASE WHEN v_bound_by = 'source_url' THEN
             (SELECT count(*) FROM public.auction_comments o
              WHERE o.vehicle_id = p_vehicle_id AND o.bid_amount IS NULL
                AND public.sale_read_url_key(o.source_url) IS DISTINCT FROM v_ep_key) END,
           'closed_at', v_close,
           'close_basis', v_close_basis,
           'n_items', (SELECT count(*) FROM item),
           'stance_counts', (SELECT coalesce(jsonb_object_agg(q.stance, q.n), '{}'::jsonb)
                             FROM (SELECT i.stance, count(*) AS n FROM item i WHERE NOT i.is_seller GROUP BY 1) q),
           'items', coalesce((
             SELECT jsonb_agg(jsonb_build_object(
                      'comment_id', i.id, 'posted_at', i.posted_at, 'is_seller', i.is_seller, 'after_close', i.after_close,
                      'kind', i.kind, 'stance', i.stance, 'low', i.lo, 'high', i.hi, 'rule_id', i.rule_id,
                      'standing_bid', (SELECT max(b.bid_amount) FROM c b
                                       WHERE b.bid_amount IS NOT NULL AND b.posted_at <= i.posted_at),
                      'excerpt', CASE WHEN i.at > 61 THEN '…' ELSE '' END
                                 || btrim(substr(regexp_replace(i.txt, '@[A-Za-z0-9_.\-]+', '@…', 'g'), greatest(i.at - 60, 1), 180))) ORDER BY i.posted_at)
             FROM (SELECT * FROM item ORDER BY posted_at DESC LIMIT (SELECT lim FROM prm)) i), '[]'::jsonb))
  INTO v_remarks;

  RETURN jsonb_build_object(
    'sale', jsonb_build_object('price', v_price, 'currency', v_currency, 'sold_on', v_sold_on, 'venue_slug', v_venue_slug,
                               'venue', s.venue, 'event_id', ev.id, 'page', v_sale_url, 'source', 'vehicle_price_facts', 'sold_basis', v_basis,
                               'fold_usd', s.fold_usd, 'fold_sold_on', s.fold_sold_on),
    'subject', CASE WHEN s.vehicle_id IS NOT NULL THEN jsonb_build_object(
                 'brand', s.brand, 'family', s.family, 'family_key', s.family_key, 'model', s.model, 'model_year', s.model_year,
                 'gearbox', s.gearbox, 'label_variant', s.variant) END,
    'verdict_then', v_verdict,
    'worth_now', v_worth,
    'rungs', v_rungs,
    'remarks', v_remarks,
    'windows', jsonb_build_object('then_months', v_then_months, 'now_months', v_now_months, 'clock', 'event_time',
                                  'members_from', 'mv_family_sales'),
    'unknowns', to_jsonb(v_unknowns));
END
$$;

COMMENT ON FUNCTION public.vehicle_sale_read(uuid) IS
  'Where a vehicle''s recorded sale (vehicle_price_facts) sat among like sales when it happened (under | on_the_money | over by sale_read_verdict_rules on the nearest sale_read_rungs rung with enough sales), the rank-held range today, the like-for-like index figure beside it when the family''s fitted series spans the sale (index_held; never blended), every rung with its n and windows, and the listing episode''s phrase-rule price remarks cited by comment id. Members are public, undeleted vehicles re-read at call time. Not condition-adjusted.';

-- The cited rows behind one rung and window. Same subject, same sale date, same membership rule as the read, so the
-- rows of ('then', deciding rung) are exactly the verdict's n.
CREATE OR REPLACE FUNCTION public.vehicle_sale_read_members(
  p_vehicle_id uuid, p_rung_key text, p_window text, p_limit integer DEFAULT 200)
RETURNS TABLE (vehicle_id uuid, year integer, model text, sold_on date, price numeric, venue text, page text)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $$
  WITH s AS (
    SELECT * FROM public.sale_read_subject(p_vehicle_id) LIMIT 1
  ), w AS (
    SELECT CASE WHEN p_window = 'then'
                THEN (s.sold_on - make_interval(months => coalesce((SELECT value_num::int FROM public.sale_read_params WHERE param_key = 'then_months'), 36)))::date
                ELSE ((now() AT TIME ZONE 'UTC')::date - make_interval(months => coalesce((SELECT value_num::int FROM public.sale_read_params WHERE param_key = 'now_months'), 36)))::date END AS d_from,
           CASE WHEN p_window = 'then' THEN s.sold_on - 1 ELSE (now() AT TIME ZONE 'UTC')::date END AS d_to
    FROM s
    WHERE p_window IN ('then', 'now') AND s.sold_on IS NOT NULL
  ), picked AS (
    SELECT b.vehicle_id, b.model_year, b.model, b.sold_on, b.price, b.venue
    FROM s
    JOIN w ON true
    JOIN public.sale_read_rungs r ON r.rung_key = p_rung_key AND r.active
    CROSS JOIN LATERAL public.sale_read_members_base(s.vehicle_id, s.brand, s.family_key, s.phrase, s.skip_pattern,
                                                     s.common_words, w.d_from, w.d_to, s.model_year, s.trait_span) b
    WHERE public.sale_read_rung_holds(r.year_hold, r.year_span, r.hold_gearbox, r.hold_variant,
                                      s.model_year, s.gearbox, s.variant, b.model_year, b.gearbox, b.variant)
    ORDER BY b.sold_on DESC, b.vehicle_id
    LIMIT least(greatest(coalesce(p_limit, 200), 1), 500)
  )
  SELECT k.vehicle_id, k.model_year, k.model, k.sold_on, k.price, k.venue,
         (SELECT coalesce(v.listing_url, v.discovery_url) FROM public.vehicles v WHERE v.id = k.vehicle_id)
  FROM picked k
  ORDER BY k.sold_on DESC, k.vehicle_id
$$;

COMMENT ON FUNCTION public.vehicle_sale_read_members(uuid, text, text, integer) IS
  'The sales counted by one vehicle_sale_read rung in its then or now window: vehicle, model year, recorded label, sale date, price, venue and source page. Same sale date and membership rule as the read (sale_read_rung_holds), public and undeleted vehicles only.';

REVOKE ALL ON FUNCTION public.sale_read_gearbox(text, text, text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_url_key(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_subject(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_members_base(uuid, text, text, text, text, text[], date, date, integer, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.vehicle_sale_read(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.vehicle_sale_read_members(uuid, text, text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.sale_read_gearbox(text, text, text, text, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_url_key(text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_subject(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_members_base(uuid, text, text, text, text, text[], date, date, integer, integer) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_sale_read(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_sale_read_members(uuid, text, text, integer) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
