-- vehicle_sale_read_v1: where a recorded sale sat among like sales when it happened, and where that rank sits today.
--
-- WHY. The vehicle screen prints "Last recorded sale $47,000 · 3y ago · BaT" and nothing else. Owner, 2026-12-04:
-- "show the spectrum value like what we think its worth now 3 years later and based on what cited data ... and also if
-- it undersold even back then or oversold or was right on the money ... you have comments to pull from and many cohort
-- types to weigh". valuation_by_ymm answers for the exact recorded model string only ("Impala 327 4-Speed": 0 other
-- sales), and the stored estimate for that car is its own sale echoed back (comp_method self_price_fallback).
--
-- WHAT IT READS (no new fold, no stored band):
--   sale fact        vehicle_price_facts(uuid[])                 the existing public price reader
--   like sales       mv_family_sales                             the dated sold fold the like-for-like index is fitted on
--   family phrase    mv_model_family_names.matched               the registered phrase that put the label in its family
--   gearbox          classify_transmission(vehicles.transmission), else the label words family-price-index.py uses
--   label variant    first model-label word after the family phrase, the depth-1 variant of family-price-index.py
--   index state      family_price_index_read(brand, family_key)  the hedonic like-for-like index, when fitted
--   lot remarks      auction_comments                            phrase rules, each item cited by comment id
--
-- RULE ROWS (changing a threshold is an UPDATE in a migration, not a function edit):
--   sale_read_rungs          the cohort ladder, nearest to widest: which traits each rung holds fixed, and its min n
--   sale_read_verdict_rules  percentile range -> under | on_the_money | over
--   sale_read_params         window lengths, variant floor, price floor, guess plausibility, item limit
--   sale_read_remark_rules   phrase patterns with a stance; the number-range parser for price guesses
--
-- METHOD.
--   then window = the N months before the sale date (event time; the fold is today's knowledge of those sales).
--   pct_then    = share of the rung's then-window sales below the price, ties counted half.
--   verdict     = the nearest rung with at least min_n then-window sales decides; every rung is returned.
--   worth now   = rank held: the same percentile read off the same rung's now window. Never a median trend.
--                 mid = the deciding rung when it has min_n sales now, else the nearest rung that does;
--                 low/high = the least and greatest rank-held figure across rungs eligible then and now.
--   The verdict says where the sale sat among recorded labels. It is not condition-adjusted and does not say the buyer
--   overpaid. A rung is a distribution of recorded labels, not a factory-configuration claim.
--
-- SECURITY. Every function is SECURITY INVOKER: anon reads through its own grants and the vehicles row policies. The
-- subject must be readable by the caller. Members come from mv_family_sales, which mv_treemap_outcomes builds from public,
-- undeleted vehicles only (0 hidden of 18,041 in the largest family, 2026-12-04). Rule tables: RLS on, read-only.
--
-- COST. vehicles is read one row at a time by primary key, only for members inside the trait span (the widest year span of
-- a rung that holds a trait), never joined: a JOIN of 10,000 family rows to vehicles timed out at 10 s on 2026-12-04
-- (hash plan), the same rows by key took 0.7 s, and the span keeps it near 1,300 rows for the largest family.
--
-- REVERT. DROP the six functions and four tables; nothing else reads them.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

-- ------------------------------------------------------------------------------------------------ rule rows
CREATE TABLE IF NOT EXISTS public.sale_read_rungs (
  rung_key      text PRIMARY KEY,
  rank          integer NOT NULL UNIQUE CHECK (rank > 0),
  year_hold     text NOT NULL CHECK (year_hold IN ('exact', 'span', 'any')),
  year_span     integer NOT NULL DEFAULT 0 CHECK (year_span >= 0),
  hold_gearbox  boolean NOT NULL,
  hold_variant  boolean NOT NULL,
  min_n         integer NOT NULL CHECK (min_n >= 3),
  in_range      boolean NOT NULL DEFAULT true,
  active        boolean NOT NULL DEFAULT true,
  note          text,
  CHECK ((year_hold = 'span') = (year_span > 0))
);
COMMENT ON TABLE public.sale_read_rungs IS
  'Cohort ladder of vehicle_sale_read: one row per rung, rank 1 nearest. A rung holds the model family plus the traits named here; the nearest rung with min_n sales in the then window decides the verdict.';
COMMENT ON COLUMN public.sale_read_rungs.year_hold IS 'exact = the subject''s model year; span = within year_span model years either side; any = every year of the family';
COMMENT ON COLUMN public.sale_read_rungs.hold_gearbox IS 'members must share the subject''s gearbox class (manual | automatic); an unclassed member stays out';
COMMENT ON COLUMN public.sale_read_rungs.hold_variant IS 'members must share the subject''s label variant (a common first label word after the family phrase, else plain)';
COMMENT ON COLUMN public.sale_read_rungs.in_range IS 'the rung''s rank-held figure widens the worth-now low/high; a false rung is a fallback, read into the range only when no in_range rung has enough sales now';
COMMENT ON COLUMN public.sale_read_rungs.min_n IS 'fewest other sales in a window for the rung to be read in that window';

INSERT INTO public.sale_read_rungs (rung_key, rank, year_hold, year_span, hold_gearbox, hold_variant, min_n, in_range, note) VALUES
  ('year_variant_gearbox', 1, 'exact', 0, true,  true,  10, true,  'same model year, label variant and gearbox'),
  ('year_variant',         2, 'exact', 0, false, true,  10, true,  'same model year and label variant'),
  ('year_gearbox',         3, 'exact', 0, true,  false, 10, true,  'same model year and gearbox'),
  ('year',                 4, 'exact', 0, false, false, 10, true,  'same model year'),
  ('span_variant_gearbox', 5, 'span',  2, true,  true,  10, true,  'model year within two, same label variant and gearbox'),
  ('span_variant',         6, 'span',  2, false, true,  10, true,  'model year within two, same label variant'),
  ('span',                 7, 'span',  2, false, false, 10, true,  'model year within two'),
  ('family',               8, 'any',   0, false, false, 10, false, 'every year of the family')
ON CONFLICT (rung_key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.sale_read_verdict_rules (
  rule_id    text PRIMARY KEY,
  label      text NOT NULL CHECK (label IN ('under', 'on_the_money', 'over')),
  pct_range  numrange NOT NULL CHECK (pct_range <@ numrange(0, 100, '[]')),
  active     boolean NOT NULL DEFAULT true,
  note       text,
  EXCLUDE USING gist (pct_range WITH &&) WHERE (active)
);
COMMENT ON TABLE public.sale_read_verdict_rules IS
  'vehicle_sale_read verdict: the percentile of the sale inside its deciding rung maps to under | on_the_money | over. Active ranges never overlap.';

INSERT INTO public.sale_read_verdict_rules (rule_id, label, pct_range, note) VALUES
  ('quartile_v1_under', 'under',        numrange(0, 25, '[)'),   'below the rung''s 25th percentile'),
  ('quartile_v1_on',    'on_the_money', numrange(25, 75, '[]'),  'inside the middle half'),
  ('quartile_v1_over',  'over',         numrange(75, 100, '(]'), 'above the rung''s 75th percentile')
ON CONFLICT (rule_id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.sale_read_params (
  param_key   text PRIMARY KEY,
  value_num   numeric,
  value_text  text,
  note        text NOT NULL,
  CHECK ((value_num IS NULL) <> (value_text IS NULL))
);
COMMENT ON TABLE public.sale_read_params IS 'Scalar rules of vehicle_sale_read: window lengths, floors and the variant skip-word pattern. One row per parameter.';

INSERT INTO public.sale_read_params (param_key, value_num, value_text, note) VALUES
  ('then_months',         36,   NULL, 'then window: months before the sale date'),
  ('now_months',          36,   NULL, 'now window: months before the read'),
  ('price_floor_usd',     500,  NULL, 'sales below this are not prices (the index fitter''s floor)'),
  ('variant_min_n',       15,   NULL, 'a first label word is a variant when at least this many family sales share it (the index fitter''s minv)'),
  ('guess_min_ratio',     0.2,  NULL, 'a guessed range counts only when its high end is at least this share of the sale'),
  ('guess_max_ratio',     5,    NULL, 'and its low end is at most this multiple of the sale'),
  ('remark_window_days_before', 45, NULL, 'lot comments read from this many days before the sale date'),
  ('remark_window_days_after',  30, NULL, 'to this many days after'),
  ('remark_item_limit',   12,   NULL, 'most remark items returned'),
  ('variant_skip_pattern', NULL,
   '^(\d{1,2}-speed|\d-spd|and|the|w/|with|project|manual|automatic|auto|f1|conversion|sequential|4x4|4x2|2-door|4-door|2|4|two|four|door|dr|stick|dct|dsg|pdk|tiptronic|no-reserve|two-owner|one-owner)$',
   'label words that are gearbox or structure words, not a variant (family-price-index.py STRUCT)')
ON CONFLICT (param_key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.sale_read_remark_rules (
  rule_id   text PRIMARY KEY,
  kind      text NOT NULL CHECK (kind IN ('remark', 'guess')),
  pattern   text NOT NULL,
  stance    text CHECK (stance IN ('high', 'fair', 'low')),
  requires  text,
  active    boolean NOT NULL DEFAULT true,
  note      text,
  CHECK ((kind = 'remark') = (stance IS NOT NULL))
);
COMMENT ON TABLE public.sale_read_remark_rules IS
  'Phrase rules of vehicle_sale_read remarks. kind remark: a case-insensitive pattern with the stance it voices about the price. kind guess: a pattern whose two captures are the ends of a guessed price range; requires is a cue the comment must also carry.';
COMMENT ON COLUMN public.sale_read_remark_rules.stance IS 'high = the price is called dear; low = called cheap; fair = called right. A guess takes its stance from where the sale fell against the range.';

INSERT INTO public.sale_read_remark_rules (rule_id, kind, pattern, stance, requires, note) VALUES
  ('high_money',    'remark', '\m(big|strong|serious|crazy|huge|stupid|silly|top|all the|a lot of) money\M', 'high', NULL, 'big money, strong money, all the money'),
  ('high_sold',     'remark', '\mwell sold\M', 'high', NULL, 'well sold'),
  ('high_overpaid', 'remark', '\m(over ?paid|paid too much|too much money|too rich|priced too high)\M', 'high', NULL, 'overpaid'),
  ('low_bought',    'remark', '\mwell bought\M', 'low', NULL, 'well bought'),
  ('low_bargain',   'remark', '\m(bargain|a steal|stole it|under ?priced|light money|short money|cheap for)\M', 'low', NULL, 'bargain, steal, underpriced'),
  ('low_worth_more','remark', '\mworth (far |much |a lot |way )?more\M', 'low', NULL, 'worth more than the price or bid'),
  ('fair_price',    'remark', '\m(fair|right|market|market[- ]correct) (price|money|result|number)\M|\mright on the money\M|\mfair to both\M', 'fair', NULL, 'fair price, right on the money'),
  ('guess_range',   'guess',
   '\$?\s*(\d{1,3}(?:,\d{3})+|\d{2,3})\s*k?\s*(?:-|–|to)\s*\$?\s*(\d{1,3}(?:,\d{3})+|\d{2,3})\s*k?(?!\d)',
   NULL, '(price|sell|sold|hammer|final|bid|bring|worth|guess|predict|goes? for|\$|\dk\M)',
   'two numbers joined by a dash or "to"; under 1,000 reads as thousands')
ON CONFLICT (rule_id) DO NOTHING;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['sale_read_rungs', 'sale_read_verdict_rules', 'sale_read_params', 'sale_read_remark_rules'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = t AND policyname = t || '_read') THEN
      EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT USING (true)', t || '_read', t);
    END IF;
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated', t);
  END LOOP;
END $$;

-- ------------------------------------------------------------------------------------------------ traits
-- The three IMMUTABLE helpers carry no SET clause so the planner can inline them per row; every name is schema-qualified.
-- First model-label word after the family phrase, skip words removed. '' = nothing left (a plain label);
-- NULL = the phrase is not in the label, so the variant is unresolved.
CREATE OR REPLACE FUNCTION public.sale_read_label_variant(p_label text, p_phrase text, p_skip text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$
  SELECT CASE
    WHEN p_label IS NULL OR coalesce(p_phrase, '') = '' OR position(lower(p_phrase) IN lower(p_label)) = 0 THEN NULL
    ELSE coalesce((
      SELECT x.w
      FROM (
        SELECT btrim(t.w, ',.;:()[]"''') AS w, t.o
        FROM regexp_split_to_table(
               btrim(substr(lower(p_label), position(lower(p_phrase) IN lower(p_label)) + length(p_phrase))), '\s+')
             WITH ORDINALITY AS t(w, o)
      ) x
      WHERE x.w <> '' AND (p_skip IS NULL OR x.w !~ p_skip)
      ORDER BY x.o
      LIMIT 1), '')
  END
$$;

-- manual | automatic | NULL: the transmission field through the existing classifier, then the label words.
CREATE OR REPLACE FUNCTION public.sale_read_gearbox(p_transmission text, p_label text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$
  SELECT CASE
    WHEN public.classify_transmission(p_transmission) IN ('manual', 'automatic') THEN public.classify_transmission(p_transmission)
    WHEN p_label ~* 'automat' THEN 'automatic'
    WHEN p_label ~* '\m(manual|[3-7]-speed|stick)\M' THEN 'manual'
    ELSE NULL
  END
$$;

-- One definition of "this sale is a member of this rung", shared by the read and its cited rows.
CREATE OR REPLACE FUNCTION public.sale_read_rung_holds(
  p_year_hold text, p_year_span integer, p_hold_gearbox boolean, p_hold_variant boolean,
  p_subject_year integer, p_subject_gearbox text, p_subject_variant text,
  p_year integer, p_gearbox text, p_variant text)
RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$
  SELECT (CASE p_year_hold
            WHEN 'exact' THEN p_year IS NOT NULL AND p_year = p_subject_year
            WHEN 'span'  THEN p_year IS NOT NULL AND abs(p_year - p_subject_year) <= p_year_span
            ELSE true END)
     AND (NOT p_hold_gearbox OR (p_subject_gearbox IS NOT NULL AND p_gearbox IS NOT DISTINCT FROM p_subject_gearbox))
     AND (NOT p_hold_variant OR (p_subject_variant IS NOT NULL AND p_variant IS NOT DISTINCT FROM p_subject_variant))
$$;

-- The subject as the ladder sees it. No row when the vehicle is not readable by the caller, has no dated sale in
-- the family fold, or sits in no named family.
CREATE OR REPLACE FUNCTION public.sale_read_subject(p_vehicle_id uuid)
RETURNS TABLE (vehicle_id uuid, brand text, family_key text, family text, phrase text, model text, model_year integer,
               price numeric, sold_on date, venue text, gearbox text, variant text, common_words text[], skip_pattern text,
               trait_span integer)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $$
  WITH s AS (
    SELECT m.vehicle_id, m.brand, m.family_key, m.model, m.year, m.usd, m.sale_date, m.source, v.transmission
    FROM public.mv_family_sales m
    JOIN public.vehicles v ON v.id = m.vehicle_id
    WHERE m.vehicle_id = p_vehicle_id AND m.family_key <> 'other' AND m.year IS NOT NULL
  ), prm AS (
    SELECT (SELECT value_text FROM public.sale_read_params WHERE param_key = 'variant_skip_pattern') AS skip,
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
         s.usd::numeric, s.sale_date, s.source,
         public.sale_read_gearbox(s.transmission, s.model),
         (SELECT CASE WHEN z.lw IS NULL THEN NULL
                      WHEN z.lw = '' OR NOT (z.lw = ANY (coalesce(cw.words, '{}'))) THEN 'plain'
                      ELSE z.lw END
          FROM (SELECT public.sale_read_label_variant(s.model, nm.matched, prm.skip) AS lw) z),
         coalesce(cw.words, '{}'), prm.skip, prm.span
  FROM s
  CROSS JOIN prm
  LEFT JOIN nm ON true
  LEFT JOIN cw ON true
$$;

-- Other dated sales of the family between two dates. Gearbox class and label variant are read only for members within
-- p_trait_span model years of the subject (NULL outside it, where no rung holds a trait).
CREATE OR REPLACE FUNCTION public.sale_read_members_base(
  p_vehicle_id uuid, p_brand text, p_family_key text, p_phrase text, p_skip text, p_common text[], p_from date, p_to date,
  p_subject_year integer, p_trait_span integer)
RETURNS TABLE (vehicle_id uuid, model_year integer, model text, sold_on date, price numeric, venue text,
               gearbox text, variant text)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $$
  SELECT m.vehicle_id, m.year, m.model, m.sale_date, m.usd::numeric, m.source,
         CASE WHEN abs(m.year - p_subject_year) <= p_trait_span THEN
           public.sale_read_gearbox((SELECT v.transmission FROM public.vehicles v WHERE v.id = m.vehicle_id), m.model) END,
         CASE WHEN abs(m.year - p_subject_year) <= p_trait_span THEN
           (SELECT CASE WHEN z.lw IS NULL THEN NULL
                        WHEN z.lw = '' OR NOT (z.lw = ANY (coalesce(p_common, '{}'))) THEN 'plain'
                        ELSE z.lw END
            FROM (SELECT public.sale_read_label_variant(m.model, p_phrase, p_skip) AS lw) z) END
  FROM public.mv_family_sales m
  WHERE m.brand = p_brand AND m.family_key = p_family_key
    AND m.vehicle_id <> p_vehicle_id
    AND m.sale_date >= p_from AND m.sale_date <= p_to
    AND m.usd >= coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'price_floor_usd'), 1)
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
  v_idx_detail  jsonb;
  v_unknowns    text[] := ARRAY['condition', 'knowledge_as_of'];
  v_close       timestamptz;
BEGIN
  SELECT * INTO pf FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) LIMIT 1;
  IF pf.vehicle_id IS NULL OR pf.sold_amount IS NULL OR pf.sold_on IS NULL THEN
    RETURN jsonb_build_object(
      'sale', NULL,
      'verdict_then', jsonb_build_object('label', 'unknown', 'pct', NULL, 'rung_key', NULL, 'n', NULL, 'rule_id', NULL, 'condition', 'unmeasured'),
      'worth_now', NULL, 'rungs', '[]'::jsonb, 'remarks', NULL,
      'unknowns', jsonb_build_array('sale'));
  END IF;

  SELECT e.id, e.ended_at INTO ev
  FROM public.vehicle_events e
  WHERE e.vehicle_id = p_vehicle_id AND e.event_status = 'sold'
    AND (e.ended_at AT TIME ZONE 'UTC')::date BETWEEN pf.sold_on - 1 AND pf.sold_on + 1
  ORDER BY ((e.ended_at AT TIME ZONE 'UTC')::time <> time '00:00') DESC, e.created_at DESC
  LIMIT 1;
  IF ev.ended_at IS NOT NULL AND (ev.ended_at AT TIME ZONE 'UTC')::time <> time '00:00' THEN
    v_close := ev.ended_at;
  END IF;

  SELECT value_num::integer INTO v_then_months FROM public.sale_read_params WHERE param_key = 'then_months';
  SELECT value_num::integer INTO v_now_months FROM public.sale_read_params WHERE param_key = 'now_months';
  v_then_months := coalesce(v_then_months, 36);
  v_now_months := coalesce(v_now_months, 36);

  SELECT * INTO s FROM public.sale_read_subject(p_vehicle_id) LIMIT 1;
  v_price := coalesce(s.price, pf.sold_amount);
  v_then_to := pf.sold_on - 1;
  v_then_from := (pf.sold_on - make_interval(months => v_then_months))::date;
  v_now_from := (v_today - make_interval(months => v_now_months))::date;

  IF s.vehicle_id IS NULL THEN
    v_unknowns := array_append(v_unknowns, 'family');
  ELSE
    IF s.gearbox IS NULL THEN v_unknowns := array_append(v_unknowns, 'gearbox'); END IF;
    IF s.variant IS NULL THEN v_unknowns := array_append(v_unknowns, 'label_variant'); END IF;

    WITH mem AS MATERIALIZED (
      SELECT b.* FROM public.sale_read_members_base(p_vehicle_id, s.brand, s.family_key, s.phrase, s.skip_pattern,
                                                    s.common_words, least(v_then_from, v_now_from), v_today,
                                                    s.model_year, s.trait_span) b
    ), rm AS (
      SELECT r.rung_key, r.rank, r.min_n, r.year_hold, r.year_span, r.hold_gearbox, r.hold_variant, m.price, m.sold_on,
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
                             || ' (classify_transmission on the transmission field, else label words)' END),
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

  -- the like-for-like index, when the family has one that spans the sale and today
  IF s.vehicle_id IS NOT NULL THEN
    v_idx := public.family_price_index_read(s.brand, s.family_key);
    SELECT p INTO v_idx_then FROM jsonb_array_elements(coalesce(v_idx->'series', '[]'::jsonb)) p
      WHERE (p->>'period_start')::date <= pf.sold_on
        AND pf.sold_on < ((p->>'period_start')::date + CASE WHEN v_idx->>'period_kind' = 'month' THEN interval '1 month' ELSE interval '3 months' END)
      ORDER BY (p->>'period_start')::date DESC LIMIT 1;
    SELECT p INTO v_idx_now FROM jsonb_array_elements(coalesce(v_idx->'series', '[]'::jsonb)) p
      ORDER BY (p->>'period_start')::date DESC LIMIT 1;
    IF v_idx_then IS NOT NULL AND v_idx_now IS NOT NULL AND (v_idx_then->>'index_usd')::numeric > 0 THEN
      v_idx_state := 'fitted';
    END IF;
    v_idx_detail := jsonb_build_object(
      'reader', 'family_price_index_read', 'brand', s.brand, 'family_key', s.family_key,
      'fitted_at', v_idx->'fitted_at', 'method', v_idx #> '{change,method}',
      'change_12m', v_idx #> '{change,change_12m}', 'change_lo', v_idx #> '{change,lo}', 'change_hi', v_idx #> '{change,hi}',
      'change_verdict', v_idx #> '{change,verdict}',
      'repeat_sale_pairs', v_idx #> '{change,pairs}',
      'series_points', jsonb_array_length(coalesce(v_idx->'series', '[]'::jsonb)),
      'period_then', v_idx_then->'period_start', 'period_now', v_idx_now->'period_start',
      'index_carried', CASE WHEN v_idx_state = 'fitted' THEN
          round(v_price * (v_idx_now->>'index_usd')::numeric / (v_idx_then->>'index_usd')::numeric, -2) END);
  END IF;
  IF v_idx_state = 'unbuilt' THEN v_unknowns := array_append(v_unknowns, 'index'); END IF;

  SELECT r INTO v_mid FROM jsonb_array_elements(v_rungs) r WHERE (r->>'eligible_now')::boolean
    ORDER BY ((r->>'decides')::boolean) DESC, (r->>'rank')::integer LIMIT 1;
  IF v_mid IS NULL THEN
    v_worth := jsonb_build_object('low', NULL, 'mid', NULL, 'high', NULL, 'method', 'rank_held', 'as_of', v_as_of,
                                  'newest_sale_on', NULL, 'rungs_used', '[]'::jsonb, 'mid_rung_key', NULL,
                                  'index', v_idx_state, 'index_detail', v_idx_detail);
    v_unknowns := array_append(v_unknowns, 'worth_now');
  ELSE
    SELECT jsonb_build_object(
             'low', min((r->>'rank_held_now')::numeric), 'mid', (v_mid->>'rank_held_now')::numeric,
             'high', max((r->>'rank_held_now')::numeric), 'method', 'rank_held', 'as_of', v_as_of,
             'newest_sale_on', max((r->>'newest_now')::date),
             'rungs_used', jsonb_agg(r->>'rung_key' ORDER BY (r->>'rank')::integer),
             'mid_rung_key', v_mid->>'rung_key',
             'index', v_idx_state, 'index_detail', v_idx_detail)
    INTO v_worth
    FROM jsonb_array_elements(v_rungs) r
    WHERE (r->>'eligible_now')::boolean
      AND ((r->>'in_range')::boolean OR r->>'rung_key' = v_mid->>'rung_key'
           OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_rungs) q
                          WHERE (q->>'eligible_now')::boolean AND (q->>'in_range')::boolean));
  END IF;

  -- the lot's own price remarks
  WITH prm AS (
    SELECT coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'remark_window_days_before'), 45)::integer AS d_before,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'remark_window_days_after'), 30)::integer AS d_after,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'guess_min_ratio'), 0.2) AS g_min,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'guess_max_ratio'), 5) AS g_max,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'remark_item_limit'), 12)::integer AS lim
  ), c AS MATERIALIZED (
    SELECT c.id, c.posted_at, coalesce(c.is_seller, false) AS is_seller, c.bid_amount, c.analyzed_at,
           replace(c.comment_text, '&amp;', '&') AS txt,
           CASE WHEN v_close IS NOT NULL THEN c.posted_at > v_close
                ELSE (c.posted_at AT TIME ZONE 'UTC')::date > pf.sold_on END AS after_close
    FROM public.auction_comments c, prm
    WHERE c.vehicle_id = p_vehicle_id
      AND c.posted_at >= pf.sold_on - prm.d_before
      AND c.posted_at < pf.sold_on + prm.d_after + 1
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
       OR (n.kind = 'guess' AND NOT n.after_close AND NOT n.is_seller
           AND greatest(n.lo_raw, n.hi_raw) >= prm.g_min * v_price AND least(n.lo_raw, n.hi_raw) <= prm.g_max * v_price)
    ORDER BY n.id, (n.kind = 'remark') DESC, n.rule_id
  )
  SELECT jsonb_build_object(
           'n_comments', (SELECT count(*) FROM c WHERE c.bid_amount IS NULL),
           'n_bids', (SELECT count(*) FROM c WHERE c.bid_amount IS NOT NULL),
           'n_analysed', (SELECT count(*) FROM c WHERE c.bid_amount IS NULL AND c.analyzed_at IS NOT NULL),
           'method', 'phrase_rule',
           'closed_at', v_close,
           'n_items', (SELECT count(*) FROM item),
           'stance_counts', (SELECT coalesce(jsonb_object_agg(q.stance, q.n), '{}'::jsonb)
                             FROM (SELECT i.stance, count(*) AS n FROM item i WHERE NOT i.is_seller GROUP BY 1) q),
           'items', coalesce((
             SELECT jsonb_agg(jsonb_build_object(
                      'comment_id', i.id, 'posted_at', i.posted_at, 'is_seller', i.is_seller, 'after_close', i.after_close,
                      'kind', i.kind, 'stance', i.stance, 'low', i.lo, 'high', i.hi, 'rule_id', i.rule_id,
                      'excerpt', CASE WHEN i.at > 61 THEN '…' ELSE '' END
                                 || btrim(substr(regexp_replace(i.txt, '@[A-Za-z0-9_.\-]+', '@…', 'g'), greatest(i.at - 60, 1), 180))) ORDER BY i.posted_at)
             FROM (SELECT * FROM item ORDER BY posted_at DESC LIMIT (SELECT lim FROM prm)) i), '[]'::jsonb))
  INTO v_remarks;

  RETURN jsonb_build_object(
    'sale', jsonb_build_object('price', v_price, 'currency', 'USD', 'sold_on', pf.sold_on, 'venue_slug', pf.platform,
                               'venue', s.venue, 'event_id', ev.id, 'source', 'vehicle_price_facts'),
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
  'Where a vehicle''s recorded sale sat among like sales when it happened (under | on_the_money | over by sale_read_verdict_rules on the nearest sale_read_rungs rung with enough sales), the rank-held range today, every rung with its n and windows, and the lot''s phrase-rule price remarks cited by comment id. Reads vehicle_price_facts, mv_family_sales, family_price_index_read and auction_comments as the caller. Not condition-adjusted.';

-- The cited rows behind one rung and window.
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
    WHERE p_window IN ('then', 'now')
  )
  , picked AS (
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
  'The sales counted by one vehicle_sale_read rung in its then or now window: vehicle, model year, recorded label, sale date, price, venue and source page. Same membership rule as the read (sale_read_rung_holds).';

REVOKE ALL ON FUNCTION public.sale_read_label_variant(text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_gearbox(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_rung_holds(text, integer, boolean, boolean, integer, text, text, integer, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_subject(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_members_base(uuid, text, text, text, text, text[], date, date, integer, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.vehicle_sale_read(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.vehicle_sale_read_members(uuid, text, text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.sale_read_label_variant(text, text, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_gearbox(text, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_rung_holds(text, integer, boolean, boolean, integer, text, text, integer, text, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_subject(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_members_base(uuid, text, text, text, text, text[], date, date, integer, integer) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_sale_read(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_sale_read_members(uuid, text, text, integer) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
