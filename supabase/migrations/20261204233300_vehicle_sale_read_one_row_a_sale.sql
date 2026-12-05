-- vehicle_sale_read: one row a sale, and no rank carried from outside the cohort's prices.
--
-- FOUND LIVE 2026-12-04 23:10 UTC on the 1965 Impala f4e95787: the deciding rung cited 15 sales then and 24 now, and
-- each list held one sale twice, under two vehicles rows for one auction lot:
--   Mecum 2023-01-07 30,800   listing pages /lots/536622/... and /lots/FL23-536622/...
--   BaT   2026-03-17 12,000   the same listing page with and without its trailing slash, labels "Impala" and "Impala Sedan"
-- mv_family_sales is one row a vehicles row, so a lot recorded under two vehicles rows is two members.
--
-- 1. ONE ROW A SALE. sale_read_fold_members is the single place a fold row becomes a member. Rows of one family that
--    share venue, sale date and amount are read against their listing page: normalize_listing_url (the existing
--    per-venue key) through sale_read_sale_key_rules (one row today: Mecum prints a lot id with and without its
--    auction code). Rows with the same key are one sale and one survives, by sale_read_params.sale_twin_survivor_order
--    (the order merge_duplicate_vehicles_by_canonical_discovery_url already uses: a real VIN, a primary image, the
--    most recently updated, the most recently created). The subject's own second row is dropped the same way, so a
--    sale is never a comparable of itself. A row with no page is never merged: nothing proves it is the same sale.
--    The collapse happens before any rung is assigned, so a sale recorded under two labels sits in one variant.
-- 2. THE VARIANT FLOOR (variant_min_n) is counted over the same members: public and undeleted now, one row a sale,
--    sold up to today, plus the subject's own sale. It was counted over raw fold rows of any date.
-- 3. NOW ENDS TODAY. The fold holds future-dated rows (latest 2034-07-26). The read already asked for sales up to
--    today; the now flag and the variant floor now say it too.
-- 4. A RANK IS CARRIED ONLY FROM INSIDE THE THEN WINDOW'S PRICES. A rung where the sale sat at or below
--    rank_carry_min_pct (0: under every like sale) or at or above rank_carry_max_pct (100: over every one) gave
--    "the same rank today" = the now window's cheapest or dearest sale, and that fed worth_now.low / high (a 40,000
--    Bronco sale with a low of 8,100). Such a rung now returns rank_extreme (below | above), rank_carried false,
--    rank_held_now null and rank_bound_now (the bound), and is left out of worth_now. When it is the nearest rung
--    with sales it is returned as worth_now.bound {kind at_most | at_least, value, rung_key}. With no rung that
--    carries, worth_now.mid is null and unknowns carries rank_outside_cohort. The verdict is unchanged: a sale under
--    every like sale is still read "under" at its percentile.
--
-- JSON SHAPE: nothing removed or renamed. Added: rungs[].rank_extreme, rank_carried, rank_bound_now;
-- worth_now.bound; windows.now_to, one_row_a_sale_by, rank_carry_min_pct, rank_carry_max_pct.
--
-- NOT HERE (the fold's own repair, next migration): mv_family_sales still holds amounts vehicle_price_facts withholds
-- (161 of 1,500 sampled rows, 2026-12-04), and family_price_index_read is fitted on the fold's rows, twins included.
--
-- REVERT. Re-run the function definitions of 20261204224300; the three params rows and the key rule are inert
-- without these functions.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.sale_read_sale_key_rules (
  rule_id      text PRIMARY KEY,
  rank         integer NOT NULL UNIQUE CHECK (rank > 0),
  pattern      text NOT NULL,
  replacement  text NOT NULL,
  active       boolean NOT NULL DEFAULT true,
  note         text NOT NULL
);
COMMENT ON TABLE public.sale_read_sale_key_rules IS
  'Venue rules of sale_read_sale_key, applied in rank order to normalize_listing_url(listing page): regexp_replace(key, pattern, replacement). One row per way a venue prints one lot under two keys.';

INSERT INTO public.sale_read_sale_key_rules (rule_id, rank, pattern, replacement, note) VALUES
  ('mecum_auction_code', 1, '^mecum:[a-z]{1,4}[0-9]{2}-([0-9]+)$', 'mecum:\1',
   'Mecum prints one lot as /lots/536622/ and as /lots/FL23-536622/ (auction code, then the same lot id)')
ON CONFLICT (rule_id) DO NOTHING;

INSERT INTO public.sale_read_params (param_key, value_num, value_text, note) VALUES
  ('sale_twin_survivor_order', NULL, 'real_vin,primary_image,updated_at,created_at',
   'two vehicles rows recording one sale: which is kept, criteria in order, larger wins (real_vin | primary_image | updated_at | created_at | oldest); the order merge_duplicate_vehicles_by_canonical_discovery_url uses'),
  ('rank_carry_min_pct', 0, NULL,
   'a rung carries its rank to today only when the sale''s percentile then is above this; at or below it the sale sat under the cohort''s prices and the same rank today is a bound'),
  ('rank_carry_max_pct', 100, NULL,
   'and below this; at or above it the sale sat over the cohort''s prices')
ON CONFLICT (param_key) DO NOTHING;

DO $$
BEGIN
  ALTER TABLE public.sale_read_sale_key_rules ENABLE ROW LEVEL SECURITY;
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'sale_read_sale_key_rules'
                   AND policyname = 'sale_read_sale_key_rules_read') THEN
    CREATE POLICY sale_read_sale_key_rules_read ON public.sale_read_sale_key_rules FOR SELECT USING (true);
  END IF;
  REVOKE ALL ON public.sale_read_sale_key_rules FROM anon, authenticated;
  GRANT SELECT ON public.sale_read_sale_key_rules TO anon, authenticated;
END $$;

-- The identity of a sale's listing page: the existing per-venue key (normalize_listing_url) through the venue rules.
CREATE OR REPLACE FUNCTION public.sale_read_sale_key(p_url text)
RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  k text := public.normalize_listing_url(nullif(btrim(p_url), ''));
  r record;
BEGIN
  IF k IS NULL OR k = '' THEN RETURN NULL; END IF;
  FOR r IN SELECT pattern, replacement FROM public.sale_read_sale_key_rules WHERE active ORDER BY rank LOOP
    k := regexp_replace(k, r.pattern, r.replacement);
  END LOOP;
  RETURN k;
END
$$;

-- The one place a fold row becomes a member of a window: other dated sales of the family between two dates, each
--   (a) public and undeleted now. mv_family_sales is refreshed once a day, so a vehicle hidden or deleted since is
--       still in it. Read by key (vehicles_pkey) below member_gate_index_min_n members, off the partial index
--       idx_vehicles_public_cohort_probe at or above it, with a by-key read for any member the index does not return.
--   (b) one row a sale. Rows sharing venue, sale date and amount are read by key for their listing page; rows with
--       the same sale_read_sale_key are one sale, and one survives (the subject's own row first, then
--       sale_twin_survivor_order). The subject is never returned.
-- p_span_only returns only the members within p_trait_span model years of the subject (the variant floor's
-- population); the survivor of each sale is still chosen over all of its rows, so both callers keep the same row.
-- SECURITY DEFINER with the public gate written out, the same rule for every caller. Returns nothing beyond what anon
-- may already read from mv_family_sales and vehicles.transmission.
CREATE OR REPLACE FUNCTION public.sale_read_fold_members(
  p_vehicle_id uuid, p_brand text, p_family_key text, p_from date, p_to date,
  p_subject_year integer, p_trait_span integer, p_span_only boolean)
RETURNS TABLE (vehicle_id uuid, model_year integer, model text, sold_on date, price numeric, venue text,
               in_span boolean, transmission text)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH prm AS MATERIALIZED (
    SELECT coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'price_floor_usd'), 1) AS floor_usd,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'member_gate_index_min_n'), 3000) AS ix_min,
           string_to_array(coalesce((SELECT value_text FROM public.sale_read_params WHERE param_key = 'sale_twin_survivor_order'),
                                    'real_vin,primary_image,updated_at,created_at'), ',') AS survivor
  ), raw AS MATERIALIZED (
    SELECT m.vehicle_id, m.year, m.model, m.sale_date, m.usd, m.source,
           coalesce(abs(m.year - p_subject_year) <= p_trait_span, false) AS in_span,
           (m.vehicle_id = p_vehicle_id) AS is_subject
    FROM public.mv_family_sales m, prm
    WHERE m.brand = p_brand AND m.family_key = p_family_key
      AND ((m.usd >= prm.floor_usd AND m.sale_date >= p_from AND m.sale_date <= p_to) OR m.vehicle_id = p_vehicle_id)
  ), marked AS (
    SELECT r.*,
           count(*) OVER w > 1 AS twin_cand,
           bool_or(r.in_span OR r.is_subject) OVER w AS near_span
    FROM raw r
    WINDOW w AS (PARTITION BY r.source, r.sale_date, r.usd)
  ), mem AS MATERIALIZED (
    -- the survivor of a sale is chosen over every row of that sale, whatever its model year: with p_span_only the
    -- rows outside the trait span are kept while they share venue, date and amount with a row inside it, and the
    -- span is applied to the survivors at the end. The variant floor and the ladder so read one population.
    SELECT m.vehicle_id, m.year, m.model, m.sale_date, m.usd, m.source, m.in_span, m.is_subject, m.twin_cand
    FROM marked m
    WHERE NOT coalesce(p_span_only, false) OR m.near_span
  ), span AS MATERIALIZED (
    SELECT count(*) AS n, min(mem.year) AS y_lo, max(mem.year) AS y_hi FROM mem WHERE NOT mem.is_subject
  ), ix AS MATERIALIZED (
    SELECT v.id
    FROM public.vehicles v
    WHERE (SELECT span.n FROM span) >= (SELECT prm.ix_min FROM prm)
      AND lower(v.make) = lower(p_brand)
      AND v.year BETWEEN (SELECT span.y_lo FROM span) AND (SELECT span.y_hi FROM span)
      AND v.is_public AND v.deleted_at IS NULL
  ), gated AS MATERIALIZED (
    SELECT g.vehicle_id, g.year, g.model, g.sale_date, g.usd, g.source, g.in_span, g.is_subject, g.twin_cand,
           live.transmission, live.sale_key, live.real_vin, live.has_image, live.updated_at, live.created_at
    FROM (SELECT m.*, (ix.id IS NOT NULL) AS via_ix
          FROM mem m LEFT JOIN ix ON ix.id = m.vehicle_id) g
    LEFT JOIN LATERAL (
      SELECT v.transmission, true AS ok,
             CASE WHEN g.twin_cand THEN public.sale_read_sale_key(coalesce(v.listing_url, v.discovery_url)) END AS sale_key,
             (v.vin IS NOT NULL AND btrim(v.vin) <> '' AND v.vin NOT LIKE 'VIVA-%') AS real_vin,
             (v.primary_image_url IS NOT NULL) AS has_image, v.updated_at, v.created_at
      FROM public.vehicles v
      WHERE v.id = g.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
        -- no read at all for a member the index already vouched for, outside the trait span, that shares its
        -- venue, date and amount with no other row
        AND (g.in_span OR NOT g.via_ix OR g.twin_cand OR g.is_subject)
      OFFSET 0                            -- keeps this a per-row primary-key read
    ) live ON true
    WHERE g.via_ix OR live.ok
  ), ranked AS (
    SELECT g.*,
           CASE WHEN g.twin_cand AND g.sale_key IS NOT NULL THEN
             row_number() OVER (
               PARTITION BY g.source, g.sale_date, g.usd, g.sale_key
               ORDER BY g.is_subject DESC,
                        ARRAY(SELECT coalesce(CASE c.k
                                       WHEN 'real_vin' THEN g.real_vin::integer::numeric
                                       WHEN 'primary_image' THEN g.has_image::integer::numeric
                                       WHEN 'updated_at' THEN extract(epoch FROM g.updated_at)
                                       WHEN 'created_at' THEN extract(epoch FROM g.created_at)
                                       WHEN 'oldest' THEN -extract(epoch FROM g.created_at) END, 0)
                              FROM unnest(prm.survivor) WITH ORDINALITY AS c(k, o) ORDER BY c.o) DESC,
                        g.vehicle_id)
           ELSE 1 END AS twin_rank
    FROM gated g CROSS JOIN prm
  )
  SELECT k.vehicle_id, k.year, k.model, k.sale_date, k.usd::numeric, k.source, k.in_span, k.transmission
  FROM ranked k
  WHERE k.twin_rank = 1 AND NOT k.is_subject
    AND (k.in_span OR NOT coalesce(p_span_only, false))
$$;

COMMENT ON FUNCTION public.sale_read_fold_members(uuid, text, text, date, date, integer, integer, boolean) IS
  'Members of a vehicle_sale_read window: other dated sales of the family from mv_family_sales, each public and undeleted now and one row a sale (rows sharing venue, date, amount and sale_read_sale_key collapse to one by sale_twin_survivor_order; the subject''s own second row is dropped).';

-- Members with their traits. Gearbox class and label variant are derived only within p_trait_span model years of the
-- subject (NULL outside it, where no rung holds a trait). Membership itself is sale_read_fold_members'.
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
           (SELECT value_text FROM public.sale_read_params WHERE param_key = 'gearbox_label_manual_pattern') AS g_label
  )
  SELECT g.vehicle_id, g.model_year, g.model, g.sold_on, g.price, g.venue,
         CASE WHEN g.in_span THEN
           public.sale_read_gearbox(g.transmission, g.model, prm.g_auto, prm.g_manual, prm.g_label) END,
         CASE WHEN g.in_span THEN
           (SELECT CASE WHEN z.lw IS NULL THEN NULL
                        WHEN z.lw = '' OR NOT (z.lw = ANY (coalesce(p_common, '{}'))) THEN 'plain'
                        ELSE z.lw END
            FROM (SELECT public.sale_read_label_variant(g.model, p_phrase, p_skip) AS lw) z) END
  FROM public.sale_read_fold_members(p_vehicle_id, p_brand, p_family_key, p_from, p_to, p_subject_year, p_trait_span, false) g
  CROSS JOIN prm
$$;

-- The subject as the ladder sees it. The sale (amount, date, basis, venue, page) is vehicle_price_facts' alone; the
-- fold supplies membership only (brand, family, recorded label, model year) and its own amount and date for
-- comparison. price is NULL when the fact does not admit the sale (sold_basis NULL) or withholds its amount.
-- No row when the caller cannot read the vehicle, it is deleted, or it sits in no named family of the fold.
-- common_words (the label variants) are counted over sale_read_fold_members: gated, one row a sale, sold up to today.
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
    -- the variant floor: a first label word is a variant when variant_min_n family sales within the trait span share
    -- it. Counted over the same members the ladder reads (public and undeleted now, one row a sale, sold up to today),
    -- plus the subject's own sale.
    SELECT array_agg(q.w) AS words
    FROM (
      SELECT u.w
      FROM (
        SELECT public.sale_read_label_variant(c.model, nm.matched, prm.skip) AS w
        FROM s
        CROSS JOIN nm
        CROSS JOIN prm
        CROSS JOIN LATERAL public.sale_read_fold_members(s.vehicle_id, s.brand, s.family_key, date '-infinity',
                                                         (now() AT TIME ZONE 'UTC')::date, s.year, prm.span, true) c
        UNION ALL
        SELECT public.sale_read_label_variant(s.model, nm.matched, prm.skip)
        FROM s CROSS JOIN nm CROSS JOIN prm
      ) u
      GROUP BY u.w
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
  v_carry_min   numeric;
  v_carry_max   numeric;
  v_edge        jsonb;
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
  SELECT value_num INTO v_carry_min FROM public.sale_read_params WHERE param_key = 'rank_carry_min_pct';
  SELECT value_num INTO v_carry_max FROM public.sale_read_params WHERE param_key = 'rank_carry_max_pct';
  v_then_months := coalesce(v_then_months, 36);
  v_now_months := coalesce(v_now_months, 36);
  v_carry_min := coalesce(v_carry_min, 0);
  v_carry_max := coalesce(v_carry_max, 100);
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
             (m.sold_on >= v_now_from AND m.sold_on <= v_today) AS in_now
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
             min(rm.price) FILTER (WHERE rm.in_now) AS min_now,
             max(rm.price) FILTER (WHERE rm.in_now) AS max_now,
             array_agg(rm.price ORDER BY rm.price) FILTER (WHERE rm.in_now) AS now_prices
      FROM public.sale_read_rungs r
      LEFT JOIN rm ON rm.rung_key = r.rung_key
      WHERE r.active
      GROUP BY r.rung_key, r.rank, r.min_n, r.in_range, r.year_hold, r.year_span, r.hold_gearbox, r.hold_variant
    ), calc AS (
      SELECT th.*,
             (NOT th.hold_gearbox OR s.gearbox IS NOT NULL) AND (NOT th.hold_variant OR s.variant IS NOT NULL) AS traits_known,
             CASE WHEN th.n_before > 0 THEN round(100 * th.below / th.n_before, 1) END AS pct_then,
             CASE WHEN th.n_before > 0 THEN 100 * th.below / th.n_before END AS pct_exact
      FROM th
    ), elig AS (
      SELECT c.*,
             (c.traits_known AND c.n_before >= c.min_n) AS eligible_then,
             (c.traits_known AND c.n_before >= c.min_n AND c.n_now >= c.min_n) AS eligible_now
      FROM calc c
    ), edge AS (
      -- a rank is carried to today only from inside the then window's prices: at rank_carry_min_pct or below the sale
      -- sat under every like sale, at rank_carry_max_pct or above it sat over every one, and the same rank today is
      -- the now window's cheapest or dearest sale, a bound and not an estimate. Read on the exact percentile: the
      -- one-decimal pct_then is for display, and in a cohort of thousands it rounds an inside sale to 0.0 or 100.0.
      SELECT e.*,
             CASE WHEN e.pct_exact IS NULL THEN NULL
                  WHEN e.pct_exact <= v_carry_min THEN 'below'
                  WHEN e.pct_exact >= v_carry_max THEN 'above' END AS rank_extreme
      FROM elig e
    ), fin AS (
      SELECT e.*,
             (e.eligible_now AND e.rank_extreme IS NULL) AS rank_carried,
             CASE WHEN e.eligible_now AND e.rank_extreme IS NULL THEN
               (SELECT round(percentile_cont(e.pct_then / 100.0) WITHIN GROUP (ORDER BY x.p)::numeric, -2)
                FROM unnest(e.now_prices) AS x(p)) END AS rank_held_now,
             CASE WHEN e.eligible_now AND e.rank_extreme = 'below' THEN e.min_now
                  WHEN e.eligible_now AND e.rank_extreme = 'above' THEN e.max_now END AS rank_bound_now,
             (e.rank = (SELECT min(e2.rank) FROM edge e2 WHERE e2.eligible_then)) AS decides
      FROM edge e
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
                        'vehicle public and undeleted now', 'one row a sale'),
             'min_n', f.min_n, 'in_range', f.in_range,
             'n_before', f.n_before, 'before_from', v_then_from, 'before_to', v_then_to,
             'p25_before', round(f.p25_before::numeric), 'p50_before', round(f.p50_before::numeric), 'p75_before', round(f.p75_before::numeric),
             'pct_then', f.pct_then,
             'n_now', f.n_now, 'now_from', v_now_from, 'newest_now', f.newest_now,
             'p25_now', round(f.p25_now::numeric), 'p50_now', round(f.p50_now::numeric), 'p75_now', round(f.p75_now::numeric),
             'rank_held_now', f.rank_held_now,
             'rank_extreme', f.rank_extreme, 'rank_carried', f.rank_carried, 'rank_bound_now', f.rank_bound_now,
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

  -- worth now is read only off rungs that carry their rank (enough sales now, and the sale inside the then window's
  -- prices). The nearest rung that has the sales but sits at the edge is returned as a bound beside it, never as the
  -- low or high of the range.
  SELECT r INTO v_mid FROM jsonb_array_elements(v_rungs) r WHERE (r->>'rank_carried')::boolean
    ORDER BY ((r->>'decides')::boolean) DESC, (r->>'rank')::integer LIMIT 1;
  SELECT jsonb_build_object('kind', CASE r->>'rank_extreme' WHEN 'below' THEN 'at_most' ELSE 'at_least' END,
                            'value', (r->>'rank_bound_now')::numeric, 'rung_key', r->>'rung_key',
                            'n_now', (r->>'n_now')::integer, 'newest_sale_on', r->'newest_now')
    INTO v_edge
    FROM jsonb_array_elements(v_rungs) r
    WHERE (r->>'eligible_now')::boolean AND r->>'rank_extreme' IS NOT NULL
    ORDER BY ((r->>'decides')::boolean) DESC, (r->>'rank')::integer LIMIT 1;
  IF v_mid IS NULL THEN
    v_worth := jsonb_build_object('low', NULL, 'mid', NULL, 'high', NULL, 'method', 'rank_held', 'as_of', v_as_of,
                                  'newest_sale_on', NULL, 'rungs_used', '[]'::jsonb, 'mid_rung_key', NULL,
                                  'bound', v_edge,
                                  'index', v_idx_state, 'index_held', v_idx_held, 'index_held_reason', v_idx_reason,
                                  'index_12m', v_idx_12m);
    v_unknowns := array_append(v_unknowns, 'worth_now');
    IF v_edge IS NOT NULL THEN v_unknowns := array_append(v_unknowns, 'rank_outside_cohort'); END IF;
  ELSE
    SELECT jsonb_build_object(
             'low', min((r->>'rank_held_now')::numeric), 'mid', (v_mid->>'rank_held_now')::numeric,
             'high', max((r->>'rank_held_now')::numeric), 'method', 'rank_held', 'as_of', v_as_of,
             'newest_sale_on', max((r->>'newest_now')::date),
             'rungs_used', jsonb_agg(r->>'rung_key' ORDER BY (r->>'rank')::integer),
             'mid_rung_key', v_mid->>'rung_key',
             'bound', CASE WHEN (v_mid->>'decides')::boolean THEN NULL ELSE v_edge END,
             'index', v_idx_state, 'index_held', v_idx_held, 'index_held_reason', v_idx_reason,
             'index_12m', v_idx_12m)
    INTO v_worth
    FROM jsonb_array_elements(v_rungs) r
    WHERE (r->>'rank_carried')::boolean
      AND ((r->>'in_range')::boolean OR r->>'rung_key' = v_mid->>'rung_key'
           OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_rungs) q
                          WHERE (q->>'rank_carried')::boolean AND (q->>'in_range')::boolean));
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
                                  'members_from', 'mv_family_sales', 'now_to', v_today,
                                  'one_row_a_sale_by', 'sale_read_sale_key',
                                  'rank_carry_min_pct', v_carry_min, 'rank_carry_max_pct', v_carry_max),
    'unknowns', to_jsonb(v_unknowns));
END
$$;

COMMENT ON FUNCTION public.vehicle_sale_read(uuid) IS
  'Where a vehicle''s recorded sale (vehicle_price_facts) sat among like sales when it happened (under | on_the_money | over by sale_read_verdict_rules on the nearest sale_read_rungs rung with enough sales), the rank-held range today read only off rungs where the sale sat inside the cohort''s prices (else a bound), the like-for-like index figure beside it when the family''s fitted series spans the sale (index_held; never blended), every rung with its n and windows, and the listing episode''s phrase-rule price remarks cited by comment id. Members are public, undeleted vehicles re-read at call time, one row a sale. Not condition-adjusted.';

REVOKE ALL ON FUNCTION public.sale_read_sale_key(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_fold_members(uuid, text, text, date, date, integer, integer, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_subject(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.sale_read_members_base(uuid, text, text, text, text, text[], date, date, integer, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.vehicle_sale_read(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.sale_read_sale_key(text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_fold_members(uuid, text, text, date, date, integer, integer, boolean) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_subject(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sale_read_members_base(uuid, text, text, text, text, text[], date, date, integer, integer) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_sale_read(uuid) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
