-- Whose car was it? The question, its answer, and the next question (20261231161700)
--
-- WHY. For whom a day's work was done starts with whose car it was on (work_sessions.own_car, stack S62). The record settles 284 of one library's 2,083
-- sessions. work_days_open_owner() lists what would settle the rest, and nobody is asked: my_signature_queue(), where the phone and the site show what
-- waits for a person's word, returned no item at all on 2026-12-31, while 94 open lines on 92 cars stood under 1,313 sessions.
--
-- WHAT
--   the statement   record_garage_owner_correction() takes one more kind: {"worked_on": [{"whose": "own"|"other"|"unknown", "from": day, "until": day}, …]}.
--                   Whose the car was on the days the person worked on it. It says nothing about title, about the garage or about any other day, so nobody has
--                   to know the date a car came to answer it. Keyed as observation property whose_car_worked_on, private.
--   what it proves  person_car_events() reads it as held (theirs) or other (somebody else's) on the first and the last of those days; unknown proves nothing.
--   the rule        person_car_spans(), two lines: what a person says is not theirs stays so until something says it came to them; and the day something is
--                   said of is settled by it, even where what comes later leaves the days after it open.
--   the question    whose_car_questions(person): one a car, the one that settles most sessions first, with the car's lead photo and the shop on file as
--                   owner, consigner or seller. my_signature_queue() returns twelve under "questions", beside the items that wait for a
--                   signature, so an app that does not know them shows what it showed before.
--   the answer      answer_whose_car(car, from, until, own|other|unknown, [when it changed hands]) files the statement as the signed-in person, settles their
--                   sessions at once and returns the next question. take_back withdraws it, and the question comes back.
--
-- WHO SEES IT. The person alone: the queue and the answer take the account from the token and no argument names one. The dates in titles and deal papers that
-- leave a stretch open are not in the question, only the person's own first and last day of work.
--
-- guardrail-allow(testimony-write): record_garage_owner_correction: the existing writer of a person's own correction (20261008050000), as production runs it; no
--   new writer, it takes one more kind of correction.
-- Contract: supabase/sql/test_whose_car_question.sql. Undo: supabase/rollbacks/20261231161700_whose_car_question_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- Built on these versions of the four functions it changes. Another one in their place means somebody else changed it since: rebuild on that one.
DO $$
DECLARE f record;
BEGIN
  FOR f IN SELECT * FROM (VALUES
      ('public.person_car_events(uuid, uuid[])', 'c24a828afe55c14bf4c39f4511c6e516', 'a30ae60b81fa86b248c595fe80d48e42'),
      ('public.person_car_spans(uuid, uuid[])', '1c88bc5961ca7878ff2fe830ca86a490', 'c27a9f67c0440c36120ef27f034bf19f'),
      ('public.record_garage_owner_correction(uuid, uuid, uuid, jsonb, text, text, uuid)', 'b6bfae7abc1729113f27d24eab71ba95', 'cdc5296e555e56a2460f4b95358d5635'),
      ('public.my_signature_queue()', 'eac7a971eb1f06006d8d826ac005f13a', '0ad395b979e598b07d470b2f78470945')
    ) v (sig, was, is_now) LOOP
    IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure(f.sig)), '') NOT IN (f.was, f.is_now) THEN
      RAISE EXCEPTION '% is not the version this was built on', f.sig;
    END IF;
  END LOOP;
END $$;

-- 1. The statement: one more kind of correction, by the writer that already takes them.
DO $key$
DECLARE
  v_id constant uuid := 'b05ecac4-1231-4a11-8c01-0a05ecac4a05';
  v_measure jsonb;
BEGIN
  IF EXISTS (SELECT 1 FROM public.observation_properties p WHERE p.property_key = 'whose_car_worked_on') THEN RETURN; END IF;
  INSERT INTO public.schema_proposals (id, proposed_by_agent_key, proposal_type, payload, evidence, estimated_scope)
  VALUES (v_id, 'claude-whose-car-20261231', 'add_property',
    '{"property_key": "whose_car_worked_on", "label": "Whose car a person''s work was on", "data_type": "jsonb", "namespace_request": "core", "category": "provenance",
      "applies_to_kinds": ["provenance"], "cardinality": "multi", "discriminator_key": "speaker_user_id", "verification_scope": "instance", "expected_source_categories": ["owner"],
      "description": "A person''s own word on whose the car was on the days they worked on it: a list of stretches, each own, other or unknown, from their first day of work in it until the last. Private. Not a title, not a period of ownership, and nothing about the days between or after."}',
    '[{"role": "prototype_row", "source_table": "auction_comments", "row_id": "500b75ae-8f73-401e-b33a-d7062b7b5122", "quote": "I restored this car for the original owners", "reads": "other, on the days of the work"}]',
    '{"values": "vehicle_observations, kind provenance", "writer": "record_garage_owner_correction", "reader": "person_car_events"}');
  v_measure := public.schema_proposal_key_gate(ARRAY[v_id]);
  IF v_measure ->> 'decision' IS DISTINCT FROM 'ratified' THEN
    RAISE EXCEPTION 'whose car: the registry did not take the key: %', v_measure -> 'reasons';
  END IF;
END $key$;
UPDATE public.observation_properties SET visibility = 'hidden', namespace = 'core', deprecated_at = NULL WHERE property_key = 'whose_car_worked_on';

CREATE OR REPLACE FUNCTION public.record_garage_owner_correction(p_user_id uuid, p_vehicle_id uuid, p_request_id uuid, p_correction jsonb, p_source_excerpt text, p_authorization_ref text DEFAULT NULL::text, p_supersedes uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  actor uuid := auth.uid();
  service boolean := coalesce(auth.role()='service_role',false);
  v_source_id uuid; v_property_id uuid; result uuid; payload jsonb;
  previous public.vehicle_observations%ROWTYPE;
  old public.vehicle_observations%ROWTYPE;
  claim jsonb; role_name text; key_name text; image_key uuid; domain text;
  subject_key text; unresolved_label text; resolving_source boolean:=false;
  stretch jsonb; last_day date := '-infinity';
BEGIN
  IF p_user_id IS NULL OR p_request_id IS NULL
     OR (NOT service AND actor IS DISTINCT FROM p_user_id)
     OR (service AND NULLIF(btrim(p_authorization_ref),'') IS NULL) THEN
    RAISE EXCEPTION 'account authentication or explicit owner authorization required' USING ERRCODE='42501';
  END IF;
  IF NULLIF(btrim(p_source_excerpt),'') IS NULL OR length(p_source_excerpt)>4000 THEN
    RAISE EXCEPTION 'bounded exact source excerpt required' USING ERRCODE='23514';
  END IF;
  IF p_vehicle_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=p_vehicle_id AND v.merged_into_vehicle_id IS NULL) THEN
    RAISE EXCEPTION 'identified terminal vehicle required' USING ERRCODE='23514';
  END IF;
  IF jsonb_typeof(p_correction) IS DISTINCT FROM 'object'
     OR (SELECT count(*) FROM jsonb_object_keys(p_correction))<>1 THEN
    RAISE EXCEPTION 'one relationship or cover correction required' USING ERRCODE='23514';
  END IF;
  IF p_correction ? 'unresolved_vehicle' THEN
    domain:='unresolved_vehicle'; claim:=p_correction->domain;
    unresolved_label:=claim->>'label';
    IF p_vehicle_id IS NOT NULL OR jsonb_typeof(claim) IS DISTINCT FROM 'object'
      OR (SELECT count(*) FROM jsonb_object_keys(claim))<>2
      OR NOT claim ?& ARRAY['label','stated_roles']
      OR jsonb_typeof(claim->'label') IS DISTINCT FROM 'string'
      OR NULLIF(btrim(unresolved_label),'') IS NULL OR length(unresolved_label)>160
      OR jsonb_typeof(claim->'stated_roles') IS DISTINCT FROM 'array'
      OR jsonb_array_length(claim->'stated_roles')>8 THEN
      RAISE EXCEPTION 'bounded unresolved subject label and stated roles required' USING ERRCODE='23514';
    END IF;
    FOR role_name IN SELECT jsonb_array_elements_text(claim->'stated_roles') LOOP
      IF coalesce(role_name,'') NOT IN ('owner_current','owner_past','shared_interest','claimed_interest',
        'consignment','business_handling','sales_representative','transfer_pending') THEN
        RAISE EXCEPTION 'unknown stated role' USING ERRCODE='23514';
      END IF;
    END LOOP;
    IF jsonb_array_length(claim->'stated_roles')<>(SELECT count(DISTINCT value) FROM jsonb_array_elements(claim->'stated_roles')) THEN
      RAISE EXCEPTION 'duplicate stated role' USING ERRCODE='23514';
    END IF;
    -- This is raw source testimony. No core relationship property or physical
    -- vehicle is asserted until an explicitly identified successor is admitted.
  ELSIF p_correction ? 'relationship' THEN
    IF p_vehicle_id IS NULL THEN RAISE EXCEPTION 'identified vehicle required for a relationship property' USING ERRCODE='23514'; END IF;
    domain := 'relationship'; claim := p_correction->domain;
    SELECT p.id INTO v_property_id FROM public.observation_properties p
      WHERE p.property_key='garage_relationship' AND p.namespace='core' AND p.deprecated_at IS NULL;
    IF v_property_id IS NULL THEN RAISE EXCEPTION 'garage relationship property is not ratified' USING ERRCODE='23514'; END IF;
    IF jsonb_typeof(claim) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(claim)) NOT IN (6,7) OR NOT claim ?& ARRAY['roles','ownership_denied','title_status','disputed','start_date','end_date']
       OR EXISTS (SELECT 1 FROM jsonb_object_keys(claim) k
         WHERE NOT k=ANY(ARRAY['roles','ownership_denied','title_status','disputed','start_date','end_date','inventory_status']))
       OR jsonb_typeof(claim->'roles') IS DISTINCT FROM 'array'
       OR jsonb_typeof(claim->'ownership_denied') IS DISTINCT FROM 'boolean'
       OR jsonb_typeof(claim->'disputed') IS DISTINCT FROM 'boolean'
       OR coalesce(claim->>'title_status','') NOT IN ('unknown','not_in_name','reported_in_name','transfer_pending') THEN
      RAISE EXCEPTION 'invalid relationship shape' USING ERRCODE='23514';
    END IF;

    IF claim ? 'inventory_status' AND (jsonb_typeof(claim->'inventory_status') IS DISTINCT FROM 'string'
        OR claim->>'inventory_status' NOT IN ('current','previous','unknown')) THEN
      RAISE EXCEPTION 'inventory status must be current, previous or unknown' USING ERRCODE='23514';
    END IF;
    FOR role_name IN SELECT jsonb_array_elements_text(claim->'roles') LOOP
      IF coalesce(role_name,'') NOT IN ('owner_current','owner_past','shared_interest','claimed_interest',
          'consignment','business_handling','sales_representative','transfer_pending') THEN
        RAISE EXCEPTION 'unknown relationship role' USING ERRCODE='23514';
      END IF;
    END LOOP;
    IF jsonb_array_length(claim->'roles')<>(SELECT count(DISTINCT value) FROM jsonb_array_elements(claim->'roles'))
       OR (claim->'roles' ? 'owner_current' AND claim->'roles' ? 'owner_past')
       OR ((claim->>'ownership_denied')::boolean AND claim->'roles' ?| ARRAY['owner_current','owner_past'])
       OR (claim->'roles' ? 'owner_current' AND (claim->>'title_status'='transfer_pending' OR (claim->>'disputed')::boolean)) THEN
      RAISE EXCEPTION 'conflicting relationship assertions' USING ERRCODE='23514';
    END IF;
    FOREACH key_name IN ARRAY ARRAY['start_date','end_date'] LOOP
      IF claim->key_name<>'null'::jsonb AND (jsonb_typeof(claim->key_name)<>'string'
          OR claim->>key_name !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR NOT isfinite((claim->>key_name)::date)) THEN
        RAISE EXCEPTION 'tenure date must be an exact date or NULL' USING ERRCODE='23514';
      END IF;
    END LOOP;
    IF claim->>'start_date' IS NOT NULL AND claim->>'end_date' IS NOT NULL
       AND (claim->>'start_date')::date>(claim->>'end_date')::date THEN
      RAISE EXCEPTION 'tenure ends before it starts' USING ERRCODE='23514';
    END IF;
  ELSIF p_correction ? 'worked_on' THEN
    -- Whose the car was on the days this person worked on it, in stretches. Nothing about title, the garage or any other day.
    IF p_vehicle_id IS NULL THEN RAISE EXCEPTION 'identified vehicle required for work days' USING ERRCODE='23514'; END IF;
    domain := 'worked_on'; claim := p_correction->domain;
    SELECT p.id INTO v_property_id FROM public.observation_properties p
      WHERE p.property_key='whose_car_worked_on' AND p.namespace='core' AND p.deprecated_at IS NULL;
    IF v_property_id IS NULL THEN RAISE EXCEPTION 'whose_car_worked_on property is not registered' USING ERRCODE='23514'; END IF;
    IF jsonb_typeof(claim) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'stretches of days required' USING ERRCODE='23514'; END IF;
    IF jsonb_array_length(claim)>24 THEN RAISE EXCEPTION 'too many stretches' USING ERRCODE='23514'; END IF;
    FOR stretch IN SELECT x.value FROM jsonb_array_elements(claim) x LOOP
      IF jsonb_typeof(stretch) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'invalid stretch' USING ERRCODE='23514'; END IF;
      IF (SELECT count(*) FROM jsonb_object_keys(stretch))<>3 OR coalesce(stretch->>'whose','') NOT IN ('own','other','unknown')
         OR coalesce(stretch->>'from','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR coalesce(stretch->>'until','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN
        RAISE EXCEPTION 'a stretch is own, other or unknown, from one exact day until another' USING ERRCODE='23514';
      END IF;
      IF (stretch->>'from')::date>(stretch->>'until')::date OR (stretch->>'from')::date<=last_day OR (stretch->>'until')::date>current_date+1 THEN
        RAISE EXCEPTION 'stretches must be in order, apart and not in the future' USING ERRCODE='23514';
      END IF;
      last_day := (stretch->>'until')::date;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM public.work_sessions s WHERE s.user_id=p_user_id AND s.vehicle_id=p_vehicle_id) THEN
      RAISE EXCEPTION 'no work of this account on this car' USING ERRCODE='23514';
    END IF;
  ELSIF p_correction ? 'cover_image_id' THEN
    IF p_vehicle_id IS NULL THEN RAISE EXCEPTION 'identified vehicle required for a cover' USING ERRCODE='23514'; END IF;
    domain := 'cover_image_id'; image_key := (p_correction->>domain)::uuid;
    IF NOT EXISTS (SELECT 1 FROM public.vehicle_images i WHERE i.id=image_key
        AND i.vehicle_id=p_vehicle_id AND i.user_id=p_user_id
        AND i.is_superseded IS NOT TRUE AND i.is_duplicate IS NOT TRUE AND i.is_document IS NOT TRUE
        AND coalesce(i.image_vehicle_match_status,'pending') NOT IN ('mismatch','unrelated')
        AND coalesce(i.vision_gate_status,'approved')='approved') THEN
      RAISE EXCEPTION 'cover must be this account same-vehicle eligible image' USING ERRCODE='23514';
    END IF;
  ELSE RAISE EXCEPTION 'unknown correction domain' USING ERRCODE='23514';
  END IF;
  SELECT s.id INTO v_source_id FROM public.observation_sources s WHERE s.slug='owner-input';
  IF v_source_id IS NULL THEN RAISE EXCEPTION 'owner input source unavailable'; END IF;
  payload := jsonb_build_object('claim_contract','garage_owner_correction_v1',
    'speaker_user_id',p_user_id,'correction',p_correction,'is_public',false,
    'intake_actor',CASE WHEN service THEN 'authorized_agent' ELSE 'account' END,
    'authorization_ref',p_authorization_ref,'supersedes',p_supersedes,
    'observed_at_basis','statement_receipt');
  IF unresolved_label IS NOT NULL THEN payload:=payload||jsonb_build_object('physical_identity','unresolved','property_admission','raw_source_only'); END IF;
  -- The existing image witness trigger creates the typed image FK.
  IF image_key IS NOT NULL THEN payload := payload||jsonb_build_object('image_id',image_key); END IF;
  IF v_property_id IS NOT NULL THEN payload := payload||jsonb_build_object(CASE domain WHEN 'worked_on' THEN 'whose_car_worked_on' ELSE 'garage_relationship' END,claim); END IF;
  subject_key:=coalesce(p_vehicle_id::text,'unresolved:'||md5(unresolved_label));
  PERFORM pg_advisory_xact_lock(hashtextextended(p_user_id::text||':'||subject_key||':'||domain,0));
  SELECT * INTO old FROM public.vehicle_observations o
    WHERE o.content_hash=md5('garage-correction:'||p_user_id::text||':'||p_request_id::text)
      AND o.source_id=v_source_id LIMIT 1;
  IF FOUND THEN
    IF old.vehicle_id IS DISTINCT FROM p_vehicle_id OR old.structured_data IS DISTINCT FROM payload
       OR old.content_text IS DISTINCT FROM p_source_excerpt THEN
      RAISE EXCEPTION 'request key reused with different content' USING ERRCODE='23514';
    END IF;
    RETURN old.id;
  END IF;
  IF p_supersedes IS NOT NULL THEN
    SELECT * INTO previous FROM public.vehicle_observations WHERE id=p_supersedes FOR UPDATE;
    resolving_source:=p_vehicle_id IS NOT NULL AND domain='relationship' AND previous.vehicle_id IS NULL
      AND coalesce(previous.structured_data->'correction' ? 'unresolved_vehicle',false);
    IF NOT FOUND OR (previous.vehicle_id IS DISTINCT FROM p_vehicle_id AND NOT resolving_source)
       OR previous.submitted_by_user_id IS DISTINCT FROM p_user_id
       OR previous.extraction_method<>'garage_owner_correction_v1' OR previous.is_superseded IS TRUE
       OR NOT (previous.structured_data->'correction' ? domain OR resolving_source) THEN
      RAISE EXCEPTION 'preceding correction missing, changed or belongs to another account/domain' USING ERRCODE='23514';
    END IF;
  ELSIF EXISTS (SELECT 1 FROM public.vehicle_observations o WHERE
      (o.vehicle_id=p_vehicle_id OR (p_vehicle_id IS NULL AND o.vehicle_id IS NULL
        AND o.structured_data->'correction'->'unresolved_vehicle'->>'label'=unresolved_label))
      AND o.submitted_by_user_id=p_user_id AND o.extraction_method='garage_owner_correction_v1'
      AND o.is_superseded IS NOT TRUE AND o.structured_data->'correction' ? domain) THEN
    RAISE EXCEPTION 'name the preceding correction' USING ERRCODE='23514';
  END IF;
  INSERT INTO public.vehicle_observations (
    vehicle_id,subject_type,subject_id,property_id,source_id,source_identifier,observed_at,
    content_text,content_hash,structured_data,submitted_by_user_id,observer_raw,extraction_method,kind,confidence,confidence_score
  ) VALUES (
    p_vehicle_id,'user',p_user_id,v_property_id,v_source_id,p_request_id::text,now(),p_source_excerpt,
    md5('garage-correction:'||p_user_id::text||':'||p_request_id::text),payload,p_user_id,
    jsonb_build_object('user_id',p_user_id,'intake_actor',payload->>'intake_actor'),
    'garage_owner_correction_v1',CASE WHEN image_key IS NULL THEN 'provenance'::public.observation_kind
      ELSE 'media'::public.observation_kind END,'high',0.95
  ) RETURNING id INTO result;
  IF p_supersedes IS NOT NULL THEN
    UPDATE public.vehicle_observations SET is_superseded=true,superseded_by=result,superseded_at=now(),
      lineage_chain=array_append(coalesce(lineage_chain,ARRAY[]::uuid[]),result) WHERE id=p_supersedes;
  END IF;
  RETURN result;
END $function$;

-- 2. What it says about a car, and the rule.
CREATE OR REPLACE FUNCTION public.person_car_events(p_user uuid, p_vehicles uuid[])
 RETURNS TABLE(vehicle_id uuid, on_day date, says text, witness text, source_table text, source_id uuid)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH me AS (
    -- the words of their name; one word alone names nobody
    SELECT CASE WHEN count(DISTINCT n.w) > 1 THEN array_agg(DISTINCT n.w) END AS names
      FROM profiles p CROSS JOIN LATERAL regexp_split_to_table(lower(p.full_name), '[^[:alpha:]]+') AS n (w)
     WHERE p.id = p_user AND length(n.w) > 1
  ), sale AS (
    -- cars sold, or bought, under a name this person has claimed
    SELECT o.id, o.vehicle_id, (o.start_at AT TIME ZONE 'UTC')::date AS came, (o.end_at AT TIME ZONE 'UTC')::date AS went
      FROM vehicle_ownerships o
      JOIN external_identities i ON i.id = o.owner_identity_id AND i.claimed_by_user_id = p_user
     WHERE o.vehicle_id = ANY (p_vehicles) AND o.basis = 'auction_sale' AND o.superseded_at IS NULL
  ), held AS (
    SELECT o.id, o.vehicle_id, o.start_date AS came, o.end_date AS went
      FROM vehicle_ownerships o
     WHERE o.vehicle_id = ANY (p_vehicles) AND o.owner_profile_id = p_user AND o.superseded_at IS NULL
  ), paper AS (
    -- titles and statements filed as ownership evidence, when the row names this person by key
    SELECT o.id, o.vehicle_id, o.structured_data AS d, (o.observed_at AT TIME ZONE 'UTC')::date AS seen,
           left(coalesce(o.structured_data ->> 'title_issued', o.structured_data ->> 'title_issue_date'), 10) AS issued,
           o.structured_data ->> 'title_names_uploader' AS names_them,
           regexp_split_to_array(lower(concat_ws(' ', o.structured_data ->> 'owner_name', o.structured_data ->> 'owner_names')), '[^[:alpha:]]+') AS owner_words,
           ARRAY(SELECT b.w FROM regexp_split_to_table(lower(o.structured_data ->> 'buyer'), '[^[:alpha:]]+') AS b (w) WHERE length(b.w) > 1) AS buyer_words
      FROM vehicle_observations o
     WHERE o.kind = 'ownership' AND o.is_superseded IS NOT TRUE AND o.vehicle_id = ANY (p_vehicles)
       AND p_user::text IN (o.submitted_by_user_id::text, o.observer_raw ->> 'derived_for_user', o.extraction_metadata ->> 'submitted_under_user')
  ), word AS MATERIALIZED (
    -- what this person says in the app about a car
    SELECT o.id, o.vehicle_id, (o.observed_at AT TIME ZONE 'UTC')::date AS seen, o.structured_data -> 'correction' AS c
      FROM vehicle_observations o
     WHERE o.kind = 'provenance' AND o.extraction_method = 'garage_owner_correction_v1' AND o.is_superseded IS NOT TRUE
       AND o.vehicle_id = ANY (p_vehicles) AND o.submitted_by_user_id = p_user
  ), told AS (
    -- about their tie to it
    SELECT w.id, w.vehicle_id, w.seen, r.r -> 'roles' AS roles,
           CASE WHEN pg_input_is_valid(r.r ->> 'start_date', 'date') THEN (r.r ->> 'start_date')::date END AS came,
           CASE WHEN pg_input_is_valid(r.r ->> 'end_date', 'date') THEN (r.r ->> 'end_date')::date END AS went,
           (r.r ->> 'ownership_denied' = 'true' OR r.r -> 'roles' ?| ARRAY['consignment', 'business_handling', 'sales_representative']) IS TRUE AS never
      FROM word w CROSS JOIN LATERAL (SELECT w.c -> 'relationship' AS r) r
     WHERE jsonb_typeof(r.r -> 'roles') = 'array'
  ), worked AS (
    -- about whose it was on the days they worked on it: said of the first and of the last of them
    SELECT w.id, w.vehicle_id, d.on_day, CASE t.s ->> 'whose' WHEN 'own' THEN 'held' WHEN 'other' THEN 'other' END AS says
      FROM word w CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(w.c -> 'worked_on') = 'array' THEN w.c -> 'worked_on' END) AS t (s)
     CROSS JOIN LATERAL (VALUES ((t.s ->> 'from')::date), ((t.s ->> 'until')::date)) AS d (on_day)
  )
  SELECT x.vehicle_id, x.on_day, x.says, x.witness, x.source_table, x.source_id
    FROM (
      SELECT t.vehicle_id, (t.sale_date AT TIME ZONE 'UTC')::date AS on_day, CASE WHEN t.to_user_id = p_user THEN 'arrived' ELSE 'left' END AS says,
             'transfer' AS witness, 'ownership_transfers' AS source_table, t.id AS source_id
        FROM ownership_transfers t
       WHERE t.vehicle_id = ANY (p_vehicles) AND p_user IN (t.from_user_id, t.to_user_id) AND t.status <> 'cancelled'
      UNION ALL SELECT h.vehicle_id, h.came, 'arrived', 'period', 'vehicle_ownerships', h.id FROM held h
      UNION ALL SELECT h.vehicle_id, h.went, 'left', 'period', 'vehicle_ownerships', h.id FROM held h
      UNION ALL SELECT s.vehicle_id, s.came, 'arrived', 'sale', 'vehicle_ownerships', s.id FROM sale s
      UNION ALL SELECT s.vehicle_id, s.went, 'left', 'sale', 'vehicle_ownerships', s.id FROM sale s
      -- the deal paper of a sale made under their name says when that car came
      UNION ALL SELECT s.vehicle_id, j.acquisition_date, 'arrived', 'deal_paper', 'deal_jackets', j.id
        FROM sale s JOIN deal_jackets j ON j.vehicle_id = s.vehicle_id AND j.sold_date BETWEEN s.went - 1 AND s.went + 1
      -- a title says whose the car was on the day it was issued, and nothing about the days before
      UNION ALL SELECT p.vehicle_id, CASE WHEN pg_input_is_valid(p.issued, 'date') THEN p.issued::date END,
             CASE WHEN CASE WHEN p.names_them IN ('true', 'false') THEN p.names_them = 'true' ELSE me.names <@ p.owner_words END THEN 'held' ELSE 'other' END,
             'title', 'vehicle_observations', p.id
        FROM paper p CROSS JOIN me WHERE p.names_them IN ('true', 'false') OR (me.names IS NOT NULL AND array_to_string(p.owner_words, '') <> '')
      UNION ALL SELECT p.vehicle_id, CASE WHEN p.d ->> 'event' = 'vehicle_sold' AND pg_input_is_valid(p.d ->> 'sale_date', 'date') THEN (p.d ->> 'sale_date')::date ELSE p.seen END,
             CASE WHEN p.d ->> 'event' = 'vehicle_sold' THEN 'left' WHEN p.buyer_words <@ me.names OR p.buyer_words = '{}' THEN 'arrived' ELSE 'other' END,
             'statement', 'vehicle_observations', p.id
        FROM paper p CROSS JOIN me WHERE p.d ->> 'event' = 'vehicle_sold' OR (p.d ->> 'event' = 'acquisition' AND (me.names IS NOT NULL OR p.buyer_words = '{}'))
      UNION ALL SELECT o.vehicle_id, o.came, CASE WHEN o.never THEN 'other' ELSE 'arrived' END, 'own_word', 'vehicle_observations', o.id FROM told o
      UNION ALL SELECT o.vehicle_id, o.went, 'left', 'own_word', 'vehicle_observations', o.id FROM told o WHERE NOT o.never
      -- never theirs: from the start, not only on the day they said so
      UNION ALL SELECT o.vehicle_id, '-infinity'::date, 'other', 'own_word', 'vehicle_observations', o.id FROM told o WHERE o.never AND o.came IS NULL
      UNION ALL SELECT o.vehicle_id, o.seen, CASE WHEN o.roles ?| ARRAY['owner_current', 'transfer_pending'] AND NOT o.never THEN 'held' ELSE 'other' END,
             'own_word', 'vehicle_observations', o.id
        FROM told o WHERE o.never OR o.roles ?| ARRAY['owner_current', 'transfer_pending', 'owner_past']
      UNION ALL SELECT DISTINCT k.vehicle_id, k.on_day, k.says, 'own_word', 'vehicle_observations', k.id FROM worked k WHERE k.says IS NOT NULL
    ) x
   WHERE x.on_day IS NOT NULL
$function$;

CREATE OR REPLACE FUNCTION public.person_car_spans(p_user uuid, p_vehicles uuid[])
 RETURNS TABLE(vehicle_id uuid, from_day date, until_day date, own boolean, witness text, missing text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH e AS (
    -- r: of two on one day, the one that ends the person's time with the car counts last
    SELECT x.vehicle_id, x.on_day, x.says, x.witness, array_position(ARRAY['arrived', 'held', 'other', 'left'], x.says) AS r FROM person_car_events(p_user, p_vehicles) x
    UNION ALL SELECT v.id, '-infinity', NULL, NULL, 0 FROM unnest(p_vehicles) AS v (id)
  ), d AS (
    SELECT e.vehicle_id, e.on_day, (array_agg(e.says ORDER BY e.r))[1] AS first, (array_agg(e.witness ORDER BY e.r, e.witness))[1] AS first_by,
           (array_agg(e.says ORDER BY e.r DESC))[1] AS last, (array_agg(e.witness ORDER BY e.r DESC, e.witness))[1] AS last_by
      FROM e GROUP BY 1, 2
  ), s AS (
    SELECT d.vehicle_id, d.on_day AS from_day, coalesce(lead(d.on_day) OVER w, 'infinity') AS until_day,
           d.last AS p, d.last_by AS p_by, lead(d.first) OVER w AS n, lead(d.first_by) OVER w AS n_by
      FROM d WINDOW w AS (PARTITION BY d.vehicle_id ORDER BY d.on_day)
  ), a AS (
    SELECT s.*, CASE
             WHEN s.p IN ('arrived', 'held') AND s.n IS DISTINCT FROM 'other' THEN true
             WHEN s.p = 'left' AND s.n IS DISTINCT FROM 'held' THEN false
             WHEN s.p = 'other' AND s.n IN ('arrived', 'other') THEN false
             WHEN s.p = 'other' AND s.n IS NULL AND s.p_by = 'own_word' THEN false
             WHEN s.p IS NULL AND s.n = 'arrived' THEN false
           END AS own
      FROM s
  )
  SELECT a.vehicle_id, x.from_day, x.until_day, x.own, CASE WHEN x.own IS NOT NULL THEN coalesce(a.p_by, a.n_by) END AS witness,
         CASE WHEN x.own IS NOT NULL THEN NULL WHEN a.p IN ('arrived', 'held') THEN 'departure' WHEN a.n IN ('held', 'left') THEN 'arrival' ELSE 'owner' END AS missing
    FROM a CROSS JOIN LATERAL (
      SELECT a.from_day, a.until_day, a.own WHERE a.own IS NOT NULL OR a.p IS NULL
      -- where what comes after leaves a stretch open, the day something was said of is still settled by it
      UNION ALL SELECT a.from_day, a.from_day + 1, a.p IN ('arrived', 'held') WHERE a.own IS NULL AND a.p IS NOT NULL
      UNION ALL SELECT a.from_day + 1, a.until_day, NULL WHERE a.own IS NULL AND a.p IS NOT NULL
    ) x (from_day, until_day, own)
   WHERE x.from_day < x.until_day
$function$;

-- 3. The question.
CREATE OR REPLACE FUNCTION public.whose_car_questions(p_uid uuid, p_limit integer DEFAULT 12)
RETURNS jsonb
LANGUAGE sql STABLE
SET search_path TO 'pg_catalog', 'public'
SET "TimeZone" TO 'UTC'
AS $function$
  WITH line AS (
    -- one question a car at a time, the stretch with most work in it
    SELECT DISTINCT ON (o.vehicle_id) o.vehicle_id, o.missing, o.sessions, o.first_session, o.last_session, v.year, v.make, v.model, v.primary_image_url
      FROM work_days_open_owner(p_uid) o
      -- a row that stands for no car (UNRESOLVED), or for one that was merged away, is not a question
      JOIN vehicles v ON v.id = o.vehicle_id AND v.make IS DISTINCT FROM 'UNRESOLVED' AND v.merged_into_vehicle_id IS NULL
     -- answered: they don't know, or a paper says otherwise. Asking again settles neither
     WHERE NOT EXISTS (SELECT 1 FROM vehicle_observations a
                        WHERE a.vehicle_id = o.vehicle_id AND a.submitted_by_user_id = p_uid AND a.kind = 'provenance'
                          AND a.extraction_method = 'garage_owner_correction_v1' AND a.is_superseded IS NOT TRUE
                          AND jsonb_path_exists(a.structured_data, '$.correction.worked_on[*] ? (@.from <= $a && @.until >= $b)',
                                                jsonb_build_object('a', o.first_session, 'b', o.last_session)))
     ORDER BY o.vehicle_id, o.sessions DESC, o.first_session
  ), q AS (
    SELECT * FROM line ORDER BY sessions DESC, vehicle_id LIMIT p_limit
  )
  SELECT jsonb_build_object('cars', (SELECT count(*) FROM line), 'sessions', (SELECT coalesce(sum(line.sessions), 0) FROM line), 'items', (
    SELECT coalesce(jsonb_agg(jsonb_build_object('kind', 'whose_car', 'ref_id', q.vehicle_id,
        'vehicle_label', jsonb_build_object('text', nullif(concat_ws(' ', q.year, q.make, q.model), ''), 'year', q.year, 'make', q.make, 'model', q.model),
        'from', q.first_session, 'until', q.last_session, 'sessions', q.sessions, 'missing', q.missing, 'photo', q.primary_image_url,
        'on_file', (SELECT coalesce(jsonb_agg(DISTINCT jsonb_build_object('name', platform_organization_label(l.organization_id) ->> 'name', 'as', l.relationship_type)), '[]')
                      FROM organization_vehicles l
                     WHERE l.vehicle_id = q.vehicle_id AND l.relationship_type::text IN ('owner', 'consigner', 'sold_by') AND l.status IN ('active', 'past', 'sold')),
        'sign', jsonb_build_object('rpc', 'answer_whose_car',
          'args_hint', jsonb_build_object('p_vehicle_id', q.vehicle_id, 'p_from', q.first_session, 'p_until', q.last_session),
          'binds', jsonb_build_array('your own word on whose car it was on the days you worked on it'),
          'does_not_bind', jsonb_build_array('title', 'the car''s ownership record', 'payment'))) ORDER BY q.sessions DESC, q.vehicle_id), '[]') FROM q))
$function$;
COMMENT ON FUNCTION public.whose_car_questions(uuid, integer) IS
  'Internal to my_signature_queue (its "questions") and answer_whose_car: whose car a person''s undecided work was on, one question a car, the one that settles most sessions first. items: the first p_limit; cars and sessions: how many are open in all. An item holds the person''s own first and last day of work, the car''s lead photo and the shop on file as owner, consigner or seller. Never the dates of papers.';

-- 4. The answer.
CREATE OR REPLACE FUNCTION public.answer_whose_car(p_vehicle_id uuid, p_from date, p_until date, p_whose text, p_changed_on date DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
SET "TimeZone" TO 'UTC'
AS $function$
DECLARE
  uid uuid := auth.uid();
  req uuid := coalesce(p_request_id, gen_random_uuid());
  standing_id uuid; standing jsonb; stretches jsonb; words text; n_sessions integer; n_settled integer; left_open jsonb;
  last_before date; first_after date;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Sign-in required' USING ERRCODE = '42501'; END IF;
  IF p_vehicle_id IS NULL OR p_from IS NULL OR p_until IS NULL OR p_from > p_until OR p_whose IS NULL OR p_whose NOT IN ('own', 'other', 'unknown', 'take_back') THEN
    RAISE EXCEPTION 'a car, its first and last day, and own, other, unknown or take_back' USING ERRCODE = '22023';
  END IF;
  IF p_changed_on IS NOT NULL AND (p_whose NOT IN ('own', 'other') OR p_changed_on <= p_from OR p_changed_on > p_until) THEN
    RAISE EXCEPTION 'the day it changed lies after the first day and not after the last' USING ERRCODE = '22023';
  END IF;
  -- a car that changed hands: said of the days they worked on it, the last before and the first after, not of the days between
  SELECT count(*), max(d.day) FILTER (WHERE d.day < p_changed_on), min(d.day) FILTER (WHERE d.day >= p_changed_on) INTO n_sessions, last_before, first_after
    FROM work_sessions s CROSS JOIN LATERAL (SELECT coalesce(s.days[array_upper(s.days, 1)], s.session_date) AS day) d
   WHERE s.user_id = uid AND s.vehicle_id = p_vehicle_id AND d.day BETWEEN p_from AND p_until;
  IF n_sessions = 0 THEN RAISE EXCEPTION 'no work of yours on this car on those days' USING ERRCODE = '22023'; END IF;

  -- the same tap sent twice is one answer
  PERFORM pg_advisory_xact_lock(hashtextextended(uid::text || ':' || p_vehicle_id::text || ':worked_on', 0));
  IF NOT EXISTS (SELECT 1 FROM vehicle_observations o WHERE o.content_hash = md5('garage-correction:' || uid::text || ':' || req::text)) THEN
    SELECT o.id, o.structured_data #> '{correction,worked_on}' INTO standing_id, standing FROM vehicle_observations o
     WHERE o.vehicle_id = p_vehicle_id AND o.submitted_by_user_id = uid AND o.kind = 'provenance' AND o.extraction_method = 'garage_owner_correction_v1'
       AND o.is_superseded IS NOT TRUE AND o.structured_data -> 'correction' ? 'worked_on';
    IF p_whose = 'take_back' AND standing_id IS NULL THEN RAISE EXCEPTION 'nothing to take back' USING ERRCODE = '22023'; END IF;
    -- what they said of other days stays; of these days the new answer counts
    SELECT coalesce(jsonb_agg(jsonb_build_object('whose', z.whose, 'from', z.d1, 'until', z.d2) ORDER BY z.d1), '[]') INTO stretches FROM (
      SELECT t.s ->> 'whose' AS whose, (t.s ->> 'from')::date AS d1, least((t.s ->> 'until')::date, p_from - 1) AS d2 FROM jsonb_array_elements(coalesce(standing, '[]')) AS t (s)
      UNION ALL SELECT t.s ->> 'whose', greatest((t.s ->> 'from')::date, p_until + 1), (t.s ->> 'until')::date FROM jsonb_array_elements(coalesce(standing, '[]')) AS t (s)
      UNION ALL SELECT CASE p_whose WHEN 'own' THEN 'other' ELSE 'own' END, p_from, last_before WHERE p_changed_on IS NOT NULL
      UNION ALL SELECT p_whose, CASE WHEN p_changed_on IS NULL THEN p_from ELSE first_after END, p_until WHERE p_whose <> 'take_back') z
     WHERE z.d1 <= z.d2;
    words := format('Whose car was it on the days you worked on it, %s to %s? ', p_from, p_until) || CASE
      WHEN p_whose = 'take_back' THEN 'I take my answer back.'
      WHEN p_whose = 'unknown' THEN 'I don''t know.'
      WHEN p_whose = 'own' AND p_changed_on IS NULL THEN 'Mine.'
      WHEN p_whose = 'other' AND p_changed_on IS NULL THEN 'Not mine.'
      WHEN p_whose = 'own' THEN format('It became mine: not up to %s, from %s on.', last_before, first_after)
      ELSE format('It stopped being mine: up to %s, not from %s on.', last_before, first_after) END;
    PERFORM record_garage_owner_correction(uid, p_vehicle_id, req, jsonb_build_object('worked_on', stretches), words, NULL, standing_id);
  END IF;

  -- settle their sessions now; if the half-hourly job is at it, it will
  IF pg_try_advisory_xact_lock(hashtextextended('library_career_map:' || uid::text, 0)) THEN
    PERFORM work_sessions_own_car(uid);
    SELECT count(*) INTO n_settled FROM work_sessions s
     WHERE s.user_id = uid AND s.vehicle_id = p_vehicle_id AND s.own_car IS NOT NULL AND coalesce(s.days[array_upper(s.days, 1)], s.session_date) BETWEEN p_from AND p_until;
  END IF;
  left_open := whose_car_questions(uid, 1);
  RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'sessions', n_sessions, 'settled', n_settled, 'cars_left', left_open -> 'cars', 'sessions_left', left_open -> 'sessions', 'next', left_open #> '{items,0}');
END $function$;
COMMENT ON FUNCTION public.answer_whose_car(uuid, date, date, text, date, uuid) IS
  'The signed-in person''s word on whose car it was on the days they worked on it: own, other, unknown, or take_back. p_changed_on: about when it changed hands, when it was the other way round before; kept as the last day of work before it and the first after. Files it through record_garage_owner_correction (what they said of other days stays), settles their work sessions at once, and returns how many, what is left and the next question. The account comes from the token.';

REVOKE ALL ON FUNCTION public.whose_car_questions(uuid, integer), public.answer_whose_car(uuid, date, date, text, date, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.answer_whose_car(uuid, date, date, text, date, uuid) TO authenticated;

-- 5. The queue carries the questions beside what waits for a signature. An app that does not know them ignores them.

CREATE OR REPLACE FUNCTION public.my_signature_queue()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE
  uid uuid := auth.uid();
  total integer;
  items jsonb;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Sign-in required' USING ERRCODE = '42501'; END IF;
  SELECT count(*) INTO total FROM public.work_sessions s JOIN public.vehicles v ON v.id = s.vehicle_id
    WHERE s.user_id = uid AND s.owner_confirmed_at IS NULL AND s.duration_minutes > 0
      AND (v.user_id = uid OR v.owner_id = uid) AND v.make <> 'UNRESOLVED'
      AND s.metadata->'auto_resolution'->>'status' = 'needs_owner';
  SELECT COALESCE(jsonb_agg(jsonb_build_object('kind', 'work_session', 'ref_id', q.id, 'work_order_id', NULL,
      'vehicle', jsonb_build_object('vehicle_id', q.vehicle_id, 'year', q.year, 'make', q.make, 'model', q.model),
      'clock', jsonb_build_object('session_date', q.session_date, 'start_time', q.start_time, 'end_time', q.end_time),
      'capture_span_minutes', q.duration_minutes,
      'evidence_counts', jsonb_build_object('session_images', q.image_count,
        'vehicle_photos_that_day', (SELECT count(*) FROM public.vehicle_images vi WHERE vi.vehicle_id = q.vehicle_id
          AND vi.taken_at >= q.session_date::timestamptz AND vi.taken_at < (q.session_date + 1)::timestamptz
          AND vi.is_external IS FALSE)),
      'sign', jsonb_build_object('rpc', 'confirm_work_session', 'binds', 'self-confirmation of a photo-derived work day',
        'does_not_bind', jsonb_build_array('counterparty acceptance', 'labor value', 'payment')))
      ORDER BY q.session_date DESC, q.id), '[]'::jsonb) INTO items
  FROM (SELECT s.id, s.vehicle_id, s.session_date, s.start_time, s.end_time, s.duration_minutes, s.image_count, v.year, v.make, v.model
    FROM public.work_sessions s JOIN public.vehicles v ON v.id = s.vehicle_id
    WHERE s.user_id = uid AND s.owner_confirmed_at IS NULL AND s.duration_minutes > 0
      AND (v.user_id = uid OR v.owner_id = uid) AND v.make <> 'UNRESOLVED'
      AND s.metadata->'auto_resolution'->>'status' = 'needs_owner'
    ORDER BY s.session_date DESC, s.id LIMIT 250) q;
  RETURN public.signature_queue_extend(uid, jsonb_build_object('viewer', public.job_reader_viewer('self', '{}', public.viewer_identity_bridge(uid), false),
    'as_of', statement_timestamp(), 'items', items,
    'coverage', jsonb_build_object('returned', jsonb_array_length(items), 'total', total, 'limit', 250,
      'kinds', jsonb_build_array('work_session'),
      'kinds_not_yet_available', jsonb_build_array('terms', 'offer', 'completion_attestation', 'co_sign_request'),
      'population', 'own work sessions the evidence resolver could not settle'))) || jsonb_build_object('questions', public.whose_car_questions(uid));
END $function$;
COMMIT;
