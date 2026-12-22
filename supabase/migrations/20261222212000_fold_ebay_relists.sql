-- guardrail-allow(testimony-write): record_ebay_relist_reading: appends one merge_proposals row per pair with the reader's decision; propose_listing_vin_merge can only file REVIEW/pending/unverified and a proposal is never updated in place, so the reading is its own row. It never updates or deletes a proposal, and never merges.
-- fold_ebay_relists: a car relisted on eBay under a new item number is folded into the record that holds its VIN.
--
-- WHY. The eBay bulk walk lands a listing from its search summary, which carries no VIN; getItem reads the VIN later. When a
-- live vehicle already holds that VIN, extract-ebay-motors keeps the listing's vehicle, blank, and records an import_queue
-- revision row (duplicate_key / relink, revision_detail.holders). Nothing worked those rows: 6,940 on 2026-12-22, each a
-- second public page for one car. When the VIN arrives first, the same landing links to the holder and mints nothing.
--
-- WHAT. Five functions, service_role only. An AI reader decides, the rule bounds it, and merge_into_primary merges
-- (journaled, reversible with unmerge_vehicle):
--   1. ebay_relist_verdict(listed, holder): same_car only when every test passes, else undecided with the failed tests:
--      17-character VIN on the listing = VIN on the holder; the listed vehicle has no VIN, one eBay item and no other source;
--      same year, same make, one model name contains the other; at least 3 shared eBay photo keys and half of the smaller
--      photo set; neither vehicle owned; the pair not already rejected, skipped, merged or unmerged.
--   2. ebay_relist_facts(vehicle): the listing facts a reader compares.
--   3. ebay_relist_read_batch(limit): takes due revision rows and returns the same_car pairs with both sides' facts. The
--      others go back for 30 days with the failed tests in revision_detail. A pair another detector already proposed is left
--      to that proposal. Files nothing.
--   4. record_ebay_relist_reading(...): the reader's answer, as one new merge_proposals row. MERGE at 0.90 or more is filed
--      approved, SKIP rejected, REVIEW pending. A merge_proposals row is testimony: none is ever updated here.
--   5. fold_ebay_relists(execute, max): merges the pairs whose row is approved, MERGE and ai_verified, after running the
--      verdict again. The merge is recorded in vehicle_merge_proposals. execute=false counts and writes nothing.
-- The rule never approves a pair itself: .claude/rules/extraction.md requires AI verification before merge_into_primary and
-- .claude/rules/db-safety.md an approved row. The reader is scripts/data/fold-ebay-relists.mjs.
--
-- Rows written when the functions run: merge_proposals (insert), vehicle_merge_proposals, import_queue, and what
-- merge_into_primary moves. This migration only creates functions; it changes no row.

SET lock_timeout = '3s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.ebay_relist_verdict(p_listed uuid, p_holder uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  WITH ev AS (
    SELECT count(DISTINCT source_listing_id) FILTER (WHERE source_platform = 'ebay_motors') AS items,
           count(*) FILTER (WHERE source_platform IS DISTINCT FROM 'ebay_motors') AS other_rows,
           max(source_listing_id) FILTER (WHERE source_platform = 'ebay_motors') AS item,
           max(upper(btrim(metadata ->> 'listing_vin'))) AS vin,
           count(DISTINCT upper(btrim(metadata ->> 'listing_vin'))) AS vins
      FROM vehicle_events WHERE vehicle_id = p_listed),
  k AS MATERIALIZED (
    SELECT DISTINCT i.vehicle_id, x.image_key
      FROM vehicle_images i CROSS JOIN LATERAL extract_platform_image_key(i.image_url) x
     WHERE i.vehicle_id IN (p_listed, p_holder) AND i.is_superseded IS NOT TRUE AND x.platform = 'ebay'),
  ph AS (
    SELECT (SELECT count(*) FROM k WHERE vehicle_id = p_listed) AS nl, (SELECT count(*) FROM k WHERE vehicle_id = p_holder) AS nh,
           (SELECT count(*) FROM k a JOIN k b USING (image_key) WHERE a.vehicle_id = p_listed AND b.vehicle_id = p_holder) AS shared),
  n AS (
    SELECT l.year AS ly, h.year AS hy, upper(btrim(h.vin)) AS hvin,
           regexp_replace(lower(coalesce(l.make, '')), '[^a-z0-9]', '', 'g') AS lmake,
           regexp_replace(lower(coalesce(h.make, '')), '[^a-z0-9]', '', 'g') AS hmake,
           regexp_replace(lower(coalesce(l.model, '')), '[^a-z0-9]', '', 'g') AS lmodel,
           regexp_replace(lower(coalesce(h.model, '')), '[^a-z0-9]', '', 'g') AS hmodel,
           nullif(btrim(l.vin), '') IS NULL AS lblank,
           l.id <> h.id AND l.deleted_at IS NULL AND h.deleted_at IS NULL
             AND l.status IS DISTINCT FROM 'merged' AND h.status IS DISTINCT FROM 'merged' AS live,
           num_nonnulls(l.user_id, l.owner_id, l.uploaded_by, h.user_id, h.owner_id, h.uploaded_by) > 0
             OR EXISTS (SELECT 1 FROM vehicle_user_permissions p WHERE p.vehicle_id IN (p_listed, p_holder) AND p.is_active
                         AND p.role IN ('owner', 'co_owner')) AS owned
      FROM vehicles l, vehicles h WHERE l.id = p_listed AND h.id = p_holder),
  prior AS (
    SELECT EXISTS (SELECT 1 FROM merge_proposals m WHERE (m.status IN ('rejected', 'executed', 'unmerged') OR m.ai_decision = 'SKIP')
                    AND ((m.vehicle_a_id = p_listed AND m.vehicle_b_id = p_holder) OR (m.vehicle_a_id = p_holder AND m.vehicle_b_id = p_listed)))
        OR EXISTS (SELECT 1 FROM vehicle_merge_proposals m WHERE m.status IN ('rejected', 'merged', 'auto_merged', 'unmerged')
                    AND ((m.primary_vehicle_id = p_listed AND m.duplicate_vehicle_id = p_holder)
                      OR (m.primary_vehicle_id = p_holder AND m.duplicate_vehicle_id = p_listed))) AS decided),
  t AS (
    SELECT array_remove(ARRAY[
      CASE WHEN n.live IS NOT TRUE THEN 'not_live' END,
      CASE WHEN n.owned THEN 'owned' END,
      CASE WHEN n.lblank IS NOT TRUE THEN 'listed_has_vin' END,
      CASE WHEN (n.hvin ~ '^[A-HJ-NPR-Z0-9]{17}$' AND ev.vin = n.hvin AND ev.vins = 1) IS NOT TRUE THEN 'vin_not_equal_17' END,
      CASE WHEN ev.items <> 1 OR ev.other_rows > 0 THEN 'other_listings' END,
      CASE WHEN (n.ly = n.hy) IS NOT TRUE THEN 'year' END,
      CASE WHEN (n.lmake <> '' AND n.lmake = n.hmake) IS NOT TRUE THEN 'make' END,
      CASE WHEN (n.lmodel <> '' AND n.hmodel <> '' AND (strpos(n.lmodel, n.hmodel) > 0 OR strpos(n.hmodel, n.lmodel) > 0)) IS NOT TRUE
           THEN 'model' END,
      CASE WHEN ph.shared < 3 OR ph.shared * 2 < least(ph.nl, ph.nh) THEN 'photos' END,
      CASE WHEN prior.decided THEN 'decided_before' END], NULL) AS failed,
      ev.vin, ev.item, ph.nl, ph.nh, ph.shared
      FROM ev CROSS JOIN ph CROSS JOIN prior LEFT JOIN n ON true)
  SELECT jsonb_build_object('class', CASE WHEN cardinality(t.failed) = 0 THEN 'same_car' ELSE 'undecided' END,
           'failed', to_jsonb(t.failed), 'rule', 'ebay_relist_verdict_v1', 'vin', t.vin, 'listing_id', t.item,
           'photo_keys_listed', t.nl, 'photo_keys_holder', t.nh, 'photo_keys_shared', t.shared)
    FROM t
$function$;

-- The title and the seller's typed specifics. Never the seller, never the description.
CREATE OR REPLACE FUNCTION public.ebay_relist_facts(p_vehicle uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  SELECT jsonb_strip_nulls(jsonb_build_object('year', v.year, 'make', v.make, 'model', v.model, 'trim', v.trim, 'mileage', v.mileage,
           'color', v.color, 'interior_color', v.interior_color, 'transmission', v.transmission, 'body_style', v.body_style,
           'listings', (
             SELECT jsonb_agg(x.j ORDER BY x.observed_at) FROM (
               SELECT o.observed_at, jsonb_strip_nulls(jsonb_build_object('seen', o.observed_at::date, 'item', o.source_identifier,
                        'title', CASE WHEN o.extraction_method = 'ebay_browse_search_v1' THEN left(text_redact_contact(o.content_text), 200) END,
                        'stated', (SELECT jsonb_object_agg(s.key, s.value) FROM jsonb_each(o.structured_data) s
                                    WHERE s.key IN ('vin', 'year', 'make', 'model', 'trim', 'mileage', 'color', 'interior_color',
                                                    'transmission', 'body_style', 'drivetrain', 'engine_size', 'engine_type', 'fuel_type')))) AS j
                 FROM vehicle_observations o
                WHERE o.vehicle_id = v.id AND o.kind = 'listing' AND o.is_superseded IS NOT TRUE
                  AND o.extraction_method IN ('ebay_browse_search_v1', 'ebay_browse_api_v1')
                ORDER BY o.observed_at DESC LIMIT 6) x)))
    FROM vehicles v WHERE v.id = p_vehicle
$function$;

CREATE OR REPLACE FUNCTION public.ebay_relist_read_batch(p_limit integer DEFAULT 20)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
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
    IF v ->> 'class' = 'same_car' AND EXISTS (SELECT 1 FROM merge_proposals m
         WHERE (m.vehicle_a_id = v_holder AND m.vehicle_b_id = q.vehicle_id) OR (m.vehicle_a_id = q.vehicle_id AND m.vehicle_b_id = v_holder)) THEN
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
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE q record; v jsonb; v_status text; v_pid uuid;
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
  IF EXISTS (SELECT 1 FROM merge_proposals m WHERE (m.vehicle_a_id = q.holder AND m.vehicle_b_id = q.listed)
              OR (m.vehicle_a_id = q.listed AND m.vehicle_b_id = q.holder)) THEN RETURN 'already_proposed'; END IF;
  v_status := CASE WHEN p_decision = 'SKIP' THEN 'rejected' WHEN p_decision = 'MERGE' AND p_confidence >= 0.90 THEN 'approved' ELSE 'pending' END;
  INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, ai_confidence, ai_reasoning, preferred_primary,
      evidence, status, match_tier, match_reason, confidence, ai_verified, human_verified, proposed_by, reviewed_at, reviewed_by,
      identity_basis, identity_evidence)
    VALUES (q.holder, q.listed, 'ebay_relist_v1', p_decision, p_confidence, left(btrim(p_reasoning), 600), 'A',
      jsonb_build_object('queue_id', q.id, 'verdict', v), v_status, 1, 'the listing states the VIN the other vehicle holds', p_confidence,
      true, false, 'record_ebay_relist_reading', now(), p_reader, 'vin', v)
    RETURNING id INTO v_pid;
  PERFORM release_revision_item(q.id, 'relink', CASE WHEN v_status = 'approved' THEN interval '0' ELSE interval '30 days' END,
    jsonb_build_object('relist_verdict', v, 'relist_proposal_id', v_pid));
  RETURN v_status;
END $function$;

CREATE OR REPLACE FUNCTION public.fold_ebay_relists(p_execute boolean DEFAULT false, p_max integer DEFAULT 10)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE
  q record; v jsonb; r jsonb; v_pid uuid; v_seen int := 0; v_merged jsonb := '[]'; v_skipped jsonb := '[]'; v_writer text; v_why text;
BEGIN
  IF p_max IS NULL OR p_max < 1 OR p_max > 50 THEN RAISE EXCEPTION 'max must be 1 to 50' USING ERRCODE = '22023'; END IF;
  v_writer := current_setting('app.writer', true);
  FOR q IN
    SELECT i.id, m.vehicle_a_id AS holder, m.vehicle_b_id AS listed, m.id AS proposal, m.ai_confidence, m.ai_reasoning, m.reviewed_by
      FROM import_queue i JOIN merge_proposals m ON m.id = (i.revision_detail ->> 'relist_proposal_id')::uuid
     WHERE i.status = 'revision' AND i.next_action = 'relink' AND i.outcome IS NULL
       AND i.revision_source = 'extract-ebay-motors' AND i.revision_reason = 'duplicate_key'
       AND i.next_attempt_at <= now() AND i.vehicle_id = m.vehicle_b_id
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

COMMENT ON FUNCTION public.ebay_relist_verdict(uuid, uuid) IS 'Whether a blank eBay vehicle is a relisting of the vehicle holding its stated VIN: same_car, or undecided with the failed tests. Rules in 20261222212000.';
COMMENT ON FUNCTION public.ebay_relist_facts(uuid) IS 'One vehicle''s eBay listing facts for the relist reader; no seller, no description.';
COMMENT ON FUNCTION public.ebay_relist_read_batch(integer) IS 'Due eBay relist pairs that pass ebay_relist_verdict, with the facts to read. Defers the others 30 days. Files and merges nothing.';
COMMENT ON FUNCTION public.record_ebay_relist_reading(uuid, text, numeric, text, text) IS 'Files an AI reader''s MERGE / SKIP / REVIEW on an eBay relist as one new merge_proposals row; MERGE at 0.90 or more is approved.';
COMMENT ON FUNCTION public.fold_ebay_relists(boolean, integer) IS 'Merges eBay relist pairs whose merge_proposals row an AI reader approved, through merge_into_primary. execute=false writes nothing.';

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['ebay_relist_verdict(uuid, uuid)', 'ebay_relist_facts(uuid)', 'ebay_relist_read_batch(integer)',
    'record_ebay_relist_reading(uuid, text, numeric, text, text)', 'fold_ebay_relists(boolean, integer)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
END $$;
