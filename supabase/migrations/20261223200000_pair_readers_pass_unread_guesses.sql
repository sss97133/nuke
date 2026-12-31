-- An unread intake guess no longer hides a pair the VIN proves.
-- guardrail-allow(testimony-write): file_held_vin_pairs: sanctioned filer of held-VIN pairs, new rows only
-- guardrail-allow(testimony-write): record_held_vin_reading: sanctioned recorder of a model's reading, new rows only
-- guardrail-allow(testimony-write): record_ebay_relist_reading: sanctioned recorder of a model's reading, new rows only
-- guardrail-allow(testimony-write): fold_held_vin_pairs: closes its own approved row after the merge, as the live body does
--
-- merge_proposals has one row per ordered pair. The intake files year/make/model/price guesses there
-- (detection_source 'ingest-entity-resolution'); measured 2026-12-23, 234,510 exist, all pending, none ever read. The
-- held-VIN and eBay relist readers step back from any pair another source filed, so a guess nobody reads blocked 713
-- cars whose listing states the VIN a live vehicle holds and 950 eBay relists.
--
-- After this: an unread guess counts as the filed pair. It is never changed. The reading takes the order the guess left
-- free, preferred_primary names the vehicle that holds the VIN, and both folds take the survivor from it and re-run
-- the verdict, which fails when the survivor does not hold the VIN. A pair any other source filed is still left alone,
-- and so is a pair with both orders taken.
--
-- Tables: new merge_guess_vin_basis (which guesses a stated VIN backs, so the reader need not walk 234,510 rows);
-- import_queue: the relists put off for 30 days for this reason alone become due. Seven functions replaced on their
-- live bodies, two helpers added.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $guard$
DECLARE r record; v_fn oid;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.file_held_vin_pairs(uuid[])', '1aa39fa267de2549d64657fcd4bbedfb'),
    ('public.held_vin_read_batch(integer,uuid)', '1bea7b782da80725893eecce3c7cbfcf'),
    ('public.record_held_vin_reading(uuid,text,numeric,text,text)', 'b8641a45f9b2b3ae431890c641e9c5a6'),
    ('public.fold_held_vin_pairs(boolean,integer,uuid)', '4aa988a8e7b8ce5841c8e67964921047'),
    ('public.ebay_relist_read_batch(integer)', '84253356cd090d9482b52f262d85238c'),
    ('public.record_ebay_relist_reading(uuid,text,numeric,text,text)', '2f19721e415cb180408439e44b4e3682'),
    ('public.fold_ebay_relists(boolean,integer)', '404d5af194f30e582e7f9708e141fba6')) x(sig, want) LOOP
    v_fn := to_regprocedure(r.sig);
    IF v_fn IS NOT NULL AND md5(pg_get_functiondef(v_fn)) <> r.want
       AND pg_get_functiondef(v_fn) !~ 'merge_guess_vin_basis|merge_pair_free_order|preferred_primary = ''B''' THEN
      RAISE EXCEPTION '% changed since this was written; rebuild on the live body', r.sig;
    END IF;
  END LOOP;
END $guard$;

CREATE TABLE IF NOT EXISTS public.merge_guess_vin_basis (
  proposal_id uuid PRIMARY KEY REFERENCES public.merge_proposals(id),
  vin text NOT NULL,
  filed_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.merge_guess_vin_basis IS
  'Unread intake guesses (merge_proposals) whose two vehicles share a stated VIN or serial. Written by file_held_vin_pairs, read by held_vin_read_batch and record_held_vin_reading.';
ALTER TABLE public.merge_guess_vin_basis ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.merge_guess_vin_basis FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.merge_guess_vin_basis TO service_role;

CREATE OR REPLACE FUNCTION public.merge_guess_is_unread(p_source text, p_status text, p_ai_verified boolean, p_human_verified boolean, p_reviewed_by text)
 RETURNS boolean LANGUAGE sql IMMUTABLE
AS $function$
  SELECT p_source = 'ingest-entity-resolution' AND p_status = 'pending' AND p_ai_verified IS NOT TRUE
     AND p_human_verified IS NOT TRUE AND p_reviewed_by IS NULL
$function$;
COMMENT ON FUNCTION public.merge_guess_is_unread(text, text, boolean, boolean, text) IS
  'True for a merge_proposals row the intake guessed and nobody has read or decided.';

CREATE OR REPLACE FUNCTION public.merge_pair_free_order(p_keeper uuid, p_other uuid)
 RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT CASE WHEN NOT coalesce(bool_and(merge_guess_is_unread(m.detection_source, m.status, m.ai_verified, m.human_verified, m.reviewed_by)), true) THEN NULL
              WHEN NOT coalesce(bool_or(m.vehicle_a_id = p_keeper), false) THEN 'A'
              WHEN NOT coalesce(bool_or(m.vehicle_a_id = p_other), false) THEN 'B' END
    FROM (SELECT * FROM merge_proposals WHERE vehicle_a_id = p_keeper AND vehicle_b_id = p_other
          UNION ALL SELECT * FROM merge_proposals WHERE vehicle_a_id = p_other AND vehicle_b_id = p_keeper) m
$function$;
COMMENT ON FUNCTION public.merge_pair_free_order(uuid, uuid) IS
  'Where a reading of this pair can be filed: A = keeper first, B = keeper second, null = decided or proposed by another source, or both orders taken.';

CREATE OR REPLACE FUNCTION public.file_held_vin_pairs(p_vehicles uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_n integer; v_g integer;
BEGIN
  IF cardinality(p_vehicles) > 500 THEN RAISE EXCEPTION 'at most 500 vehicles a call' USING ERRCODE = '22023'; END IF;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, status, match_tier, confidence,
                               ai_verified, human_verified, proposed_by, evidence)
  SELECT DISTINCT ON (v.id, h.id) v.id, h.id, CASE WHEN length(h.vin) = 17 THEN 'field_evidence_pending_vin' ELSE 'field_evidence_pending_serial' END, 'REVIEW', 'pending',
         CASE WHEN length(h.vin) = 17 THEN 1 ELSE 2 END, CASE WHEN length(h.vin) = 17 THEN 0.95 ELSE 0.80 END,
         false, false, 'file_held_vin_pairs',
         jsonb_build_object('vin', h.vin, 'make', lower(v.make), 'year', v.year, 'field_evidence_id', e.id, 'stated_by', e.source_type)
    FROM vehicles v
    JOIN field_evidence e ON e.vehicle_id = v.id AND e.field_name = 'vin' AND e.status IS DISTINCT FROM 'rejected'
    JOIN vehicles h ON h.vin = upper(btrim(e.proposed_value)) AND h.status IS DISTINCT FROM 'merged'
   WHERE v.id = ANY (p_vehicles) AND h.id <> v.id
     AND nullif(btrim(v.vin), '') IS NULL
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.status IS DISTINCT FROM 'merged'
     AND (length(h.vin) = 17 OR (held_serial_shape(h.vin) AND h.year < 1981 AND h.year = v.year AND lower(btrim(h.make)) = lower(btrim(v.make))))
     AND h.deleted_at IS NULL AND h.merged_into_vehicle_id IS NULL
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = v.id AND m.vehicle_b_id = h.id)
     AND NOT EXISTS (SELECT 1 FROM merge_proposals m WHERE m.vehicle_a_id = h.id AND m.vehicle_b_id = v.id)
   ORDER BY v.id, h.id, e.created_at
  ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  -- an unread intake guess already holds one order of the pair: name it as the row to read, and leave the other order for the reading
  INSERT INTO merge_guess_vin_basis (proposal_id, vin)
  SELECT DISTINCT ON (m.id) m.id, h.vin
    FROM vehicles v
    JOIN field_evidence e ON e.vehicle_id = v.id AND e.field_name = 'vin' AND e.status IS DISTINCT FROM 'rejected'
    JOIN vehicles h ON h.vin = upper(btrim(e.proposed_value)) AND h.status IS DISTINCT FROM 'merged'
    JOIN LATERAL (SELECT g.* FROM merge_proposals g WHERE g.vehicle_a_id = v.id AND g.vehicle_b_id = h.id
                  UNION ALL SELECT g.* FROM merge_proposals g WHERE g.vehicle_a_id = h.id AND g.vehicle_b_id = v.id) m
      ON merge_guess_is_unread(m.detection_source, m.status, m.ai_verified, m.human_verified, m.reviewed_by)
   WHERE v.id = ANY (p_vehicles) AND h.id <> v.id
     AND nullif(btrim(v.vin), '') IS NULL
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
     AND (length(h.vin) = 17 OR (held_serial_shape(h.vin) AND h.year < 1981 AND h.year = v.year AND lower(btrim(h.make)) = lower(btrim(v.make))))
     AND h.deleted_at IS NULL AND h.merged_into_vehicle_id IS NULL
     AND NOT EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = m.vehicle_b_id AND r.vehicle_b_id = m.vehicle_a_id)
  ON CONFLICT (proposal_id) DO NOTHING;
  GET DIAGNOSTICS v_g = ROW_COUNT;
  RETURN v_n + v_g;
END $function$;

CREATE OR REPLACE FUNCTION public.held_vin_read_batch(p_limit integer DEFAULT 20, p_after uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE q record; v jsonb; v_pairs jsonb := '[]'; v_undecided jsonb := '{}'; v_why text; v_last uuid; v_seen int := 0;
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 50 THEN RAISE EXCEPTION 'limit must be 1 to 50' USING ERRCODE = '22023'; END IF;
  FOR q IN
    SELECT x.* FROM (
    (SELECT m.id, m.vehicle_a_id AS blank, m.vehicle_b_id AS holder FROM merge_proposals m
     WHERE m.status = 'pending' AND m.match_tier IN (1, 2) AND m.detection_source IN ('field_evidence_pending_vin', 'field_evidence_pending_serial')
       AND m.id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
       AND NOT EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = m.vehicle_b_id AND r.vehicle_b_id = m.vehicle_a_id)
     ORDER BY m.id LIMIT p_limit)
    UNION ALL
    (SELECT m.id, CASE WHEN a.vin = b.vin THEN m.vehicle_b_id ELSE m.vehicle_a_id END, CASE WHEN a.vin = b.vin THEN m.vehicle_a_id ELSE m.vehicle_b_id END
       FROM merge_guess_vin_basis b JOIN merge_proposals m ON m.id = b.proposal_id JOIN vehicles a ON a.id = m.vehicle_a_id
      WHERE b.proposal_id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
        AND merge_guess_is_unread(m.detection_source, m.status, m.ai_verified, m.human_verified, m.reviewed_by)
        AND NOT EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = m.vehicle_b_id AND r.vehicle_b_id = m.vehicle_a_id)
      ORDER BY b.proposal_id LIMIT p_limit)) x
     ORDER BY x.id LIMIT p_limit
  LOOP
    v_last := q.id; v_seen := v_seen + 1;
    v := held_vin_verdict(q.blank, q.holder);
    IF v ->> 'class' = 'same_car' THEN
      v_pairs := v_pairs || jsonb_build_object('pair_id', q.id, 'vin', v -> 'vin', 'a', vehicle_stated_facts(q.holder), 'b', vehicle_stated_facts(q.blank));
    ELSE
      SELECT string_agg(f, ',') INTO v_why FROM jsonb_array_elements_text(v -> 'failed') f;
      v_undecided := v_undecided || jsonb_build_object(v_why, coalesce((v_undecided ->> v_why)::int, 0) + 1);
    END IF;
  END LOOP;
  RETURN jsonb_build_object('pairs', v_pairs, 'undecided', v_undecided, 'seen', v_seen, 'last', v_last);
END $function$;

CREATE OR REPLACE FUNCTION public.record_held_vin_reading(p_pair_id uuid, p_decision text, p_confidence numeric, p_reasoning text, p_reader text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE q record; v jsonb; v_status text; v_id uuid; v_a uuid; v_b uuid;
BEGIN
  IF p_decision IS NULL OR p_decision NOT IN ('MERGE', 'SKIP', 'REVIEW') OR p_confidence IS NULL OR p_confidence < 0 OR p_confidence > 1
     OR length(btrim(coalesce(p_reasoning, ''))) < 10 OR coalesce(p_reader, '') !~ '^claude-[a-z0-9.-]+$' THEN
    RAISE EXCEPTION 'a reading needs MERGE, SKIP or REVIEW, a confidence from 0 to 1, its reasoning and the model that read it' USING ERRCODE = '22023';
  END IF;
  SELECT m.vehicle_a_id AS blank, m.vehicle_b_id AS holder, m.detection_source = 'field_evidence_pending_serial' AS serial INTO q FROM merge_proposals m
   WHERE m.id = p_pair_id AND m.status = 'pending' AND m.detection_source IN ('field_evidence_pending_vin', 'field_evidence_pending_serial');
  IF NOT FOUND THEN
    SELECT CASE WHEN a.vin = b.vin THEN m.vehicle_b_id ELSE m.vehicle_a_id END AS blank,
           CASE WHEN a.vin = b.vin THEN m.vehicle_a_id ELSE m.vehicle_b_id END AS holder, length(b.vin) <> 17 AS serial INTO q
      FROM merge_guess_vin_basis b JOIN merge_proposals m ON m.id = b.proposal_id JOIN vehicles a ON a.id = m.vehicle_a_id
     WHERE b.proposal_id = p_pair_id AND merge_guess_is_unread(m.detection_source, m.status, m.ai_verified, m.human_verified, m.reviewed_by);
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'proposal % is not an open held-VIN pair', p_pair_id USING ERRCODE = '22023'; END IF;
  -- the pair handed out holds one order; the reading takes the other, and preferred_primary names the holder
  SELECT m.vehicle_b_id, m.vehicle_a_id INTO v_a, v_b FROM merge_proposals m WHERE m.id = p_pair_id;
  IF EXISTS (SELECT 1 FROM merge_proposals r WHERE r.vehicle_a_id = v_a AND r.vehicle_b_id = v_b) THEN RETURN 'already_proposed'; END IF;
  v := held_vin_verdict(q.blank, q.holder);
  IF v ->> 'class' <> 'same_car' THEN RETURN 'changed_since_read'; END IF;
  v_status := CASE WHEN p_decision = 'SKIP' THEN 'rejected' WHEN p_decision = 'MERGE' AND p_confidence >= 0.90 THEN 'approved' ELSE 'pending' END;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, ai_confidence, ai_reasoning, preferred_primary,
      evidence, status, match_tier, match_reason, confidence, ai_verified, human_verified, proposed_by, reviewed_at, reviewed_by,
      identity_basis, identity_evidence)
    VALUES (v_a, v_b, 'held_vin_v1', p_decision, p_confidence, left(btrim(p_reasoning), 600), CASE WHEN v_a = q.holder THEN 'A' ELSE 'B' END,
      jsonb_build_object('from_proposal', p_pair_id), v_status, CASE WHEN q.serial THEN 2 ELSE 1 END,
      CASE WHEN q.serial THEN 'the listing states the serial the other vehicle holds, same year, make and model' ELSE 'the listing states the VIN the other vehicle holds' END,
      p_confidence, true, false, 'record_held_vin_reading', now(), p_reader, CASE WHEN q.serial THEN 'chassis' ELSE 'vin' END, v)
    ON CONFLICT (vehicle_a_id, vehicle_b_id) DO NOTHING RETURNING id INTO v_id;
  RETURN CASE WHEN v_id IS NULL THEN 'already_proposed' ELSE v_status END;
END $function$;

CREATE OR REPLACE FUNCTION public.fold_held_vin_pairs(p_execute boolean DEFAULT false, p_max integer DEFAULT 10, p_after uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  q record; v jsonb; r jsonb; v_pid uuid; v_seen int := 0; v_last uuid; v_merged jsonb := '[]'; v_skipped jsonb := '[]'; v_writer text; v_why text;
BEGIN
  IF p_max IS NULL OR p_max < 1 OR p_max > 50 THEN RAISE EXCEPTION 'max must be 1 to 50' USING ERRCODE = '22023'; END IF;
  v_writer := current_setting('app.writer', true);
  FOR q IN
    SELECT m.id, CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_b_id ELSE m.vehicle_a_id END AS holder,
           CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_a_id ELSE m.vehicle_b_id END AS listed, m.ai_confidence, m.ai_reasoning, m.reviewed_by
      FROM merge_proposals m JOIN vehicles d ON d.id = CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_a_id ELSE m.vehicle_b_id END AND d.status IS DISTINCT FROM 'merged'
     WHERE m.status = 'approved' AND m.detection_source = 'held_vin_v1' AND m.ai_decision = 'MERGE' AND m.ai_verified
       AND m.id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
     ORDER BY m.id LIMIT p_max FOR UPDATE OF m SKIP LOCKED
  LOOP
    v_seen := v_seen + 1; v_last := q.id;
    v := held_vin_verdict(q.listed, q.holder);
    -- a derived listing claim follows its source to a public survivor (follow_retained_listing_source); every other keyed row still holds
    v_why := CASE WHEN v ->> 'class' <> 'same_car' THEN 'verdict ' || (v ->> 'failed')
                  WHEN EXISTS (SELECT 1 FROM vehicle_observations o WHERE o.vehicle_id = q.listed
                    AND o.is_superseded IS NOT TRUE
                    AND ((o.source_observation_id IS NOT NULL AND NOT (
                            o.extraction_method IS NOT DISTINCT FROM 'retained_listing_property_projection_v1' AND o.property_id IS NOT NULL
                            AND EXISTS (SELECT 1 FROM vehicles h WHERE h.id = q.holder AND h.is_public AND h.deleted_at IS NULL
                                         AND h.listing_kind IS DISTINCT FROM 'non_vehicle_item')))
                      OR o.source_vin IS NOT NULL OR o.source_vin_taxonomy_revision_id IS NOT NULL
                      OR o.source_vehicle_event_id IS NOT NULL OR o.source_comment_id IS NOT NULL OR o.source_snapshot_id IS NOT NULL
                      OR o.extraction_method = 'protected_retained_vin_reference_v1')) THEN 'holds derived claims' END;
    IF v_why IS NULL AND p_execute THEN
      BEGIN
        PERFORM set_config('app.writer', 'fold_held_vin_pairs', true);
        v_pid := propose_vehicle_merge(q.holder, q.listed, 'vin_exact', round(q.ai_confidence * 100)::int,
                   v || jsonb_build_object('merge_proposal_id', q.id, 'read_by', q.reviewed_by), q.ai_reasoning,
                   'survivor: the vehicle that already holds the VIN');
        PERFORM set_config('app.writer', coalesce(v_writer, ''), true);
        IF v_pid IS NULL THEN RAISE EXCEPTION 'pair decided before'; END IF;
        r := merge_into_primary(q.holder, q.listed);
        IF r ? 'skipped' OR NOT EXISTS (SELECT 1 FROM vehicles WHERE id = q.listed AND merged_into_vehicle_id = q.holder) THEN
          RAISE EXCEPTION 'merge_into_primary: %', coalesce(r ->> 'skipped', 'not merged');
        END IF;
        UPDATE public.merge_proposals
           SET status = 'executed', executed_at = now()
         WHERE id = q.id;
        v_merged := v_merged || jsonb_build_object('listed', q.listed, 'holder', q.holder, 'vehicle_merge_proposal_id', v_pid);
      EXCEPTION WHEN query_canceled THEN RAISE;
        WHEN OTHERS THEN v_why := left(SQLERRM, 200);   -- this pair's writes are rolled back; the run goes on
      END;
    END IF;
    IF v_why IS NOT NULL THEN v_skipped := v_skipped || jsonb_build_object('listed', q.listed, 'why', v_why); END IF;
  END LOOP;
  RETURN jsonb_build_object('execute', p_execute, 'approved_seen', v_seen, 'last', v_last, 'merged', v_merged, 'skipped', v_skipped);
END $function$;

CREATE OR REPLACE FUNCTION public.ebay_relist_read_batch(p_limit integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  q record; v jsonb; v_holder uuid; v_pairs jsonb := '[]'; v_undecided jsonb := '{}'; v_done int := 0; v_why text;
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 50 THEN RAISE EXCEPTION 'limit must be 1 to 50' USING ERRCODE = '22023'; END IF;
  FOR q IN
    SELECT i.id, i.vehicle_id, i.revision_detail FROM import_queue i
     WHERE i.status = 'revision' AND i.next_action = 'relink' AND i.outcome IS NULL
       AND i.revision_source = 'extract-ebay-motors' AND i.revision_reason = 'duplicate_key'
       AND (i.next_attempt_at IS NULL OR i.next_attempt_at <= now())
       AND NOT coalesce(i.revision_detail, '{}') ? 'relist_proposal_id'
     ORDER BY i.created_at LIMIT p_limit FOR UPDATE SKIP LOCKED
  LOOP
    v_holder := substring(q.revision_detail ->> 'holders' FROM '^\["([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})"\]$')::uuid;   -- null unless exactly one uuid
    IF EXISTS (SELECT 1 FROM vehicles WHERE id = q.vehicle_id AND merged_into_vehicle_id = v_holder AND status = 'merged') THEN
      PERFORM resolve_revision_item(q.id, 'duplicate_of', jsonb_build_object('vehicle_id', v_holder, 'by', 'ebay_relist_read_batch'));
      v_done := v_done + 1; CONTINUE;
    END IF;
    v := CASE WHEN q.vehicle_id IS NULL OR v_holder IS NULL THEN '{"class":"undecided","failed":["no_single_holder"]}'::jsonb
              ELSE ebay_relist_verdict(q.vehicle_id, v_holder) END;
    IF v ->> 'class' = 'same_car' AND merge_pair_free_order(v_holder, q.vehicle_id) IS NULL THEN
      v := v || '{"class":"undecided","failed":["proposed_elsewhere"]}';
    END IF;
    IF v ->> 'class' <> 'same_car' THEN
      PERFORM release_revision_item(q.id, 'relink', interval '30 days', jsonb_build_object('relist_verdict', v));
      SELECT string_agg(f, ',') INTO v_why FROM jsonb_array_elements_text(v -> 'failed') f;
      v_undecided := v_undecided || jsonb_build_object(v_why, coalesce((v_undecided ->> v_why)::int, 0) + 1);
      CONTINUE;
    END IF;
    -- One day: a reader that dies leaves the pair to be read again.
    PERFORM release_revision_item(q.id, 'relink', interval '1 day', jsonb_build_object('relist_verdict', v));
    v_pairs := v_pairs || jsonb_build_object('queue_id', q.id, 'photos_shared', v -> 'photo_keys_shared',
      'photos_a', v -> 'photo_keys_holder', 'photos_b', v -> 'photo_keys_listed',
      'a', ebay_relist_facts(v_holder), 'b', ebay_relist_facts(q.vehicle_id));
  END LOOP;
  RETURN jsonb_build_object('pairs', v_pairs, 'undecided', v_undecided, 'already_merged', v_done);
END $function$;

CREATE OR REPLACE FUNCTION public.record_ebay_relist_reading(p_queue_id uuid, p_decision text, p_confidence numeric, p_reasoning text, p_reader text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE q record; v jsonb; v_status text; v_pid uuid; v_keep text;
BEGIN
  IF p_decision IS NULL OR p_decision NOT IN ('MERGE', 'SKIP', 'REVIEW') OR p_confidence IS NULL OR p_confidence < 0 OR p_confidence > 1
     OR length(btrim(coalesce(p_reasoning, ''))) < 10 OR coalesce(p_reader, '') !~ '^claude-[a-z0-9.-]+$' THEN
    RAISE EXCEPTION 'a reading needs MERGE, SKIP or REVIEW, a confidence from 0 to 1, its reasoning and the model that read it' USING ERRCODE = '22023';
  END IF;
  SELECT i.id, i.vehicle_id AS listed, substring(i.revision_detail ->> 'holders' FROM '^\["([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})"\]$')::uuid AS holder INTO q FROM import_queue i
   WHERE i.id = p_queue_id AND i.status = 'revision' AND i.next_action = 'relink' AND i.outcome IS NULL
     AND i.revision_source = 'extract-ebay-motors' AND i.revision_reason = 'duplicate_key' FOR UPDATE;
  IF NOT FOUND OR q.holder IS NULL THEN RAISE EXCEPTION 'queue row % is not an open eBay relist', p_queue_id USING ERRCODE = '22023'; END IF;
  v := ebay_relist_verdict(q.listed, q.holder);
  IF v ->> 'class' <> 'same_car' THEN
    PERFORM release_revision_item(q.id, 'relink', interval '30 days', jsonb_build_object('relist_verdict', v));
    RETURN 'changed_since_read';
  END IF;
  v_keep := merge_pair_free_order(q.holder, q.listed);
  IF v_keep IS NULL THEN RETURN 'already_proposed'; END IF;
  v_status := CASE WHEN p_decision = 'SKIP' THEN 'rejected' WHEN p_decision = 'MERGE' AND p_confidence >= 0.90 THEN 'approved' ELSE 'pending' END;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, ai_confidence, ai_reasoning, preferred_primary,
      evidence, status, match_tier, match_reason, confidence, ai_verified, human_verified, proposed_by, reviewed_at, reviewed_by,
      identity_basis, identity_evidence)
    VALUES (CASE v_keep WHEN 'A' THEN q.holder ELSE q.listed END, CASE v_keep WHEN 'A' THEN q.listed ELSE q.holder END, 'ebay_relist_v1', p_decision, p_confidence, left(btrim(p_reasoning), 600), v_keep,
      jsonb_build_object('queue_id', q.id, 'verdict', v), v_status, 1, 'the listing states the VIN the other vehicle holds', p_confidence,
      true, false, 'record_ebay_relist_reading', now(), p_reader, 'vin', v)
    RETURNING id INTO v_pid;
  PERFORM release_revision_item(q.id, 'relink', CASE WHEN v_status = 'approved' THEN interval '0' ELSE interval '30 days' END,
    jsonb_build_object('relist_verdict', v, 'relist_proposal_id', v_pid));
  RETURN v_status;
END $function$;

CREATE OR REPLACE FUNCTION public.fold_ebay_relists(p_execute boolean DEFAULT false, p_max integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  q record; v jsonb; r jsonb; v_pid uuid; v_seen int := 0; v_merged jsonb := '[]'; v_skipped jsonb := '[]'; v_writer text; v_why text;
BEGIN
  IF p_max IS NULL OR p_max < 1 OR p_max > 50 THEN RAISE EXCEPTION 'max must be 1 to 50' USING ERRCODE = '22023'; END IF;
  v_writer := current_setting('app.writer', true);
  FOR q IN
    SELECT i.id, CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_b_id ELSE m.vehicle_a_id END AS holder,
           CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_a_id ELSE m.vehicle_b_id END AS listed, m.id AS proposal, m.ai_confidence, m.ai_reasoning, m.reviewed_by
      FROM import_queue i JOIN merge_proposals m ON m.id = (i.revision_detail ->> 'relist_proposal_id')::uuid
     WHERE i.status = 'revision' AND i.next_action = 'relink' AND i.outcome IS NULL
       AND i.revision_source = 'extract-ebay-motors' AND i.revision_reason = 'duplicate_key'
       AND i.next_attempt_at <= now() AND (i.revision_detail ? 'relist_proposal_id') AND i.vehicle_id = CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_a_id ELSE m.vehicle_b_id END
       AND m.detection_source = 'ebay_relist_v1' AND m.status = 'approved' AND m.ai_decision = 'MERGE' AND m.ai_verified
     ORDER BY m.reviewed_at LIMIT p_max FOR UPDATE OF i SKIP LOCKED
  LOOP
    v_seen := v_seen + 1;
    v := ebay_relist_verdict(q.listed, q.holder);
    v_why := CASE WHEN v ->> 'class' <> 'same_car' THEN 'verdict ' || (v ->> 'failed') END;
    IF v_why IS NULL AND p_execute THEN
      BEGIN
        PERFORM set_config('app.writer', 'fold_ebay_relists', true);
        v_pid := propose_vehicle_merge(q.holder, q.listed, 'vin_exact', round(q.ai_confidence * 100)::int,
                   v || jsonb_build_object('merge_proposal_id', q.proposal, 'read_by', q.reviewed_by), q.ai_reasoning,
                   'survivor: the vehicle that already holds the VIN');
        PERFORM set_config('app.writer', coalesce(v_writer, ''), true);
        IF v_pid IS NULL THEN RAISE EXCEPTION 'pair decided before'; END IF;
        r := merge_into_primary(q.holder, q.listed);
        IF r ? 'skipped' OR NOT EXISTS (SELECT 1 FROM vehicles WHERE id = q.listed AND merged_into_vehicle_id = q.holder) THEN
          RAISE EXCEPTION 'merge_into_primary: %', coalesce(r ->> 'skipped', 'not merged');
        END IF;
        PERFORM resolve_revision_item(q.id, 'duplicate_of', jsonb_build_object('vehicle_id', q.holder, 'merge_proposal_id', q.proposal,
          'vehicle_merge_proposal_id', v_pid, 'by', 'fold_ebay_relists'));
        v_merged := v_merged || jsonb_build_object('listed', q.listed, 'holder', q.holder, 'vehicle_merge_proposal_id', v_pid);
      EXCEPTION WHEN query_canceled THEN RAISE;
        WHEN OTHERS THEN v_why := left(SQLERRM, 200);   -- this pair's writes are rolled back; the run goes on
      END;
    END IF;
    IF v_why IS NOT NULL THEN
      v_skipped := v_skipped || jsonb_build_object('listed', q.listed, 'why', v_why);
      IF p_execute THEN
        PERFORM release_revision_item(q.id, 'relink', interval '30 days', jsonb_build_object('relist_verdict', v, 'relist_skipped', v_why));
      END IF;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('execute', p_execute, 'approved_seen', v_seen, 'merged', v_merged, 'skipped', v_skipped);
END $function$;

REVOKE ALL ON FUNCTION public.file_held_vin_pairs(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.file_held_vin_pairs(uuid[]) TO service_role;
REVOKE ALL ON FUNCTION public.held_vin_read_batch(integer,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.held_vin_read_batch(integer,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.record_held_vin_reading(uuid,text,numeric,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_held_vin_reading(uuid,text,numeric,text,text) TO service_role;
REVOKE ALL ON FUNCTION public.fold_held_vin_pairs(boolean,integer,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_held_vin_pairs(boolean,integer,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.ebay_relist_read_batch(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ebay_relist_read_batch(integer) TO service_role;
REVOKE ALL ON FUNCTION public.record_ebay_relist_reading(uuid,text,numeric,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_ebay_relist_reading(uuid,text,numeric,text,text) TO service_role;
REVOKE ALL ON FUNCTION public.fold_ebay_relists(boolean,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_ebay_relists(boolean,integer) TO service_role;
REVOKE ALL ON FUNCTION public.merge_guess_is_unread(text, text, boolean, boolean, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.merge_guess_is_unread(text, text, boolean, boolean, text) TO service_role;
REVOKE ALL ON FUNCTION public.merge_pair_free_order(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.merge_pair_free_order(uuid, uuid) TO service_role;

-- The relists put off only because a guess held the pair (950 on 2026-12-23) are due now; the reader decides them again.
DO $due$
DECLARE r record;
BEGIN
  IF to_regclass('public.import_queue') IS NULL THEN RETURN; END IF;
  FOR r IN SELECT i.id FROM import_queue i
            WHERE i.status = 'revision' AND i.next_action = 'relink' AND i.outcome IS NULL
              AND i.revision_source = 'extract-ebay-motors' AND i.revision_reason = 'duplicate_key'
              AND i.revision_detail #> '{relist_verdict,failed}' = '["proposed_elsewhere"]'
              AND i.next_attempt_at > now() LIMIT 1000
  LOOP
    PERFORM release_revision_item(r.id, 'relink', interval '0');
  END LOOP;
END $due$;
