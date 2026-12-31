-- data-backfill 2026-12-20: three fixes from review of PR 5173.
--
-- 1. Visibility. vehicle_model_text_decode_fleet_tick_v1 (20261220152000) walked every live vehicle, private ones
--    included, into vehicle_model_text_decodes, which anon and authenticated read with USING (true). Measured
--    2026-12-20 15:15 UTC: 5,135 rows for vehicles with is_public false, all written by the fleet sweep since 14:30.
--    Fix: the writer admits public vehicles only; the read policy follows the parent vehicle's current visibility, so
--    a vehicle made private later drops out too; the rows written for private vehicles are removed (re-derivable).
-- 2. Arrival. trg_key_auction_events_on_identity_arrival keeps WHEN (NEW.platform = 'bat') for now; widening it waits
--    on cross-source open-handle indexes (see below).
-- 3. Cursor. retained_listing_profile_enqueue_tick keyed its cursor on source_identifier alone; that is not unique per
--    source, so a batch boundary inside one identifier skipped the rest of it. The cursor is now (source_identifier, id).
--    The profile was still disabled, so nothing was skipped in production.
-- 5. Verdicts. retained_projection_input_fps_v fingerprinted the source row but not its retained_listing_source_profiles
--    row, so tightening a profile left graded verdicts looking fresh. The profile row joins the v2 fingerprint (every
--    profile-admitted projection is graded after this, so v2); concat_ws drops the NULL for a source with no profile,
--    so existing fingerprints do not change. v1 stays byte-identical to retained_projection_input_fps.
-- 6. Writers. A profile-named (source, extraction_method) listing is written by the service role only (see below).
-- 4. Grants. The four control tables added today were created without explicit RLS or REVOKE in these files.
--    In production RLS was already on with no policies (checked 15:22 UTC), so anon and authenticated could not
--    read or change rows; this states it in the migration so other environments match.
SET lock_timeout = '3s';
SET statement_timeout = '110s';

-- 1. Visibility
CREATE OR REPLACE FUNCTION public.vehicle_model_text_decode_fleet_tick_v1(p_scan integer DEFAULT 4000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE c_sweep constant text := 'vehicle-model-text-decode-fleet';
        v_ver text; v_after uuid; v_last uuid; v_scanned int; v_n int := 0; v_t0 timestamptz := clock_timestamp();
        ids uuid[]; b text[]; fk text[]; fam text[]; txt text[];
BEGIN
  IF p_scan IS NULL OR p_scan NOT BETWEEN 1 AND 20000 THEN RAISE EXCEPTION 'scan 1..20000'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext(c_sweep)) THEN RETURN jsonb_build_object('skipped','locked'); END IF;
  INSERT INTO public.standing_sweep_cursors(sweep) VALUES (c_sweep) ON CONFLICT DO NOTHING;
  SELECT nullif(last_result->>'after','')::uuid INTO v_after FROM public.standing_sweep_cursors WHERE sweep=c_sweep FOR UPDATE;
  v_ver := public.model_text_rules_version_v1();

  CREATE TEMP TABLE IF NOT EXISTS _mtd_scan (id uuid, make text, model text, series text, trim text, title text, is_public boolean) ON COMMIT DROP;
  TRUNCATE _mtd_scan;
  INSERT INTO _mtd_scan
  SELECT v.id, v.make, v.model, v.series, v.trim, COALESCE(v.listing_title, v.title), v.is_public
    FROM public.vehicles v
   WHERE (v_after IS NULL OR v.id > v_after) AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
   ORDER BY v.id LIMIT p_scan;
  GET DIAGNOSTICS v_scanned = ROW_COUNT;
  SELECT id INTO v_last FROM _mtd_scan ORDER BY id DESC LIMIT 1;

  WITH todo AS (
    SELECT DISTINCT ON (s.id) s.id, nd.brand, nd.family_key, nd.family,
           btrim(concat_ws(' ', NULLIF(btrim(s.model), ''), NULLIF(btrim(s.series), ''), NULLIF(btrim(s.trim), ''),
                           NULLIF(btrim(s.title), ''))) AS txt
      FROM _mtd_scan s
      JOIN public.mv_model_family_names f ON f.make_l = lower(btrim(s.make)) AND f.model_l = lower(btrim(s.model))
      JOIN public.model_name_decodes nd
        ON nd.family_key = f.family_id::text AND nd.model_key = lower(btrim(s.model)) AND nd.curated
      LEFT JOIN public.vehicle_model_text_decodes x ON x.vehicle_id = s.id
     WHERE s.is_public IS TRUE
       AND (x.vehicle_id IS NULL OR x.rules_version <> v_ver)
     ORDER BY s.id)
  SELECT array_agg(t.id ORDER BY t.id), array_agg(t.brand ORDER BY t.id), array_agg(t.family_key ORDER BY t.id),
         array_agg(t.family ORDER BY t.id), array_agg(t.txt ORDER BY t.id)
    INTO ids, b, fk, fam, txt FROM todo t WHERE t.txt <> '';

  IF ids IS NOT NULL THEN
    INSERT INTO public.vehicle_model_text_decodes AS t (vehicle_id, brand, family_key, model_text, trim_code, trim_label, trim_match,
      trim_rule_id, badge_held_by, slots, rules_version, decoded_at)
    SELECT ids[x.ord], b[x.ord], fk[x.ord], txt[x.ord],
           CASE WHEN x.badge_held_by IS NULL THEN x.slots #>> '{trim,code}' END,
           CASE WHEN x.badge_held_by IS NULL THEN x.slots #>> '{trim,label}' END,
           x.slots #>> '{trim,match}',
           CASE WHEN x.badge_held_by IS NULL THEN (x.slots #>> '{trim,rule_id}')::uuid END,
           x.badge_held_by, COALESCE(x.slots, '{}'::jsonb), v_ver, now()
      FROM public.model_text_decode_v1(b, fam, txt) x
    ON CONFLICT (vehicle_id) DO UPDATE SET
      brand = EXCLUDED.brand, family_key = EXCLUDED.family_key, model_text = EXCLUDED.model_text,
      trim_code = EXCLUDED.trim_code, trim_label = EXCLUDED.trim_label, trim_match = EXCLUDED.trim_match,
      trim_rule_id = EXCLUDED.trim_rule_id, badge_held_by = EXCLUDED.badge_held_by, slots = EXCLUDED.slots,
      rules_version = EXCLUDED.rules_version, decoded_at = EXCLUDED.decoded_at;
    GET DIAGNOSTICS v_n = ROW_COUNT;
  END IF;

  UPDATE public.standing_sweep_cursors
     SET last_result = jsonb_build_object('after', CASE WHEN v_scanned < p_scan THEN '' ELSE v_last::text END,
                                          'scanned', v_scanned, 'decoded', v_n, 'rules_version', v_ver,
                                          'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000)),
         passes = passes + CASE WHEN v_scanned < p_scan THEN 1 ELSE 0 END,
         updated_at = now()
   WHERE sweep = c_sweep;
  RETURN jsonb_build_object('scanned', v_scanned, 'decoded', v_n, 'after', v_last,
                            'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
END $function$;
COMMENT ON FUNCTION public.vehicle_model_text_decode_fleet_tick_v1(integer) IS
'Standing writer of vehicle_model_text_decodes over every live public vehicle (is_public true; keyset by id, cursor in standing_sweep_cursors, wraps). Family from mv_model_family_names, decode only for curated model_name_decodes names, same decoder and rules version as vehicle_model_text_decode_tick_v1. Added 2026-12-20, public-only since 20261220171000 (data-backfill).';
REVOKE ALL ON FUNCTION public.vehicle_model_text_decode_fleet_tick_v1(integer) FROM PUBLIC, anon, authenticated, service_role;

DROP POLICY IF EXISTS vehicle_model_text_decodes_public_read ON public.vehicle_model_text_decodes;
CREATE POLICY vehicle_model_text_decodes_public_read ON public.vehicle_model_text_decodes
  FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_model_text_decodes.vehicle_id AND v.is_public IS TRUE));

-- Only rows written since the fleet sweep began (2026-12-20) can belong to a vehicle that is not public; the policy
-- above already hides any other. Applied by hand at 15:40 UTC (6,239 rows); a re-run finds none.
DELETE FROM public.vehicle_model_text_decodes d
 WHERE d.decoded_at >= '2026-12-20 14:00+00'
   AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = d.vehicle_id AND v.is_public IS TRUE);

-- 2. Arrival
-- 2. Arrival: not changed here. Widening trg_key_auction_events_on_identity_arrival needs open-handle indexes that
--    cover every source (the existing ones are BaT-only partial indexes); building them takes CREATE INDEX
--    CONCURRENTLY outside a migration. See supabase/sql/after_merge_identity_arrival_all_platforms.sql. Until then
--    the per-minute key-auction-event-identities sweep keys Cars & Bids and PCarMarket lots.

-- 3. Cursor
CREATE OR REPLACE FUNCTION public.retained_listing_profile_enqueue_tick(p_batch integer DEFAULT 200)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE c_sweep constant text := 'retained-listing-profile-enqueue'; r record; v_cur jsonb; v_key text;
        v_after_i text; v_after_id uuid; v_ids uuid[]; v_last_i text; v_last_id uuid; v_seen int;
        v_queued int := 0; v_out jsonb := '{}'::jsonb; v_done boolean;
BEGIN
  IF p_batch IS NULL OR p_batch NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'batch 1..500'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext(c_sweep)) THEN RETURN jsonb_build_object('skipped','locked'); END IF;
  INSERT INTO public.standing_sweep_cursors(sweep, last_result) VALUES (c_sweep, '{}'::jsonb) ON CONFLICT DO NOTHING;
  SELECT coalesce(last_result, '{}'::jsonb) INTO v_cur FROM public.standing_sweep_cursors WHERE sweep = c_sweep FOR UPDATE;
  v_done := true;
  FOR r IN SELECT f.source_slug, f.extraction_method, s.id AS source_id FROM public.retained_listing_source_profiles f
             JOIN public.observation_sources s ON s.slug = f.source_slug WHERE f.enabled LOOP
    v_key := r.source_slug || '/' || r.extraction_method;
    v_after_i := coalesce(v_cur->'after'->v_key->>'i', '');
    v_after_id := coalesce(nullif(v_cur->'after'->v_key->>'id', '')::uuid, '00000000-0000-0000-0000-000000000000'::uuid);
    WITH b AS MATERIALIZED (
      SELECT o.id, o.extraction_method, o.kind, o.is_superseded, o.source_identifier
        FROM public.vehicle_observations o
       WHERE o.source_id = r.source_id AND (o.source_identifier, o.id) > (v_after_i, v_after_id)
       ORDER BY o.source_identifier, o.id LIMIT p_batch)
    SELECT array_agg(b.id) FILTER (WHERE b.extraction_method = r.extraction_method AND b.kind::text = 'listing' AND b.is_superseded IS FALSE),
           count(*),
           (SELECT b2.source_identifier FROM b b2 ORDER BY b2.source_identifier DESC, b2.id DESC LIMIT 1),
           (SELECT b2.id FROM b b2 ORDER BY b2.source_identifier DESC, b2.id DESC LIMIT 1)
      INTO v_ids, v_seen, v_last_i, v_last_id
      FROM b;
    IF v_ids IS NOT NULL AND cardinality(v_ids) > 0 THEN
      v_queued := v_queued + public.enqueue_retained_listing_properties(v_ids);
    END IF;
    IF v_seen < p_batch THEN
      v_out := jsonb_set(v_out, ARRAY[v_key], jsonb_build_object('i', '', 'id', ''));
    ELSE
      v_done := false;
      v_out := jsonb_set(v_out, ARRAY[v_key], jsonb_build_object('i', v_last_i, 'id', v_last_id));
    END IF;
  END LOOP;
  UPDATE public.standing_sweep_cursors
     SET last_result = jsonb_build_object('after', v_out, 'queued', v_queued),
         passes = passes + CASE WHEN v_done THEN 1 ELSE 0 END, updated_at = now()
   WHERE sweep = c_sweep;
  RETURN jsonb_build_object('queued', v_queued, 'after', v_out, 'pass_done', v_done);
END $function$;
COMMENT ON FUNCTION public.retained_listing_profile_enqueue_tick(integer) IS 'Standing sweep: walks each enabled retained_listing_source_profiles source by (source_identifier, id) and hands listing observations to enqueue_retained_listing_properties (the same call the insert trigger makes). Idempotent: work rows are ON CONFLICT DO NOTHING. 2026-12-20; composite cursor since 20261220171000.';
REVOKE ALL ON FUNCTION public.retained_listing_profile_enqueue_tick(integer) FROM PUBLIC, anon, authenticated, service_role;

-- 4. Grants
-- Only when needed: the sweeps hold row locks on standing_sweep_cursors every minute, so an unconditional ALTER TABLE
-- would wait on them. Production already matches (applied by hand 2026-12-20 16:00 UTC).
DO $grants$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['auction_source_identity_platforms','standing_sweep_cursors',
                           'retained_listing_source_profiles','index_lot_page_reads'] LOOP
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = ('public.' || t)::regclass) THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    END IF;
    IF has_table_privilege('anon', 'public.' || t, 'SELECT,INSERT,UPDATE,DELETE')
       OR has_table_privilege('authenticated', 'public.' || t, 'SELECT,INSERT,UPDATE,DELETE') THEN
      EXECUTE format('REVOKE ALL ON TABLE public.%I FROM PUBLIC, anon, authenticated', t);
    END IF;
  END LOOP;
END
$grants$;

-- 5. Verdicts
CREATE OR REPLACE FUNCTION public.retained_projection_input_fps_v(p_ids uuid[], p_force_v2 boolean DEFAULT false)
 RETURNS TABLE(projection_id uuid, fp_version smallint, input_fp text, p_time timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  -- Each id is fingerprinted with the version its stored verdict carries (v1 rows stay comparable as v1); ids with no
  -- verdict, or p_force_v2 (grading), get v2. CASE evaluates only the needed formula.
  SELECT o.id, z.ver,
         CASE WHEN z.ver = 1 THEN
           md5(concat_ws('|',
             p.xmin::text, p.ctid::text,
             ROW(o.is_superseded, o.agent_cost_cents, o.agent_model)::text,
             ROW(v.id, v.is_public, v.deleted_at, v.listing_kind, v.listing_url, v.discovery_url, v.year, v.make, v.model)::text,
             s::text, r::text, sp::text,
             ROW(n1.id, n1.success, n1.http_status, n1.platform, n1.listing_url, n1.html_sha256, n1.metadata, n1.fetched_at, n1.created_at)::text,
             ROW(n2.id, n2.success, n2.http_status, n2.platform, n2.listing_url, n2.html_sha256, n2.metadata, n2.fetched_at, n2.created_at)::text))
         ELSE
           md5(concat_ws('|', 'v2',
             p.xmin::text,
             ROW(o.is_superseded, o.agent_cost_cents, o.agent_model)::text,
             ROW(v.id, v.is_public, v.deleted_at, v.listing_kind, v.listing_url, v.discovery_url, v.year, v.make, v.model)::text,
             s::text, r::text, sp::text,
             ROW(n1.id, n1.success, n1.http_status, n1.platform, n1.listing_url, n1.html_sha256,
                 n1.metadata->>'vehicle_id', n1.metadata->'vehicle_matched', n1.fetched_at, n1.created_at)::text,
             ROW(n2.id, n2.success, n2.http_status, n2.platform, n2.listing_url, n2.html_sha256,
                 n2.metadata->>'vehicle_id', n2.metadata->'vehicle_matched', n2.fetched_at, n2.created_at)::text,
             lp::text))  -- 20261220171000: the source profile row, NULL (dropped) for a source with none
         END,
         greatest(p.ingested_at, p.observed_at)
    FROM public.vehicle_observations o
    JOIN public.vehicle_observations p ON p.id = o.source_observation_id
    LEFT JOIN public.retained_projection_verdicts d ON d.projection_id = o.id
    CROSS JOIN LATERAL (SELECT CASE WHEN p_force_v2 OR d.projection_id IS NULL THEN 2::smallint ELSE d.fp_version END AS ver) z
    LEFT JOIN public.vehicles v ON v.id = p.vehicle_id
    LEFT JOIN public.observation_sources s ON s.id = p.source_id
    LEFT JOIN public.retained_listing_source_profiles lp
      ON lp.source_slug = s.slug AND lp.extraction_method = p.extraction_method
    LEFT JOIN public.observation_properties r ON r.id = o.property_id
    LEFT JOIN public.schema_proposals sp ON sp.id = r.proposed_by_proposal_id
    LEFT JOIN public.listing_page_snapshots n1 ON n1.id = CASE
      WHEN p.extraction_metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      THEN (p.extraction_metadata->>'snapshot_id')::uuid END
    LEFT JOIN public.listing_page_snapshots n2 ON n2.id = CASE
      WHEN p.raw_source_ref ~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      THEN substr(p.raw_source_ref, 24)::uuid END
   WHERE o.id = ANY (p_ids)
     AND o.extraction_method = 'retained_listing_property_projection_v1'
$function$;
REVOKE ALL ON FUNCTION public.retained_projection_input_fps_v(uuid[], boolean) FROM PUBLIC, anon, authenticated;

-- 6. Writers. ingest-observation took extraction_method from any signed-in caller, so a caller could write a listing
--    under a profile's (source, method) pair and have it projected as extractor testimony. The function now asks this
--    and lets only the service role write such a pair (any profile row, enabled or not).
CREATE OR REPLACE FUNCTION public.retained_listing_profile_method(p_source uuid, p_method text)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' SET statement_timeout TO '3s'
AS $function$
  SELECT EXISTS (SELECT 1 FROM public.retained_listing_source_profiles f
                   JOIN public.observation_sources s ON s.slug = f.source_slug
                  WHERE s.id = p_source AND f.extraction_method = p_method);
$function$;
COMMENT ON FUNCTION public.retained_listing_profile_method(uuid, text) IS 'ingest-observation asks this before a generic listing write: true when a retained_listing_source_profiles row names the pair, so only the service role may write it. 2026-12-20.';
REVOKE ALL ON FUNCTION public.retained_listing_profile_method(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.retained_listing_profile_method(uuid, text) TO service_role;
