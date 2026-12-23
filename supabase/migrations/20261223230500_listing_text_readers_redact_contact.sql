-- Listing text readers return contact details masked to anyone not tied to the car, and identifiers are never masked.
--
-- Defects, read 2026-12-23:
--   * Both redactors mask any ten-digit run, so a printed chassis number of that shape is masked too: of 65 observation
--     texts that print their own car's ten-digit VIN (14 public cars), all 65 lost it. A photo file name holding "@2x.jpg"
--     was read as an e-mail address, which would break the link.
--   * Seven readers did not go through the redactors that the page text already uses (text_for_viewer, 2026-12-23).
--
-- Change:
--   * text_redact_contact and the email and phone rows of contact_redaction_rules: a number printed right after "VIN",
--     "chassis", or "<engine|serial|part|...> no." is an identifier and stays; so does a name ending in an image extension.
--     The phone rule also skips the keys vin and serial. A number after any other word is still a phone number.
--   * vehicle_canonical, vehicle_comments_unified, v_user_daily_activity, vehicle_profile_read, popup_vehicle_intel,
--     listing_work_plan_read and get_organization_broadcast_intelligence return text through text_for_viewer or the
--     redactors. A tied viewer and the service role read it as captured. Signatures, columns, order, settings, owners and grants stay.
-- Tables changed: contact_redaction_rules (2 rows). Stored listing text is not changed.
-- Each patch replaces named lines of the live body and refuses a body it was not written from; a replay changes nothing.
-- Undo: supabase/sql/revert_20261223230500_listing_text_readers_redact_contact.sql
-- Contract: supabase/sql/test_listing_text_readers_redact_contact.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

DO $guard$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.text_redact_contact(text)'::regprocedure) <> '14002c2647b6afeb399a83693e5ff5a5'
     AND (SELECT position('chassis' IN prosrc) FROM pg_proc WHERE oid = 'public.text_redact_contact(text)'::regprocedure) = 0 THEN
    RAISE EXCEPTION 'text_redact_contact is not the body this migration was written from';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.text_redact_contact(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  -- Same patterns as the email and phone rows of contact_redaction_rules.
  SELECT regexp_replace(regexp_replace(p_text,
    '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.(?!(?:jpe?g|png|webp|gif|avif|heic|svg)\M)[A-Za-z]{2,}', '[contact through Nuke]', 'g'),
    '(?i)(\(\d{3}\)|(?<!\m(?:(?:vin|vins|chassis)(?: ?(?:#|(?:no|num|nr|number|code|plate)\M\.?))?|(?:serial|engine|motor|frame|body|casting|part|stock|transmission|gearbox|lot|title)(?: ?#| (?:no|num|nr|number|code)\M\.?))(?: (?:is|was|as|of|reads))?[ \t:=#]{0,3})\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g')
$function$;

DO $rules$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('email', '81368bc79304edc49e83d1cd169cc8c7',
     '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.(?!(?:jpe?g|png|webp|gif|avif|heic|svg)\M)[A-Za-z]{2,}', NULL,
     'text_redact_contact email pattern, verbatim; every leaf, URLs included. A name ending in an image extension (photo@2x.jpg) is a file, not an address (2026-12-23).'),
    ('phone', 'eb82b207b8553a03ec6dee1537d973ea',
     '(?i)(\(\d{3}\)|(?<!\m(?:(?:vin|vins|chassis)(?: ?(?:#|(?:no|num|nr|number|code|plate)\M\.?))?|(?:serial|engine|motor|frame|body|casting|part|stock|transmission|gearbox|lot|title)(?: ?#| (?:no|num|nr|number|code)\M\.?))(?: (?:is|was|as|of|reads))?[ \t:=#]{0,3})\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])',
     '(^|_)(id|number|chassis|vin|VIN|serial)$|^repost_of$|(^|_)timestamp(_|$)',
     'text_redact_contact phone pattern, verbatim. A number printed right after VIN, chassis or "engine no." is an identifier and stays (65 of 65 sampled texts printing their own ten-digit VIN lost it, 2026-12-23). Key skips from the 2026-11-25 leaf census (ids, numbers, chassis, repost_of, epochs under timestamp keys) plus vin and serial. Never skipped: a key naming a contact.')
    ) x(rule_key, was, pattern, skip_key_regex, reason)
  LOOP
    IF NOT EXISTS (SELECT 1 FROM public.contact_redaction_rules c
                    WHERE c.rule_key = r.rule_key AND (md5(c.pattern) = r.was OR c.pattern = r.pattern)) THEN
      RAISE EXCEPTION 'contact_redaction_rules % is not the row this migration was written from', r.rule_key;
    END IF;
    -- The proof covers matching over joined leaves: neither pattern can look or match across the newline that joins them.
    UPDATE public.contact_redaction_rules c
       SET pattern = r.pattern, reason = r.reason, skip_key_regex = coalesce(r.skip_key_regex, c.skip_key_regex),
           prefilter_proven_pattern_md5 = public.contact_redaction_rule_proof_md5(c.action, c.key_regex, r.pattern)
     WHERE c.rule_key = r.rule_key AND c.pattern <> r.pattern;
  END LOOP;
END $rules$;

DO $functions$
DECLARE
  r record;
  v_oid oid;
  v_src text;
  v_def text;
  v_i int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.vehicle_profile_read(uuid)', '72525e3ebb74c147b0fb0ceaeaa4da82',
      ARRAY[$a$           'text', o.content_text,$a$],
      ARRAY[$b$           'text', public.text_for_viewer(o),$b$]),
    ('public.popup_vehicle_intel(uuid)', 'dc61332550bb5fd7fd81d017323649b7',
      ARRAY[$a$'quote', a.content_text, 'data', a.structured_data,$a$],
      ARRAY[$b$'quote', CASE WHEN (SELECT public.vehicle_viewer_tied(p_vehicle_id)) THEN a.content_text ELSE public.text_redact_contact(a.content_text) END,
            'data', CASE WHEN (SELECT public.vehicle_viewer_tied(p_vehicle_id)) THEN a.structured_data ELSE public.jsonb_redact_contact(a.structured_data) END,$b$]),
    ('public.get_organization_broadcast_intelligence(uuid)', '23e43494d46213ee6a65f51c4548bcd0',
      ARRAY[$a$'content_text', vo.content_text,$a$],
      ARRAY[$b$'content_text', public.text_for_viewer(vo),$b$]),
    ('public.listing_work_plan_read(uuid)', '944df52cd774410e5255b870dee251e4',
      ARRAY[$a$descr := v.description;$a$,
            $a$listing_plan_push(claims, (item - 'extra') ||$a$,
            $a$jsonb_build_object('kind', item->>'kind', 'text', item->>'text') ||$a$],
      ARRAY[$b$descr := CASE WHEN public.vehicle_viewer_tied(v.id) THEN v.description ELSE public.text_redact_contact(v.description) END;$b$,
            $b$listing_plan_push(claims, CASE WHEN public.vehicle_viewer_tied(v.id) THEN item - 'extra' ELSE public.jsonb_redact_contact(item - 'extra') END ||$b$,
            $b$jsonb_build_object('kind', item->>'kind', 'text', CASE WHEN public.vehicle_viewer_tied(v.id) THEN item->>'text' ELSE public.text_redact_contact(item->>'text') END) ||$b$])
    ) x(fn, was, old_lines, new_lines)
  LOOP
    v_oid := to_regprocedure(r.fn);
    SELECT prosrc, pg_get_functiondef(oid) INTO v_src, v_def FROM pg_proc WHERE oid = v_oid;
    IF v_src IS NULL THEN RAISE EXCEPTION '% is missing', r.fn; END IF;
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM unnest(r.new_lines) n WHERE position(n IN v_src) = 0);  -- a replay
    IF md5(v_src) <> r.was THEN RAISE EXCEPTION '% is not the body this migration was written from', r.fn; END IF;
    FOR v_i IN 1 .. array_length(r.old_lines, 1) LOOP
      IF (length(v_def) - length(replace(v_def, r.old_lines[v_i], ''))) <> length(r.old_lines[v_i]) THEN
        RAISE EXCEPTION '%: line % is not there exactly once', r.fn, v_i;
      END IF;
      v_def := replace(v_def, r.old_lines[v_i], r.new_lines[v_i]);
    END LOOP;
    EXECUTE v_def;
  END LOOP;
END $functions$;

DO $views$
DECLARE
  r record;
  v_def text;
  v_i int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    -- Runs as its owner; text_for_viewer inside it still answers for the caller. The text is worked out only when selected.
    ('CREATE OR REPLACE VIEW public.vehicle_canonical AS ', 'vehicle_canonical', 'a5c81bab86cc227e50ad641b6cc83d39',
      ARRAY['            o.content_text,', '    w.content_text,'],
      ARRAY['            o.o_row,', '    public.text_for_viewer(w.o_row) AS content_text,'], 'vehicle_observation_readable(o.id)'),
    ('CREATE OR REPLACE VIEW public.vehicle_comments_unified WITH (security_invoker = true) AS ', 'vehicle_comments_unified',
      'b900986ae85ec0fab313c9bc39a1196e',
      ARRAY['vo.content_text AS comment_text'], ARRAY['public.text_for_viewer(vo.*) AS comment_text'], ''),
    ('CREATE OR REPLACE VIEW public.v_user_daily_activity WITH (security_invoker = true) AS ', 'v_user_daily_activity',
      '3941db4bb60914eef225b3a8bca0d0b7',
      ARRAY['"left"(vo.content_text, 200)'], ARRAY['"left"(public.text_for_viewer(vo.*), 200)'], '')
    ) x(ddl, view_name, was, old_lines, new_lines, must_keep)
  LOOP
    v_def := pg_get_viewdef(format('public.%I', r.view_name)::regclass);
    CONTINUE WHEN position('text_for_viewer(' IN v_def) > 0;  -- a replay
    IF md5(v_def) <> r.was THEN RAISE EXCEPTION '% is not the definition this migration was written from', r.view_name; END IF;
    IF position(r.must_keep IN v_def) = 0 AND r.must_keep <> '' THEN RAISE EXCEPTION '% lost its row test', r.view_name; END IF;
    FOR v_i IN 1 .. array_length(r.old_lines, 1) LOOP
      IF (length(v_def) - length(replace(v_def, r.old_lines[v_i], ''))) <> length(r.old_lines[v_i]) THEN
        RAISE EXCEPTION '%: line % is not there exactly once', r.view_name, v_i;
      END IF;
      v_def := replace(v_def, r.old_lines[v_i], r.new_lines[v_i]);
    END LOOP;
    EXECUTE r.ddl || v_def;
  END LOOP;
END $views$;

NOTIFY pgrst, 'reload schema';
COMMIT;
