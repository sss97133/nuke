-- Undo of 20261231161700_whose_car_question.sql: nobody is asked, and answers given in the meantime are no longer read. The statements and their property stay:
-- testimony is not deleted. Also the start of the contract, which needs the four functions as they were live on 2026-12-31.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL check_function_bodies = off;
DROP FUNCTION IF EXISTS public.answer_whose_car(uuid, date, date, text, date, uuid);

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
  ), told AS (
    -- what this person says in the app about their tie to a car
    SELECT o.id, o.vehicle_id, (o.observed_at AT TIME ZONE 'UTC')::date AS seen, c.r -> 'roles' AS roles,
           CASE WHEN pg_input_is_valid(c.r ->> 'start_date', 'date') THEN (c.r ->> 'start_date')::date END AS came,
           CASE WHEN pg_input_is_valid(c.r ->> 'end_date', 'date') THEN (c.r ->> 'end_date')::date END AS went,
           (c.r ->> 'ownership_denied' = 'true' OR c.r -> 'roles' ?| ARRAY['consignment', 'business_handling', 'sales_representative']) IS TRUE AS never
      FROM vehicle_observations o CROSS JOIN LATERAL (SELECT o.structured_data #> '{correction,relationship}' AS r) c
     WHERE o.kind = 'provenance' AND o.extraction_method = 'garage_owner_correction_v1' AND o.is_superseded IS NOT TRUE
       AND o.vehicle_id = ANY (p_vehicles) AND o.submitted_by_user_id = p_user AND jsonb_typeof(c.r -> 'roles') = 'array'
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
             WHEN s.p IS NULL AND s.n = 'arrived' THEN false
           END AS own
      FROM s
  )
  SELECT a.vehicle_id, a.from_day, a.until_day, a.own, CASE WHEN a.own IS NOT NULL THEN coalesce(a.p_by, a.n_by) END AS witness,
         CASE WHEN a.own IS NOT NULL THEN NULL WHEN a.p IN ('arrived', 'held') THEN 'departure' WHEN a.n IN ('held', 'left') THEN 'arrival' ELSE 'owner' END AS missing
    FROM a
$function$;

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
  IF v_property_id IS NOT NULL THEN payload := payload||jsonb_build_object('garage_relationship',claim); END IF;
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
      'population', 'own work sessions the evidence resolver could not settle')));
END $function$;
DROP FUNCTION IF EXISTS public.whose_car_questions(uuid, integer);
UPDATE public.observation_properties SET namespace = 'deprecated', deprecated_at = now() WHERE property_key = 'whose_car_worked_on' AND namespace <> 'deprecated';
COMMIT;
