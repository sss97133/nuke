-- Undo 20261224010000_observation_text_reads_by_id.sql: the ten functions and three views read vehicle_observations.content_text as the
-- caller again. The schema viewer_text and the view vehicle_observations_read stay, because web and edge readers may already use
-- them; both only return what the caller could read before. Stored text is not changed.
-- Undo the column revoke first: these bodies need SELECT on content_text, and this file refuses to run without it.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

DO $order$ BEGIN
  IF NOT (has_column_privilege('anon', 'public.vehicle_observations', 'content_text', 'SELECT')
          AND has_column_privilege('authenticated', 'public.vehicle_observations', 'content_text', 'SELECT')) THEN
    RAISE EXCEPTION 'undo the content_text revoke first';
  END IF;
END $order$;

DO $functions$
DECLARE
  r record;
  v_oid oid;
  v_md5 text;
  v_def text;
  v_i int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.popup_vehicle_intel(uuid)', 'a5267db127b27b481408c83433dc208e', '5d6ba67148dbb466bb1086fad11671f7',
      ARRAY[$a$strpos(c.comment_text, viewer_text.observation_text(o.id))$a$,
            $a$nullif(btrim(viewer_text.observation_text(o.id)), '')$a$,
            $a$SELECT o.id, o.source_comment_id, viewer_text.observation_text(o.id) AS content_text, o.structured_data,$a$],
      ARRAY[$a$strpos(c.comment_text, o.content_text)$a$,
            $a$nullif(btrim(o.content_text), '')$a$,
            $a$SELECT o.id, o.source_comment_id, o.content_text, o.structured_data,$a$]),
    ('public.vehicle_profile_read(uuid)', '5aa147d42e40780a3e4f7d24acaf1e8e', 'de3c97ac1b9da2bc0c0bdaa19a4ec4d6',
      ARRAY[$a$coalesce(viewer_text.observation_text(o.id), '')$a$,
            $a$viewer_text.observation_text(n.id)=n.structured_data$a$,
            $a$length(viewer_text.observation_text(o.id))$a$,
            $a$viewer_text.observation_text_for_viewer(o.id)$a$,
            $a$  SELECT o.id,o.source_url,o.extraction_method,o.observed_at,o.ingested_at,o.structured_data,
    CASE WHEN o.extraction_method='gateway_jsonld_v1'$a$],
      ARRAY[$a$coalesce(o.content_text, '')$a$,
            $a$n.content_text=n.structured_data$a$,
            $a$length(o.content_text)$a$,
            $a$public.text_for_viewer(o)$a$,
            $a$  SELECT o.*,
    CASE WHEN o.extraction_method='gateway_jsonld_v1'$a$]),
    ('public.get_my_garage_owner_corrections(uuid,boolean)', '6e4eb2fe9d982a07ca2802a6bea96841', '08f744569329cbd77f36198358ce4e48',
      ARRAY[$a$THEN viewer_text.observation_text(o.id) END$a$],
      ARRAY[$a$THEN o.content_text END$a$]),
    ('public.get_my_owner_statements(uuid,date,date,boolean,integer,integer,text)', 'a7c8464c7e28fe069c7279d4bf55f6b4', '1d20ced003ef7335d63ea1ee16fcdfde',
      ARRAY[$a$'statement', viewer_text.observation_text(p.id),$a$,
            $a$SELECT o.id, o.observed_at$a$],
      ARRAY[$a$'statement', p.content_text,$a$,
            $a$SELECT o.id, o.content_text, o.observed_at$a$]),
    ('public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamp with time zone,uuid,timestamp with time zone,smallint)', 'd01f4539c8443ab6271eef436672a81d', 'f2c0b7d17556fecb926574048b4f5f75',
      ARRAY[$a$viewer_text.observation_text(vo.id)$a$,
            $a$octet_length(viewer_text.observation_text(o.id))$a$,
            $a$h.structured_data,$a$,
            $a$p.structured_data,$a$,
            $a$x.structured_data
$a$,
            $a$translate(viewer_text.observation_text(o.id),$a$],
      ARRAY[$a$vo.content_text$a$,
            $a$octet_length(o.content_text)$a$,
            $a$h.structured_data,h.content_text,$a$,
            $a$p.structured_data,p.content_text,$a$,
            $a$x.structured_data,x.content_text
$a$,
            $a$translate(o.content_text,$a$]),
    ('public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamp with time zone)', 'ba966b46f09054ffa54d879d52d0274a', '352b3c2c38a0247b08df703e973b9f58',
      ARRAY[$a$viewer_text.observation_text(vo.id)$a$],
      ARRAY[$a$vo.content_text$a$]),
    ('public.get_vehicle_observations(uuid,observation_kind[],numeric)', 'a4b4fc605d612ff74a3b710c958fddcb', '7c7d00a24ea114511a46cea8f989956f',
      ARRAY[$a$viewer_text.observation_text_for_viewer(vo.id)$a$],
      ARRAY[$a$public.text_for_viewer(vo)$a$]),
    ('public.get_effective_observations(uuid,numeric,text[])', 'c8e39d3ade57e19e40427171e20ec9e9', 'a7060c242afed039173e3f2a27094c96',
      ARRAY[$a$viewer_text.observation_text_for_viewer(vo.id)$a$],
      ARRAY[$a$public.text_for_viewer(vo)$a$]),
    ('public.search_vehicles_in_band(numeric,numeric,text[],integer,integer,text,boolean,boolean,integer,integer,text,text,boolean,timestamp with time zone,boolean)', '20d38b057268b3c39e2c5d7483a5ba7b', '3f8e507f3e7d81eb83b086db47f88eca',
      ARRAY[$a$public.retained_craigslist_odometer_witness(viewer_text.observation(o.id))$a$,
            $a$nullif(viewer_text.observation_text(o.id), '')$a$],
      ARRAY[$a$public.retained_craigslist_odometer_witness(o)$a$,
            $a$nullif(o.content_text, '')$a$]),
    ('public.retained_listing_property_result_matches(uuid,uuid,uuid)', 'c30cff15e6a0c6dd50128f78704fba01', '71da6566c72125dd4bcb7a9986c615bd',
      ARRAY[$a$_matches(pr,orw)$a$,
            $a$JOIN public.vehicle_observations o ON o.id=p_result
  CROSS JOIN LATERAL viewer_text.observation(p.id) pr CROSS JOIN LATERAL viewer_text.observation(o.id) orw
  WHERE$a$,
            $a$public.retained_native_listing_source(viewer_text.observation(p.id))$a$],
      ARRAY[$a$_matches(p,o)$a$,
            $a$JOIN public.vehicle_observations o ON o.id=p_result
  WHERE$a$,
            $a$public.retained_native_listing_source(p)$a$])
    ) x(fn, was, becomes, old_text, new_text)
  LOOP
    v_oid := to_regprocedure(r.fn);
    IF v_oid IS NULL THEN RAISE EXCEPTION '% is missing', r.fn; END IF;
    SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_oid;
    CONTINUE WHEN v_md5 = r.becomes;  -- a replay
    IF v_md5 <> r.was THEN RAISE EXCEPTION '% is not the body this was written from', r.fn; END IF;
    FOR v_i IN 1 .. array_length(r.old_text, 1) LOOP
      v_def := replace(v_def, r.old_text[v_i], r.new_text[v_i]);
    END LOOP;
    EXECUTE v_def;
    IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_oid) <> r.becomes THEN
      RAISE EXCEPTION '% did not become the reviewed body', r.fn;
    END IF;
  END LOOP;
END $functions$;

DO $views$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('vehicle_observations_decayed', '4df77c391520e836d44d117003c2411f'),
    ('vehicle_comments_unified', '3e22073c3fb8e91042443712b59aede9'),
    ('v_user_daily_activity', '098d28035e8c8f8091243a1c22aa3078')
    ) x(view_name, was)
  LOOP
    EXECUTE format('CREATE OR REPLACE VIEW public.%I WITH (security_invoker = true) AS ', r.view_name)
            || replace(pg_get_viewdef(format('public.%I', r.view_name)::regclass),
                       'viewer_text.observation_text_for_viewer(vo.id)', 'text_for_viewer(vo.*)');
    IF md5(pg_get_viewdef(format('public.%I', r.view_name)::regclass)) <> r.was THEN
      RAISE EXCEPTION '% did not return to its former definition', r.view_name;
    END IF;
  END LOOP;
END $views$;

NOTIFY pgrst, 'reload schema';
COMMIT;
