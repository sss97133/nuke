-- PG17, empty disposable dm_refinement_* database only. Proves 20261223230500_listing_text_readers_redact_contact.sql:
-- a signed-out caller and a signed-in stranger read listing text with phone numbers and e-mail addresses masked from the
-- three views and four functions it patches; the owner, the service role and (through the views) a row's own submitter
-- read it as captured; a printed VIN, chassis or engine number and an image file name are untouched for everyone; stored
-- text, columns, options, grants and settings are unchanged; it can run twice, refuses a body it does not know, and its
-- undo restores every definition.
-- The views, the redactors and the rules are the live ones. The four functions are stand-ins holding the lines the patch
-- replaces (their live bodies are up to 100 KB); the test gives the patch the stand-ins' md5s in place of the live ones.
-- Every name and number below is invented (555-01xx, .invalid).
-- Run: createdb dm_refinement_listingtext; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_listingtext -f <this file>
\set ON_ERROR_STOP on
\ir helpers/vehicle_observations_rls_fixture.sql
\ir helpers/vehicle_canonical_live_20261121.sql
\ir helpers/vehicle_canonical_live_20261222.sql
\ir ../migrations/20261014214500_view_write_guard.sql
\ir ../migrations/20261223010000_vehicle_canonical_row_visibility.sql
\ir helpers/vehicle_canonical_live_20261223.sql
\ir helpers/contact_redactor_live_20261223.sql
\ir helpers/observation_comment_views_live_20261223.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;

DO $$ BEGIN
  ASSERT md5(pg_get_viewdef('public.vehicle_canonical'::regclass)) = 'a5c81bab86cc227e50ad641b6cc83d39'
     AND md5(pg_get_viewdef('public.vehicle_comments_unified'::regclass)) = 'b900986ae85ec0fab313c9bc39a1196e'
     AND md5(pg_get_viewdef('public.v_user_daily_activity'::regclass)) = '3941db4bb60914eef225b3a8bca0d0b7',
    'the fixture prints the views as production does';
END $$;

-- a1 public, a2 private, both owned by f1; f2 is a stranger; f3 submitted b2.
INSERT INTO public.vehicles (id, owner_id, is_public) VALUES
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000f1', true),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000f1', false);
INSERT INTO public.observation_sources (id, slug) VALUES ('00000000-0000-0000-0000-0000000000c1', 'fixture');
INSERT INTO public.observation_properties (id, property_key, data_type) VALUES
  ('40000000-0000-0000-0000-000000000001', 't_one', 'string'), ('40000000-0000-0000-0000-000000000002', 't_two', 'string');
-- ALLOW_RAW_TESTIMONY_WRITE: invented rows in an empty disposable PG17 database, never production.
INSERT INTO public.vehicle_observations (id, vehicle_id, property_id, observed_at, source_id, kind, content_text, structured_data, confidence_score, submitted_by_user_id) VALUES
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', '40000000-0000-0000-0000-000000000001', '2026-11-01',
   '00000000-0000-0000-0000-0000000000c1', 'comment', 'VIN# 7025550148. Call (702) 555-0142 or a@b.invalid. Runs well.',
   '{"value":"x","vin":"7025550148","note":"text 702-555-0145","photo":"https://x.invalid/p@2x.jpg"}', 0.9, NULL),
  ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000a1', '40000000-0000-0000-0000-000000000002', '2026-11-01',
   '00000000-0000-0000-0000-0000000000c1', 'comment', 'Text 702-555-0143. My own note.', '{"value":"y"}', 0.8, '00000000-0000-0000-0000-0000000000f3'),
  ('00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000000a2', '40000000-0000-0000-0000-000000000001', '2026-11-01',
   '00000000-0000-0000-0000-0000000000c1', 'comment', 'Private 702-555-0144.', '{"value":"z"}', 0.9, NULL);

-- Stand-ins: each holds the replaced lines, spelled as in the live body.
CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = public, pg_temp AS $f$
  SELECT jsonb_agg(jsonb_build_object('id', o.id,
           'text', o.content_text,
           'kind', o.kind) ORDER BY o.id) FROM vehicle_observations o WHERE o.vehicle_id = p_vehicle_id $f$;
CREATE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $f$
BEGIN
  RETURN (WITH atom_page AS (SELECT o.id, o.content_text, o.structured_data FROM public.vehicle_observations o WHERE o.vehicle_id = p_vehicle_id)
          SELECT jsonb_agg(jsonb_build_object('id', a.id,
            'quote', a.content_text, 'data', a.structured_data,
            'end', true) ORDER BY a.id) FROM atom_page a);
END $f$;
CREATE FUNCTION public.get_organization_broadcast_intelligence(p uuid) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  SELECT jsonb_agg(jsonb_build_object('id', vo.id, 'content_text', vo.content_text, 'end', true) ORDER BY vo.id)
    FROM public.vehicle_observations vo WHERE vo.vehicle_id = p $f$;
CREATE FUNCTION public.listing_plan_push(claims jsonb, item jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $f$ SELECT claims || jsonb_build_array(item) $f$;
CREATE FUNCTION public.listing_work_plan_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $f$
DECLARE v record; descr text; item jsonb; claims jsonb := '[]'; questions jsonb := '[]';
BEGIN
  SELECT x.id, 'Rust. VIN 7025550148. Ring 702-555-0146.'::text AS description INTO v FROM public.vehicles x WHERE x.id = p_vehicle_id AND x.is_public;
  descr := v.description;
  item := jsonb_build_object('kind', 'defect_or_condition', 'text', 'Leak, ask a@b.invalid', 'extra', 1);
  claims := public.listing_plan_push(claims, (item - 'extra') || jsonb_build_object('source', 'fixture'));
  questions := questions || (jsonb_build_object('kind', item->>'kind', 'text', item->>'text') || jsonb_build_object('n', 1));
  RETURN jsonb_build_object('descr', descr, 'claims', claims, 'questions', questions);
END $f$;

-- The migration and its undo, read from their files with the stand-ins' md5s in place of the live functions' md5s.
CREATE TABLE public.t_md5 AS SELECT x.fn, x.live, (SELECT md5(prosrc) FROM pg_proc WHERE oid = x.fn::regprocedure) AS here FROM (VALUES
  ('public.vehicle_profile_read(uuid)', '72525e3ebb74c147b0fb0ceaeaa4da82'),
  ('public.popup_vehicle_intel(uuid)', 'dc61332550bb5fd7fd81d017323649b7'),
  ('public.get_organization_broadcast_intelligence(uuid)', '23e43494d46213ee6a65f51c4548bcd0'),
  ('public.listing_work_plan_read(uuid)', '944df52cd774410e5255b870dee251e4')) x(fn, live);
CREATE FUNCTION public.t_here(p text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r record; BEGIN
  FOR r IN SELECT * FROM public.t_md5 LOOP
    ASSERT position(r.live IN p) > 0, r.fn || ': the file names the live md5';
    p := replace(p, r.live, r.here);
  END LOOP;
  RETURN p;
END $$;
\set migration `cat supabase/migrations/20261223230500_listing_text_readers_redact_contact.sql`
\set undo `cat supabase/sql/revert_20261223230500_listing_text_readers_redact_contact.sql`
SELECT public.t_here(:'migration') AS migration_here, public.t_here(:'undo') AS undo_here \gset

-- Everything a caller or a dependent relies on, without the bodies; then the bodies.
CREATE FUNCTION public.t_shape() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object(
    'views', (SELECT jsonb_agg(jsonb_build_array(c.relname, c.relowner, c.reloptions, c.relacl::text, (SELECT jsonb_agg(jsonb_build_array(attname,
                format_type(atttypid, atttypmod)) ORDER BY attnum) FROM pg_attribute WHERE attrelid = c.oid AND attnum > 0)) ORDER BY c.relname)
                FROM pg_class c WHERE c.relname IN ('vehicle_canonical', 'vehicle_comments_unified', 'v_user_daily_activity')),
    'functions', (SELECT jsonb_agg(jsonb_build_array(p.oid::regprocedure::text, pg_get_function_result(p.oid), p.prosecdef, p.provolatile, p.proowner,
                p.proacl::text, p.proconfig) ORDER BY p.proname) FROM pg_proc p WHERE p.oid IN (SELECT fn::regprocedure FROM public.t_md5)
                   OR p.oid = 'public.text_redact_contact(text)'::regprocedure)) $$;
CREATE FUNCTION public.t_bodies() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object(
    'views', (SELECT jsonb_agg(md5(pg_get_viewdef(c.oid)) ORDER BY c.relname) FROM pg_class c WHERE c.relname IN ('vehicle_canonical', 'vehicle_comments_unified', 'v_user_daily_activity')),
    'functions', (SELECT jsonb_agg(md5(p.prosrc) ORDER BY p.proname) FROM pg_proc p WHERE p.oid IN (SELECT fn::regprocedure FROM public.t_md5)
                     OR p.oid = 'public.text_redact_contact(text)'::regprocedure),
    'rules', (SELECT jsonb_agg(to_jsonb(r) ORDER BY r.rule_key) FROM public.contact_redaction_rules r),
    'stored', (SELECT jsonb_agg(to_jsonb(o) ORDER BY o.id) FROM public.vehicle_observations o)) $$;
CREATE TABLE public.t_before AS SELECT public.t_shape() AS shape, public.t_bodies() AS bodies;

-- Every reader's answer about both cars, as the calling role sees it.
CREATE FUNCTION public.t_reads() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object(
    'canonical', (SELECT jsonb_object_agg(right(observation_id::text, 2), content_text) FROM public.vehicle_canonical),
    'comments', (SELECT jsonb_object_agg(right(comment_id, 2), comment_text) FROM public.vehicle_comments_unified WHERE source_category = 'observation'),
    'activity', (SELECT jsonb_object_agg(right(source_id::text, 2), summary_text) FROM public.v_user_daily_activity),
    'profile', public.vehicle_profile_read('00000000-0000-0000-0000-0000000000a1'),
    'popup', public.popup_vehicle_intel('00000000-0000-0000-0000-0000000000a1'),
    'broadcast', public.get_organization_broadcast_intelligence('00000000-0000-0000-0000-0000000000a1'),
    'plan', public.listing_work_plan_read('00000000-0000-0000-0000-0000000000a1')) $$;

SET ROLE anon;
DO $$ DECLARE t jsonb := public.t_reads(); k text; BEGIN
  FOR k IN SELECT jsonb_object_keys(t) LOOP
    ASSERT (t -> k)::text ~ '702-?.*555-014|a@b[.]invalid', 'before: ' || k || ' gives a visitor a contact detail';
  END LOOP;
END $$;
RESET ROLE;

:migration_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
CREATE TABLE public.t_first AS SELECT public.t_bodies() AS bodies;
:migration_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;

DO $$ BEGIN
  ASSERT public.t_shape() = (SELECT shape FROM public.t_before), 'columns, options, owners, grants, settings unchanged';
  ASSERT public.t_bodies() = (SELECT bodies FROM public.t_first), 'a second run changes nothing';
  ASSERT public.t_bodies() -> 'stored' = (SELECT bodies -> 'stored' FROM public.t_before), 'stored text untouched';
  ASSERT (SELECT bool_and(prefilter_proven_pattern_md5 = public.contact_redaction_rule_proof_md5(action, key_regex, pattern))
            FROM public.contact_redaction_rules), 'every rule keeps its fast path';
  ASSERT (SELECT bool_and(position(pattern IN (SELECT prosrc FROM pg_proc WHERE oid = 'public.text_redact_contact(text)'::regprocedure)) > 0)
            FROM public.contact_redaction_rules WHERE action = 'redact'), 'the function and the rules hold the same patterns';
END $$;

-- What is a contact and what is an identifier.
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['VIN 7025550148', 'VIN# 7025550148', 'vin: 7025550148', 'VIN as 7025550148', 'Chassis number 7025550148', 'chassis no. 7025550148',
      'Engine no. 7025550148', 'engine #7025550148', 'Serial number: 7025550148', 'Part # 7025550148', 'chassis 702555014812', 'https://x.invalid/p@2x.jpg?7'] LOOP
    ASSERT public.text_redact_contact(t) = t, 'identifier kept: ' || t;
  END LOOP;
  FOREACH t IN ARRAY ARRAY['7025550142', 'Call 702-555-0142', '(702) 555-0142', '702.555.0142', 'new engine 7025550142', 'VIN on request. 702-555-0142',
      'VIN' || E'\n' || '702-555-0142', 'ask for chassis, 702-555-0142', 'clean title 702 555 0142', 'a@b.invalid', 'a.b+c@mail.b.invalid', 'VIN (702) 555-0142'] LOOP
    ASSERT public.text_redact_contact(t) LIKE '%[contact through Nuke]%' AND public.text_redact_contact(t) !~ '0142|@', 'contact masked: ' || t;
  END LOOP;
  -- The shape the API endpoints send: one array for a whole page, holding objects, a null and an empty object.
  ASSERT public.jsonb_redact_contact('[{"vin":"7025550148","note":"call 702-555-0142"},null,{}]')
    = '[{"vin":"7025550148","note":"call [contact through Nuke]"},null,{}]', 'a page of captured data keeps its length, order and vins';
  ASSERT public.jsonb_redact_contact('{"vin":"7025550148","serial":7025550148,"tel_vin":"7025550142","u":"https://x.invalid/p@2x.jpg"}')
       = '{"vin":"7025550148","serial":7025550148,"tel_vin":"[contact through Nuke]","u":"https://x.invalid/p@2x.jpg"}', 'keys: identifiers kept, a contact key is not skipped';
END $$;

SET ROLE anon;
DO $$ DECLARE t jsonb := public.t_reads(); BEGIN
  ASSERT t::text !~ '555-01|a@b', 'a visitor gets no contact detail from any reader';
  ASSERT t #>> '{canonical,b1}' = 'VIN# 7025550148. Call [contact through Nuke] or [contact through Nuke]. Runs well.', 'canonical: VIN and the rest kept';
  ASSERT t #>> '{comments,b1}' = t #>> '{canonical,b1}' AND t #>> '{profile,0,text}' = t #>> '{canonical,b1}'
     AND t #>> '{popup,0,quote}' = t #>> '{canonical,b1}' AND t #>> '{broadcast,0,content_text}' = t #>> '{canonical,b1}', 'every reader gives the same words';
  ASSERT t #> '{popup,0,data}' = '{"value":"x","vin":"7025550148","note":"text [contact through Nuke]","photo":"https://x.invalid/p@2x.jpg"}', 'popup data: VIN and photo link kept';
  ASSERT t #>> '{plan,descr}' = 'Rust. VIN 7025550148. Ring [contact through Nuke].' AND t #>> '{plan,claims,0,text}' = 'Leak, ask [contact through Nuke]'
     AND t #>> '{plan,questions,0,text}' = 'Leak, ask [contact through Nuke]' AND NOT (t #> '{plan,claims,0}') ? 'extra', 'work plan: claims and questions masked';
  ASSERT (SELECT count(*) FROM jsonb_object_keys(t -> 'canonical')) = 2, 'a visitor still sees the public car''s rows only';
END $$;
RESET ROLE;

SET request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000f2", "role": "authenticated"}';
SET ROLE authenticated;
DO $$ DECLARE t jsonb := public.t_reads(); BEGIN
  ASSERT t::text !~ '555-01|a@b' AND t #>> '{popup,0,quote}' LIKE 'VIN# 7025550148. Call [contact%', 'a signed-in stranger reads what a visitor reads';
END $$;
RESET ROLE;

SET request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000f3", "role": "authenticated"}';
SET ROLE authenticated;
DO $$ DECLARE t jsonb := public.t_reads(); BEGIN
  ASSERT t #>> '{canonical,b2}' = 'Text 702-555-0143. My own note.' AND t #>> '{activity,b2}' = 'Text 702-555-0143. My own note.'
     AND t #>> '{comments,b2}' = t #>> '{canonical,b2}', 'a submitter reads their own words';
  ASSERT t #>> '{canonical,b1}' !~ '555-01', 'and not another row''s contact';
END $$;
RESET ROLE;

-- The owner and the service role read every reader as captured.
CREATE FUNCTION public.t_captured(who text) RETURNS void LANGUAGE plpgsql AS $$ DECLARE t jsonb := public.t_reads(); BEGIN
  ASSERT t #>> '{canonical,b1}' = 'VIN# 7025550148. Call (702) 555-0142 or a@b.invalid. Runs well.' AND t #>> '{canonical,b4}' = 'Private 702-555-0144.'
     AND t #>> '{comments,b1}' = t #>> '{canonical,b1}' AND t #>> '{activity,b2}' = 'Text 702-555-0143. My own note.'
     AND t #>> '{profile,0,text}' = t #>> '{canonical,b1}' AND t #>> '{popup,0,quote}' = t #>> '{canonical,b1}'
     AND t #>> '{popup,0,data,note}' = 'text 702-555-0145' AND t #>> '{broadcast,0,content_text}' = t #>> '{canonical,b1}'
     AND t #>> '{plan,descr}' LIKE '%702-555-0146.' AND t #>> '{plan,claims,0,text}' = 'Leak, ask a@b.invalid', who || ' reads it as captured';
END $$;
SET request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000f1", "role": "authenticated"}';
SET ROLE authenticated;
SELECT public.t_captured('the owner');
RESET ROLE;
SET request.jwt.claims = '{"role": "service_role"}';
SELECT public.t_captured('the service role');

:undo_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
DO $$ BEGIN
  ASSERT public.t_shape() = (SELECT shape FROM public.t_before) AND public.t_bodies() = (SELECT bodies FROM public.t_before), 'the undo restores every definition and rule';
END $$;

-- One body the patch does not know stops the whole migration: nothing else is changed either.
CREATE OR REPLACE FUNCTION public.listing_work_plan_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $f$ BEGIN RETURN '{}'; END $f$;
CREATE TABLE public.t_unknown AS SELECT public.t_bodies() AS bodies;
\set ON_ERROR_STOP off
:migration_here
ROLLBACK;
\set ON_ERROR_STOP on
RESET statement_timeout; RESET lock_timeout; RESET search_path;
DO $$ BEGIN ASSERT public.t_bodies() = (SELECT bodies FROM public.t_unknown), 'an unknown body stops the migration whole'; END $$;
SELECT 'PASS listing_text_readers_redact_contact' AS result;
