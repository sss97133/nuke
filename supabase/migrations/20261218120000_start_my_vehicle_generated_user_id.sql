-- start_my_vehicle could not create a car on production: vehicles.user_id is a generated column (uploaded_by), and the
-- insert named it. Every "1995 Land Rover Defender 90" from a new account raised 428C9 from 2026-12-18 01:11Z (the
-- deploy of 20261217160000) until this file. The VIN lookup branch and the other three functions were not affected.
--
-- Found by the guest_owner scenario added to scripts/ci/live-job-loop-smoke.mjs, which runs the path on the real schema
-- as a signed-in synthetic account inside a rolled-back transaction. The local contract had passed because its stub
-- declared user_id as a plain column; the stub now declares it generated, as production does.
--
-- The function body is otherwise the one in 20261217160000, unchanged. No table, grant or row changes.
BEGIN;
SET LOCAL lock_timeout = '4s';

CREATE OR REPLACE FUNCTION public.start_my_vehicle(p_text text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '2s' AS $$
DECLARE
  c_per_hour constant integer := 5;
  uid uuid := auth.uid();
  v_text text := btrim(regexp_replace(coalesce(p_text, ''), '\s+', ' ', 'g'));
  v_vin text; v_year integer; v_make text; v_model text; v_rest text; v_id uuid; v_mine boolean;
BEGIN
  IF uid IS NULL OR coalesce(auth.jwt() ->> 'is_anonymous', 'false') = 'true' THEN
    RAISE EXCEPTION 'sign in first' USING ERRCODE = '42501';
  END IF;
  IF length(v_text) NOT BETWEEN 3 AND 120 THEN RETURN jsonb_build_object('status', 'unreadable'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('start_my_vehicle:' || uid::text, 0));
  -- Background photo reading runs on the owner's plan and claims every account's new photos. A guest has no payer yet, so
  -- it starts off for them, whichever car they go on to add photos to; nobody's existing choice changes.
  IF NOT EXISTS (SELECT 1 FROM photo_sharing_choices c WHERE c.user_id = uid AND c.way = 'library')
     AND EXISTS (SELECT 1 FROM profiles p WHERE p.id = uid) THEN
    INSERT INTO photo_reading_switches (user_id, is_on) VALUES (uid, false) ON CONFLICT (user_id) DO NOTHING;
  END IF;

  IF upper(replace(v_text, ' ', '')) ~ '^[A-HJ-NPR-Z0-9]{17}$' AND v_text ~ '[0-9]' THEN
    v_vin := upper(replace(v_text, ' ', ''));
    -- 'yours' offers the photo picker, so it means exactly what file_my_photos accepts; having uploaded the record is less.
    SELECT v.id, v.user_id IS NOT DISTINCT FROM uid OR v.owner_id IS NOT DISTINCT FROM uid
      INTO v_id, v_mine FROM vehicles v
     WHERE upper(btrim(v.vin)) = v_vin AND v.status IS DISTINCT FROM 'merged' AND v.deleted_at IS NULL
       AND (v.is_public IS TRUE OR v.user_id = uid OR v.owner_id = uid OR v.uploaded_by = uid)
     ORDER BY v.created_at LIMIT 1;
    -- Someone else's private car answers exactly like a VIN nobody has.
    RETURN CASE WHEN v_id IS NULL THEN jsonb_build_object('status', 'vin_not_found')
                ELSE jsonb_build_object('status', CASE WHEN v_mine THEN 'yours' ELSE 'on_record' END, 'vehicle_id', v_id) END;
  ELSE
    v_year := substring(v_text from '(?:^|\s)((?:18|19|20)[0-9]{2})(?:\s|$)')::integer;
    IF v_year IS NULL OR v_year NOT BETWEEN 1885 AND extract(year FROM now())::integer + 1 THEN
      RETURN jsonb_build_object('status', 'needs_year');
    END IF;
    v_rest := btrim(regexp_replace(v_text, '(^|\s)' || v_year || '(\s|$)', ' '));
    -- 'range rover' is listed as a name of the make Land Rover, and it is also the model: keep those words.
    SELECT coalesce(m.display_name, m.canonical_name),
           CASE WHEN lower(a.name) LIKE 'range%' THEN v_rest ELSE btrim(substr(v_rest, length(a.name) + 1)) END INTO v_make, v_model
      FROM canonical_makes m CROSS JOIN LATERAL unnest(coalesce(m.aliases, '{}') || ARRAY[m.canonical_name, m.display_name]) a(name)
     WHERE nullif(btrim(a.name), '') IS NOT NULL
       AND (lower(v_rest) = lower(a.name) OR starts_with(lower(v_rest), lower(a.name) || ' '))
     ORDER BY length(a.name) DESC, m.canonical_name LIMIT 1;
    IF v_make IS NULL THEN RETURN jsonb_build_object('status', 'needs_make', 'year', v_year); END IF;
    v_model := nullif(v_model, '');
    IF v_model IS NULL THEN RETURN jsonb_build_object('status', 'needs_model', 'year', v_year, 'make', v_make); END IF;
    -- The same words twice are the same car (a retry, a second tap), not a second one.
    SELECT v.id INTO v_id FROM vehicles v
     WHERE v.user_id = uid AND v.deleted_at IS NULL AND v.profile_origin = 'owner_typed'
       AND v.origin_metadata #>> '{owner_typed,text}' = lower(v_text) LIMIT 1;
    IF FOUND THEN RETURN jsonb_build_object('status', 'yours', 'vehicle_id', v_id); END IF;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM profiles p WHERE p.id = uid) THEN RETURN jsonb_build_object('status', 'no_profile'); END IF;
  IF (SELECT count(*) FROM vehicles v WHERE v.user_id = uid AND v.profile_origin = 'owner_typed'
        AND v.created_at > now() - interval '1 hour') >= c_per_hour THEN
    RETURN jsonb_build_object('status', 'too_many');
  END IF;
  -- vehicles.user_id is GENERATED ALWAYS AS (uploaded_by): naming it in the column list is refused (428C9).
  INSERT INTO vehicles (uploaded_by, created_by_user_id, year, make, model, is_public, status, is_draft,
    entry_type, verification_status, source, profile_origin, import_method, content_source_type,
    year_source, make_source, model_source, origin_metadata)
  VALUES (uid, uid, v_year, v_make, v_model, false, 'active', false,
    'contributor_data', 'unverified', 'owner_typed', 'owner_typed', 'manual', 'user',
    'owner_typed', 'owner_typed', 'owner_typed',
    jsonb_build_object('owner_typed', jsonb_build_object('text', lower(v_text), 'at', now())))
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('status', 'started', 'vehicle_id', v_id);
END $$;

COMMIT;
