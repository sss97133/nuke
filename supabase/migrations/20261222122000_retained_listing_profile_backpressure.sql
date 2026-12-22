-- data-backfill 2026-12-22: the Cars & Bids listing backfill yields when the listing-detail queue is full.
-- Same rule as 20261222121500 (index_lot_page_reads): a standing backfill sweep must not outrun
-- retained_listing_property_work's drain (~1,050 rows/h). The C&B sweep queues ~9 rows per listing (~380k rows for
-- ~43k listings) and was paused by hand on 2026-12-20 16:40Z for that reason; with this limit it can run unattended.
-- New C&B listings still queue at once through the insert trigger; only the sweep waits.
-- Revert: UPDATE retained_listing_source_profiles SET max_downstream_pending = NULL;
SET lock_timeout = '3s';
SET statement_timeout = '110s';

ALTER TABLE public.retained_listing_source_profiles
  ADD COLUMN IF NOT EXISTS max_downstream_pending integer CHECK (max_downstream_pending IS NULL OR max_downstream_pending > 0);
COMMENT ON COLUMN public.retained_listing_source_profiles.max_downstream_pending IS
  'The standing sweep queues nothing for this profile while retained_listing_property_work has at least this many pending or claimed rows. NULL = no limit. The insert trigger is not limited. Added 2026-12-22.';
UPDATE public.retained_listing_source_profiles SET max_downstream_pending = 10000
 WHERE max_downstream_pending IS NULL;

CREATE OR REPLACE FUNCTION public.retained_listing_profile_enqueue_tick(p_batch integer DEFAULT 200)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE c_sweep constant text := 'retained-listing-profile-enqueue'; r record; v_cur jsonb; v_key text;
        v_after_i text; v_after_id uuid; v_ids uuid[]; v_last_i text; v_last_id uuid; v_seen int;
        v_queued int := 0; v_out jsonb := '{}'::jsonb; v_done boolean;
        v_downstream int; v_yielded jsonb := '{}'::jsonb;
BEGIN
  IF p_batch IS NULL OR p_batch NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'batch 1..500'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext(c_sweep)) THEN RETURN jsonb_build_object('skipped','locked'); END IF;
  INSERT INTO public.standing_sweep_cursors(sweep, last_result) VALUES (c_sweep, '{}'::jsonb) ON CONFLICT DO NOTHING;
  SELECT coalesce(last_result, '{}'::jsonb) INTO v_cur FROM public.standing_sweep_cursors WHERE sweep = c_sweep FOR UPDATE;
  v_done := true;
  FOR r IN SELECT f.source_slug, f.extraction_method, f.max_downstream_pending, s.id AS source_id
             FROM public.retained_listing_source_profiles f
             JOIN public.observation_sources s ON s.slug = f.source_slug WHERE f.enabled LOOP
    v_key := r.source_slug || '/' || r.extraction_method;
    IF r.max_downstream_pending IS NOT NULL THEN
      IF v_downstream IS NULL THEN
        SELECT count(*) INTO v_downstream FROM public.retained_listing_property_work w
         WHERE w.status IN ('pending', 'claimed');
      END IF;
      IF v_downstream >= r.max_downstream_pending THEN
        v_done := false;
        v_yielded := jsonb_set(v_yielded, ARRAY[v_key], to_jsonb(v_downstream));
        v_out := jsonb_set(v_out, ARRAY[v_key], coalesce(v_cur->'after'->v_key, jsonb_build_object('i', '', 'id', '')));
        CONTINUE;  -- cursor stays where it was
      END IF;
    END IF;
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
     SET last_result = jsonb_build_object('after', v_out, 'queued', v_queued, 'yielded', v_yielded),
         passes = passes + CASE WHEN v_done THEN 1 ELSE 0 END, updated_at = now()
   WHERE sweep = c_sweep;
  RETURN jsonb_build_object('queued', v_queued, 'after', v_out, 'pass_done', v_done, 'yielded', v_yielded);
END $function$;

COMMENT ON FUNCTION public.retained_listing_profile_enqueue_tick(integer) IS 'Standing sweep: walks each enabled retained_listing_source_profiles source by (source_identifier, id) and hands listing observations to enqueue_retained_listing_properties (the same call the insert trigger makes); a profile waits while retained_listing_property_work holds max_downstream_pending or more open rows. Idempotent: work rows are ON CONFLICT DO NOTHING. 2026-12-20; composite cursor 20261220171000; backpressure 20261222122000.';
REVOKE ALL ON FUNCTION public.retained_listing_profile_enqueue_tick(integer) FROM PUBLIC, anon, authenticated, service_role;

-- The sweep was paused by hand (2026-12-20 16:40Z) only because it had no limit. Resume it through the governor;
-- it yields until the listing-detail queue is under 10,000 open rows.
DO $resume$
BEGIN
  IF EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'retained-listing-profile-enqueue' AND status = 'paused_by_human') THEN
    PERFORM public.job_governor_resume('retained-listing-profile-enqueue', 'data-backfill thread',
      'Resume with max_downstream_pending 10000 (20261222122000); paused 2026-12-20 only for lack of a limit');
  END IF;
END
$resume$;
