-- junk_classifier_rows_v1 (20261201201000): do not land a failed classifier call as a photo description,
-- and retire the rows already stored that way with a versioned, revertible producer.
--
-- WHY. photo_land_classification copied cls->>'description' into image_descriptions with no check that the
-- classifier actually returned a description. When the model call failed (quota, 429, a transport error) the
-- failure string was stored as the photo's description and the same payload's core.* fields were landed beside
-- it. Those rows then filled listings and search. The rate-limit and retry path is left alone (see #3700 / #3712);
-- this only stops treating a failed read as a reading, and retires the junk already on disk.
--
-- WHAT.
-- 1. photo_classifier_description_is_failed(text): true when the text is a classifier-failure string
--    ('Classification failed…', 'Gemini API error…').
-- 2. photo_land_classification skips the classifier-landing block when the description is a failure
--    (cls is cleared; ai_processing_status, vision_gate_status, and vehicle_images.exif_data are not written).
-- 3. junk_classifier_rows_produce_v1(p_dry_run default true, p_limit default 500, p_run_id): backs each
--    targeted row up to superseded_rows, then soft-retires it (is_superseded, description_type / source
--    retargeted to *_retired so a later good landing can insert on the unique key). Never DELETE.
--    Skips privacy-hold, empty_url, rejected_personal, sensitive, and 9cf5b7a4* photos.
-- 4. junk_classifier_rows_revert_v1(run) restores the backed-up live columns and sets restored_at.
--
-- The migration does not apply the producer. REVERT: supabase/sql/revert_20261201201000_junk_classifier_rows.sql
--   (call junk_classifier_rows_revert_v1 for each applied run first).
-- Contract: supabase/sql/test_junk_classifier_rows.sql.

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.photo_classifier_description_is_failed(p_text text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path TO 'public', 'pg_temp'
AS $fn$
  SELECT p_text IS NOT NULL
     AND btrim(p_text) ~* '^(classification failed|gemini api error)\y';
$fn$;
REVOKE ALL ON FUNCTION public.photo_classifier_description_is_failed(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.photo_classifier_description_is_failed(text) TO service_role;
COMMENT ON FUNCTION public.photo_classifier_description_is_failed(text) IS
  'True when a classifier payload description is a failure string, not a description of the photo. 20261201201000.';

ALTER TABLE public.image_descriptions
  ADD COLUMN IF NOT EXISTS is_superseded boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS superseded_at timestamptz,
  ADD COLUMN IF NOT EXISTS superseded_run_id text;
ALTER TABLE public.photo_extracted_fields
  ADD COLUMN IF NOT EXISTS is_superseded boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS superseded_at timestamptz,
  ADD COLUMN IF NOT EXISTS superseded_run_id text;

CREATE INDEX IF NOT EXISTS image_descriptions_junk_classifier_idx
  ON public.image_descriptions (id)
  WHERE description_type = 'classifier_v2'
    AND NOT is_superseded
    AND public.photo_classifier_description_is_failed(description);
CREATE INDEX IF NOT EXISTS photo_extracted_fields_junk_classifier_idx
  ON public.photo_extracted_fields (image_id)
  WHERE source = 'classifier_v2' AND NOT is_superseded;

CREATE TABLE IF NOT EXISTS public.junk_classifier_row_runs (
  run_id text PRIMARY KEY,
  dry_run boolean NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  reverted_at timestamptz,
  receipt jsonb NOT NULL DEFAULT '{}'::jsonb
);
ALTER TABLE public.junk_classifier_row_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.junk_classifier_row_runs FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.junk_classifier_row_runs TO service_role;
COMMENT ON TABLE public.junk_classifier_row_runs IS
  'One run of junk_classifier_rows_produce_v1. Revert with junk_classifier_rows_revert_v1(run_id). 20261201201000.';


CREATE OR REPLACE FUNCTION public.junk_classifier_image_is_protected(p_image_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $fn$
  SELECT p_image_id IS NULL
      OR p_image_id::text LIKE '9cf5b7a4%'
      OR NOT EXISTS (SELECT 1 FROM public.vehicle_images vi WHERE vi.id = p_image_id)
      OR EXISTS (
           SELECT 1 FROM public.vehicle_images vi
            WHERE vi.id = p_image_id
              AND (
                coalesce(vi.image_url, '') = ''
                OR vi.is_sensitive IS TRUE
                OR vi.vision_gate_status IS NOT DISTINCT FROM 'rejected_personal'
                OR vi.vehicle_id::text LIKE '9cf5b7a4%'
                OR EXISTS (SELECT 1 FROM public.capture_privacy_promote_exclude x WHERE x.image_id = vi.id)
              )
         );
$fn$;
REVOKE ALL ON FUNCTION public.junk_classifier_image_is_protected(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.junk_classifier_image_is_protected(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.junk_classifier_rows_produce_v1(
  p_dry_run boolean DEFAULT true,
  p_limit integer DEFAULT 500,
  p_run_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_run text;
        v_desc int := 0;
        v_pef int := 0;
        v_eligible_desc int;
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 500 THEN
    RAISE EXCEPTION 'junk_classifier_rows_produce_v1: p_limit must be 1..500';
  END IF;
  v_run := coalesce(nullif(p_run_id, ''), 'junk_classifier_rows_v1');
  SELECT count(*) INTO v_eligible_desc
    FROM public.image_descriptions d
   WHERE d.description_type = 'classifier_v2'
     AND NOT d.is_superseded
     AND public.photo_classifier_description_is_failed(d.description)
     AND NOT public.junk_classifier_image_is_protected(d.image_id);
  IF p_dry_run THEN
    INSERT INTO public.junk_classifier_row_runs (run_id, dry_run, finished_at, receipt)
    VALUES (v_run || ':dry:' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'), true, now(),
            jsonb_build_object('eligible_descriptions', v_eligible_desc, 'limit', p_limit))
    ON CONFLICT (run_id) DO UPDATE SET receipt = excluded.receipt, finished_at = now();
    RETURN jsonb_build_object('ok', true, 'dry_run', true, 'eligible_descriptions', v_eligible_desc, 'limit', p_limit);
  END IF;
  INSERT INTO public.junk_classifier_row_runs (run_id, dry_run)
  VALUES (v_run, false)
  ON CONFLICT (run_id) DO UPDATE SET dry_run = false, reverted_at = NULL
   WHERE junk_classifier_row_runs.reverted_at IS NOT NULL OR junk_classifier_row_runs.dry_run;

  WITH picked AS (
    SELECT d.id
      FROM public.image_descriptions d
     WHERE d.description_type = 'classifier_v2'
       AND NOT d.is_superseded
       AND public.photo_classifier_description_is_failed(d.description)
       AND NOT public.junk_classifier_image_is_protected(d.image_id)
     ORDER BY d.id
     LIMIT p_limit
     FOR UPDATE OF d
  ), backed AS (
    INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
    SELECT 'image_descriptions', d.id, to_jsonb(d), 'junk_classifier_rows_v1',
           jsonb_build_object('run_id', v_run, 'reason_key', 'classification_failed'),
           'classifier failure text stored as a description'
      FROM public.image_descriptions d
      JOIN picked p ON p.id = d.id
    RETURNING row_id
  ), upd AS (
    UPDATE public.image_descriptions d
       SET is_superseded = true,
           superseded_at = now(),
           superseded_run_id = v_run,
           description_type = 'classifier_v2_retired'
     WHERE d.id IN (SELECT row_id FROM backed)
    RETURNING d.id, d.image_id
  )
  SELECT count(*) INTO v_desc FROM upd;

  WITH pef AS (
    SELECT f.id
      FROM public.photo_extracted_fields f
     WHERE f.source = 'classifier_v2'
       AND NOT f.is_superseded
       AND NOT public.junk_classifier_image_is_protected(f.image_id)
       AND (
         public.photo_classifier_description_is_failed(f.value)
         OR (f.field_name LIKE 'core.%' AND EXISTS (
               SELECT 1 FROM public.image_descriptions d
                WHERE d.image_id = f.image_id
                  AND d.superseded_run_id = v_run
                  AND public.photo_classifier_description_is_failed(d.description)
             ))
       )
     FOR UPDATE OF f
  ), backed AS (
    INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
    SELECT 'photo_extracted_fields', f.id, to_jsonb(f), 'junk_classifier_rows_v1',
           jsonb_build_object('run_id', v_run, 'reason_key', 'classification_failed'),
           'classifier field landed with a failed description or a failure string as its value'
      FROM public.photo_extracted_fields f
      JOIN pef p ON p.id = f.id
    RETURNING row_id
  )
  UPDATE public.photo_extracted_fields f
     SET is_superseded = true,
         superseded_at = now(),
         superseded_run_id = v_run,
         source = 'classifier_v2_retired'
   WHERE f.id IN (SELECT row_id FROM backed);
  GET DIAGNOSTICS v_pef = ROW_COUNT;

  UPDATE public.junk_classifier_row_runs
     SET finished_at = now(),
         receipt = jsonb_build_object('descriptions_retired', v_desc, 'fields_retired', v_pef,
                                     'eligible_descriptions_before', v_eligible_desc, 'limit', p_limit)
   WHERE run_id = v_run;
  RETURN jsonb_build_object('ok', true, 'dry_run', false, 'run_id', v_run,
                            'descriptions_retired', v_desc, 'fields_retired', v_pef,
                            'eligible_descriptions_before', v_eligible_desc);
END;
$fn$;
REVOKE ALL ON FUNCTION public.junk_classifier_rows_produce_v1(boolean, integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.junk_classifier_rows_produce_v1(boolean, integer, text) TO service_role;
COMMENT ON FUNCTION public.junk_classifier_rows_produce_v1(boolean, integer, text) IS
  'Soft-retire failed classifier descriptions and their core fields. Backs up to superseded_rows first. Dry run by default. 20261201201000.';

CREATE OR REPLACE FUNCTION public.junk_classifier_rows_revert_v1(p_run_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_desc int := 0;
        v_pef int := 0;
        r record;
BEGIN
  IF p_run_id IS NULL THEN
    RAISE EXCEPTION 'junk_classifier_rows_revert_v1: run_id required';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.junk_classifier_row_runs WHERE run_id = p_run_id AND dry_run = false AND reverted_at IS NULL) THEN
    RAISE EXCEPTION 'junk_classifier_rows_revert_v1: no applied run %', p_run_id;
  END IF;

  FOR r IN
    SELECT * FROM public.superseded_rows
     WHERE source->>'run_id' = p_run_id AND restored_at IS NULL
       AND source_table = 'image_descriptions'
  LOOP
    UPDATE public.image_descriptions d SET
      description = r.row_data->>'description',
      description_type = r.row_data->>'description_type',
      source = r.row_data->>'source',
      source_version = r.row_data->>'source_version',
      confidence = (r.row_data->>'confidence')::numeric,
      evidence = r.row_data->'evidence',
      vehicle_id = (r.row_data->>'vehicle_id')::uuid,
      image_id = (r.row_data->>'image_id')::uuid,
      is_superseded = coalesce((r.row_data->>'is_superseded')::boolean, false),
      superseded_at = (r.row_data->>'superseded_at')::timestamptz,
      superseded_run_id = r.row_data->>'superseded_run_id'
    WHERE d.id = r.row_id AND d.superseded_run_id = p_run_id;
    UPDATE public.superseded_rows SET restored_at = now() WHERE id = r.id;
    v_desc := v_desc + 1;
  END LOOP;

  FOR r IN
    SELECT * FROM public.superseded_rows
     WHERE source->>'run_id' = p_run_id AND restored_at IS NULL
       AND source_table = 'photo_extracted_fields'
  LOOP
    UPDATE public.photo_extracted_fields f SET
      field_name = r.row_data->>'field_name',
      value = r.row_data->>'value',
      quote = r.row_data->>'quote',
      confidence = (r.row_data->>'confidence')::numeric,
      source = r.row_data->>'source',
      prompt_version = r.row_data->>'prompt_version',
      meta = r.row_data->'meta',
      vehicle_id = (r.row_data->>'vehicle_id')::uuid,
      image_id = (r.row_data->>'image_id')::uuid,
      is_superseded = coalesce((r.row_data->>'is_superseded')::boolean, false),
      superseded_at = (r.row_data->>'superseded_at')::timestamptz,
      superseded_run_id = r.row_data->>'superseded_run_id'
    WHERE f.id = r.row_id AND f.superseded_run_id = p_run_id;
    UPDATE public.superseded_rows SET restored_at = now() WHERE id = r.id;
    v_pef := v_pef + 1;
  END LOOP;

  UPDATE public.junk_classifier_row_runs SET reverted_at = now() WHERE run_id = p_run_id;
  RETURN jsonb_build_object('ok', true, 'run_id', p_run_id, 'descriptions_restored', v_desc, 'fields_restored', v_pef);
END;
$fn$;
REVOKE ALL ON FUNCTION public.junk_classifier_rows_revert_v1(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.junk_classifier_rows_revert_v1(text) TO service_role;
COMMENT ON FUNCTION public.junk_classifier_rows_revert_v1(text) IS
  'Restore image_descriptions and photo_extracted_fields soft-retired by junk_classifier_rows_produce_v1 for one run. 20261201201000.';


CREATE OR REPLACE FUNCTION public.photo_land_classification(p_image_id uuid, p_include_classifier boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  vi record; cls jsonb; x jsonb; pv text; conf numeric; descr text; vid uuid;
  n_desc int := 0; n_f int := 0; n_t int := 0; n_fe int := 0; n_ang int := 0; n_cam int := 0; rc int;
  ang_key text; ang_id uuid; n_sync int := 0; pose jsonb; byok jsonb; dist numeric; az numeric; el numeric; res jsonb; dq text; pl jsonb;
begin
  select v.id, v.user_id, v.vehicle_id, v.vision_gate_status::text as gate, v.ai_scan_metadata as md
    into vi from public.vehicle_images v where v.id = p_image_id and v.ai_processing_status = 'completed';
  if not found then return jsonb_build_object('skipped', 'not_completed'); end if;
  vid := case when vi.vehicle_id is not null and coalesce(vi.gate, '') not like 'rejected%' then vi.vehicle_id end;
  cls := vi.md->'classification';
  if p_include_classifier and cls is not null and jsonb_typeof(cls) = 'object' and cls->>'image_type' is not null then
    x := case when jsonb_typeof(cls->'v2') = 'object' then cls->'v2' else '{}'::jsonb end;
    pv := coalesce(x->>'prompt_version', cls#>>'{classifier_receipt,prompt_version}', 'legacy');
    conf := least(greatest(coalesce(nullif(cls->>'confidence','')::numeric, 0), 0), 1);
    descr := nullif(btrim(coalesce(cls->>'description', '')), '');
    -- 20261201201000: a failed classifier call is not a description of the photo
    if public.photo_classifier_description_is_failed(descr) then
      cls := null;
      descr := null;
    end if;

    if descr is not null and not exists (select 1 from public.image_descriptions d where d.image_id = p_image_id and d.description_type = 'classifier_v2') then
      insert into public.image_descriptions(image_id, vehicle_id, description, description_type, source, source_version, confidence, evidence)
      values (p_image_id, vid, descr, 'classifier_v2', 'photo-pipeline-classifier', pv, conf,
              jsonb_build_object('photo_id', p_image_id, 'image_type', cls->>'image_type', 'is_automotive', cls->'is_automotive', 'model', cls#>>'{classifier_receipt,model}'));
      n_desc := 1;
    end if;

    insert into public.photo_extracted_fields(image_id, user_id, vehicle_id, field_name, value, quote, confidence, source, prompt_version, meta)
    select distinct on (s.fn) p_image_id, vi.user_id, vid, s.fn, s.val, s.qt, s.cf, 'classifier_v2', pv, s.meta
    from (
      select e->>'field_name' fn, nullif(btrim(e->>'value'), '') val, nullif(e->>'evidence','') qt,
             least(greatest(nullif(e->>'confidence','')::numeric, 0), 1) cf, jsonb_build_object('photo_id', p_image_id) meta
        from jsonb_array_elements(case when jsonb_typeof(x->'vehicle_fields') = 'array' then x->'vehicle_fields' else '[]'::jsonb end) e
      union all
      select 'vin', nullif(btrim(x#>>'{vin,value}'), ''), nullif(x#>>'{vin,evidence}',''),
             least(greatest(nullif(x#>>'{vin,confidence}','')::numeric, 0), 1),
             jsonb_build_object('photo_id', p_image_id, 'checksum_ok', x#>'{vin,checksum_ok}')
        where jsonb_typeof(x->'vin') = 'object'
    ) s where s.fn is not null and s.val is not null
    order by s.fn, s.cf desc nulls last
    on conflict do nothing;
    get diagnostics rc = row_count; n_f := n_f + rc;

    insert into public.photo_extracted_fields(image_id, user_id, vehicle_id, field_name, value, quote, confidence, source, prompt_version, meta)
    select p_image_id, vi.user_id, vid, c.fn, c.val, c.qt, c.cf, 'classifier_v2', pv, jsonb_build_object('photo_id', p_image_id)
    from (values
      ('core.image_type', cls->>'image_type', left(descr, 300), conf),
      ('core.is_automotive', cls->>'is_automotive', left(descr, 300), conf),
      ('core.classifier_confidence', cls->>'confidence', null, conf),
      ('core.description', descr, descr, conf),
      ('doc.type', nullif(x->>'document_type', ''), left(descr, 300), conf),
      ('doc.kind', nullif(x->>'document_kind', ''), left(descr, 300), conf)
    ) c(fn, val, qt, cf) where c.val is not null
    on conflict do nothing;
    get diagnostics rc = row_count; n_f := n_f + rc;

    insert into public.photo_text_lines(image_id, user_id, vehicle_id, line_idx, text, region, confidence, source, prompt_version)
    select p_image_id, vi.user_id, vid, (t.ord - 1)::int, btrim(t.e->>'text'),
           case when t.e ? 'region' then t.e->'region' end,
           least(greatest(nullif(t.e->>'confidence','')::numeric, 0), 1), 'classifier_v2', pv
    from jsonb_array_elements(case when jsonb_typeof(x->'text_lines') = 'array' then x->'text_lines' else '[]'::jsonb end) with ordinality t(e, ord)
    where nullif(btrim(coalesce(t.e->>'text', '')), '') is not null
    on conflict do nothing;
    get diagnostics rc = row_count; n_t := rc;

    if vid is not null then
      insert into public.field_evidence(vehicle_id, field_name, proposed_value, source_type, source_confidence, extraction_context, raw_extraction_data)
      select vid, s.fn, s.val, 'ai_visual', round(s.cf * 100)::int, left('photo-pipeline landing v1: ' || s.qt, 400),
             jsonb_build_object('photo_id', p_image_id, 'image_id', p_image_id, 'quote', s.qt, 'confidence', s.cf, 'extractor', 'photo_land_classification', 'prompt_version', pv)
      from (
        select distinct on (fn, val) e->>'field_name' fn, btrim(e->>'value') val, e->>'evidence' qt, least(greatest(nullif(e->>'confidence','')::numeric, 0), 1) cf
          from jsonb_array_elements(case when jsonb_typeof(x->'vehicle_fields') = 'array' then x->'vehicle_fields' else '[]'::jsonb end) e
         order by fn, val
      ) s
      where s.cf >= 0.6 and nullif(s.qt, '') is not null and nullif(s.val, '') is not null and s.fn is not null
        -- plate stamping codes are identifiers, not attributes; other-vehicle / non-body readings are not evidence about this car
        and not exists (select 1 from public.photo_plate_code_kind(s.qt))
        and public.photo_field_not_about_vehicle(s.fn, s.val, s.qt, descr) is null
      on conflict (vehicle_id, field_name, source_type, proposed_value) do nothing;
      get diagnostics rc = row_count; n_fe := rc;

      begin
        select jsonb_agg(jsonb_build_object('kind', k.kind, 'value', k.code, 'quote', left(k.qt, 400), 'confidence', k.cf)) into pl
        from (select distinct on (pk.kind, pk.code) pk.kind, pk.code, s2.qt, s2.cf
                from (select e->>'evidence' qt, least(greatest(nullif(e->>'confidence','')::numeric, 0), 1) cf
                        from jsonb_array_elements(case when jsonb_typeof(x->'vehicle_fields') = 'array' then x->'vehicle_fields' else '[]'::jsonb end) e) s2
                cross join lateral public.photo_plate_code_kind(s2.qt) pk
               where s2.cf >= 0.6
               order by pk.kind, pk.code) k;
        if pl is not null then
          perform public.land_identifier_claims(vid, jsonb_build_object('identifiers', pl), null, 'photo_land_classification', 'photo', p_image_id, null);
          update public.vehicle_identifiers set evidence_class = 'plate_stamping'
           where vehicle_id = vid and source_image_id = p_image_id and kind like 'plate\_%' and evidence_class is null;
        end if;
      exception when others then null;
      end;

      ang_key := public.photo_land_angle_key(x#>>'{angle,value}');
      if ang_key is not null and not exists (select 1 from public.image_angle_observations o where o.image_id = p_image_id and o.source = 'classifier_v2') then
        select a.angle_id into ang_id from public.angle_taxonomy a where a.canonical_key = ang_key and a.deprecated_at is null limit 1;
        if ang_id is not null then
          insert into public.image_angle_observations(image_id, vehicle_id, angle_id, confidence, source, source_version, evidence)
          values (p_image_id, vid, ang_id, least(greatest(coalesce(nullif(x#>>'{angle,confidence}','')::numeric, conf), 0), 1), 'classifier_v2', pv,
                  jsonb_build_object('photo_id', p_image_id, 'classifier_angle', x#>>'{angle,value}', 'quote', left(descr, 300)));
          n_ang := 1;
        end if;
      end if;
    end if;
  end if;

  byok := vi.md->'byok_deep_analysis';
  if byok is not null and jsonb_typeof(byok->'camera_pose') = 'object' then
    pose := byok->'camera_pose';
    az := case when (pose->>'azimuth_deg') ~ '^-?[0-9.]+$' then (pose->>'azimuth_deg')::numeric end;
    el := case when (pose->>'elevation_deg') ~ '^-?[0-9.]+$' then (pose->>'elevation_deg')::numeric end;
    dq := pose->>'distance_est';
    dist := case when dq ~* '^[~ ]*[0-9.]+ ?m$' then round((regexp_replace(dq, '[^0-9.]', '', 'g'))::numeric * 1000) end;
    if (az is not null or el is not null) then
      insert into public.image_camera_position(image_id, vehicle_id, subject_key, azimuth_deg, elevation_deg, distance_mm, confidence, source, source_version, evidence)
      values (p_image_id, vid, 'vehicle', az, el, dist,
              least(greatest(coalesce(nullif(byok->>'confidence','')::numeric, 0.5), 0), 1), 'byok_deep_analysis',
              coalesce('review:' || (byok->>'observation_id'), byok->>'prompt_version', 'unknown'),
              jsonb_strip_nulls(jsonb_build_object('photo_id', p_image_id, 'camera_pose', pose, 'run_id', byok->>'run_id',
                'observation_id', byok->>'observation_id', 'source_identifier', byok->>'source_identifier')))
      on conflict (image_id, subject_key, source, source_version) do nothing;
      get diagnostics rc = row_count; n_cam := rc;
    end if;
  end if;

  -- 20261122232000: a re-land brings every row this landing wrote for the photo onto the photo's current vehicle
  -- (or none, when the photo is unfiled or rejected). Inserts above keep ON CONFLICT DO NOTHING / NOT EXISTS, so
  -- before this a row first landed while the photo was unfiled kept vehicle_id NULL after filing.
  begin
    n_sync := public.land_child_vehicle_sync_image(p_image_id, 'live');
  exception when others then
    raise warning 'photo_land_classification: child vehicle sync failed for %: %', p_image_id, sqlerrm;
    n_sync := -1;
  end;

  res := jsonb_build_object('descriptions', n_desc, 'fields', n_f, 'text_lines', n_t, 'field_evidence', n_fe, 'angles', n_ang, 'camera', n_cam, 'vehicle_synced', n_sync);
  insert into public.photo_land_progress(image_id, result) values (p_image_id, res)
    on conflict (image_id) do update set landed_at = now(), result = excluded.result;
  return res;
exception when others then
  return jsonb_build_object('error', sqlerrm, 'state', sqlstate);
end;
$function$;

REVOKE ALL ON FUNCTION public.land_child_vehicle_tables() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.land_child_target_vehicle(uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.land_child_skip_reason(uuid, text, boolean, text, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_land_angle_key(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.land_child_vehicle_sync_image(uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.land_child_vehicle_sync_trigger() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.land_child_vehicle_sync_plan_v1(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.land_child_vehicle_sync_v1(uuid, integer, integer, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.land_child_vehicle_sync_revert_v1(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.land_angle_reland_v1(uuid, uuid, integer, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.land_child_vehicle_sync_plan_v1(uuid, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.land_child_vehicle_sync_v1(uuid, integer, integer, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.land_child_vehicle_sync_revert_v1(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.land_angle_reland_v1(uuid, uuid, integer, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.land_child_vehicle_sync_image(uuid, text) TO service_role;

DO $$
BEGIN
  IF public.photo_land_angle_key('exterior_side') IS DISTINCT FROM 'exterior.side.unknown'
     OR public.photo_land_angle_key('exterior_three_quarter') IS DISTINCT FROM 'exterior.three_quarter.unknown'
     OR public.photo_land_angle_key('exterior') IS DISTINCT FROM 'exterior.general'
     OR public.photo_land_angle_key('engine_bay') IS DISTINCT FROM 'engine.bay' THEN
    RAISE EXCEPTION 'photo_land_angle_key map is wrong';
  END IF;
  IF (SELECT count(*) FROM public.angle_taxonomy WHERE canonical_key IN ('exterior.side.unknown','exterior.three_quarter.unknown','exterior.general') AND deprecated_at IS NULL) <> 3 THEN
    RAISE EXCEPTION 'new angle_taxonomy rows missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'a08_trg_land_child_vehicle_sync' AND tgrelid = 'public.vehicle_images'::regclass) THEN
    RAISE EXCEPTION 'a08_trg_land_child_vehicle_sync missing';
  END IF;
  IF has_function_privilege('anon', 'public.land_child_vehicle_sync_v1(uuid, integer, integer, boolean)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.land_child_vehicle_sync_image(uuid, text)', 'EXECUTE')
     OR has_table_privilege('anon', 'public.land_child_vehicle_sync_log', 'SELECT') THEN
    RAISE EXCEPTION 'an API caller can reach the child vehicle sync';
  END IF;
END
$$;

commit;
