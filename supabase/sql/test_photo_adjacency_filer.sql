-- Contract: album-adjacent photo filer (20261202230500_photo_adjacency_filer.sql) on a fresh database.
-- Fixtures copy the live definitions read 2026-12-02 (vehicle_images columns used, reattribution_audit,
-- capture_set_candidates/members/links, filing_run_gate, auto_filing_audit_queue, filing_gate_enqueue/eval,
-- _filing_gate_check and the 7-argument attribute_testimony verbatim). The scenario is the 2026-04-28 shop day:
-- a Firebird frame filed by a reviewed visual chain, two unfiled seat-panel frames 5 s and 11 min later, the
-- Firebird's interior work the day before, and a Mustang with chassis frames that morning.
-- ALLOW_RAW_TESTIMONY_WRITE: fixture rows on the disposable CI database only; production is never touched.
-- The fixture tables copy live definitions as they are (no foreign keys live), so the copies carry none either:
-- guardrail-allow(center-key-fk): vehicle_observations.vehicle_id: fixture copy of the live column
-- guardrail-allow(center-key-fk): reattribution_audit.old_observation_id: fixture copy of the live column
-- guardrail-allow(center-key-fk): reattribution_audit.old_vehicle_id: fixture copy of the live column
-- guardrail-allow(center-key-fk): reattribution_audit.new_observation_id: fixture copy of the live column
-- guardrail-allow(center-key-fk): reattribution_audit.new_vehicle_id: fixture copy of the live column
-- guardrail-allow(center-key-fk): capture_set_candidates.vehicle_id: fixture copy of the live column
-- guardrail-allow(center-key-fk): capture_set_links.image_id: fixture copy of the live column
-- guardrail-allow(center-key-fk): capture_set_links.vehicle_id: fixture copy of the live column
-- guardrail-allow(center-key-fk): auto_filing_audit_queue.image_id: fixture copy of the live column
-- guardrail-allow(center-key-fk): auto_filing_audit_queue.vehicle_id: fixture copy of the live column
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE TYPE public.vision_gate_status AS ENUM ('pending','approved','rejected_personal','rejected_misattributed','review_needed');
CREATE TYPE public.content_approval_status AS ENUM ('pending','auto_approved','approved','rejected');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text);
CREATE TABLE public.vehicle_images (
  id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, taken_at timestamptz,
  latitude numeric, longitude numeric, source text, ai_scan_metadata jsonb, file_hash text,
  is_sensitive boolean DEFAULT false, is_duplicate boolean DEFAULT false, is_superseded boolean DEFAULT false,
  is_document boolean DEFAULT false, doc_flag boolean DEFAULT false, is_primary boolean DEFAULT false,
  is_approved boolean DEFAULT false, approval_status public.content_approval_status DEFAULT 'pending',
  vision_gate_status public.vision_gate_status DEFAULT 'pending', image_vehicle_match_status text,
  updated_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid);
CREATE TABLE public.reattribution_audit (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), observation_type text,
  old_observation_id uuid, old_vehicle_id uuid, new_observation_id uuid, new_vehicle_id uuid, reason text,
  actor_user_id uuid, created_at timestamptz DEFAULT now());
CREATE TABLE public.capture_set_candidates (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), run_id uuid NOT NULL,
  user_id uuid NOT NULL, set_key text NOT NULL, image_ids uuid[] NOT NULL CHECK (cardinality(image_ids) > 0),
  vehicle_id uuid NOT NULL, rank smallint NOT NULL CHECK (rank >= 1),
  combined numeric NOT NULL CHECK (combined BETWEEN 0 AND 1), margin numeric NOT NULL CHECK (margin BETWEEN -1 AND 1),
  band text NOT NULL CHECK (band IN ('clear','likely','weak','tie')), signals jsonb NOT NULL CHECK (jsonb_typeof(signals) = 'object'),
  method text NOT NULL, created_by text NOT NULL, created_at timestamptz DEFAULT now(), revoked_at timestamptz,
  revoked_reason text, UNIQUE (run_id, set_key, vehicle_id));
CREATE TABLE public.capture_set_members (candidate_id uuid NOT NULL REFERENCES public.capture_set_candidates(id) ON DELETE CASCADE,
  image_id uuid NOT NULL REFERENCES public.vehicle_images(id) ON DELETE CASCADE, role text NOT NULL DEFAULT 'unfiled' CHECK (role = 'unfiled'),
  added_run uuid NOT NULL, added_via text NOT NULL CHECK (added_via IN ('writer','backfill')), added_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (candidate_id, image_id));
CREATE TABLE public.capture_set_links (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), run_id uuid, set_key text NOT NULL,
  image_id uuid, vehicle_id uuid, confidence numeric NOT NULL, evidence jsonb, before_image jsonb, result jsonb,
  created_at timestamptz DEFAULT now(), reverted_at timestamptz);
CREATE TABLE public.filing_run_gate (run_id text PRIMARY KEY, planned_n int NOT NULL, required_n int NOT NULL,
  correct int DEFAULT 0, wrong int DEFAULT 0, unclear int DEFAULT 0, error_rate numeric, passed boolean DEFAULT false,
  evaluated_at timestamptz, note text);
CREATE TABLE public.auto_filing_audit_queue (id bigserial PRIMARY KEY, image_id uuid, vehicle_id uuid, source text,
  run_id text, queued_at timestamptz DEFAULT now(), status text DEFAULT 'pending'
  CHECK (status IN ('pending','correct','wrong','unclear')), reason text, verified_at timestamptz, UNIQUE (image_id, run_id));
CREATE FUNCTION public.filing_gate_enqueue(p_run text, p_items jsonb) RETURNS jsonb LANGUAGE plpgsql AS $function$
declare n int; req int; q int;
begin
  n := jsonb_array_length(p_items); req := least(10,n);
  insert into auto_filing_audit_queue(image_id,vehicle_id,source,run_id)
  select (e->>'image_id')::uuid,(e->>'vehicle_id')::uuid,'pre_gate',p_run
  from (select e from jsonb_array_elements(p_items) e order by random() limit req) s
  on conflict do nothing;
  get diagnostics q=row_count;
  insert into filing_run_gate(run_id,planned_n,required_n,note) values(p_run,n,req,'awaiting visual verification')
  on conflict (run_id) do update set planned_n=excluded.planned_n, required_n=excluded.required_n, passed=false, note='re-enqueued';
  return jsonb_build_object('run',p_run,'planned',n,'required',req,'queued',q);
end $function$;
CREATE FUNCTION public.filing_gate_eval(p_run text) RETURNS jsonb LANGUAGE plpgsql AS $function$
declare g filing_run_gate; c int; w int; u int; er numeric; ok boolean;
begin
  select * into g from filing_run_gate where run_id=p_run;
  if not found then return jsonb_build_object('run',p_run,'passed',false,'why','no gate row: call filing_gate_enqueue first'); end if;
  select count(*) filter (where status='correct'),count(*) filter (where status='wrong'),count(*) filter (where status='unclear')
    into c,w,u from auto_filing_audit_queue where run_id=p_run and source='pre_gate';
  er := case when c+w>0 then w::numeric/(c+w) end;
  ok := (c+w+u) >= g.required_n and (c+w) > 0 and er <= 0.05;
  update filing_run_gate set correct=c,wrong=w,unclear=u,error_rate=er,passed=ok,evaluated_at=now(),
    note=case when ok then 'passed' when (c+w+u)<g.required_n then 'insufficient verified sample' else 'ABORT: error rate > 5%' end
  where run_id=p_run;
  return jsonb_build_object('run',p_run,'passed',ok,'correct',c,'wrong',w,'unclear',u,'error_rate',er,'required',g.required_n);
end $function$;
CREATE FUNCTION public._filing_gate_check() RETURNS trigger LANGUAGE plpgsql AS $function$
begin
  if not exists (select 1 from filing_run_gate where run_id=NEW.run_id::text and passed) then
    raise exception 'filing visual gate: run % has no passed visual verification', NEW.run_id;
  end if;
  return NEW;
end $function$;
CREATE TRIGGER trg_filing_gate BEFORE INSERT ON public.capture_set_links FOR EACH ROW EXECUTE FUNCTION public._filing_gate_check();
-- attribute_testimony (7 arguments), verbatim from production 2026-12-02:
CREATE OR REPLACE FUNCTION public.attribute_testimony(p_observation_type text, p_observation_id uuid, p_target_vehicle_id uuid, p_reason text, p_actor_user_id uuid DEFAULT NULL::uuid, p_confidence numeric DEFAULT NULL::numeric, p_signal text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_old_vehicle_id uuid;
  v_is_primary     boolean;
  v_file_hash      text;
  v_keep_primary   boolean := false;
BEGIN
  IF p_observation_type NOT IN ('image','observation') THEN
    RAISE EXCEPTION 'observation_type must be image or observation, got %', p_observation_type;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM vehicles WHERE id = p_target_vehicle_id) THEN
    RAISE EXCEPTION 'target vehicle % does not exist', p_target_vehicle_id;
  END IF;

  IF p_observation_type = 'image' THEN
    SELECT vehicle_id, COALESCE(is_primary,false), file_hash
      INTO v_old_vehicle_id, v_is_primary, v_file_hash
      FROM vehicle_images WHERE id = p_observation_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'image % not found', p_observation_id;
    END IF;

    -- FIRST-attribution ONLY. Already-attributed -> use relink_testimony to move.
    IF v_old_vehicle_id IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'already_attributed',
        'observation_id', p_observation_id, 'current_vehicle_id', v_old_vehicle_id,
        'hint', 'use relink_testimony() to move an already-attributed image');
    END IF;

    -- Guard: identical content already on target (the (vehicle_id,file_hash) rule).
    IF v_file_hash IS NOT NULL AND EXISTS (
      SELECT 1 FROM vehicle_images b
      WHERE b.vehicle_id = p_target_vehicle_id AND b.file_hash = v_file_hash
    ) THEN
      RETURN jsonb_build_object('success', false, 'error', 'file_hash_exists_on_target',
        'observation_id', p_observation_id);
    END IF;

    -- Keep is_primary only if it was primary AND target has no primary yet;
    -- otherwise force false (respect the one-primary-per-vehicle index).
    v_keep_primary := v_is_primary AND NOT EXISTS (
      SELECT 1 FROM vehicle_images b
      WHERE b.vehicle_id = p_target_vehicle_id AND b.is_primary = true
        AND COALESCE(b.is_document,false) = false
        AND COALESCE(b.is_duplicate,false) = false
    );

    UPDATE vehicle_images
       SET vehicle_id = p_target_vehicle_id,
           is_primary = v_keep_primary,
           vision_gate_status = CASE
             WHEN vision_gate_status = 'pending' AND COALESCE(is_sensitive, false) = false
             THEN 'approved'::public.vision_gate_status
             ELSE vision_gate_status
           END,
           is_approved = CASE
             WHEN vision_gate_status = 'pending' AND COALESCE(is_sensitive, false) = false
             THEN true
             ELSE is_approved
           END,
           approval_status = CASE
             WHEN vision_gate_status = 'pending' AND COALESCE(is_sensitive, false) = false
             THEN 'approved'
             ELSE approval_status
           END,
           updated_at = NOW()
     WHERE id = p_observation_id;

  ELSE
    SELECT vehicle_id INTO v_old_vehicle_id
      FROM vehicle_observations WHERE id = p_observation_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'observation % not found', p_observation_id;
    END IF;
    IF v_old_vehicle_id IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'already_attributed',
        'observation_id', p_observation_id, 'current_vehicle_id', v_old_vehicle_id,
        'hint', 'use reattribute_observation() to move an already-attributed observation');
    END IF;
    UPDATE vehicle_observations
       SET vehicle_id = p_target_vehicle_id
     WHERE id = p_observation_id;
  END IF;

  INSERT INTO reattribution_audit (
    observation_type, old_observation_id, old_vehicle_id,
    new_observation_id, new_vehicle_id, reason, actor_user_id)
  VALUES (
    p_observation_type, p_observation_id, NULL,
    p_observation_id, p_target_vehicle_id,
    'first_attribution: ' || COALESCE(p_reason,'')
      || COALESCE('; confidence=' || p_confidence::text, '')
      || COALESCE('; signal=' || p_signal, ''),
    p_actor_user_id);

  RETURN jsonb_build_object(
    'success', true,
    'mode', 'first_attribution',
    'observation_type', p_observation_type,
    'observation_id', p_observation_id,
    'old_vehicle_id', NULL,
    'new_vehicle_id', p_target_vehicle_id,
    'confidence', p_confidence,
    'signal', p_signal);
END;
$function$

;

\i supabase/migrations/20261202230500_photo_adjacency_filer.sql
\i supabase/migrations/20261202235300_photo_adjacency_pooled_scorer.sql
\i supabase/migrations/20261203001100_photo_adjacency_album_anchors.sql

CREATE FUNCTION pg_temp.check(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', what; END IF; END $$;

-- Fixture: user ...01, Firebird ...fb, Mustang ...aa, shop at 35.97278,-114.85536.
INSERT INTO vehicles VALUES ('00000000-0000-4000-8000-0000000000fb', 1973, 'Pontiac', 'Firebird'),
                            ('00000000-0000-4000-8000-0000000000aa', 1966, 'Ford', 'Mustang');
CREATE FUNCTION pg_temp.img(p_id text, p_vehicle text, p_at text, p_source text, p_desc text, p_type text DEFAULT 'vehicle_interior',
  p_lat numeric DEFAULT 35.97278, p_lon numeric DEFAULT -114.85536) RETURNS void LANGUAGE sql AS $$
  INSERT INTO vehicle_images (id, vehicle_id, user_id, taken_at, latitude, longitude, source, file_hash, ai_scan_metadata)
  VALUES (('00000000-0000-4000-8000-' || lpad(p_id, 12, '0'))::uuid,
          CASE p_vehicle WHEN 'fb' THEN '00000000-0000-4000-8000-0000000000fb'::uuid WHEN 'mu' THEN '00000000-0000-4000-8000-0000000000aa'::uuid END,
          '00000000-0000-4000-8000-000000000001', p_at::timestamptz, p_lat, p_lon, p_source, md5(p_id),
          jsonb_build_object('classification', jsonb_build_object('description', p_desc, 'image_type', p_type,
            'is_automotive', true, 'image_medium', 'photograph')));
$$;
-- Firebird interior work the day before (filed by a reviewed visual chain) and the anchor 5 s before C1
SELECT pg_temp.img('101', 'fb', '2026-04-27 17:31:07Z', 'iphoto', 'Torn red seats, bare floor, door cards and rear seat absent.');
SELECT pg_temp.img('102', 'fb', '2026-04-27 22:36:53Z', 'iphoto', 'Black carpet being fitted; loose boot, seats and door cards absent.');
SELECT pg_temp.img('103', 'fb', '2026-04-28 19:05:18Z', 'iphoto', 'Rear of red Firebird in shop, trunk open; other car in background.', 'vehicle_exterior');
INSERT INTO reattribution_audit (observation_type, old_observation_id, new_observation_id, new_vehicle_id, reason)
SELECT 'image', id, id, vehicle_id, 'first_attribution: reviewed_image_attribution_v1; signal=reviewed_visual_chain'
  FROM vehicle_images WHERE vehicle_id = '00000000-0000-4000-8000-0000000000fb';
-- Mustang: album intake (stamped at ingest), chassis work that morning and one interior frame
SELECT pg_temp.img('201', 'mu', '2026-04-28 09:22:46Z', 'iphoto', 'Vehicle undercarriage view from below showing frame, suspension components', 'undercarriage');
SELECT pg_temp.img('202', 'mu', '2026-04-28 09:26:02Z', 'iphoto', 'Top-down view of a vehicle interior showing dashboard, steering wheel');
SELECT pg_temp.img('203', 'mu', '2026-04-28 16:29:15Z', 'iphoto', 'Undercarriage view of a vehicle on a lift showing floor pan', 'undercarriage');
-- A Mustang frame filed by a proposal signal is never an anchor
SELECT pg_temp.img('204', 'mu', '2026-04-28 19:10:00Z', 'capture_relay_ios', 'Interior seat close-up');
INSERT INTO reattribution_audit (observation_type, old_observation_id, new_observation_id, new_vehicle_id, reason)
VALUES ('image', '00000000-0000-4000-8000-000000000204', '00000000-0000-4000-8000-000000000204',
        '00000000-0000-4000-8000-0000000000aa', 'first_attribution: capture_set_scored_session: x; signal=capture_set_scored_session');
-- Candidates: C1 red panels (own text: interior), C2 the same rack black (text names no system), C3 far from any anchor,
-- C4 unclassified, C5 at another site
SELECT pg_temp.img('301', NULL, '2026-04-28 19:05:23Z', 'iphoto', 'Four reddish interior trim panels hanging on rack before coating.', 'part_closeup', 35.97281, -114.85534);
SELECT pg_temp.img('302', NULL, '2026-04-28 19:16:30Z', 'iphoto', 'Matching rack/panel arrangement now black; color/state transition supported by pair.', 'part_closeup', 35.97277, -114.85538);
SELECT pg_temp.img('303', NULL, '2026-04-28 22:00:00Z', 'iphoto', 'Seat cushion on bench.', 'part_closeup');
SELECT pg_temp.img('304', NULL, '2026-04-28 19:06:00Z', 'iphoto', 'x', 'part_closeup');
UPDATE vehicle_images SET ai_scan_metadata = '{}' WHERE id = '00000000-0000-4000-8000-000000000304';
SELECT pg_temp.img('305', NULL, '2026-04-28 19:06:30Z', 'iphoto', 'Seat panel', 'part_closeup', 36.1, -115.1);
-- a neighbour that gives C2 its system: a seat frame at 19:44 (unfiled, classified)
SELECT pg_temp.img('306', NULL, '2026-04-28 19:44:52Z', 'iphoto', 'Black-covered bucket-seat cushion on workbench beside yellow foam', 'part_closeup');

CREATE TEMP TABLE s AS SELECT * FROM photo_adjacency_score('00000000-0000-4000-8000-000000000001',
  ARRAY['00000000-0000-4000-8000-000000000301','00000000-0000-4000-8000-000000000302','00000000-0000-4000-8000-000000000303',
        '00000000-0000-4000-8000-000000000304','00000000-0000-4000-8000-000000000305']::uuid[], false,
  (SELECT array_agg(id) FROM vehicle_images WHERE vehicle_id = '00000000-0000-4000-8000-0000000000aa' AND source = 'iphoto'));
SELECT pg_temp.check((SELECT band = 'clear' AND vehicle_id = '00000000-0000-4000-8000-0000000000fb' AND (signals->>'near_dt_s')::numeric = 5
  FROM s WHERE image_id = '00000000-0000-4000-8000-000000000301'), 'C1 clear for the Firebird, 5 s from its anchor');
SELECT pg_temp.check((SELECT band = 'clear' AND signals->>'system' = 'interior' AND signals->>'system_basis' = 'sequence'
  FROM s WHERE image_id = '00000000-0000-4000-8000-000000000302'), 'C2 clear, system from its neighbours');
SELECT pg_temp.check((SELECT (signals->>'same_system_frames')::int = 2 AND (signals->>'best_other_same_system')::int = 1
  FROM s WHERE image_id = '00000000-0000-4000-8000-000000000301'), 'context: Firebird 2 interior frames vs Mustang 1 (proposal filing excluded)');
SELECT pg_temp.check(NOT EXISTS (SELECT 1 FROM s WHERE image_id IN ('00000000-0000-4000-8000-000000000303','00000000-0000-4000-8000-000000000305')),
  'a frame far in time or place from any anchor is not scored');
SELECT pg_temp.check((SELECT band = 'likely' AND signals->'reasons' ? 'no_physical_classification'
  FROM s WHERE image_id = '00000000-0000-4000-8000-000000000304'), 'an unclassified frame is queued, not filed');
SELECT pg_temp.check(NOT EXISTS (SELECT 1 FROM s WHERE vehicle_id = '00000000-0000-4000-8000-0000000000aa'),
  'the scored-session Mustang frame at 19:10 neither anchors nor contests');

-- A trusted Mustang frame inside the contest window makes the frame a tie
SELECT pg_temp.img('205', 'mu', '2026-04-28 19:40:00Z', 'iphoto', 'Mustang floor pan underside', 'undercarriage');
SELECT pg_temp.check((SELECT band FROM photo_adjacency_score('00000000-0000-4000-8000-000000000001',
  ARRAY['00000000-0000-4000-8000-000000000301']::uuid[], false, (SELECT array_agg(id) FROM vehicle_images WHERE vehicle_id = '00000000-0000-4000-8000-0000000000aa' AND source = 'iphoto')) WHERE rank = 1) = 'tie',
  'another car at the site within the hour contests');
-- the same Mustang frame does not contest when the scan did not see it in a vehicle album
SELECT pg_temp.check((SELECT band FROM photo_adjacency_score('00000000-0000-4000-8000-000000000001',
  ARRAY['00000000-0000-4000-8000-000000000301']::uuid[], false, ARRAY['00000000-0000-4000-8000-000000000201']::uuid[])
  WHERE rank = 1) = 'clear', 'an ingest-stamped filing outside the album list neither anchors nor contests');
-- a second copy of a filed photo (within 1 s of it) is never clear
SELECT pg_temp.img('307', NULL, '2026-04-28 19:05:18.4Z', 'iphoto', 'Four reddish interior trim panels hanging on rack.', 'part_closeup');
SELECT pg_temp.check((SELECT band <> 'clear' AND signals->'reasons' ? 'same_capture_as_filed_row' FROM photo_adjacency_score(
  '00000000-0000-4000-8000-000000000001', ARRAY['00000000-0000-4000-8000-000000000307']::uuid[], false, (SELECT array_agg(id) FROM vehicle_images WHERE vehicle_id = '00000000-0000-4000-8000-0000000000aa' AND source = 'iphoto')) WHERE rank = 1),
  'same capture as a filed row');
UPDATE vehicle_images SET is_duplicate = true WHERE id = '00000000-0000-4000-8000-000000000307';
UPDATE vehicle_images SET is_superseded = true WHERE id = '00000000-0000-4000-8000-000000000205';

-- Gate, then apply: refused before the visual gate passes, filed after. The scan records the run and its album anchors.
SELECT photo_adjacency_run_record('00000000-0000-4000-8000-00000000a001', '00000000-0000-4000-8000-000000000001',
  jsonb_build_object('window_from', '2026-04-28', 'window_to', '2026-04-29', 'scan', '{}'::jsonb,
                     'album_anchor_ids', to_jsonb((SELECT array_agg(id) FROM vehicle_images WHERE vehicle_id = '00000000-0000-4000-8000-0000000000aa' AND source = 'iphoto'))));
SELECT pg_temp.check((SELECT cardinality(album_anchor_ids) = 4 FROM photo_adjacency_runs), 'run keeps its album anchors');
SELECT photo_adjacency_apply('00000000-0000-4000-8000-00000000a001', '00000000-0000-4000-8000-000000000001',
  ARRAY['00000000-0000-4000-8000-000000000301','00000000-0000-4000-8000-000000000302','00000000-0000-4000-8000-000000000304']::uuid[], 'gate');
SELECT pg_temp.check((SELECT count(*) FROM capture_set_candidates WHERE method = 'album_adjacent_v1') = 3, 'three proposals queued');
SELECT pg_temp.check((SELECT count(*) FROM auto_filing_audit_queue WHERE run_id = '00000000-0000-4000-8000-00000000a001') = 2, 'both clear frames sent to the visual gate');
SELECT pg_temp.check((SELECT clear = 2 AND likely = 1 FROM photo_adjacency_runs), 'run row counts');
DO $$ BEGIN
  PERFORM photo_adjacency_apply('00000000-0000-4000-8000-00000000a001', '00000000-0000-4000-8000-000000000001',
    ARRAY['00000000-0000-4000-8000-000000000301','00000000-0000-4000-8000-000000000302']::uuid[], 'apply');
  RAISE EXCEPTION 'apply ran without a passed gate';
EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE 'filing visual gate%' THEN RAISE; END IF;
END $$;
SELECT pg_temp.check((SELECT vehicle_id IS NULL FROM vehicle_images WHERE id = '00000000-0000-4000-8000-000000000301'), 'nothing filed before the gate');
UPDATE auto_filing_audit_queue SET status = 'correct', verified_at = now() WHERE run_id = '00000000-0000-4000-8000-00000000a001';
SELECT pg_temp.check((filing_gate_eval('00000000-0000-4000-8000-00000000a001')->>'passed')::boolean, 'gate passes');
SELECT pg_temp.check((photo_adjacency_apply('00000000-0000-4000-8000-00000000a001', '00000000-0000-4000-8000-000000000001',
    ARRAY['00000000-0000-4000-8000-000000000301','00000000-0000-4000-8000-000000000302','00000000-0000-4000-8000-000000000304']::uuid[], 'apply')->>'filed')::int = 2,
  'two frames filed');
SELECT pg_temp.check((SELECT count(*) FROM vehicle_images WHERE vehicle_id = '00000000-0000-4000-8000-0000000000fb'
  AND id IN ('00000000-0000-4000-8000-000000000301','00000000-0000-4000-8000-000000000302')) = 2, 'on the Firebird');
SELECT pg_temp.check((SELECT count(*) FROM reattribution_audit WHERE reason LIKE '%signal=album_adjacent_work_context%') = 2, 'audit rows');
SELECT pg_temp.check((SELECT count(*) FROM capture_set_links WHERE run_id = '00000000-0000-4000-8000-00000000a001') = 2, 'link receipts');
SELECT pg_temp.check((SELECT filed FROM photo_adjacency_runs) = 2, 'run filed count');
SELECT pg_temp.check(NOT photo_adjacency_anchor_trusted('00000000-0000-4000-8000-000000000301', '00000000-0000-4000-8000-0000000000fb', 'iphoto'),
  'this filer''s own filings never become anchors');
-- holdout judges a filed frame as if it were not
SELECT pg_temp.check((SELECT signals->>'holdout_filed_vehicle' = '00000000-0000-4000-8000-0000000000fb' FROM photo_adjacency_score(
  '00000000-0000-4000-8000-000000000001', ARRAY['00000000-0000-4000-8000-000000000301']::uuid[], true, (SELECT array_agg(id) FROM vehicle_images WHERE vehicle_id = '00000000-0000-4000-8000-0000000000aa' AND source = 'iphoto')) WHERE rank = 1), 'holdout');
-- callers
SET ROLE anon;
DO $$ BEGIN PERFORM photo_adjacency_score('00000000-0000-4000-8000-000000000001', '{}'::uuid[]); RAISE EXCEPTION 'anon scored';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
RESET ROLE;
-- keywords match at a word start: a welding machine beside cabinets is not interior work, a primer is not a rim
SELECT pg_temp.check(photo_adjacency_system('A Miller welding machine next to black storage cabinets') IS NULL, 'cabinets is not cabin');
SELECT pg_temp.check(photo_adjacency_system('Fresh primer on the quarter') = 'body', 'primer is body, not wheels');
SELECT pg_temp.check(photo_adjacency_system('Torn red seats, bare floor') = 'interior', 'seats are interior');
SELECT 'photo adjacency filer PASS' AS result;
