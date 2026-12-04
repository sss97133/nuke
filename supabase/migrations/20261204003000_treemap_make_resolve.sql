-- Treemap make tiles: resolve raw make strings to marques, re-run the resolver on its own, and draw only marques.
--
-- WHY. mv_treemap_outcomes.brand_name = COALESCE(canonical_makes.display_name, initcap(vehicles.make)). At the
-- 2026-12-03 09:10 UTC refresh, 331 of the 650 rows treemap_by_brand() returns were raw make strings
-- ($159.3M, 3,068 priced sales). Two causes, measured 2026-12-04:
--   a. Missing rule rows. canonical_make_id is set only by trigger_auto_classify_vehicle (BEFORE INSERT OR UPDATE OF
--      make, model, year, canonical_make_id -> auto_classify_vehicle: model rules, era rules, name/alias, make_match_key,
--      make_alias_ref). For 329 of the 331 strings no rule resolves them today.
--   b. The resolver never re-runs on stored rows. resync_vehicle_canonical_make(lo, hi, apply) exists, but no cron job
--      calls it. Crane-Simplex (alias of Simplex) and Sunbeam-Talbot still drew tiles ($1.6M) though their rules exist.
--      'can am' has pointed at a canonical 'can-am' that never existed.
-- The resolver also cost ~11 ms per row: canonical_make_model_rule_match ran each rule's model regex before the
-- make-text filter (2,231 ms for 200 rows; 104 ms with the make filter first).
--
-- WHAT.
--   1. Rule rows, each citing the listing that carries the string (run_id treemap_make_resolve_v1_20261203):
--      191 canonical_makes rows with canonical_make_citations, 36 make_alias_ref rows, 23 canonical_make_model_rules
--      rows (truncated compounds: Isotta + Fraschini, Can + Am, Rauch + & Lang...), 15 make_placeholder_ref rows.
--      Class table of the 331 tiles (tiles / priced sales / USD):
--        1 marque with no canonical row       170 / 1,692 / $104,958,293
--        2 misspelling, model-in-make, split   59 /   468 / $32,199,634
--        3 placeholder (names no maker)        16 /   201 / $6,027,227
--        4 non-vehicle lot                     30 /   201 / $2,108,548
--        A ambiguous bare word, left alone     56 /   506 / $13,999,152
--      Steyr-Puch and Pinzgauer stay unresolved: model rule 396 holds them for a separate identity decision.
--   2. canonical_make_model_rule_match: same rows, make-text filter fenced before the regex.
--   3. resync_vehicle_canonical_make(uuid[], boolean): the id-list form of the existing writer (same resolution
--      order, same superseded_rows receipt), with the name and spelling-key maps built once per call.
--   4. resync_vehicle_canonical_make_tick(n): walks vehicles with canonical_make_id IS NULL by id, n per call, through
--      (3); cursor row 'resync_vehicle_canonical_make' in listing_place_writer_cursors. Job make-resolve-sweep every
--      2 minutes, 500 a run (~0.6 s per 500 measured), so a new alias row lands on stored rows within one pass
--      (~74k unresolved rows: about 5 hours).
--   5. Readers: treemap_by_brand() and treemap_brand_market() return marques only (names in canonical_makes);
--      treemap_populations() counts mapped_makes / mapped_sales over marques and adds unresolved_make_* keys, so the
--      caption's population still reconciles. No view is redefined (mv_treemap_outcomes has 8 dependents).
--
-- Non-vehicle lots (class 4) are not reclassified here: listing_kind rules apply only at INSERT
-- (trg_zz_apply_listing_kind_rules), and the capability map routes non-vehicle lots to assets/record_asset_lots.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

-- 2. Fence the make-text filter before the model regex.
CREATE OR REPLACE FUNCTION public.canonical_make_model_rule_match(p_make text, p_model text, p_year integer)
 RETURNS TABLE(rule_id bigint, canonical_make_id uuid)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- make_rule_fence_v1_20261203: filter on make text first (OFFSET 0 keeps the planner from running every rule's regex)
  SELECT r.id, r.canonical_make_id
    FROM (SELECT r0.* FROM public.canonical_make_model_rules r0 WHERE lower(r0.make_text) = lower(btrim(p_make)) OFFSET 0) r
   WHERE btrim(coalesce(p_model,'')) ~* r.model_pattern
     AND (r.year_min IS NULL OR p_year IS NULL OR p_year >= r.year_min) AND (r.year_max IS NULL OR p_year IS NULL OR p_year <= r.year_max)
   ORDER BY r.id LIMIT 1 $function$;

-- 3. The id-list form of the writer.
CREATE OR REPLACE FUNCTION public.resync_vehicle_canonical_make(p_ids uuid[], p_apply boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_writer CONSTANT text := 'resync_vehicle_canonical_make';
  v_timeout_ms bigint := (SELECT setting::bigint FROM pg_settings WHERE name = 'statement_timeout');
  v_changed integer := 0;
  v_result jsonb;
BEGIN
  IF v_timeout_ms < 1 OR v_timeout_ms > 10000 THEN
    RAISE EXCEPTION '%: caller must set statement_timeout between 1 ms and 10 s (now % ms)', c_writer, v_timeout_ms;
  END IF;
  IF cardinality(p_ids) > 1000 THEN
    RAISE EXCEPTION '%: at most 1000 ids per call', c_writer;
  END IF;
  PERFORM set_config('lock_timeout', '3s', true);

  CREATE TEMP TABLE IF NOT EXISTS pg_temp.make_resync_ids (vehicle_id uuid, make text, was uuid, resolved uuid) ON COMMIT DROP;
  TRUNCATE pg_temp.make_resync_ids;
  -- Same order as auto_classify_vehicle and the range form: model rules, era rules, name/alias, unique spelling key,
  -- make_alias_ref. The name and key maps are built once here instead of per row.
  INSERT INTO pg_temp.make_resync_ids
  WITH names AS MATERIALIZED (
    SELECT n, (array_agg(id ORDER BY rk, id))[1] AS id FROM (
      SELECT lower(cm.display_name) n, cm.id, 0 rk FROM public.canonical_makes cm
      UNION ALL SELECT lower(cm.canonical_name), cm.id, 1 FROM public.canonical_makes cm
      UNION ALL SELECT lower(a), cm.id, 2 FROM public.canonical_makes cm, unnest(cm.aliases) a) x
    WHERE n IS NOT NULL GROUP BY n
  ), keys AS MATERIALIZED (
    SELECT k, CASE WHEN count(DISTINCT id) = 1 THEN min(id::text)::uuid END AS id FROM (
      SELECT public.make_match_key(x) k, cm.id FROM public.canonical_makes cm,
             unnest(ARRAY[cm.display_name, cm.canonical_name] || coalesce(cm.aliases, '{}'::text[])) x) y
    WHERE k IS NOT NULL GROUP BY k
  ), v AS MATERIALIZED (
    SELECT v.id, v.make, v.model, v.year, v.canonical_make_id, lower(btrim(v.make)) lm, public.make_match_key(v.make) mk
      FROM public.vehicles v
     WHERE v.id = ANY (p_ids) AND nullif(btrim(v.make), '') IS NOT NULL
  )
  SELECT v.id, v.make, v.canonical_make_id,
         CASE WHEN mr.hit THEN mr.cmid WHEN er.hit THEN er.cmid
              ELSE coalesce(nm.id, ky.id, public.canonical_make_id_by_alias(v.make)) END
    FROM v
    LEFT JOIN LATERAL (SELECT true hit, m.canonical_make_id cmid FROM public.canonical_make_model_rule_match(v.make, v.model, v.year) m) mr ON true
    LEFT JOIN LATERAL (SELECT true hit, er0.canonical_make_id cmid FROM public.canonical_make_era_rules er0
       WHERE lower(er0.make_text) = v.lm AND v.year IS NOT NULL
         AND (er0.year_min IS NULL OR v.year >= er0.year_min) AND (er0.year_max IS NULL OR v.year <= er0.year_max)
       ORDER BY er0.id LIMIT 1) er ON true
    LEFT JOIN names nm ON nm.n = v.lm
    LEFT JOIN keys ky ON ky.k = v.mk;

  SELECT jsonb_build_object(
    'ids', cardinality(p_ids), 'apply', p_apply, 'read', count(*),
    'null_but_resolves', count(*) FILTER (WHERE was IS NULL AND resolved IS NOT NULL),
    'other_make', count(*) FILTER (WHERE was IS NOT NULL AND resolved IS NOT NULL AND was <> resolved),
    'set_but_unresolved', count(*) FILTER (WHERE was IS NOT NULL AND resolved IS NULL),
    'samples', coalesce((SELECT jsonb_agg(jsonb_build_object('vehicle_id', vehicle_id, 'make', make, 'was', was, 'resolved', resolved))
                         FROM (SELECT * FROM pg_temp.make_resync_ids WHERE resolved IS NOT NULL AND was IS DISTINCT FROM resolved
                               ORDER BY vehicle_id LIMIT 5) s), '[]'::jsonb))
  INTO v_result FROM pg_temp.make_resync_ids;

  IF p_apply THEN
    PERFORM set_config('app.writer', c_writer, true);
    WITH upd AS (
      UPDATE public.vehicles v SET canonical_make_id = m.resolved
        FROM pg_temp.make_resync_ids m
       WHERE v.id = m.vehicle_id AND m.resolved IS NOT NULL AND m.was IS DISTINCT FROM m.resolved
         AND v.canonical_make_id IS NOT DISTINCT FROM m.was AND v.make IS NOT DISTINCT FROM m.make
      RETURNING v.id, m.was, m.resolved, m.make
    )
    INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
    SELECT 'vehicles', u.id, jsonb_build_object('field', 'canonical_make_id', 'value', u.was, 'replacement', u.resolved, 'make', u.make),
           c_writer, jsonb_build_object('rule', 'auto_classify_vehicle make resolution (model rule, era rule, display_name, canonical_name, alias, spelling key, make_alias_ref)'),
           'canonical_make_id re-resolved from the vehicle''s make text'
    FROM upd u;
    GET DIAGNOSTICS v_changed = ROW_COUNT;
  END IF;

  RETURN v_result || jsonb_build_object('changed', v_changed);
END;
$function$;
REVOKE ALL ON FUNCTION public.resync_vehicle_canonical_make(uuid[], boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resync_vehicle_canonical_make(uuid[], boolean) TO service_role;

-- 4. The sweep: unresolved rows by id, n per call, wrapping to a new pass at the end.
INSERT INTO public.listing_place_writer_cursors (writer) VALUES ('resync_vehicle_canonical_make') ON CONFLICT (writer) DO NOTHING;
COMMENT ON TABLE public.listing_place_writer_cursors IS
'Cursor of each paged writer: the listing place writers (land_marketplace_listing_places, land_classiccars_url_places, land_dealer_page_places) and resync_vehicle_canonical_make_tick (vehicles with no canonical make): the last source row id read, the pass, and the last run''s counts (rows read, rows written).';

CREATE OR REPLACE FUNCTION public.resync_vehicle_canonical_make_tick(p_n integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_writer CONSTANT text := 'resync_vehicle_canonical_make';
  v_after uuid;
  v_pass integer;
  v_ids uuid[];
  v_r jsonb;
BEGIN
  IF p_n IS NULL OR p_n < 1 OR p_n > 1000 THEN
    RAISE EXCEPTION 'resync_vehicle_canonical_make_tick: n between 1 and 1000';
  END IF;
  SELECT after_id, pass INTO v_after, v_pass FROM public.listing_place_writer_cursors WHERE writer = c_writer FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO public.listing_place_writer_cursors (writer) VALUES (c_writer) RETURNING after_id, pass INTO v_after, v_pass;
  END IF;

  SELECT array_agg(s.id ORDER BY s.id) INTO v_ids FROM (
    SELECT v.id FROM public.vehicles v
     WHERE v.canonical_make_id IS NULL AND v.deleted_at IS NULL AND nullif(btrim(v.make), '') IS NOT NULL
       AND (v_after IS NULL OR v.id > v_after)
     ORDER BY v.id LIMIT p_n) s;

  IF v_ids IS NULL THEN
    UPDATE public.listing_place_writer_cursors SET after_id = NULL, pass = pass + 1, last_seen = 0, last_rows = 0, updated_at = now()
     WHERE writer = c_writer;
    RETURN jsonb_build_object('wrapped', true, 'pass', v_pass + 1);
  END IF;

  v_r := public.resync_vehicle_canonical_make(v_ids, true);
  UPDATE public.listing_place_writer_cursors
     SET after_id = v_ids[cardinality(v_ids)], last_seen = (v_r->>'read')::integer, last_rows = (v_r->>'changed')::integer, updated_at = now()
   WHERE writer = c_writer;
  RETURN (v_r - 'samples') || jsonb_build_object('pass', v_pass, 'after_id', v_ids[cardinality(v_ids)]);
END;
$function$;
REVOKE ALL ON FUNCTION public.resync_vehicle_canonical_make_tick(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resync_vehicle_canonical_make_tick(integer) TO service_role;

-- 5. Readers: marques only; the rest is counted on the refresh receipt.
CREATE OR REPLACE FUNCTION public.treemap_by_brand()
 RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, min_price bigint, max_price bigint, sold_count bigint, auction_count bigint, avg_bids integer, avg_watchers integer)
 LANGUAGE sql
 STABLE
AS $function$
  -- treemap_make_resolve_v1_20261203: a tile is a marque (a canonical_makes display name); unresolved make strings are
  -- counted on treemap_refreshes.populations (unresolved_make_*), not drawn.
  SELECT b.name, b.count, b.value, b.median_price, b.min_price, b.max_price, b.sold_count, b.auction_count, b.avg_bids, b.avg_watchers
  FROM public.mv_treemap_sale_brands b
  WHERE EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = b.name)
  ORDER BY b.value DESC, b.name;
$function$;

CREATE OR REPLACE FUNCTION public.treemap_brand_market()
 RETURNS TABLE(name text, sold bigint, sold_any bigint, offered bigint, usd bigint, p10 bigint, p50 bigint, p90 bigint, year_p50 integer, dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint, usd_prior_12m bigint, as_of timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH bat AS (
    SELECT brand, sum(bat_dated)::bigint AS dated, sum(bat_sold_12m)::bigint AS sold_12m,
           sum(bat_sold_prior_12m)::bigint AS sold_prior_12m, sum(bat_usd_12m)::bigint AS usd_12m,
           sum(bat_usd_prior_12m)::bigint AS usd_prior_12m
    FROM public.mv_family_market
    GROUP BY brand
  )
  SELECT m.name, m.sold, m.sold_any, m.offered, m.usd, m.p10, m.p50, m.p90, m.year_p50,
         coalesce(b.dated, 0)::bigint, b.sold_12m, b.sold_prior_12m, b.usd_12m, b.usd_prior_12m, m.as_of
  FROM public.mv_brand_market m
  LEFT JOIN bat b ON b.brand = m.name
  -- treemap_make_resolve_v1_20261203: marques only, as treemap_by_brand()
  WHERE EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = m.name)
  ORDER BY m.usd DESC NULLS LAST, m.name;
$function$;

CREATE OR REPLACE FUNCTION public.treemap_populations()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'measure', 'confirmed_sale_v1',
    'public_records', (SELECT count(*) FROM public.vehicles v
                        WHERE v.is_public IS TRUE AND v.deleted_at IS NULL
                          AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'),
    'known_outcomes', (SELECT count(*) FROM public.mv_treemap_outcomes),
    'confirmed_sales', (SELECT count(*) FROM public.mv_treemap_outcomes WHERE outcome = 'sold'),
    'confirmed_sales_with_amount', (SELECT count(*) FROM public.mv_treemap_outcomes WHERE sold_amount > 0),
    -- treemap_make_resolve_v1_20261203: mapped = marques drawn by treemap_by_brand(); unresolved = priced sales whose
    -- make text resolves to no marque (any count), and the tiles they would have drawn at the make floor.
    'mapped_makes', (SELECT count(*) FROM public.mv_treemap_sale_brands b
                      WHERE EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = b.name)),
    'mapped_sales', (SELECT COALESCE(sum(b.count), 0) FROM public.mv_treemap_sale_brands b
                      WHERE EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = b.name)),
    'unresolved_make_tiles', (SELECT count(*) FROM public.mv_treemap_sale_brands b
                               WHERE NOT EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = b.name)),
    'unresolved_make_strings', (SELECT count(DISTINCT o.brand_name) FROM public.mv_treemap_outcomes o
                                 WHERE o.sold_amount > 0 AND NOT EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = o.brand_name)),
    'unresolved_make_sales', (SELECT count(*) FROM public.mv_treemap_outcomes o
                               WHERE o.sold_amount > 0 AND NOT EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = o.brand_name)),
    'unresolved_make_usd', (SELECT COALESCE(sum(o.sold_amount), 0)::bigint FROM public.mv_treemap_outcomes o
                             WHERE o.sold_amount > 0 AND NOT EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = o.brand_name)),
    'make_floor', 5,
    'median_floor', 5,
    'measured_houses', to_jsonb(public.market_measured_houses()),
    'by_house', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                          'house', h.house,
                          'sales', h.confirmed_sold,
                          'amount', h.confirmed_usd,
                          'dated', h.dated_sold,
                          'sold_12m', h.sold_12m,
                          'sold_prior_12m', h.sold_prior_12m,
                          'qualified_measured', h.qualified_measured
                        ) ORDER BY h.confirmed_sold DESC, h.house NULLS LAST), '[]'::jsonb)
                 FROM public.v_market_house_coverage h));
$function$;

-- 1. Rule rows.
INSERT INTO public.canonical_makes (canonical_name, display_name, aliases, make_ref_key, make_ref_pool_key, make_ref_relation)
SELECT v.cn, v.dn, v.al, v.k, v.k, 'self' FROM (VALUES
  ('ATC', 'ATC', ARRAY[]::text[], 'atc'),
  ('ACADIAN', 'Acadian', ARRAY[]::text[], 'acadian'),
  ('ACE', 'Ace', ARRAY[]::text[], 'ace'),
  ('ADLER', 'Adler', ARRAY[]::text[], 'adler'),
  ('AEROVAULT', 'Aerovault', ARRAY[]::text[], 'aerovault'),
  ('ALLDAYS & ONIONS', 'Alldays & Onions', ARRAY[]::text[], 'alldays-onions'),
  ('AMERICAN AUSTIN', 'American Austin', ARRAY[]::text[], 'american-austin'),
  ('AMERICAN BANTAM', 'American Bantam', ARRAY[]::text[], 'american-bantam'),
  ('APOLLO', 'Apollo', ARRAY[]::text[], 'apollo'),
  ('ARCIMOTO', 'Arcimoto', ARRAY[]::text[], 'arcimoto'),
  ('ARNOLT-BRISTOL', 'Arnolt-Bristol', ARRAY[]::text[], 'arnolt-bristol'),
  ('ASTER', 'Aster', ARRAY[]::text[], 'aster'),
  ('AUTO UNION', 'Auto Union', ARRAY[]::text[], 'auto-union'),
  ('AVIONS VOISIN', 'Avions Voisin', ARRAY[]::text[], 'avions-voisin'),
  ('BAC', 'BAC', ARRAY[]::text[], 'bac'),
  ('BMC', 'BMC', ARRAY[]::text[], 'bmc'),
  ('BMY', 'BMY', ARRAY[]::text[], 'bmy'),
  ('BAKER ELECTRIC', 'Baker Electric', ARRAY[]::text[], 'baker-electric'),
  ('BEAN', 'Bean', ARRAY[]::text[], 'bean'),
  ('BEARDMORE', 'Beardmore', ARRAY[]::text[], 'beardmore'),
  ('BECK', 'Beck', ARRAY[]::text[], 'beck'),
  ('BERLIET', 'Berliet', ARRAY[]::text[], 'berliet'),
  ('BERTONE', 'Bertone', ARRAY[]::text[], 'bertone'),
  ('BIANCHI', 'Bianchi', ARRAY[]::text[], 'bianchi'),
  ('BIG DOG', 'Big Dog', ARRAY[]::text[], 'big-dog'),
  ('BIRKIN', 'Birkin', ARRAY[]::text[], 'birkin'),
  ('BITTER', 'Bitter', ARRAY[]::text[], 'bitter'),
  ('BOCAR', 'Bocar', ARRAY[]::text[], 'bocar'),
  ('BOURGET', 'Bourget', ARRAY[]::text[], 'bourget'),
  ('BRADLEY', 'Bradley', ARRAY[]::text[], 'bradley'),
  ('BRIAN JAMES', 'Brian James', ARRAY[]::text[], 'brian-james'),
  ('BROCKHOUSE', 'Brockhouse', ARRAY[]::text[], 'brockhouse'),
  ('BROUGH SUPERIOR', 'Brough Superior', ARRAY[]::text[], 'brough-superior'),
  ('CAGIVA', 'Cagiva', ARRAY[]::text[], 'cagiva'),
  ('CALLAWAY', 'Callaway', ARRAY[]::text[], 'callaway'),
  ('CAN-AM', 'Can-Am', ARRAY[]::text[], 'can-am'),
  ('CARTER BROTHERS', 'Carter Brothers', ARRAY[]::text[], 'carter-brothers'),
  ('CHALMERS', 'Chalmers', ARRAY[]::text[], 'chalmers'),
  ('CHEETAH', 'Cheetah', ARRAY[]::text[], 'cheetah'),
  ('CLASSIC MOTOR CARRIAGES', 'Classic Motor Carriages', ARRAY[]::text[], 'classic-motor-carriages'),
  ('CLASSIC ROADSTERS', 'Classic Roadsters', ARRAY[]::text[], 'classic-roadsters'),
  ('CLENET', 'Clenet', ARRAY[]::text[], 'clenet'),
  ('CONFEDERATE', 'Confederate', ARRAY[]::text[], 'confederate'),
  ('CORBIN', 'Corbin', ARRAY[]::text[], 'corbin'),
  ('COVERED WAGON', 'Covered Wagon', ARRAY[]::text[], 'covered-wagon'),
  ('CRUISE CAR', 'Cruise Car', ARRAY[]::text[], 'cruise-car'),
  ('CURTISS', 'Curtiss', ARRAY[]::text[], 'curtiss'),
  ('CYCLEMASTER', 'Cyclemaster', ARRAY[]::text[], 'cyclemaster'),
  ('CZINGER', 'Czinger', ARRAY[]::text[], 'czinger'),
  ('DOT', 'DOT', ARRAY[]::text[], 'dot'),
  ('DARRACQ', 'Darracq', ARRAY[]::text[], 'darracq'),
  ('DELAUNAY-BELLEVILLE', 'Delaunay-Belleville', ARRAY[]::text[], 'delaunay-belleville'),
  ('DENNIS', 'Dennis', ARRAY[]::text[], 'dennis'),
  ('DETROIT ELECTRIC', 'Detroit Electric', ARRAY[]::text[], 'detroit-electric'),
  ('DNEPR', 'Dnepr', ARRAY[]::text[], 'dnepr'),
  ('DOBLE', 'Doble', ARRAY[]::text[], 'doble'),
  ('DOUGLAS', 'Douglas', ARRAY[]::text[], 'douglas'),
  ('E-ONE', 'E-One', ARRAY[]::text[], 'e-one'),
  ('ERA', 'ERA', ARRAY[]::text[], 'era'),
  ('EMBLEM', 'Emblem', ARRAY[]::text[], 'emblem'),
  ('EVERETT-MORRISON', 'Everett-Morrison', ARRAY[]::text[], 'everett-morrison'),
  ('FMC', 'FMC', ARRAY[]::text[], 'fmc'),
  ('FALCON MOTORSPORTS', 'Falcon Motorsports', ARRAY[]::text[], 'falcon-motorsports'),
  ('FARGO', 'Fargo', ARRAY[]::text[], 'fargo'),
  ('FEATHERLITE', 'Featherlite', ARRAY[]::text[], 'featherlite'),
  ('FERGUSON', 'Ferguson', ARRAY[]::text[], 'ferguson'),
  ('FISKER', 'Fisker', ARRAY[]::text[], 'fisker'),
  ('FLANDERS', 'Flanders', ARRAY[]::text[], 'flanders'),
  ('FLYING MERKEL', 'Flying Merkel', ARRAY[]::text[], 'flying-merkel'),
  ('FORCE INDIA', 'Force India', ARRAY['Force-India-Mercedes']::text[], 'force-india'),
  ('FRANCIS-BARNETT', 'Francis-Barnett', ARRAY[]::text[], 'francis-barnett'),
  ('FRUEHAUF', 'Fruehauf', ARRAY[]::text[], 'fruehauf'),
  ('FUJI', 'Fuji', ARRAY[]::text[], 'fuji'),
  ('GAZ', 'GAZ', ARRAY[]::text[], 'gaz'),
  ('GEM', 'GEM', ARRAY[]::text[], 'gem'),
  ('GAR WOOD', 'Gar Wood', ARRAY[]::text[], 'gar-wood'),
  ('GENERAL MOTORS', 'General Motors', ARRAY[]::text[], 'general-motors'),
  ('GEORGES RICHARD', 'Georges Richard', ARRAY[]::text[], 'georges-richard'),
  ('GINETTA', 'Ginetta', ARRAY[]::text[], 'ginetta'),
  ('GRIFFITH', 'Griffith', ARRAY[]::text[], 'griffith'),
  ('GRINNALL', 'Grinnall', ARRAY[]::text[], 'grinnall'),
  ('HMV', 'HMV', ARRAY[]::text[], 'hmv'),
  ('HANOMAG', 'Hanomag', ARRAY[]::text[], 'hanomag'),
  ('IMME', 'Imme', ARRAY[]::text[], 'imme'),
  ('JAMES & BROWNE', 'James & Browne', ARRAY[]::text[], 'james-browne'),
  ('JOWETT', 'Jowett', ARRAY[]::text[], 'jowett'),
  ('KARMA', 'Karma', ARRAY[]::text[], 'karma'),
  ('KELLISON', 'Kellison', ARRAY[]::text[], 'kellison'),
  ('KIRKHAM', 'Kirkham', ARRAY[]::text[], 'kirkham'),
  ('KISSEL', 'Kissel', ARRAY[]::text[], 'kissel'),
  ('KNOX', 'Knox', ARRAY[]::text[], 'knox'),
  ('LTI', 'LTI', ARRAY[]::text[], 'lti'),
  ('LAFORZA', 'Laforza', ARRAY[]::text[], 'laforza'),
  ('LANCHESTER', 'Lanchester', ARRAY[]::text[], 'lanchester'),
  ('LEA-FRANCIS', 'Lea-Francis', ARRAY[]::text[], 'lea-francis'),
  ('LIGIER', 'Ligier', ARRAY[]::text[], 'ligier'),
  ('LOCAL MOTORS', 'Local Motors', ARRAY[]::text[], 'local-motors'),
  ('LORRAINE-DIETRICH', 'Lorraine-Dietrich', ARRAY[]::text[], 'lorraine-dietrich'),
  ('MMC', 'MMC', ARRAY[]::text[], 'mmc'),
  ('MTD', 'MTD', ARRAY[]::text[], 'mtd'),
  ('MAHINDRA', 'Mahindra', ARRAY[]::text[], 'mahindra'),
  ('MANTA', 'Manta', ARRAY[]::text[], 'manta'),
  ('MARGAY', 'Margay', ARRAY[]::text[], 'margay'),
  ('MAUCK', 'Mauck', ARRAY[]::text[], 'mauck'),
  ('MAXTON', 'Maxton', ARRAY[]::text[], 'maxton'),
  ('MCCORMICK-DEERING', 'McCormick-Deering', ARRAY[]::text[], 'mccormick-deering'),
  ('MERLYN', 'Merlyn', ARRAY[]::text[], 'merlyn'),
  ('METZ', 'Metz', ARRAY[]::text[], 'metz'),
  ('MILBURN', 'Milburn', ARRAY[]::text[], 'milburn'),
  ('MILLER', 'Miller', ARRAY[]::text[], 'miller'),
  ('MITCHELL', 'Mitchell', ARRAY[]::text[], 'mitchell'),
  ('MITSUOKA', 'Mitsuoka', ARRAY[]::text[], 'mitsuoka'),
  ('MODENA', 'Modena', ARRAY[]::text[], 'modena'),
  ('MONARK', 'Monark', ARRAY[]::text[], 'monark'),
  ('MONTEVERDI', 'Monteverdi', ARRAY[]::text[], 'monteverdi'),
  ('MOSLER', 'Mosler', ARRAY[]::text[], 'mosler'),
  ('MOTO MORINI', 'Moto Morini', ARRAY[]::text[], 'moto-morini'),
  ('MOTO PARILLA', 'Moto Parilla', ARRAY[]::text[], 'moto-parilla'),
  ('MOTOBI', 'Motobi', ARRAY[]::text[], 'motobi'),
  ('MOTOBÉCANE', 'Motobécane', ARRAY['Motobecane']::text[], 'motobecane'),
  ('MOTOPED', 'Motoped', ARRAY[]::text[], 'motoped'),
  ('MUSKIN', 'Muskin', ARRAY[]::text[], 'muskin'),
  ('NAPIER', 'Napier', ARRAY[]::text[], 'napier'),
  ('NER-A-CAR', 'Ner-A-Car', ARRAY[]::text[], 'ner-a-car'),
  ('NEW HUDSON', 'New Hudson', ARRAY[]::text[], 'new-hudson'),
  ('NEW IMPERIAL', 'New Imperial', ARRAY[]::text[], 'new-imperial'),
  ('OAKLAND', 'Oakland', ARRAY[]::text[], 'oakland'),
  ('ORANGE COUNTY CHOPPERS', 'Orange County Choppers', ARRAY[]::text[], 'orange-county-choppers'),
  ('OREION', 'Oreion', ARRAY[]::text[], 'oreion'),
  ('OSHKOSH', 'Oshkosh', ARRAY[]::text[], 'oshkosh'),
  ('OSPREY', 'Osprey', ARRAY[]::text[], 'osprey'),
  ('PANZER', 'Panzer', ARRAY[]::text[], 'panzer'),
  ('PEERLESS', 'Peerless', ARRAY[]::text[], 'peerless'),
  ('PININFARINA', 'Pininfarina', ARRAY[]::text[], 'pininfarina'),
  ('POLESTAR', 'Polestar', ARRAY[]::text[], 'polestar'),
  ('POPE-HARTFORD', 'Pope-Hartford', ARRAY[]::text[], 'pope-hartford'),
  ('PULSE', 'Pulse', ARRAY[]::text[], 'pulse'),
  ('PUMA', 'Puma', ARRAY[]::text[], 'puma'),
  ('QVALE', 'Qvale', ARRAY[]::text[], 'qvale'),
  ('RAILTON', 'Railton', ARRAY[]::text[], 'railton'),
  ('RAUCH & LANG', 'Rauch & Lang', ARRAY[]::text[], 'rauch-lang'),
  ('READING STANDARD', 'Reading Standard', ARRAY[]::text[], 'reading-standard'),
  ('REYNARD', 'Reynard', ARRAY[]::text[], 'reynard'),
  ('REZVANI', 'Rezvani', ARRAY[]::text[], 'rezvani'),
  ('RIDLEY', 'Ridley', ARRAY[]::text[], 'ridley'),
  ('RIMAC', 'Rimac', ARRAY[]::text[], 'rimac'),
  ('ROCHET-SCHNEIDER', 'Rochet-Schneider', ARRAY[]::text[], 'rochet-schneider'),
  ('ROKON', 'Rokon', ARRAY[]::text[], 'rokon'),
  ('ROSSION', 'Rossion', ARRAY[]::text[], 'rossion'),
  ('ROTUS', 'Rotus', ARRAY[]::text[], 'rotus'),
  ('RUDGE', 'Rudge', ARRAY[]::text[], 'rudge'),
  ('RUMI', 'Rumi', ARRAY[]::text[], 'rumi'),
  ('SALMSON', 'Salmson', ARRAY[]::text[], 'salmson'),
  ('SALSBURY', 'Salsbury', ARRAY[]::text[], 'salsbury'),
  ('SAMCO', 'Samco', ARRAY[]::text[], 'samco'),
  ('SBARRO', 'Sbarro', ARRAY[]::text[], 'sbarro'),
  ('SCARAB', 'Scarab', ARRAY[]::text[], 'scarab'),
  ('SCOTT', 'Scott', ARRAY[]::text[], 'scott'),
  ('SHERP', 'Sherp', ARRAY[]::text[], 'sherp'),
  ('STANDARD', 'Standard', ARRAY[]::text[], 'standard'),
  ('STANGUELLINI', 'Stanguellini', ARRAY[]::text[], 'stanguellini'),
  ('STEEN', 'Steen', ARRAY[]::text[], 'steen'),
  ('STEVENS-DURYEA', 'Stevens-Duryea', ARRAY[]::text[], 'stevens-duryea'),
  ('STOHR', 'Stohr', ARRAY[]::text[], 'stohr'),
  ('SUPERLITE', 'Superlite', ARRAY[]::text[], 'superlite'),
  ('SWALLOW DORETTI', 'Swallow Doretti', ARRAY[]::text[], 'swallow-doretti'),
  ('TERROT', 'Terrot', ARRAY[]::text[], 'terrot'),
  ('THINK', 'Think', ARRAY[]::text[], 'think'),
  ('TRABANT', 'Trabant', ARRAY[]::text[], 'trabant'),
  ('TRAILEX', 'Trailex', ARRAY[]::text[], 'trailex'),
  ('TWIN COACH', 'Twin Coach', ARRAY[]::text[], 'twin-coach'),
  ('ULTIMA', 'Ultima', ARRAY[]::text[], 'ultima'),
  ('UNIQUE MOTORCARS', 'Unique Motorcars', ARRAY[]::text[], 'unique-motorcars'),
  ('URAL', 'Ural', ARRAY[]::text[], 'ural'),
  ('VANDEN PLAS', 'Vanden Plas', ARRAY[]::text[], 'vanden-plas'),
  ('VINTAGE SPEEDSTERS', 'Vintage Speedsters', ARRAY[]::text[], 'vintage-speedsters'),
  ('VÉLOSOLEX', 'VéloSoleX', ARRAY['Velosolex']::text[], 'velosolex'),
  ('WANDERER', 'Wanderer', ARRAY[]::text[], 'wanderer'),
  ('WATERCAR', 'WaterCar', ARRAY[]::text[], 'watercar'),
  ('WATSON', 'Watson', ARRAY[]::text[], 'watson'),
  ('WEST COAST CHOPPERS', 'West Coast Choppers', ARRAY[]::text[], 'west-coast-choppers'),
  ('WESTCRAFT', 'Westcraft', ARRAY[]::text[], 'westcraft'),
  ('WESTFIELD', 'Westfield', ARRAY[]::text[], 'westfield'),
  ('WHEEL HORSE', 'Wheel Horse', ARRAY[]::text[], 'wheel-horse'),
  ('WINTON', 'Winton', ARRAY[]::text[], 'winton'),
  ('WOLF', 'Wolf', ARRAY[]::text[], 'wolf'),
  ('WOODILL', 'Woodill', ARRAY[]::text[], 'woodill'),
  ('ZASTAVA', 'Zastava', ARRAY[]::text[], 'zastava'),
  ('ZENOS', 'Zenos', ARRAY[]::text[], 'zenos'),
  ('ZÜNDAPP', 'Zündapp', ARRAY['Zundapp']::text[], 'zundapp'),
  ('ŠKODA', 'Škoda', ARRAY['Skoda']::text[], 'skoda')
) v(cn, dn, al, k)
WHERE NOT EXISTS (SELECT 1 FROM public.canonical_makes c WHERE upper(c.canonical_name) = v.cn OR lower(c.display_name) = lower(v.dn));

INSERT INTO public.canonical_make_citations (canonical_make_id, make_text, claim, source_url, run_id)
SELECT c.id, v.mt, v.claim, v.url, 'treemap_make_resolve_v1_20261203' FROM (VALUES
  ('ATC', 'Atc', 'make text Atc names the marque ATC in the listing title', 'https://barrett-jackson.com/2026-scottsdale/docket/vehicle/2017-atc-stacker-st405-custom-car-trailer-295227'),
  ('ACADIAN', 'Acadian', 'make text Acadian names the marque Acadian in the listing title', 'https://barrett-jackson.com/reno-2015/docket/vehicle/1966-acadian-canso-custom-185612'),
  ('ACE', 'Ace', 'make text Ace names the marque Ace in the listing title', 'https://www.mecum.com/lots/545795/1922-ace-sporting-solo/'),
  ('ADLER', 'Adler', 'make text Adler names the marque Adler in the listing title', 'https://www.bonhams.com/auction/16246/lot/537/1910-adler-12hp-four-seat-tourer-chassis-no-2908-engine-no-2911k'),
  ('AEROVAULT', 'Aerovault', 'make text Aerovault names the marque Aerovault in the listing title', 'https://bringatrailer.com/listing/2023-aerovault-trailer'),
  ('ALLDAYS & ONIONS', 'Alldays', 'make text Alldays names the marque Alldays & Onions in the listing title', 'https://www.bonhams.com/auction/20930/lot/402/1908-alldays-and-onions-1012hp-four-seater-swing-seat-tonneau-chassis-no-2754-engine-no-3294'),
  ('AMERICAN AUSTIN', 'American Austin', 'make text American Austin names the marque American Austin in the listing title', 'https://www.bonhams.com/auction/26811/lot/466/19331934-american-austin-woodie-station-wagon-chassis-no-2752593'),
  ('AMERICAN BANTAM', 'American Bantam', 'make text American Bantam names the marque American Bantam in the listing title', 'https://goodingco.com/lot/1938-american-bantam-roadster'),
  ('APOLLO', 'Apollo', 'make text Apollo names the marque Apollo in the listing title', 'https://www.broadarrowauctions.com/vehicles/am25_r024/1964-apollo-5000-gt-intermeccanica-coupe'),
  ('ARCIMOTO', 'Arcimoto', 'make text Arcimoto names the marque Arcimoto in the listing title', 'https://carsandbids.com/auctions/r4ZQNedA/2023-arcimoto-fuv'),
  ('ARNOLT-BRISTOL', 'Arnolt-Bristol', 'make text Arnolt-Bristol names the marque Arnolt-Bristol in the listing title', 'https://www.bonhams.com/auction/24956/lot/24/1954-arnolt-bristol-roadster-chassis-no-404x3033'),
  ('ASTER', 'Aster', 'make text Aster names the marque Aster in the listing title', 'https://www.bonhams.com/auction/15348/lot/608/1904-aster-1620hp-four-cylinder-five-seat-rear-entrance-tonneau-chassis-no-9589-engine-no-type-43js-9589'),
  ('AUTO UNION', 'Auto', 'make text Auto names the marque Auto Union in the listing title', 'https://www.barrett-jackson.com/scottsdale-1999/docket/vehicle/1936-auto-union-wanderer-roadster-16747'),
  ('AVIONS VOISIN', 'Avions Voisin', 'make text Avions Voisin names the marque Avions Voisin in the listing title', 'https://rmsothebys.com/auctions/mo26/lots/s0010-1934-avions-voisin-c2324-roadster-by-saliot'),
  ('BAC', 'Bac', 'make text Bac names the marque BAC in the listing title', 'https://bringatrailer.com/listing/2023-bac-mono-r/'),
  ('BMC', 'Bmc', 'make text Bmc names the marque BMC in the listing title', 'https://www.bonhams.com/auction/21907/lot/306/the-factory-prototype-bmc-competitions-department1959-bmc-5-ton-race-transporter-chassis-no-5kcfecde-389926-engine-no-51jdccasd-4376'),
  ('BMY', 'Bmy', 'make text Bmy names the marque BMY in the listing title', 'https://www.mecum.com/lots/1174874/1991-bmy-m931a2-military-truck/'),
  ('BAKER ELECTRIC', 'Baker', 'make text Baker names the marque Baker Electric in the listing title', 'https://rmsothebys.com/auctions/az26/lots/r0106-1912-baker-electric-model-v-special-extension-coupe/'),
  ('BEAN', 'Bean', 'make text Bean names the marque Bean in the listing title', 'https://www.bonhams.com/auction/21749/lot/174/1929-bean-14hp-14-seat-omnibus-30cwt-chassis-no-175311w-engine-no-21888'),
  ('BEARDMORE', 'Beardmore', 'make text Beardmore names the marque Beardmore in the listing title', 'https://mecum.com/lots/485682/1955-beardmore-taxi'),
  ('BECK', 'Beck', 'make text Beck names the marque Beck in the listing title', 'https://pcarmarket.com/auction/1964-beck-gts'),
  ('BERLIET', 'Berliet', 'make text Berliet names the marque Berliet in the listing title', 'https://www.bonhams.com/auction/17260/lot/416/1906-berliet-40hp-63-litre-open-drive-limousine-chassis-no-582-engine-no-627'),
  ('BERTONE', 'Bertone', 'make text Bertone names the marque Bertone in the listing title', 'https://bringatrailer.com/listing/1988-bertone-x1-9'),
  ('BIANCHI', 'Bianchi', 'make text Bianchi names the marque Bianchi in the listing title', 'https://www.mecum.com/lots/1101400/1937-bianchi-500m/'),
  ('BIG DOG', 'Big Dog', 'make text Big Dog names the marque Big Dog in the listing title', 'https://www.mecum.com/lots/LV23-536084/2009-big-dog-wolf/'),
  ('BIRKIN', 'Birkin', 'make text Birkin names the marque Birkin in the listing title', 'https://bringatrailer.com/listing/2009-birkin-s3'),
  ('BITTER', 'Bitter', 'make text Bitter names the marque Bitter in the listing title', 'https://bringatrailer.com/listing/1985-bitter-sc-2/'),
  ('BOCAR', 'Bocar', 'make text Bocar names the marque Bocar in the listing title', 'https://bringatrailer.com/listing/1959-bocar-xp-7r/'),
  ('BOURGET', 'Bourget', 'make text Bourget names the marque Bourget in the listing title', 'https://barrett-jackson.com/las-vegas-2008/docket/vehicle/2004-bourget-custom-chopper-66658'),
  ('BRADLEY', 'Bradley', 'make text Bradley names the marque Bradley in the listing title', 'https://barrett-jackson.com/las-vegas-2014/docket/vehicle/1971-bradley-gt-gullwing-coupe-177087'),
  ('BRIAN JAMES', 'Brian James', 'make text Brian James names the marque Brian James in the listing title', 'https://www.bonhams.com/auction/28307/lot/552/c2001-brian-james-rs5-race-shuttle-transporter-trailer-chassis-no-bjt-rs-5-01-9391'),
  ('BROCKHOUSE', 'Brockhouse', 'make text Brockhouse names the marque Brockhouse in the listing title', 'https://www.mecum.com/lots/1155063/1948-brockhouse-corgi/'),
  ('BROUGH SUPERIOR', 'Brough Superior', 'make text Brough Superior names the marque Brough Superior in the listing title', 'https://bonhams.com/auction/21904/lot/14/1929-brough-superior-986cc-ss100-alpine-grand-sports-frame-no-s987-engine-no-jtoc-21326t'),
  ('CAGIVA', 'Cagiva', 'make text Cagiva names the marque Cagiva in the listing title', 'https://bringatrailer.com/listing/1988-cagiva-tamanaco'),
  ('CALLAWAY', 'Callaway', 'make text Callaway names the marque Callaway in the listing title', 'https://barrett-jackson.com/scottsdale-2004/docket/vehicle/1997-callaway-c7r-gt1-endurance-race-car-20344'),
  ('CAN-AM', 'Can-Am', 'make text Can-Am names the marque Can-Am in the listing title', 'https://barrett-jackson.com/scottsdale-2024/docket/vehicle/2022-can-am-maverick-x3-xrs-custom-atv-272349'),
  ('CARTER BROTHERS', 'Carter', 'make text Carter names the marque Carter Brothers in the listing title', 'https://bringatrailer.com/listing/1995-carter-brothers-grave-digger'),
  ('CHALMERS', 'Chalmers', 'make text Chalmers names the marque Chalmers in the listing title', 'https://goodingco.com/lot/1917-chalmers-record-speedster'),
  ('CHEETAH', 'Cheetah', 'make text Cheetah names the marque Cheetah in the listing title', 'https://bringatrailer.com/listing/1966-cheetah-coupe'),
  ('CLASSIC MOTOR CARRIAGES', 'Classic Motor Carriages', 'make text Classic Motor Carriages names the marque Classic Motor Carriages in the listing title', 'https://www.mecum.com/lots/1166862/1967-classic-motor-carriages-shelby-cobra-replica-roadster/'),
  ('CLASSIC ROADSTERS', 'Classic Roadsters', 'make text Classic Roadsters names the marque Classic Roadsters in the listing title', 'https://barrett-jackson.com/scottsdale-2025/docket/vehicle/1966-classic-roadster-427-roadster-re-creation-281129'),
  ('CLENET', 'Clenet', 'make text Clenet names the marque Clenet in the listing title', 'https://bringatrailer.com/listing/1979-clenet-roadster/'),
  ('CONFEDERATE', 'Confederate', 'make text Confederate names the marque Confederate in the listing title', 'https://bringatrailer.com/listing/2015-confederate-x132-hellcat-speedster/'),
  ('CORBIN', 'Corbin', 'make text Corbin names the marque Corbin in the listing title', 'https://bringatrailer.com/listing/2000-corbin-sparrow-5/'),
  ('COVERED WAGON', 'Covered Wagon', 'make text Covered Wagon names the marque Covered Wagon in the listing title', 'https://www.bonhams.com/auction/22793/lot/264/1934-covered-wagon-camping-trailer-chassis-no-1511'),
  ('CRUISE CAR', 'Cruise Car', 'make text Cruise Car names the marque Cruise Car in the listing title', 'https://carsandbids.com/auctions/rbgxENel/2022-cruise-car-emoke'),
  ('CURTISS', 'Curtiss', 'make text Curtiss names the marque Curtiss in the listing title', 'https://www.mecum.com/lots/1088813/1906-curtiss-twin/'),
  ('CYCLEMASTER', 'Cyclemaster', 'make text Cyclemaster names the marque Cyclemaster in the listing title', 'https://www.bonhams.com/auction/12166/lot/350/1951-cyclemaster-25cc-in-dawes-ladies-bicycle-chassis-no-9099xu-engine-no-a36791'),
  ('CZINGER', 'Czinger', 'make text Czinger names the marque Czinger in the listing title', 'https://rmsothebys.com/auctions/mo26/lots/r0044-2025-czinger-21c/'),
  ('DOT', 'Dot', 'make text Dot names the marque DOT in the listing title', 'https://www.mecum.com/lots/LV23-535333/1964-dot-demon-trials/'),
  ('DARRACQ', 'Darracq', 'make text Darracq names the marque Darracq in the listing title', 'https://www.bonhams.com/auction/24879/lot/311/ex-1903-paris-madrid-tour-current-regent-street-motor-show-concours-champion1903-darracq-24hp-model-jj-rear-entrance-tonneau-chassis-no-4294'),
  ('DELAUNAY-BELLEVILLE', 'Delaunay-Belleville', 'make text Delaunay-Belleville names the marque Delaunay-Belleville in the listing title', 'https://www.bonhams.com/auction/23425/lot/10/1913-delaunay-belleville-type-o6-4550-double-pare-brise'),
  ('DENNIS', 'Dennis', 'make text Dennis names the marque Dennis in the listing title', 'https://www.bonhams.com/auction/22201/lot/1212/1914-dennis-fire-engine-chassis-no-1240-engine-no-7188'),
  ('DETROIT ELECTRIC', 'Detroit Electric', 'make text Detroit Electric names the marque Detroit Electric in the listing title', 'https://www.bonhams.com/auction/29263/lot/150/1922-detroit-electric-model-97b-brougham-chassis-no-11350'),
  ('DNEPR', 'Dnepr', 'make text Dnepr names the marque Dnepr in the listing title', 'https://www.mecum.com/lots/1164406/1990-dnepr-mt-11-with-military-sidecar/'),
  ('DOBLE', 'Doble', 'make text Doble names the marque Doble in the listing title', 'https://www.goodingco.com/lot/1924-doble-roadster'),
  ('DOUGLAS', 'Douglas', 'make text Douglas names the marque Douglas in the listing title', 'https://www.mecum.com/lots/LV23-540479/1932-douglas-greyhound/'),
  ('E-ONE', 'E-One', 'make text E-One names the marque E-One in the listing title', 'https://bringatrailer.com/listing/1992-e-one-titan-arff-4x4-fire-truck/'),
  ('ERA', 'Era', 'make text Era names the marque ERA in the listing title', 'https://bringatrailer.com/listing/1966-era-cobra-replica/'),
  ('EMBLEM', 'Emblem', 'make text Emblem names the marque Emblem in the listing title', 'https://www.mecum.com/lots/1133384/1913-emblem-v-twin/'),
  ('EVERETT-MORRISON', 'Everett', 'make text Everett names the marque Everett-Morrison in the listing title', 'https://www.barrett-jackson.com/scottsdale-2024/docket/vehicle/1965-everett-morrison-gen-iv-roadster-273949'),
  ('FMC', 'Fmc', 'make text Fmc names the marque FMC in the listing title', 'https://bringatrailer.com/listing/1976-fmc-2900r/'),
  ('FALCON MOTORSPORTS', 'Falcon', 'make text Falcon names the marque Falcon Motorsports in the listing title', 'https://bringatrailer.com/listing/2014-falcon-f7-3'),
  ('FARGO', 'Fargo', 'make text Fargo names the marque Fargo in the listing title', 'https://barrett-jackson.com/scottsdale-2024/docket/vehicle/1969-fargo-w300-custom-pickup-273235'),
  ('FEATHERLITE', 'Featherlite', 'make text Featherlite names the marque Featherlite in the listing title', 'https://www.mecum.com/lots/1166669/2003-featherlite-vantare-h3-45-prevost/'),
  ('FERGUSON', 'Ferguson', 'make text Ferguson names the marque Ferguson in the listing title', 'https://bringatrailer.com/listing/1935-ferguson-special/'),
  ('FISKER', 'Fisker', 'make text Fisker names the marque Fisker in the listing title', 'https://bringatrailer.com/listing/2006-fisker-latigo/'),
  ('FLANDERS', 'Flanders', 'make text Flanders names the marque Flanders in the listing title', 'https://goodingco.com/lot/1914-flanders-67-cubic-inch-7-9-hp-twin'),
  ('FLYING MERKEL', 'Flying Merkel', 'make text Flying Merkel names the marque Flying Merkel in the listing title', 'https://www.goodingco.com/lot/1911-flying-merkel-model-50-cubic-inch-twin'),
  ('FORCE INDIA', 'Force-India-Mercedes', 'make text Force-India-Mercedes names the marque Force India in the listing title', 'https://www.bonhams.com/auction/30543/lot/116/2017-force-india-mercedes-vjm10-formula-1-racing-single-seater-chassis-no-vjm10-03'),
  ('FRANCIS-BARNETT', 'Francis-Barnett', 'make text Francis-Barnett names the marque Francis-Barnett in the listing title', 'https://www.mecum.com/lots/1128980/1953-francis-barnett-falcon-62/'),
  ('FRUEHAUF', 'Fruehauf', 'make text Fruehauf names the marque Fruehauf in the listing title', 'https://mecum.com/lots/561292/1955-fruehauf-trailer'),
  ('FUJI', 'Fuji', 'make text Fuji names the marque Fuji in the listing title', 'https://bringatrailer.com/listing/1968-fuji-heavy-industries-go-devil/'),
  ('GAZ', 'Gaz', 'make text Gaz names the marque GAZ in the listing title', 'https://barrett-jackson.com/scottsdale-2006/docket/vehicle/1974-gaz-chaika-model-13-russian-limo-15588'),
  ('GEM', 'Gem', 'make text Gem names the marque GEM in the listing title', 'https://barrett-jackson.com/scottsdale-2004/docket/vehicle/2001-gem-e825-electric-cart-20065'),
  ('GAR WOOD', 'Gar Wood', 'make text Gar Wood names the marque Gar Wood in the listing title', 'https://www.mecum.com/lots/1112172/1930-gar-wood-28-triple-cockpit-runabout-carnelian/'),
  ('GENERAL MOTORS', 'General', 'make text General names the marque General Motors in the listing title', 'https://barrett-jackson.com/scottsdale-2015/docket/vehicle/1950-general-motors-futurliner-parade-of-progress-tour-bus-178574'),
  ('GEORGES RICHARD', 'Georges Richard', 'make text Georges Richard names the marque Georges Richard in the listing title', 'https://www.bonhams.com/auction/30972/lot/206/1903-georges-richard-type-h-10hp-twin-cylinder-two-seater-brougham-chassis-no-h-288-engine-no-1215b'),
  ('GINETTA', 'Ginetta', 'make text Ginetta names the marque Ginetta in the listing title', 'https://bringatrailer.com/listing/2024-ginetta-g56-gta/'),
  ('GRIFFITH', 'Griffith', 'make text Griffith names the marque Griffith in the listing title', 'https://bringatrailer.com/listing/1965-griffith-series-200-pre-production/'),
  ('GRINNALL', 'Grinnall', 'make text Grinnall names the marque Grinnall in the listing title', 'https://bringatrailer.com/listing/2003-grinnall-scorpion-iii/'),
  ('HMV', 'Hmv', 'make text Hmv names the marque HMV in the listing title', 'https://bringatrailer.com/listing/1981-hmv-freeway/'),
  ('HANOMAG', 'Hanomag', 'make text Hanomag names the marque Hanomag in the listing title', 'https://www.bonhams.com/auction/25339/lot/220/ex-brucker-collection1928-hanomag-210ps-kommisbrot-chassis-no-15460'),
  ('IMME', 'Imme', 'make text Imme names the marque Imme in the listing title', 'https://www.mecum.com/lots/LV23-545298/1950-imme-r100/'),
  ('JAMES & BROWNE', 'James', 'make text James names the marque James & Browne in the listing title', 'https://www.bonhams.com/auction/15346/lot/305/1904-james-and-browne-9hp-twin-cylinder-rear-entrance-tonneau-chassis-no-126-engine-no-30'),
  ('JOWETT', 'Jowett', 'make text Jowett names the marque Jowett in the listing title', 'https://bringatrailer.com/listing/1953-jowett-jupiter-2/'),
  ('KARMA', 'Karma', 'make text Karma names the marque Karma in the listing title', 'https://carsandbids.com/auctions/3oPzl1D1/2018-karma-revero-premium-plus'),
  ('KELLISON', 'Kellison', 'make text Kellison names the marque Kellison in the listing title', 'https://bringatrailer.com/listing/1960-kellison-j-4x-coupe/'),
  ('KIRKHAM', 'Kirkham', 'make text Kirkham names the marque Kirkham in the listing title', 'https://mecum.com/lots/487425/1965-kirkham-shelby-427-cobra-replica'),
  ('KISSEL', 'Kissel', 'make text Kissel names the marque Kissel in the listing title', 'https://www.bonhams.com/auction/21392/lot/163/ex-stanford-block-1926-kissel-6-55-gold-bug-two-passenger-speedster-engine-no-55-13294'),
  ('KNOX', 'Knox', 'make text Knox names the marque Knox in the listing title', 'https://www.bonhams.com/auction/23850/lot/153/1904-knox-1618hp-tudor-5-passenger-touring-chassis-no-312-engine-no-839d'),
  ('LTI', 'Lti', 'make text Lti names the marque LTI in the listing title', 'https://www.broadarrowauctions.com/vehicles/am24_r101/2004-lti-txii-london-taxi'),
  ('LAFORZA', 'Laforza', 'make text Laforza names the marque Laforza in the listing title', 'https://carsandbids.com/auctions/KY0wZO7P/1989-laforza'),
  ('LANCHESTER', 'Lanchester', 'make text Lanchester names the marque Lanchester in the listing title', 'https://www.bonhams.com/auction/27524/lot/212/1915-lanchester-sporting-forty-torpedo-tourer-chassis-no-1569-engine-no-1569'),
  ('LEA-FRANCIS', 'Lea-Francis', 'make text Lea-Francis names the marque Lea-Francis in the listing title', 'https://www.bonhams.com/auction/23593/lot/222/the-ex-works-w-h-green-ards-tourist-trophy1928-lea-francis-112-litre-s-type-hyper-sports-two-seater-chassis-no-14005-engine-no-10054'),
  ('LIGIER', 'Ligier', 'make text Ligier names the marque Ligier in the listing title', 'https://rmsothebys.com/auctions/mo26/lots/v0012-2020-ligier-js-p320/'),
  ('LOCAL MOTORS', 'Local', 'make text Local names the marque Local Motors in the listing title', 'https://sbxcars.com/listing/182/2013-local-motors-rally-fighter'),
  ('LORRAINE-DIETRICH', 'Lorraine-Dietrich', 'make text Lorraine-Dietrich names the marque Lorraine-Dietrich in the listing title', 'https://www.bonhams.com/auction/28011/lot/26/1909-lorraine-dietrich-164-liter-grand-prix-two-seater-chassis-no-60189'),
  ('MMC', 'Mmc', 'make text Mmc names the marque MMC in the listing title', 'https://www.bonhams.com/auction/25446/lot/307/1900-mmc-6hp-charette-rear-entrance-tonneau-chassis-no-290'),
  ('MTD', 'Mtd', 'make text Mtd names the marque MTD in the listing title', 'https://www.mecum.com/lots/486316/1971-mtd-mini-bike/'),
  ('MAHINDRA', 'Mahindra', 'make text Mahindra names the marque Mahindra in the listing title', 'https://bringatrailer.com/listing/2020-mahindra-roxor-2/'),
  ('MANTA', 'Manta', 'make text Manta names the marque Manta in the listing title', 'https://www.mecum.com/lots/1162988/1970-manta-mirage-speedster/'),
  ('MARGAY', 'Margay', 'make text Margay names the marque Margay in the listing title', 'https://bringatrailer.com/listing/1971-margay-1971-cheetah-mark-i-1973-cheetah-mark-iii/'),
  ('MAUCK', 'Mauck', 'make text Mauck names the marque Mauck in the listing title', 'https://bringatrailer.com/listing/1997-mauck-msv-executive-custom/'),
  ('MAXTON', 'Maxton', 'make text Maxton names the marque Maxton in the listing title', 'https://mecum.com/lots/1158802/1991-maxton-rollerskate-roadster'),
  ('MCCORMICK-DEERING', 'Mccormick-Deering', 'make text Mccormick-Deering names the marque McCormick-Deering in the listing title', 'https://www.mecum.com/lots/1146046/1949-mccormick-deering-o-6-orchard/'),
  ('MERLYN', 'Merlyn', 'make text Merlyn names the marque Merlyn in the listing title', 'https://bringatrailer.com/listing/1965-merlyn-mark-6a/'),
  ('METZ', 'Metz', 'make text Metz names the marque Metz in the listing title', 'https://www.mecum.com/lots/1175013/1912-metz-model-22-runabout/'),
  ('MILBURN', 'Milburn', 'make text Milburn names the marque Milburn in the listing title', 'https://bringatrailer.com/listing/1920-milburn-light-electric-model-27l/'),
  ('MILLER', 'Miller', 'make text Miller names the marque Miller in the listing title', 'https://www.goodingco.com/lot/1932-miller-fwd-special'),
  ('MITCHELL', 'Mitchell', 'make text Mitchell names the marque Mitchell in the listing title', 'https://www.goodingco.com/lot/1910-mitchell-model-s-touring-car'),
  ('MITSUOKA', 'Mitsuoka', 'make text Mitsuoka names the marque Mitsuoka in the listing title', 'https://bringatrailer.com/listing/1996-mitsuoka-zero1/'),
  ('MODENA', 'Modena', 'make text Modena names the marque Modena in the listing title', 'https://mecum.com/lots/336645/1985-modena-gt-spyder-california'),
  ('MONARK', 'Monark', 'make text Monark names the marque Monark in the listing title', 'https://www.mecum.com/lots/1102859/1971-monark-125mx/'),
  ('MONTEVERDI', 'Monteverdi', 'make text Monteverdi names the marque Monteverdi in the listing title', 'https://goodingco.com/lot/1970-monteverdi-hai-450-ss-prototype'),
  ('MOSLER', 'Mosler', 'make text Mosler names the marque Mosler in the listing title', 'https://bringatrailer.com/listing/2008-mosler-mt900s/'),
  ('MOTO MORINI', 'Moto Morini', 'make text Moto Morini names the marque Moto Morini in the listing title', 'https://www.mecum.com/lots/LV23-535408/1960-moto-morini-corsaro/'),
  ('MOTO PARILLA', 'Moto Parilla', 'make text Moto Parilla names the marque Moto Parilla in the listing title', 'https://www.mecum.com/lots/1088495/1956-moto-parilla-lusso-veloce-speedster/'),
  ('MOTOBI', 'Motobi', 'make text Motobi names the marque Motobi in the listing title', 'https://www.mecum.com/lots/1102384/1963-motobi-125-factory-racer/'),
  ('MOTOBÉCANE', 'Motobecane', 'make text Motobecane names the marque Motobécane in the listing title', 'https://bringatrailer.com/listing/1979-motobecane-50v/'),
  ('MOTOPED', 'Motoped', 'make text Motoped names the marque Motoped in the listing title', 'https://barrett-jackson.com/scottsdale-march-2021/docket/vehicle/2015-motoped-cruzer-244649'),
  ('MUSKIN', 'Muskin', 'make text Muskin names the marque Muskin in the listing title', 'https://www.mecum.com/lots/1154735/1970-muskin-el-gato/'),
  ('NAPIER', 'Napier', 'make text Napier names the marque Napier in the listing title', 'https://www.bonhams.com/auction/22728/lot/108/the-ex-george-waterman-and-kenneth-stein1904-napier-model-d45-12hp-four-cylinder-five-seater-double-chain-drive-side-entrance-tourer-engine-no-49'),
  ('NER-A-CAR', 'Ner-A-Car', 'make text Ner-A-Car names the marque Ner-A-Car in the listing title', 'https://www.mecum.com/lots/1133417/1923-ner-a-car/'),
  ('NEW HUDSON', 'New Hudson', 'make text New Hudson names the marque New Hudson in the listing title', 'https://www.mecum.com/lots/1088571/1928-new-hudson-model-88e/'),
  ('NEW IMPERIAL', 'New Imperial', 'make text New Imperial names the marque New Imperial in the listing title', 'https://www.mecum.com/lots/1101408/1938-new-imperial-model-110/'),
  ('OAKLAND', 'Oakland', 'make text Oakland names the marque Oakland in the listing title', 'https://mecum.com/lots/553196/1931-oakland-model-301-sedan'),
  ('ORANGE COUNTY CHOPPERS', 'Orange', 'make text Orange names the marque Orange County Choppers in the listing title', 'https://barrett-jackson.com/scottsdale-2019/docket/vehicle/2011-orange-county-choppers-custom-motorcycle-225335'),
  ('OREION', 'Oreion', 'make text Oreion names the marque Oreion in the listing title', 'https://mecum.com/lots/1091025/2022-oreion-beach-buggy-sand-rail'),
  ('OSHKOSH', 'Oshkosh', 'make text Oshkosh names the marque Oshkosh in the listing title', 'https://barrett-jackson.com/scottsdale-2008/docket/vehicle/1979-oshkosh-m1000-motorhome-60708'),
  ('OSPREY', 'Osprey', 'make text Osprey names the marque Osprey in the listing title', 'https://bringatrailer.com/listing/osprey-defender-90-replica'),
  ('PANZER', 'Panzer', 'make text Panzer names the marque Panzer in the listing title', 'https://www.mecum.com/lots/1167806/2001-panzer-captain-america-replica-chopper/'),
  ('PEERLESS', 'Peerless Model', 'make text Peerless Model names the marque Peerless in the listing title', 'https://www.bonhams.com/auction/22530/lot/168/ex-craven-foundation-car-collection-the-largest-engine-ever-fitted-to-an-american-production-car-1912-peerless-model-60-runabout-engine-no-12970'),
  ('PININFARINA', 'Pininfarina', 'make text Pininfarina names the marque Pininfarina in the listing title', 'https://barrett-jackson.com/scottsdale-2015/docket/vehicle/1960-pininfarina-x-sedan-181037'),
  ('POLESTAR', 'Polestar', 'make text Polestar names the marque Polestar in the listing title', 'https://bringatrailer.com/listing/2021-polestar-1-5/'),
  ('POPE-HARTFORD', 'Pope-Hartford', 'make text Pope-Hartford names the marque Pope-Hartford in the listing title', 'https://goodingco.com/lot/1913-pope-hartford-model-29-roadster'),
  ('PULSE', 'Pulse', 'make text Pulse names the marque Pulse in the listing title', 'https://www.mecum.com/lots/1151328/1990-pulse-litestar-autocycle/'),
  ('PUMA', 'Puma', 'make text Puma names the marque Puma in the listing title', 'https://bringatrailer.com/listing/1970-puma-gte-1600-s/'),
  ('QVALE', 'Qvale', 'make text Qvale names the marque Qvale in the listing title', 'https://bringatrailer.com/listing/2001-qvale-mangusta-8/'),
  ('RAILTON', 'Railton Eight', 'make text Railton Eight names the marque Railton in the listing title', 'https://www.bonhams.com/auction/19293/lot/426/1936-railton-eight-mkii-drophead-coupe-chassis-no-645139'),
  ('RAUCH & LANG', 'Rauch', 'make text Rauch names the marque Rauch & Lang in the listing title', 'https://rmsothebys.com/auctions/mi25/lots/r0098-1917-rauch-lang-jx7-brougham/'),
  ('READING STANDARD', 'Reading Standard', 'make text Reading Standard names the marque Reading Standard in the listing title', 'https://www.mecum.com/lots/1105650/1915-reading-standard-v-twin/'),
  ('REYNARD', 'Reynard', 'make text Reynard names the marque Reynard in the listing title', 'https://mecum.com/lots/1092406/1996-reynard-96i-indy-car'),
  ('REZVANI', 'Rezvani', 'make text Rezvani names the marque Rezvani in the listing title', 'https://barrett-jackson.com/scottsdale-2025/docket/vehicle/2021-rezvani-military-edition-tank-custom-conversion-281959'),
  ('RIDLEY', 'Ridley', 'make text Ridley names the marque Ridley in the listing title', 'https://barrett-jackson.com/palm-beach-2006/docket/vehicle/2001-ridley-speedster-motorcycle-39840'),
  ('RIMAC', 'Rimac', 'make text Rimac names the marque Rimac in the listing title', 'https://bringatrailer.com/listing/2023-rimac-nevera-2'),
  ('ROCHET-SCHNEIDER', 'Rochet-Schneider', 'make text Rochet-Schneider names the marque Rochet-Schneider in the listing title', 'https://www.bonhams.com/auction/16337/lot/121/originally-the-property-of-sir-stanley-ward-british-consul-in-cannes1929-rochet-schneider-20hp-type-2900-saloon-chassis-no-29038-engine-no-29000'),
  ('ROKON', 'Rokon', 'make text Rokon names the marque Rokon in the listing title', 'https://www.mecum.com/lots/LV23-536077/1976-rokon-rt2/'),
  ('ROSSION', 'Rossion', 'make text Rossion names the marque Rossion in the listing title', 'https://bringatrailer.com/listing/2010-rossion-q1-8'),
  ('ROTUS', 'Rotus', 'make text Rotus names the marque Rotus in the listing title', 'https://bringatrailer.com/listing/1991-rotus-super-7/'),
  ('RUDGE', 'Rudge', 'make text Rudge names the marque Rudge in the listing title', 'https://www.mecum.com/lots/1128902/1929-rudge-dirt-track-speedway/'),
  ('RUMI', 'Rumi', 'make text Rumi names the marque Rumi in the listing title', 'https://www.mecum.com/lots/1101255/1952-rumi-gobbetto/'),
  ('SALMSON', 'Salmson', 'make text Salmson names the marque Salmson in the listing title', 'https://www.bonhams.com/auction/25566/lot/11/1954-salmson-2300-sport-coupe-chassis-no-85126'),
  ('SALSBURY', 'Salsbury', 'make text Salsbury names the marque Salsbury in the listing title', 'https://bringatrailer.com/listing/1947-salsbury-model-85-4'),
  ('SAMCO', 'Samco', 'make text Samco names the marque Samco in the listing title', 'https://bringatrailer.com/listing/1970-cord-warrior/'),
  ('SBARRO', 'Sbarro', 'make text Sbarro names the marque Sbarro in the listing title', 'https://www.mecum.com/lots/1155570/1938-sbarro-bmw-328-replica-roadster/'),
  ('SCARAB', 'Scarab', 'make text Scarab names the marque Scarab in the listing title', 'https://mecum.com/lots/1118589/1960-scarab-formula-1'),
  ('SCOTT', 'Scott', 'make text Scott names the marque Scott in the listing title', 'https://www.mecum.com/lots/1088747/1930-scott-flying-squirrel/'),
  ('SHERP', 'Sherp', 'make text Sherp names the marque Sherp in the listing title', 'https://bringatrailer.com/listing/2020-sherp-n-1200-sherp-pro-2/'),
  ('STANDARD', 'Standard', 'make text Standard names the marque Standard in the listing title', 'https://www.bonhams.com/auction/31857/lot/271/1933-standard-10hp-coupe-chassis-no-159801'),
  ('STANGUELLINI', 'Stanguellini Formula', 'make text Stanguellini Formula names the marque Stanguellini in the listing title', 'https://www.bonhams.com/auction/25839/lot/32/1959-stanguellini-formula-jr-monoposto-chassis-no-cs-00154'),
  ('STEEN', 'Steen', 'make text Steen names the marque Steen in the listing title', 'https://bringatrailer.com/listing/1969-steen-taco-trail-100-minibike'),
  ('STEVENS-DURYEA', 'Stevens-Duryea', 'make text Stevens-Duryea names the marque Stevens-Duryea in the listing title', 'https://www.goodingco.com/lot/1910-stevens-duryea-model-y-54-hp-seven-passenger-touring'),
  ('STOHR', 'Stohr', 'make text Stohr names the marque Stohr in the listing title', 'https://bringatrailer.com/listing/2005-stohr-01d-3'),
  ('SUPERLITE', 'Superlite', 'make text Superlite names the marque Superlite in the listing title', 'https://pcarmarket.com/auction/2017-superlite-slc-lt4'),
  ('SWALLOW DORETTI', 'Swallow', 'make text Swallow names the marque Swallow Doretti in the listing title', 'https://www.broadarrowauctions.com/vehicles/dg25_r0034/1954-swallow-doretti'),
  ('TERROT', 'Terrot', 'make text Terrot names the marque Terrot in the listing title', 'https://www.goodingco.com/lot/c-1914-terrot-motorette'),
  ('THINK', 'Think', 'make text Think names the marque Think in the listing title', 'https://carsandbids.com/auctions/3vLQxRJm/2002-think-neighbor'),
  ('TRABANT', 'Trabant', 'make text Trabant names the marque Trabant in the listing title', 'https://bringatrailer.com/listing/1989-trabant-601/'),
  ('TRAILEX', 'Trailex', 'make text Trailex names the marque Trailex in the listing title', 'https://bringatrailer.com/listing/2023-trailex-cte-84180t/'),
  ('TWIN COACH', 'Twin', 'make text Twin names the marque Twin Coach in the listing title', 'https://bringatrailer.com/listing/1933-twin-coach-helms-bakery-truck/'),
  ('ULTIMA', 'Ultima', 'make text Ultima names the marque Ultima in the listing title', 'https://bringatrailer.com/listing/2024-ultima-rs/'),
  ('UNIQUE MOTORCARS', 'Unique', 'make text Unique names the marque Unique Motorcars in the listing title', 'https://bringatrailer.com/listing/1994-unique-motors-cobra-replica/'),
  ('URAL', 'Ural', 'make text Ural names the marque Ural in the listing title', 'https://bringatrailer.com/listing/2024-ural-gear-up-standard'),
  ('VANDEN PLAS', 'Vanden Plas', 'make text Vanden Plas names the marque Vanden Plas in the listing title', 'https://www.bonhams.com/auction/25455/lot/718/1929-vanden-plas-open-four-seater-tourer-coachwork'),
  ('VINTAGE SPEEDSTERS', 'Vintage Speedsters', 'make text Vintage Speedsters names the marque Vintage Speedsters in the listing title', 'https://bringatrailer.com/listing/1957-vintage-speedsters-outlaw-356-replica/'),
  ('VÉLOSOLEX', 'Velosolex', 'make text Velosolex names the marque VéloSoleX in the listing title', 'https://bringatrailer.com/listing/1954-velosolex-solex-330/'),
  ('WANDERER', 'Wanderer', 'make text Wanderer names the marque Wanderer in the listing title', 'https://goodingco.com/lot/1937-auto-union-wanderer-w25k-roadster'),
  ('WATERCAR', 'Watercar', 'make text Watercar names the marque WaterCar in the listing title', 'https://bringatrailer.com/listing/2017-watercar-panther'),
  ('WATSON', 'Watson', 'make text Watson names the marque Watson in the listing title', 'https://www.mecum.com/lots/397406/1954-watson-16-bob-estes-special-indy-car/'),
  ('WEST COAST CHOPPERS', 'West', 'make text West names the marque West Coast Choppers in the listing title', 'https://cars.bonhams.com/auction/30560/lot/102/2008-west-coast-choppers-cflii-kiehls-custom-engine-no-hc02004/'),
  ('WESTCRAFT', 'Westcraft', 'make text Westcraft names the marque Westcraft in the listing title', 'https://bringatrailer.com/listing/1950-westcraft-capistrano'),
  ('WESTFIELD', 'Westfield', 'make text Westfield names the marque Westfield in the listing title', 'https://bringatrailer.com/listing/1973-westfield-lotus-eleven-twin-cam/'),
  ('WHEEL HORSE', 'Wheel Horse', 'make text Wheel Horse names the marque Wheel Horse in the listing title', 'https://www.mecum.com/lots/555360/1976-wheel-horse-d160-automatic/'),
  ('WINTON', 'Winton', 'make text Winton names the marque Winton in the listing title', 'https://www.bonhams.com/auction/27509/lot/21/1903-winton-2-cylinder-tourer-chassis-no-1718'),
  ('WOLF', 'Wolf', 'make text Wolf names the marque Wolf in the listing title', 'https://bringatrailer.com/listing/2014-wolf-gb08-f1/'),
  ('WOODILL', 'Woodill', 'make text Woodill names the marque Woodill in the listing title', 'https://bringatrailer.com/listing/1954-woodill-wildfire/'),
  ('ZASTAVA', 'Zastava', 'make text Zastava names the marque Zastava in the listing title', 'https://bringatrailer.com/listing/1980-fiat-zastava-jolly/'),
  ('ZENOS', 'Zenos', 'make text Zenos names the marque Zenos in the listing title', 'https://carsandbids.com/auctions/3zZO5Bjj/2016-zenos-e10-r'),
  ('ZÜNDAPP', 'Zundapp', 'make text Zundapp names the marque Zündapp in the listing title', 'https://www.mecum.com/lots/546436/1938-zundapp-k800-with-sidecar/'),
  ('ŠKODA', 'Skoda', 'make text Skoda names the marque Škoda in the listing title', 'https://bringatrailer.com/listing/1960-skoda-felicia-2/')
) v(cn, mt, claim, url) JOIN public.canonical_makes c ON c.canonical_name = v.cn
WHERE NOT EXISTS (SELECT 1 FROM public.canonical_make_citations x WHERE x.canonical_make_id = c.id AND x.run_id = 'treemap_make_resolve_v1_20261203');

INSERT INTO public.make_alias_ref (alias_text, canonical_make, kind, evidence_count, citation_url, citation_vehicle_id, rule, run_id, relation_type, source_citation_url, source_citation_title)
SELECT v.a, v.c, v.k, v.n, v.url, v.vid, v.rule, 'treemap_make_resolve_v1_20261203', 'same_make', v.url, 'listing carrying the make text' FROM (VALUES
  ('lister-chevrolet', 'lister', 'alias', 6, 'https://goodingco.com/lot/1958-lister-chevrolet-sports-racer', '8225ad2d-ebea-4c24-9b64-5d1c85d95e30'::uuid, 'identity_lex_v1: stored make is another written form of this marque'),
  ('pope-hartford-model', 'pope-hartford', 'model_as_make', 8, 'https://www.bonhams.com/auction/27509/lot/67/1910-pope-hartford-model-w-50hp-racer-chassis-no-8098-engine-no-8098', '623fdd24-4eee-4046-8ca3-3bd8b418dad9'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('srt', 'dodge', 'brand_relation', 7, 'https://bringatrailer.com/listing/2013-dodge-srt-viper-gts-39', 'b4dc5d7c-c1cd-41bb-9e1a-921eda8158f2'::uuid, 'brand_relation_ref_v1: stored make is the builder or badge of this marque as the listing shows it'),
  ('peerless model', 'peerless', 'model_as_make', 5, 'https://www.bonhams.com/auction/22530/lot/168/ex-craven-foundation-car-collection-the-largest-engine-ever-fitted-to-an-american-production-car-1912-peerless-model-60-runabout-engine-no-12970', 'bf50e254-ae04-4f8d-8ddc-740ef3bf7a09'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('autokraft', 'ac', 'brand_relation', 9, 'https://bringatrailer.com/listing/1982-autokraft-ac-mk-iv/', '88ca08e5-5f73-44cb-8b1e-0a170000acd9'::uuid, 'brand_relation_ref_v1: stored make is the builder or badge of this marque as the listing shows it'),
  ('knox model', 'knox', 'model_as_make', 8, 'https://www.bonhams.com/auction/25593/lot/424/1899-knox-model-a-5hp-single-cylinder-three-wheel-runabout-engine-no-16', '58bbb8b5-0b8a-4597-a12b-3626d04a461d'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('lincoln-zephyr', 'lincoln', 'model_as_make', 15, 'https://www.broadarrowauctions.com/vehicles/sf25_r057/1938-lincoln-zephyr-convertible-coupe', '6e589f77-0b94-4efc-841e-cfd4c2d7887a'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('mercer series', 'mercer', 'model_as_make', 6, 'https://www.bonhams.com/auction/16272/lot/840/ex-dr-samuel-l-scher1922-mercer-series-5-raceabout-chassis-no-17740-engine-no-x6312', 'cadcc8f8-44d1-4de8-b055-6830fcae14ae'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('quadro', 'sherp', 'brand_relation', 7, 'https://bringatrailer.com/listing/2018-quadro-sherp-pro/', '1ea812f0-61d9-4cea-8315-95d78d29163c'::uuid, 'brand_relation_ref_v1: stored make is the builder or badge of this marque as the listing shows it'),
  ('marmon model', 'marmon', 'model_as_make', 10, 'https://www.bonhams.com/auction/25222/lot/332/1913-marmon-model-48-48hp-speedster-chassis-no-1613001-engine-no-25811', '68375ab0-ba26-4b2a-b15c-056ac0085330'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('franklin series', 'franklin', 'model_as_make', 6, 'https://www.bonhams.com/auction/32353/lot/35/1933-franklin-series-17-b-club-brougham-chassis-no-serial-no-73-10334-l21-engine-no-x5319', '3b390540-036c-4ca9-aa79-574b0811efa8'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('kaiser darrin', 'kaiser', 'model_as_make', 5, 'https://www.bonhams.com/auction/24812/lot/106/1954-kaiser-darrin-161-chassis-no-1611249', '3949a281-4e57-43c3-b6ea-fdd9e63d7a14'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('franklin model', 'franklin', 'model_as_make', 8, 'https://www.bonhams.com/auction/18418/lot/332/1911-franklin-model-d-torpedo-phaeton-chassis-no-14003-d-engine-no-15166', 'e5617772-1900-45c5-b727-086d2f875d05'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('stanguellini formula', 'stanguellini', 'model_as_make', 6, 'https://www.bonhams.com/auction/25839/lot/32/1959-stanguellini-formula-jr-monoposto-chassis-no-cs-00154', 'a5539d3d-6ca9-4dcb-9410-300110ba0454'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('can am', 'can-am', 'case_punct', 24, 'https://mecum.com/lots/1113901/2023-can-am-defender-max-limited', 'fd0ce75d-e6d6-42d5-a901-4745953c023e'::uuid, 'case_punct_ref_v1: stored make differs from the marque only in punctuation'),
  ('jensen-healey', 'jensen', 'alias', 24, 'https://bringatrailer.com/listing/1974-jensen-healey-mark-2-roadster-32/', '668ea7ff-d103-4410-a9e5-e6b17c565e2d'::uuid, 'identity_lex_v1: stored make is another written form of this marque'),
  ('bantam', 'american bantam', 'alias', 10, 'https://barrett-jackson.com/scottsdale-2013/docket/vehicle/1941-bantam-riviera-roadster-138978', 'a46caa2c-a5c4-4f09-a8fd-5880a4cd7cf7'::uuid, 'identity_lex_v1: stored make is another written form of this marque'),
  ('graham-paige', 'graham', 'alias', 10, 'https://www.broadarrowauctions.com/vehicles/lv25_r0051/1929-graham-paige-model-837-mcgee-paramount-publix-sound-train', 'c3fc65bd-6273-42a7-9e82-982454a96136'::uuid, 'identity_lex_v1: stored make is another written form of this marque'),
  ('railton eight', 'railton', 'model_as_make', 6, 'https://www.bonhams.com/auction/19293/lot/426/1936-railton-eight-mkii-drophead-coupe-chassis-no-645139', '27d5d492-3c14-4e19-999c-ee9299b0cf7e'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('sears model', 'sears', 'model_as_make', 9, 'https://www.bonhams.com/auction/21223/lot/527/1910-sears-model-p-four-passenger-motorbuggy-chassis-no-2321', 'ff19d2b9-0421-45b8-84fa-0d36f29ddf8d'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('oakland model', 'oakland', 'model_as_make', 7, 'https://www.bonhams.com/auction/24810/lot/172/1912-oakland-model-30-tourer-chassis-no-7500', '184032e3-86ef-4429-882d-9102a74b1e3e'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('overland model', 'overland', 'model_as_make', 8, 'https://www.bonhams.com/auction/26811/lot/456/1910-overland-model-46-roadster-chassis-no-46366', '42a4b53e-8329-436d-be14-7b8bcb538c27'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('mitchell model', 'mitchell', 'model_as_make', 5, 'https://www.bonhams.com/auction/24733/lot/422/1907-mitchell-model-f-touring-engine-no-1550', '0525aa81-ed09-4acb-9001-9e8f07b82750'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('essex super', 'essex', 'model_as_make', 8, 'https://www.bonhams.com/auction/21916/lot/375/1927-essex-super-six-boattail-speedabout-chassis-no-548825-engine-no-612768', '57866d7c-4463-42a5-a237-99d311494859'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('metropolitan', 'nash', 'model_as_make', 12, 'https://barrett-jackson.com/palm-beach-2024/docket/vehicle/jimmy-buffetts-1958-metropolitan-convertible-276685', '19e008c4-97fd-42f3-b6c9-561006c217d5'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('hupmobile model', 'hupmobile', 'model_as_make', 10, 'https://www.bonhams.com/auction/20498/lot/403/1913-hupmobile-model-32-two-seater-chassis-no-h37154-engine-no-36720', '03d1e04c-d990-4115-bba7-3d479ff29f8c'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('rupp', 'rupp', 'alias', 11, 'https://bringatrailer.com/listing/1966-rupp-chaparral-dart-kart/', '8bfc198b-5a9b-4df8-a535-7e82456cdb79'::uuid, 'identity_lex_v1: stored make is another written form of this marque'),
  ('cmc', 'classic motor carriages', 'alias', 11, 'https://mecum.com/lots/395891/1971-cmc-roadster', 'b18ceca9-9dc2-4c6a-b99b-7287b2f6765f'::uuid, 'identity_lex_v1: stored make is another written form of this marque'),
  ('london taxi', 'lti', 'alias', 5, 'https://mecum.com/lots/395655/2003-london-taxi', 'fbf73612-3b33-42c9-aa11-a6efafb3293f'::uuid, 'identity_lex_v1: stored make is another written form of this marque'),
  ('reo model', 'reo', 'model_as_make', 5, 'https://www.bonhams.com/auction/25718/lot/97/1906-reo-model-b-8hp-runabout-engine-no-sk3488pa', '30da23a2-a9b3-4dc8-8b82-7002ba36f243'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('infinity', 'infiniti', 'misspelled_make', 8, 'https://mecum.com/lots/519606/1992-infinity-m30-convertible', '257ab00d-d33a-4d55-9d5e-0ebd804c88cd'::uuid, 'misspelled_make_ref_v1: stored make is a misspelling of this marque'),
  ('sportsman', 'whizzer', 'model_as_make', 6, 'https://www.mecum.com/lots/456531/1950-sportsman-whizzer-motorbike/', 'e8d3978d-f5b1-4130-b126-5731d858aeb6'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('schwinn sting ray', 'schwinn', 'model_as_make', 10, 'https://www.mecum.com/lots/563328/1971-schwinn-sting-ray-cotton-picker-krate-bicycle/', '07290e0a-bc15-4cd7-aff7-6c3f9e6d6026'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque'),
  ('indian/royal enfield', 'indian', 'brand_relation', 8, 'https://www.mecum.com/lots/1155836/1959-indian-royal-enfield-tomahawk/', '6c5b0aca-80ce-4a80-ab25-26e916319b23'::uuid, 'brand_relation_ref_v1: stored make is the builder or badge of this marque as the listing shows it'),
  ('ferrai', 'ferrari', 'misspelled_make', 1, 'https://goodingco.com/lot/1959-ferrai-250-gt-california', 'b37aafe2-b802-4ddc-bf67-d0e353be6496'::uuid, 'misspelled_make_ref_v1: stored make is a misspelling of this marque'),
  ('mercer type', 'mercer', 'model_as_make', 1, 'https://www.bonhams.com/auction/26618/lot/142/1913-mercer-type-35k-runabout-chassis-no-1186-engine-no-954', 'c6737a79-edec-47f6-a6a5-d21b4912fb33'::uuid, 'model_as_make_ref_v1: stored make is the marque with a model word attached, or a model line of this marque')
) v(a, c, k, n, url, vid, rule)
WHERE NOT EXISTS (SELECT 1 FROM public.make_alias_ref x WHERE x.alias_text = v.a AND x.retired_at IS NULL);

INSERT INTO public.canonical_make_model_rules (make_text, model_pattern, canonical_make_id, rule, source_url, run_id)
SELECT v.mt, v.pat, c.id, v.rule, v.url, 'treemap_make_resolve_v1_20261203' FROM (VALUES
  ('Isotta', '^fraschini\M', 'ISOTTA FRASCHINI', 'make text Isotta with a model beginning with the rest of the name is the marque Isotta Fraschini, split at the space', 'https://barrett-jackson.com/scottsdale-2012/docket/vehicle/1930-isotta-fraschini-tipo-cabriolet-115979'),
  ('General', '^motors\M', 'GENERAL MOTORS', 'make text General with a model beginning with the rest of the name is the marque General Motors, split at the space', 'https://barrett-jackson.com/scottsdale-2015/docket/vehicle/1950-general-motors-futurliner-parade-of-progress-tour-bus-178574'),
  ('Falcon', '^(motorsports )?f7\M', 'FALCON MOTORSPORTS', 'make text Falcon with a model beginning with the rest of the name is the marque Falcon Motorsports, split at the space', 'https://bringatrailer.com/listing/2014-falcon-f7-3'),
  ('Local', '^motors\M', 'LOCAL MOTORS', 'make text Local with a model beginning with the rest of the name is the marque Local Motors, split at the space', 'https://sbxcars.com/listing/182/2013-local-motors-rally-fighter'),
  ('Wolf', '^(racing car )?gb ?0?8\M', 'WOLF', 'make text Wolf with a model beginning with the rest of the name is the marque Wolf, split at the space', 'https://bringatrailer.com/listing/2014-wolf-gb08-f1/'),
  ('Rauch', '^(&|and) ?lang\M', 'RAUCH & LANG', 'make text Rauch with a model beginning with the rest of the name is the marque Rauch & Lang, split at the space', 'https://rmsothebys.com/auctions/mi25/lots/r0098-1917-rauch-lang-jx7-brougham/'),
  ('Swallow', '^doretti\M', 'SWALLOW DORETTI', 'make text Swallow with a model beginning with the rest of the name is the marque Swallow Doretti, split at the space', 'https://www.broadarrowauctions.com/vehicles/dg25_r0034/1954-swallow-doretti'),
  ('Baker', '^(electric|model v)\M', 'BAKER ELECTRIC', 'make text Baker with a model beginning with the rest of the name is the marque Baker Electric, split at the space', 'https://rmsothebys.com/auctions/az26/lots/r0106-1912-baker-electric-model-v-special-extension-coupe/'),
  ('Arnolt', '^-?bristol\M', 'ARNOLT-BRISTOL', 'make text Arnolt with a model beginning with the rest of the name is the marque Arnolt-Bristol, split at the space', 'https://bringatrailer.com/listing/1954-arnolt-bristol-bolide-prototype-2/'),
  ('Twin', '^coach\M', 'TWIN COACH', 'make text Twin with a model beginning with the rest of the name is the marque Twin Coach, split at the space', 'https://bringatrailer.com/listing/1933-twin-coach-helms-bakery-truck/'),
  ('Pope', '^-?hartford\M', 'POPE-HARTFORD', 'make text Pope with a model beginning with the rest of the name is the marque Pope-Hartford, split at the space', 'https://bringatrailer.com/listing/1913-pope-hartford-model-31-touring-5-passenger-phaeton/'),
  ('Unique', '^motor(s|cars)\M', 'UNIQUE MOTORCARS', 'make text Unique with a model beginning with the rest of the name is the marque Unique Motorcars, split at the space', 'https://bringatrailer.com/listing/1994-unique-motors-cobra-replica/'),
  ('James', '^(&|and) ?browne\M', 'JAMES & BROWNE', 'make text James with a model beginning with the rest of the name is the marque James & Browne, split at the space', 'https://www.bonhams.com/auction/15346/lot/305/1904-james-and-browne-9hp-twin-cylinder-rear-entrance-tonneau-chassis-no-126-engine-no-30'),
  ('Everett', '^-?morrison\M', 'EVERETT-MORRISON', 'make text Everett with a model beginning with the rest of the name is the marque Everett-Morrison, split at the space', 'https://www.barrett-jackson.com/scottsdale-2024/docket/vehicle/1965-everett-morrison-gen-iv-roadster-273949'),
  ('Auto', '^union\M', 'AUTO UNION', 'make text Auto with a model beginning with the rest of the name is the marque Auto Union, split at the space', 'https://www.barrett-jackson.com/scottsdale-1999/docket/vehicle/1936-auto-union-wanderer-roadster-16747'),
  ('West', '^coast choppers\M', 'WEST COAST CHOPPERS', 'make text West with a model beginning with the rest of the name is the marque West Coast Choppers, split at the space', 'https://cars.bonhams.com/auction/30560/lot/102/2008-west-coast-choppers-cflii-kiehls-custom-engine-no-hc02004/'),
  ('Alldays', '^(&|and) ?onions\M', 'ALLDAYS & ONIONS', 'make text Alldays with a model beginning with the rest of the name is the marque Alldays & Onions, split at the space', 'https://www.bonhams.com/auction/20930/lot/402/1908-alldays-and-onions-1012hp-four-seater-swing-seat-tonneau-chassis-no-2754-engine-no-3294'),
  ('Orange', '^county choppers\M', 'ORANGE COUNTY CHOPPERS', 'make text Orange with a model beginning with the rest of the name is the marque Orange County Choppers, split at the space', 'https://barrett-jackson.com/scottsdale-2019/docket/vehicle/2011-orange-county-choppers-custom-motorcycle-225335'),
  ('Big', '^dog\M', 'BIG DOG', 'make text Big with a model beginning with the rest of the name is the marque Big Dog, split at the space', 'https://bringatrailer.com/listing/2006-big-dog-mastiff'),
  ('Classic', '^motor carriages\M', 'CLASSIC MOTOR CARRIAGES', 'make text Classic with a model beginning with the rest of the name is the marque Classic Motor Carriages, split at the space', 'https://bringatrailer.com/listing/classic-motor-carriages-classic-speedster-c-2'),
  ('Can', '^-?am\M', 'CAN-AM', 'make text Can with a model beginning with the rest of the name is the marque Can-Am, split at the space', 'https://bringatrailer.com/listing/2025-can-am-defender-max'),
  ('Carter', '^brothers\M', 'CARTER BROTHERS', 'make text Carter with a model beginning with the rest of the name is the marque Carter Brothers, split at the space', 'https://bringatrailer.com/listing/1995-carter-brothers-grave-digger'),
  ('Mccormick', '^-?deering\M', 'MCCORMICK-DEERING', 'make text Mccormick with a model beginning with the rest of the name is the marque McCormick-Deering, split at the space', 'https://bringatrailer.com/listing/1949-mccormick-deering-0-6-orchard')
) v(mt, pat, cn, rule, url) JOIN public.canonical_makes c ON c.canonical_name = v.cn
WHERE NOT EXISTS (SELECT 1 FROM public.canonical_make_model_rules x WHERE lower(x.make_text) = lower(v.mt) AND x.model_pattern = v.pat);

INSERT INTO public.make_placeholder_ref (placeholder_text, placeholder_class, is_non_vehicle, meaning, source_url, run_id)
SELECT v.t, v.c, false, v.m, v.url, 'treemap_make_resolve_v1_20261203' FROM (VALUES
  ('batmobile', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://mecum.com/lots/1144589/1989-batmobile'),
  ('special', 'self_built_generic', 'The make slot holds a self-built or special-construction word; no manufacturer named', 'https://barrett-jackson.com/scottsdale-2007/docket/vehicle/2005-special-construction-custom-chopper-44765'),
  ('cobra', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://carsandbids.com/auctions/3yqOnanw/upstate-super-replicars-daytona-coupe'),
  ('property from', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://www.bonhams.com/auction/24123/lot/217/property-from-a-private-european-collectionc1902-ader-twin-cylinder-v-twin-four-seater-chassis-no-v6123-engine-no-219'),
  ('assembled vehicle', 'assembled_vehicle_title_code', 'The make slot holds an assembled or special-construction title word or code; no manufacturer named', 'https://mecum.com/lots/1116495/2015-assembled-vehicle-custom-sedan-delivery'),
  ('military vehicle', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://carsandbids.com/auctions/30n0Y6qG/1987-am-general-m998'),
  ('assembled', 'assembled_vehicle_title_code', 'The make slot holds an assembled or special-construction title word or code; no manufacturer named', 'https://mecum.com/lots/549006/1932-assembled-ford-5-window-coupe'),
  ('spcns', 'assembled_vehicle_title_code', 'The make slot holds an assembled or special-construction title word or code; no manufacturer named', 'https://bringatrailer.com/listing/1965-spcns-atv'),
  ('property of', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://www.bonhams.com/auction/14256/lot/643/property-of-a-deceased-estatec1914-belsize-1012hp-tourer-chassis-no-7349-engine-no-1876'),
  ('golf cart', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://www.mecum.com/lots/552041/2023-golf-cart/'),
  ('motorcycle', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://barrett-jackson.com/scottsdale-2008/docket/vehicle/2007-motorcycle-custom-61441'),
  ('custom built', 'self_built_generic', 'The make slot holds a self-built or special-construction word; no manufacturer named', 'https://barrett-jackson.com/scottsdale-2025/docket/vehicle/1999-custom-built-motorcycle-282301'),
  ('sold without', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://www.bonhams.com/auction/22177/lot/16/sold-without-reserve-to-benefit-the-cancer-and-alzheimers-charities-of-sweden1934-mercedes-benz-500-k540-k-factory-upgrade-spezial-roadster-chassis-no-105136-engine-no-105136'),
  ('the-ex-sir', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://www.bonhams.com/auction/20143/lot/204/'),
  ('the keith busse', 'generic_unknown', 'The make slot holds a word or phrase that names no manufacturer (a model, character, category or catalogue phrase); the maker, if any, is in the title', 'https://mecum.com/lots/342312/the-keith-busse-corvette-pace-car-collection')
) v(t, c, m, url)
ON CONFLICT (placeholder_text) DO NOTHING;

COMMIT;

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'make-resolve-sweep';
    PERFORM cron.schedule('make-resolve-sweep', '1-59/2 * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '10s'; SET lock_timeout = '5s'; SELECT public.resync_vehicle_canonical_make_tick(500);$job$);
  END IF;
END $cron$;
