-- Undo 20261224235850_record_live_readers_and_queue_claim: put back the last definition each function had in supabase/migrations.
-- This gives up the faster reads now live on production; the migration itself writes nothing there.
-- vehicle_part_installation_evidence keeps the current-answers patch of 20261127012805.
-- A function that is on neither definition stops the file.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
-- pg_get_functiondef qualifies a type name only when the search path does not reach it; the md5s depend on this path.
SET LOCAL search_path = "$user", public, extensions;

CREATE OR REPLACE FUNCTION pg_temp.swap_definition(p_fn text, p_from text, p_to text, p_definition text) RETURNS void
LANGUAGE plpgsql AS $swap$
DECLARE
  v_oid oid := to_regprocedure(p_fn);
  v_now text := md5(pg_get_functiondef(v_oid));
BEGIN
  IF v_now = p_to THEN RETURN; END IF;  -- already there: write nothing
  IF v_now IS DISTINCT FROM p_from AND NOT coalesce(v_now = ANY (string_to_array(p_from, ' ')), false) THEN
    RAISE EXCEPTION '% changed since this file was written (md5 %)', p_fn, coalesce(v_now, 'missing');
  END IF;
  EXECUTE p_definition;
  IF md5(pg_get_functiondef(to_regprocedure(p_fn))) IS DISTINCT FROM p_to THEN
    RAISE EXCEPTION '% did not become the reviewed definition', p_fn;
  END IF;
END $swap$;

SELECT pg_temp.swap_definition('public.cars_bids_unqueued_targets()', 'f7362ba6b03129c5cc22a3befd512d4a', 'e095dd61e91ae401cf489740fff47d44', $main$
CREATE OR REPLACE FUNCTION public.cars_bids_unqueued_targets()
 RETURNS TABLE(id bigint, listing_url text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH targets AS MATERIALIZED (
    SELECT t.id, rtrim(t.listing_url, '/') AS url, t.sale_at, t.first_discovered_at,
           split_part(t.listing_url, '/', 5) AS lot
    FROM public.source_targets t
    WHERE t.source_slug = 'cars-and-bids'
      AND t.listing_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]+(/[^/?#]+)?/?$'
  ), ranked AS (
    SELECT DISTINCT ON (p.lot) p.*
    FROM targets p
    ORDER BY p.lot, p.sale_at DESC NULLS LAST, p.first_discovered_at DESC, p.id
  )
  SELECT r.id::bigint, r.url AS listing_url
  FROM (
    SELECT * FROM ranked
    WHERE sale_at < date_trunc('day', now(), 'UTC')
       OR (sale_at IS NULL AND first_discovered_at < now() - interval '8 days')
    ORDER BY sale_at DESC NULLS LAST, first_discovered_at DESC, id OFFSET 0
  ) r
  WHERE (
    -- Queue rows can predate a title change, even when the previous slug
    -- is no longer among the source targets. Preserve the case of the ID.
    SELECT 1 FROM public.import_queue i
    WHERE i.listing_url >= 'https://carsandbids.com/auctions/' || r.lot
      AND i.listing_url < 'https://carsandbids.com/auctions/' || r.lot || 'zzzz'
      AND split_part(split_part(split_part(i.listing_url, '/', 5), '?', 1), '#', 1) = r.lot
    LIMIT 1
  ) IS NULL AND (
    SELECT 1 FROM public.vehicle_events e
    WHERE e.source_platform IN ('cars_and_bids','carsandbids','cars-and-bids')
      AND e.source_listing_id = r.lot AND e.event_status IN ('sold','ended','no_sale','reserve_not_met','unsold')
    LIMIT 1
  ) IS NULL AND (
    -- API archives have separate replay rules. Do not spend on them even
    -- when the URL slug has changed or an event association is missing.
    SELECT 1 FROM public.listing_page_snapshots s
    -- Bound the lookup by the native ID and keep the exact split below.
    -- en_US orders /2005 after 0. Incrementing slash as a byte would miss
    -- every retained year-prefixed slug under that database collation.
    WHERE s.listing_url >= 'https://carsandbids.com/auctions/' || r.lot
      AND s.listing_url < 'https://carsandbids.com/auctions/' || r.lot || 'zzzz'
      AND s.platform = 'carsandbids' AND s.fetch_method = 'cab_v2_api'
      AND s.success AND split_part(s.listing_url, '/', 5) = r.lot
    LIMIT 1
  ) IS NULL
  ORDER BY r.sale_at DESC NULLS LAST, r.first_discovered_at DESC, r.id
  LIMIT 21;
$function$
$main$);

SELECT pg_temp.swap_definition('public.claim_analysis_queue_batch(integer,text,uuid,boolean)', '4ced31b9b7eed2e86cc07ff89202c889', '71c54c83d1e78fd35a261a15e85ad333', $main$
CREATE OR REPLACE FUNCTION public.claim_analysis_queue_batch(p_batch_size integer, p_worker_id text, p_vehicle_id uuid, p_retained_only boolean)
 RETURNS SETOF analysis_queue
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
 IF length(coalesce(p_worker_id,'')) NOT BETWEEN 1 AND 150 OR p_retained_only IS NULL THEN
  RAISE EXCEPTION 'Analysis worker and scope required' USING ERRCODE='22023'; END IF;
 RETURN QUERY WITH candidates AS (
  SELECT q.id FROM public.analysis_queue q WHERE q.request_revision>q.completed_revision AND NOT q.analysis_deferred
   AND (p_vehicle_id IS NULL OR q.vehicle_id=p_vehicle_id)
   AND ((q.status='pending' AND coalesce(q.next_attempt_at,'-infinity')<=clock_timestamp())
    OR (q.status='processing' AND q.lease_expires_at<=clock_timestamp()))
   AND (NOT p_retained_only OR (EXISTS(SELECT FROM public.vehicles v WHERE v.id=q.vehicle_id AND v.is_public=true
    AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
    AND EXISTS(SELECT FROM public.analysis_widgets w WHERE w.is_enabled AND w.slug=ANY(q.widget_slugs)
     AND w.compute_mode='inline_sql' AND w.retained_dispatch_method IN ('registered_source_state_v1','filed_photo_state_v1'))))
  ORDER BY q.priority DESC,CASE WHEN p_retained_only THEN q.retained_last_attempt_at END NULLS FIRST,q.created_at,q.id
  LIMIT greatest(0,least(coalesce(p_batch_size,1),20)) FOR UPDATE SKIP LOCKED
 ) UPDATE public.analysis_queue q SET status='processing',worker_id=p_worker_id,claimed_at=clock_timestamp(),
  lease_expires_at=clock_timestamp()+interval '3 minutes',lease_token=gen_random_uuid(),claimed_revision=q.request_revision,
  claimed_retained_only=p_retained_only,retained_last_attempt_at=CASE WHEN p_retained_only THEN clock_timestamp() ELSE retained_last_attempt_at END,
  claimed_widget_slugs=CASE WHEN p_retained_only THEN ARRAY(SELECT w.slug FROM public.analysis_widgets w
   WHERE w.is_enabled AND w.slug=ANY(q.widget_slugs) AND w.compute_mode='inline_sql'
    AND w.retained_dispatch_method IN ('registered_source_state_v1','filed_photo_state_v1') ORDER BY w.slug) ELSE q.widget_slugs END,
  attempts=q.attempts+1 FROM candidates c WHERE q.id=c.id RETURNING q.*;
END $function$
$main$);

SELECT pg_temp.swap_definition('public.market_pulse_live_houses()', 'cb62f31fa5769fc3ff4417fc95514c15', 'a5680ec49ed8af16bf96b415686e01f7', $main$
CREATE OR REPLACE FUNCTION public.market_pulse_live_houses()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH open_lots AS (
    SELECT v.id, v.year, COALESCE(cm.canonical_name, v.make) AS make, v.model,
           COALESCE(v.high_bid, v.sale_price) AS current_bid,
           v.auction_end_date::timestamptz AS ends_at, v.updated_at, v.created_at AS listed_at,
           v.primary_image_url AS image_url,
           COALESCE((v.origin_metadata->>'no_reserve')::boolean, false) AS no_reserve,
           v.listing_url, v.title, h.house, h.label,
           COALESCE(NULLIF(upper(v.origin_metadata->>'currency'), ''), 'USD') AS currency
    FROM public.vehicles v
    LEFT JOIN public.canonical_makes cm ON cm.id = v.canonical_make_id
    JOIN LATERAL (
      SELECT lh.house, lh.label FROM public.live_board_houses lh
      WHERE lh.enabled AND (v.platform_source = lh.house OR v.listing_url ~* lh.host_pattern)
      ORDER BY (v.listing_url ~* lh.host_pattern) DESC NULLS LAST LIMIT 1
    ) h ON true
    WHERE v.is_public AND v.deleted_at IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.sale_status = 'auction_live'
      AND v.auction_end_date IS NOT NULL
      AND v.auction_end_date::timestamptz > now()
  ),
  houses AS (
    -- On the board while its reader runs: a successful read in the last 30 minutes (live_auction_sources, one row per
    -- house, slug = the house), or, for a house with no such record, a lot write in the last six hours. A quiet sale
    -- writes nothing when no bid moves, so lot writes alone would hide a house the reader is reading every five minutes.
    SELECT o.house, max(o.label) AS label, count(*) AS lots, max(o.updated_at) AS read_at,
           COALESCE(max(src.last_successful_sync) > now() - interval '30 minutes', false)
             OR max(o.updated_at) > now() - interval '6 hours' AS on_board
    FROM open_lots o
    LEFT JOIN public.live_auction_sources src ON src.slug = o.house
    GROUP BY o.house
  )
  SELECT jsonb_build_object(
    'columns', jsonb_build_array(
      'id', 'year', 'make', 'model', 'current_bid', 'ends_at', 'updated_at', 'listed_at',
      'image_url', 'no_reserve', 'listing_url', 'title', 'house', 'currency'),
    'houses', COALESCE((SELECT jsonb_agg(jsonb_build_object('house', house, 'label', label, 'lots', lots, 'read_at', read_at, 'on_board', on_board)
                                         ORDER BY on_board DESC, lots DESC) FROM houses), '[]'::jsonb),
    'auctions', COALESCE((
      SELECT jsonb_agg(jsonb_build_array(
               o.id, o.year, o.make, o.model, o.current_bid, o.ends_at, o.updated_at, o.listed_at,
               o.image_url, o.no_reserve, o.listing_url, o.title, o.house, o.currency)
             ORDER BY o.ends_at)
      FROM open_lots o JOIN houses hs USING (house) WHERE hs.on_board), '[]'::jsonb)
  );
$function$
$main$);

SELECT pg_temp.swap_definition('public.record_asset_lots(text,jsonb)', '713aa4a8c3dbffa252babddf35ee58b7', '80c74fb2d474d9926c0d00a43dc2c732', $main$
CREATE OR REPLACE FUNCTION public.record_asset_lots(p_source_slug text, p_lots jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE
  src record; l jsonb; aid uuid; prior_id uuid; ikey text; atype text; sid text; method text; hash text; obs_at timestamptz;
  obs_basis text; sd jsonb; inserted_asset boolean; new_obs uuid; ext text;
  n_in integer := 0; n_assets_new integer := 0; n_assets_existing integer := 0; n_obs_new integer := 0; n_obs_same integer := 0;
  n_superseded integer := 0; n_refused integer := 0; refused jsonb := '[]'::jsonb;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'record_asset_lots is service-only' USING ERRCODE = '42501';
  END IF;
  IF jsonb_typeof(p_lots) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lots) > 500 THEN
    RAISE EXCEPTION 'p_lots must be a JSON array of at most 500 lots' USING ERRCODE = '22023';
  END IF;
  SELECT s.id, s.slug, coalesce(s.base_trust_score, 0.5) AS trust INTO src FROM public.observation_sources s WHERE s.slug = p_source_slug;
  IF src.id IS NULL THEN
    RAISE EXCEPTION 'unknown observation source %', p_source_slug USING ERRCODE = '22023';
  END IF;

  FOR l IN SELECT x FROM jsonb_array_elements(p_lots) x LOOP
    n_in := n_in + 1;
    ikey := nullif(btrim(l->>'identity_key'), '');
    atype := nullif(btrim(l->>'asset_type'), '');
    sid := nullif(btrim(l->>'source_identifier'), '');
    method := coalesce(nullif(btrim(l->>'extraction_method'), ''), 'asset_lot_v1');
    IF ikey IS NULL OR ikey !~ ('^' || src.slug || ':[A-Za-z0-9_.-]{1,80}$')
       OR atype IS NULL OR atype NOT IN ('artwork', 'automobilia', 'memorabilia')
       OR sid IS NULL OR nullif(btrim(l->>'title'), '') IS NULL
       OR NOT ((l->>'observed_at') ~ '^\d{4}-\d{2}-\d{2}T') THEN
      n_refused := n_refused + 1;
      refused := refused || jsonb_build_array(left(coalesce(ikey, sid, '?'), 120));
      CONTINUE;
    END IF;
    obs_at := (l->>'observed_at')::timestamptz;
    obs_basis := coalesce(nullif(l->>'observed_at_basis', ''), 'index_read');

    -- The asset: one row per presentation. The house's category is a claim in attributes; the type is ours.
    inserted_asset := false;
    INSERT INTO public.assets (asset_type, title, description, status, visibility, attributes)
    VALUES (atype, left(l->>'title', 500), NULL, 'active', 'public',
      jsonb_strip_nulls(jsonb_build_object(
        'identity_key', ikey, 'identity_basis', 'lot_presentation', 'source', src.slug,
        'house_category', l->>'department_name', 'house_category_code', l->>'department_code',
        'first_lot', sid, 'first_seen_at', obs_at)))
    ON CONFLICT ((attributes->>'identity_key')) WHERE attributes ? 'identity_key' DO NOTHING
    RETURNING id INTO aid;
    IF aid IS NOT NULL THEN
      inserted_asset := true; n_assets_new := n_assets_new + 1;
    ELSE
      SELECT a.id INTO aid FROM public.assets a WHERE a.attributes->>'identity_key' = ikey;
      n_assets_existing := n_assets_existing + 1;
    END IF;

    -- The lot as testimony. The hash is the result as the house states it; a changed result appends and supersedes.
    sd := jsonb_strip_nulls(jsonb_build_object(
      'department_code', l->>'department_code', 'department_name', l->>'department_name',
      'house_group', l->>'house_group', 'lot_number', l->>'lot_number',
      'sale_key', l->>'sale_key', 'sale_name', l->>'sale_name', 'sale_ends_at', l->>'sale_ends_at',
      'result', coalesce(l->>'result', 'unknown'), 'price_basis', l->>'price_basis',
      'hammer_price', l->'hammer_price', 'hammer_premium', l->'hammer_premium', 'high_bid', l->'high_bid',
      'estimate_low', l->'estimate_low', 'estimate_high', l->'estimate_high', 'currency', l->>'currency',
      'lines', l->'lines', 'symbols', l->'symbols', 'image_url', l->>'image_url', 'footnotes', l->>'footnotes',
      'country', l->>'country', 'observed_at_basis', obs_basis, 'ts_page', l->'ts_page', 'ts_pass', l->'ts_pass',
      'price_semantics', l->'price_semantics', 'premium_schedule', l->'premium_schedule',
      'symbols_printed', l->'symbols_printed', 'symbols_basis', l->>'symbols_basis',
      'identity_basis', 'lot_presentation'));
    -- The v2 hash, extended only when a lot carries one of the new statements: a lot without them (every Bonhams row) hashes
    -- exactly as before, so nothing already landed is re-superseded. Symbols read later from a lot page land as a new version.
    ext := CASE WHEN sd ?| ARRAY['price_semantics', 'premium_schedule', 'symbols_basis'] THEN concat_ws('|',
      sd->'price_semantics'->>'reading', sd->'premium_schedule'->>'schedule', sd->'premium_schedule'->>'site', sd->>'symbols_basis',
      (SELECT string_agg(coalesce(x->>'code', '') || ':' || coalesce(x->>'version', ''), ',' ORDER BY ord)
         FROM jsonb_array_elements(CASE WHEN jsonb_typeof(sd->'symbols_printed') = 'array' THEN sd->'symbols_printed' ELSE '[]'::jsonb END) WITH ORDINALITY e(x, ord))) END;
    hash := md5(concat_ws('|', ikey, sid, method, sd->>'result', sd->>'hammer_price', sd->>'hammer_premium',
      sd->>'estimate_low', sd->>'estimate_high', sd->>'sale_ends_at', sd->>'high_bid') || coalesce('|' || ext, ''));

    SELECT o.id INTO prior_id FROM public.asset_observations o
      WHERE o.asset_id = aid AND o.kind = 'auction_lot' AND o.source_identifier = sid AND o.extraction_method = method
        AND o.superseded_by IS NULL
      ORDER BY o.created_at DESC LIMIT 1;

    INSERT INTO public.asset_observations (asset_id, source_id, kind, observed_at, content_text, structured_data, content_hash,
      confidence, source_url, source_identifier, extraction_method, supersedes)
    VALUES (aid, src.id, 'auction_lot', obs_at, left(l->>'catalog_text', 8000), sd, hash, src.trust, l->>'source_url', sid, method,
      CASE WHEN prior_id IS NOT NULL THEN prior_id END)
    ON CONFLICT (asset_id, source_identifier, extraction_method, content_hash) WHERE kind = 'auction_lot' DO NOTHING
    RETURNING id INTO new_obs;
    IF new_obs IS NULL THEN
      n_obs_same := n_obs_same + 1;
    ELSE
      n_obs_new := n_obs_new + 1;
      IF prior_id IS NOT NULL THEN
        UPDATE public.asset_observations SET superseded_by = new_obs WHERE id = prior_id AND superseded_by IS NULL;
        n_superseded := n_superseded + 1;
      END IF;
      IF NOT inserted_asset THEN UPDATE public.assets SET updated_at = now() WHERE id = aid; END IF;
    END IF;
    aid := NULL; prior_id := NULL; new_obs := NULL;
  END LOOP;

  RETURN jsonb_build_object('source_id', src.id, 'source_slug', src.slug, 'in', n_in, 'assets_new', n_assets_new,
    'assets_existing', n_assets_existing, 'observations_new', n_obs_new, 'observations_same', n_obs_same,
    'observations_superseded', n_superseded, 'refused', n_refused, 'refused_keys', refused);
END $function$
$main$);

SELECT pg_temp.swap_definition('public.vehicle_part_installation_evidence(uuid)', '72c66edc108f69c5a0cb70c65300d7d9', '3d9beeeb442f034652bf7dd50897515c', $main$
CREATE OR REPLACE FUNCTION public.vehicle_part_installation_evidence(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH v AS (
    SELECT v.id
      FROM public.vehicles v
     WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
       AND (v.is_public IS TRUE OR auth.role() = 'service_role' OR (auth.uid() IS NOT NULL AND (v.user_id = auth.uid()
            OR v.owner_id = auth.uid() OR v.uploaded_by = auth.uid() OR public.vehicle_user_has_access(v.id, auth.uid()))))),
  l AS (
    -- the part lines of vehicle_build_reconstruction: a priced line with no part number whose words are work is shop work
    SELECT k.item_id, k.receipt_id, k.anchor_date, k.description, lower(k.description) AS dl,
           coalesce(public.receipt_line_system(k.description), 'unplaced') AS system_key
      FROM (SELECT w.item_id, w.receipt_id, w.anchor_date, w.description,
                   CASE WHEN w.line_kind = 'part' AND w.part_number IS NULL AND lower(w.description) ~
                          '\y(check and repair|repair|rebuild|install(ation)?|alignment|labor|surface heads?|polish crank|valve job|hang pistons?|block package|machine work|mount and balance)\y'
                        THEN 'service' ELSE w.line_kind END AS line_kind
              FROM v CROSS JOIN LATERAL public.receipt_work_lines(v.id) w) k
     WHERE k.line_kind = 'part'),
  lr AS (
    SELECT l.*, r.rule, r.key_re, r.label_re, r.label_not_re, r.basis,
           public.part_text_side(l.description) AS line_side, public.part_text_level(l.description) AS line_level
      FROM l LEFT JOIN LATERAL (SELECT x.* FROM public.part_installation_rules() x WHERE l.dl ~ x.line_re ORDER BY x.ord LIMIT 1) r ON true),
  rd AS (
    -- the current reviewed reading of each photograph a visitor may see, when it shows the assembled car
    SELECT DISTINCT ON (i.id) i.id AS image_id, i.image_url, i.taken_at, o.id AS observation_id, o.structured_data AS sd,
           public.photo_reading_is_print(o.structured_data) AS is_print,
           o.structured_data ->> 'build_phase_guess' AS phase
      FROM v JOIN public.vehicle_observations o ON o.vehicle_id = v.id
      JOIN public.vehicle_images i ON i.id = (o.structured_data ->> 'image_id')::uuid AND i.vehicle_id = v.id
     WHERE o.extraction_method = 'reviewed_image_analysis_v1' AND o.is_superseded IS NOT TRUE
       AND o.structured_data ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       AND public.vehicle_image_gallery_eligible(i) AND coalesce(i.is_sensitive, false) = false
       AND coalesce(i.is_duplicate, false) = false AND coalesce(i.is_superseded, false) = false
       AND o.structured_data #>> '{state_observations,completeness}' = 'assembled'
       AND coalesce(o.structured_data ->> 'build_phase_guess', '') NOT IN ('teardown', 'metalwork', 'paint_prep', 'paint_application')
     ORDER BY i.id, o.id),
  ev0 AS (
    -- what each photograph's readings say, as the reading's own words: component labels, and part-keyed statements
    SELECT rd.image_id, rd.image_url, CASE WHEN rd.is_print THEN NULL ELSE rd.taken_at::date END AS day, rd.is_print, rd.phase,
           rd.observation_id, NULL::text AS part_key, NULL::text AS part_side, c ->> 'label' AS words
      FROM rd CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(rd.sd -> 'components_seen') = 'array'
                                                          THEN rd.sd -> 'components_seen' ELSE '[]'::jsonb END) c
     WHERE jsonb_typeof(c -> 'label') = 'string'
    UNION ALL
    SELECT rd.image_id, rd.image_url, CASE WHEN rd.is_print THEN NULL ELSE rd.taken_at::date END, rd.is_print, rd.phase,
           o.id, o.structured_data ->> 'part_key', o.structured_data ->> 'part_side', o.structured_data ->> 'source_text'
      FROM v JOIN public.vehicle_observations o ON o.vehicle_id = v.id
      JOIN rd ON rd.image_id = (o.structured_data ->> 'image_id')::uuid
     WHERE o.extraction_method = 'photo_map_harvest_v1' AND o.is_superseded IS NOT TRUE
       AND o.structured_data ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       AND nullif(o.structured_data ->> 'part_key', '') IS NOT NULL),
  ev AS (
    SELECT ev0.*, lower(coalesce(ev0.words, '')) AS txt,
           coalesce(public.part_text_side(ev0.words),
                    CASE lower(ev0.part_side) WHEN 'left' THEN 'left' WHEN 'driver' THEN 'left' WHEN 'right' THEN 'right' WHEN 'passenger' THEN 'right' END) AS ev_side,
           public.part_text_level(ev0.words) AS ev_level
      FROM ev0),
  mr AS (
    -- one row per (line, photograph): the reading whose words name the part (words preferred over a key)
    SELECT DISTINCT ON (lr.item_id, e.image_id) lr.item_id, e.image_id, e.image_url, e.day, e.is_print, e.phase, e.observation_id, e.part_key,
           e.words, coalesce(lr.key_re IS NOT NULL AND e.part_key ~ lr.key_re, false) AS by_key,
           NULL::uuid AS request_id, NULL::numeric AS answer_confidence, false AS by_answer
      FROM lr JOIN ev e ON lr.rule IS NOT NULL
       -- a part-keyed reading counts by its key alone (its statement often names neighbours); a component label counts by its words
       AND (CASE WHEN e.part_key IS NOT NULL THEN lr.key_re IS NOT NULL AND e.part_key ~ lr.key_re
                 ELSE lr.label_re IS NOT NULL AND e.txt ~ lr.label_re AND (lr.label_not_re IS NULL OR e.txt !~ lr.label_not_re) END)
       -- not a part off the car, loose, or in the background
       AND e.txt !~ '\y(loose|detached|absent|reproduction|box|background|printed|print|upper photograph|lower photograph|without|possibly|probably|no visible|not visible)\y'
       AND NOT (lr.line_side IS NOT NULL AND e.ev_side IS NOT NULL AND lr.line_side <> e.ev_side)
       AND NOT (lr.line_level IS NOT NULL AND e.ev_level IS NOT NULL AND lr.line_level <> e.ev_level)
       -- a photograph taken before the receipt cannot show that purchase; a print carries no day and is kept apart
       AND (e.is_print OR lr.anchor_date IS NULL OR e.day >= lr.anchor_date)
     ORDER BY lr.item_id, e.image_id, coalesce(lr.key_re IS NOT NULL AND e.part_key ~ lr.key_re, false), e.observation_id),
  current_receipt_judgments AS MATERIALIZED (SELECT * FROM public.receipt_work_current_judgments(p_vehicle_id)),
  aq0 AS (
    -- current answered "is the part on this receipt line visible" questions for this vehicle: not cancelled, withdrawn or superseded
    SELECT q.id AS request_id, q.answer AS ans, (q.params #>> '{context,item_id}')::uuid AS item_id
      FROM v JOIN public.evidence_judgment_requests q ON q.vehicle_id = v.id JOIN current_receipt_judgments cq ON cq.judgment_id = q.id
     WHERE q.question_kind = 'receipt_part_visible' AND q.status = 'answered' AND q.superseded_by IS NULL AND q.cancelled_at IS NULL
       AND q.params #>> '{context,item_id}' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
  aq AS (
    -- a yes answer counts only through a photograph that passes the same gates as a reading (rd), on or after the receipt day
    SELECT lr.item_id, rd.image_id, rd.image_url, CASE WHEN rd.is_print THEN NULL ELSE rd.taken_at::date END AS day, rd.is_print, rd.phase,
           NULL::uuid AS observation_id, NULL::text AS part_key, nullif(left(btrim(aq0.ans ->> 'quote'), 300), '') AS words, false AS by_key,
           aq0.request_id, CASE WHEN aq0.ans ->> 'confidence' ~ '^[0-9.]+$' THEN (aq0.ans ->> 'confidence')::numeric END AS answer_confidence, true AS by_answer
      FROM aq0 JOIN lr ON lr.item_id = aq0.item_id
      JOIN rd ON rd.image_id = CASE WHEN aq0.ans ->> 'image_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN (aq0.ans ->> 'image_id')::uuid END
     WHERE aq0.ans ->> 'visible' = 'yes' AND (rd.is_print OR lr.anchor_date IS NULL OR rd.taken_at::date >= lr.anchor_date)),
  asked AS (
    -- a "no" or "cannot tell" is not evidence of absence; it is only counted, so a page can say "asked, not visible in the frames checked"
    SELECT item_id, count(*) AS n, count(*) FILTER (WHERE ans ->> 'visible' = 'no') AS n_no FROM aq0 GROUP BY item_id),
  m0 AS (
    SELECT DISTINCT ON (u.item_id, u.image_id) u.*
      FROM (SELECT * FROM mr UNION ALL SELECT * FROM aq) u
     ORDER BY u.item_id, u.image_id, u.by_answer, u.by_key, u.observation_id),
  m AS (
    SELECT m0.*, row_number() OVER (PARTITION BY m0.item_id ORDER BY m0.is_print, m0.by_answer, m0.by_key, m0.day, m0.image_id) AS rn
      FROM m0),
  st AS (
    SELECT lr.item_id, lr.receipt_id, lr.anchor_date, lr.system_key, lr.rule, lr.basis, lr.description,
           coalesce(a.n, 0) AS asked, coalesce(a.n_no, 0) AS asked_no, coalesce(bool_or(m.by_answer), false) AS has_answer,
           count(m.image_id) FILTER (WHERE NOT m.is_print) AS dated_images, count(m.image_id) FILTER (WHERE m.is_print) AS print_images,
           min(m.day) AS first_day, max(m.day) AS last_day,
           CASE WHEN count(m.image_id) FILTER (WHERE NOT m.is_print) > 0 THEN 'seen'
                WHEN count(m.image_id) > 0 THEN 'seen_in_prints_only'
                ELSE 'not_photographed' END AS status,
           CASE WHEN count(m.image_id) > 0 THEN NULL WHEN lr.rule IS NULL THEN 'no rule names this part'
                ELSE 'rule found no qualifying photograph reading' END AS reason,
           coalesce(jsonb_agg(jsonb_build_object(
             'image_id', m.image_id, 'image_url', m.image_url, 'day', m.day, 'is_print', m.is_print, 'build_phase', m.phase,
             'part_key', m.part_key, 'matched_on', CASE WHEN m.by_answer THEN 'answered_question' WHEN m.by_key THEN 'part_key' ELSE 'reading words' END,
             'reading', nullif(left(btrim(public.text_redact_contact(m.words)), 300), ''), 'observation_id', m.observation_id,
             'request_id', m.request_id, 'answer_confidence', m.answer_confidence)
             ORDER BY m.rn) FILTER (WHERE m.rn <= 4), '[]'::jsonb) AS seen
      FROM lr LEFT JOIN m ON m.item_id = lr.item_id LEFT JOIN asked a ON a.item_id = lr.item_id
     GROUP BY lr.item_id, lr.receipt_id, lr.anchor_date, lr.system_key, lr.rule, lr.basis, lr.description, a.n, a.n_no)
  SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM v) THEN NULL ELSE jsonb_build_object(
    'function', 'vehicle_part_installation_evidence', 'version', 1, 'vehicle_id', p_vehicle_id, 'as_of', statement_timestamp(),
    'limitation', 'A photograph that shows a part is evidence that kind of part is on the car on that photograph''s day. It does not prove that the unit on the receipt is the unit fitted, and a part no photograph shows is not shown to be absent. Photographs of printed sheets carry no day.',
    'rule', 'Each current receipt part line is read for the part its words name. A photograph counts only when its reading names that same part (a part key or its own words), shows the assembled car, is taken on or after the receipt day, and is gallery-eligible and not sensitive. A line no rule names, or no reading matches, is not photographed unless a current answered visibility question for that line says visible in one of those photographs. An answer of not visible or cannot tell is counted (asked) but is never evidence of absence. Nothing is guessed from the car system alone.',
    'totals', jsonb_build_object(
      'part_lines', (SELECT count(*) FROM st),
      'lines_seen', (SELECT count(*) FROM st WHERE status = 'seen'),
      'lines_seen_in_prints_only', (SELECT count(*) FROM st WHERE status = 'seen_in_prints_only'),
      'lines_not_photographed', (SELECT count(*) FROM st WHERE status = 'not_photographed'),
      'lines_without_rule', (SELECT count(*) FROM st WHERE rule IS NULL),
      'lines_seen_by_answer', (SELECT count(*) FROM st WHERE has_answer),
      'lines_asked', (SELECT count(*) FROM st WHERE asked > 0),
      'photographs_read', (SELECT count(*) FROM rd)),
    'by_system', (SELECT coalesce(jsonb_agg(jsonb_build_object('system_key', g.system_key, 'part_lines', g.n, 'lines_seen', g.seen,
                    'lines_seen_in_prints_only', g.prints, 'lines_not_photographed', g.n - g.seen - g.prints)
                    ORDER BY g.n DESC, g.system_key), '[]'::jsonb)
                    FROM (SELECT system_key, count(*) AS n, count(*) FILTER (WHERE status = 'seen') AS seen,
                                 count(*) FILTER (WHERE status = 'seen_in_prints_only') AS prints FROM st GROUP BY system_key) g),
    'lines', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'item_id', s.item_id, 'receipt_id', s.receipt_id, 'system_key', s.system_key, 'day', s.anchor_date,
                -- supplier text embeds list prices; they are dropped here and no amount is returned to anyone
                'description', nullif(left(btrim(public.text_redact_contact(
                    regexp_replace(s.description, ';? *\ylist *\$?[0-9][0-9,]*(\.[0-9]+)?', '', 'gi'))), 500), ''),
                'status', s.status, 'reason', s.reason, 'rule', s.rule,
                'match_basis', CASE WHEN s.rule IS NULL AND NOT s.has_answer THEN NULL
                                    ELSE concat_ws('; ', CASE WHEN s.rule IS NOT NULL THEN 'rule ' || s.rule || ': a photograph reading ' || s.basis || ' (part key or the reading''s own words), on or after the receipt day' END,
                                      CASE WHEN s.has_answer THEN 'answered question: a current answer says the part is visible in the cited photograph (answer quote shown)' END) END,
                'asked', s.asked, 'asked_not_visible', s.asked_no,
                'seen_images', s.dated_images + s.print_images, 'first_day', s.first_day, 'last_day', s.last_day, 'seen', s.seen)
                ORDER BY s.system_key, s.anchor_date NULLS LAST, s.item_id), '[]'::jsonb) FROM st s)) END
$function$
$main$);

COMMIT;
