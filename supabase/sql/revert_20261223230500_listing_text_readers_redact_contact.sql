-- Undo 20261223230500_listing_text_readers_redact_contact.sql: the seven readers return stored text as captured again, and
-- text_redact_contact and the two contact_redaction_rules rows return to the wording they had on 2026-12-23. It puts
-- contact details back in public answers; ship it as a migration only if a reader breaks. Stored text is not changed.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

CREATE OR REPLACE FUNCTION public.text_redact_contact(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  SELECT regexp_replace(regexp_replace(p_text,
    '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}', '[contact through Nuke]', 'g'),
    '(\(\d{3}\)|\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g')
$function$;

UPDATE public.contact_redaction_rules c
   SET pattern = x.pattern, reason = x.reason, skip_key_regex = x.skip_key_regex,
       prefilter_proven_pattern_md5 = public.contact_redaction_rule_proof_md5(c.action, c.key_regex, x.pattern)
  FROM (VALUES
    ('email', '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}', 'text_redact_contact email pattern, verbatim; every leaf, URLs included, as the serialized-text regex covered', NULL),
    ('phone', '(\(\d{3}\)|\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', 'text_redact_contact phone pattern, verbatim. Key skips from the 128-slice leaf census (1/32 of public cars), phone-shaped values under chassis_number 22, craigslist_post_id 20, chassis 17, repost_of 2, engine_number 1, auction_observation_id 1, source_snapshot_id 1, snapshot_id 1; 246 URL leaves. Number leaves (walked as text), 4 of 512 id ranges 2026-11-25: every phone-shaped one (169) is a 10-digit epoch under timestamp_end, so timestamp keys are skipped. Never skipped: a key naming a contact.', '(^|_)(id|number|chassis)$|^repost_of$|(^|_)timestamp(_|$)')
  ) x(rule_key, pattern, reason, skip_key_regex)
 WHERE c.rule_key = x.rule_key;

DO $undo$
DECLARE
  r record;
  v_def text;
  v_i int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.vehicle_profile_read(uuid)', '72525e3ebb74c147b0fb0ceaeaa4da82',
      ARRAY[$a$           'text', public.text_for_viewer(o),$a$],
      ARRAY[$b$           'text', o.content_text,$b$]),
    ('public.popup_vehicle_intel(uuid)', 'dc61332550bb5fd7fd81d017323649b7',
      ARRAY[$a$'quote', CASE WHEN (SELECT public.vehicle_viewer_tied(p_vehicle_id)) THEN a.content_text ELSE public.text_redact_contact(a.content_text) END,
            'data', CASE WHEN (SELECT public.vehicle_viewer_tied(p_vehicle_id)) THEN a.structured_data ELSE public.jsonb_redact_contact(a.structured_data) END,$a$],
      ARRAY[$b$'quote', a.content_text, 'data', a.structured_data,$b$]),
    ('public.get_organization_broadcast_intelligence(uuid)', '23e43494d46213ee6a65f51c4548bcd0',
      ARRAY[$a$'content_text', public.text_for_viewer(vo),$a$],
      ARRAY[$b$'content_text', vo.content_text,$b$]),
    ('public.listing_work_plan_read(uuid)', '944df52cd774410e5255b870dee251e4',
      ARRAY[$a$descr := CASE WHEN public.vehicle_viewer_tied(v.id) THEN v.description ELSE public.text_redact_contact(v.description) END;$a$,
            $a$listing_plan_push(claims, CASE WHEN public.vehicle_viewer_tied(v.id) THEN item - 'extra' ELSE public.jsonb_redact_contact(item - 'extra') END ||$a$,
            $a$jsonb_build_object('kind', item->>'kind', 'text', CASE WHEN public.vehicle_viewer_tied(v.id) THEN item->>'text' ELSE public.text_redact_contact(item->>'text') END) ||$a$],
      ARRAY[$b$descr := v.description;$b$,
            $b$listing_plan_push(claims, (item - 'extra') ||$b$,
            $b$jsonb_build_object('kind', item->>'kind', 'text', item->>'text') ||$b$])
    ) x(fn, was, old_lines, new_lines)
  LOOP
    SELECT pg_get_functiondef(oid) INTO STRICT v_def FROM pg_proc WHERE oid = to_regprocedure(r.fn);
    FOR v_i IN 1 .. array_length(r.old_lines, 1) LOOP
      v_def := replace(v_def, r.old_lines[v_i], r.new_lines[v_i]);
    END LOOP;
    EXECUTE v_def;
    IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure(r.fn)) <> r.was THEN
      RAISE EXCEPTION '% did not return to its former body', r.fn;
    END IF;
  END LOOP;
  FOR r IN SELECT * FROM (VALUES
    ('CREATE OR REPLACE VIEW public.vehicle_canonical AS ', 'vehicle_canonical', 'a5c81bab86cc227e50ad641b6cc83d39',
      ARRAY['            o.o_row,', '    text_for_viewer(w.o_row) AS content_text,'],
      ARRAY['            o.content_text,', '    w.content_text,']),
    ('CREATE OR REPLACE VIEW public.vehicle_comments_unified WITH (security_invoker = true) AS ', 'vehicle_comments_unified',
      'b900986ae85ec0fab313c9bc39a1196e', ARRAY['text_for_viewer(vo.*) AS comment_text'], ARRAY['vo.content_text AS comment_text']),
    ('CREATE OR REPLACE VIEW public.v_user_daily_activity WITH (security_invoker = true) AS ', 'v_user_daily_activity',
      '3941db4bb60914eef225b3a8bca0d0b7', ARRAY['"left"(text_for_viewer(vo.*), 200)'], ARRAY['"left"(vo.content_text, 200)'])
    ) x(ddl, view_name, was, old_lines, new_lines)
  LOOP
    v_def := pg_get_viewdef(format('public.%I', r.view_name)::regclass);
    FOR v_i IN 1 .. array_length(r.old_lines, 1) LOOP
      v_def := replace(v_def, r.old_lines[v_i], r.new_lines[v_i]);
    END LOOP;
    EXECUTE r.ddl || v_def;
    IF md5(pg_get_viewdef(format('public.%I', r.view_name)::regclass)) <> r.was THEN
      RAISE EXCEPTION '% did not return to its former definition', r.view_name;
    END IF;
  END LOOP;
END $undo$;

NOTIFY pgrst, 'reload schema';
COMMIT;
