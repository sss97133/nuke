-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_contact_withheld_readings -f this-file.sql
-- Proves 20261230064500: a reading that holds a contact is read directly only by a viewer tied to the car; the pop-up keeps the rest
-- of it for everyone else on a public car; a new one is listed as it lands and never fails its writer; the scan lists what stands;
-- observation_discoveries takes the car's own rule; the undo puts everything back. Every name and number here is invented.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\set ON_ERROR_STOP on
-- Cars 1 (public, with an owner and a contributor), 2 (public) and 3 (private), the viewers and 20261230031500 come from here.
\ir test_contact_withheld_rows.sql
ALTER TABLE public.vehicle_observations ADD COLUMN content_text text, ADD COLUMN submitted_by_user_id uuid;
\ir helpers/contact_redactor_live_20261223.sql
SET client_min_messages = warning;

CREATE POLICY t_cars_read ON public.vehicles FOR SELECT USING (is_public OR user_id = (SELECT auth.uid()));
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.description_discoveries (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), discovered_at timestamptz DEFAULT now(), raw_extraction jsonb);
CREATE TABLE public.comment_discoveries (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), discovered_at timestamptz DEFAULT now(), raw_extraction jsonb, overall_sentiment text);
CREATE TABLE public.observation_discoveries (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), raw_extraction jsonb);
ALTER TABLE public.description_discoveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comment_discoveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.observation_discoveries ENABLE ROW LEVEL SECURITY;
CREATE POLICY discovery_select ON public.description_discoveries FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = description_discoveries.vehicle_id));
CREATE POLICY discovery_service ON public.description_discoveries USING (auth.role() = 'service_role');
CREATE POLICY comment_discovery_select ON public.comment_discoveries FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = comment_discoveries.vehicle_id));
CREATE POLICY comment_discovery_service ON public.comment_discoveries USING (auth.role() = 'service_role');
CREATE POLICY allow_authenticated_read_observation_discoveries ON public.observation_discoveries FOR SELECT TO authenticated USING (true);

INSERT INTO public.description_discoveries (id, vehicle_id, raw_extraction) VALUES
  ('50000000-0000-0000-0000-000000000101', '10000000-0000-0000-0000-000000000001', '{"mods": ["disc brakes"], "work": "rebuilt, ask Ann 702-555-0134", "miles": 7025550134}'),
  ('50000000-0000-0000-0000-000000000201', '10000000-0000-0000-0000-000000000002', '{"mods": ["LS swap"], "work": "none"}'),
  ('50000000-0000-0000-0000-000000000301', '10000000-0000-0000-0000-000000000003', '{"mods": ["none"], "work": "none"}');
INSERT INTO public.comment_discoveries (id, vehicle_id, raw_extraction, overall_sentiment) VALUES
  ('60000000-0000-0000-0000-000000000101', '10000000-0000-0000-0000-000000000001', '{"sentiment": "warm", "seller_disclosures": ["No rust", "Write to ann@example.com"]}', 'positive'),
  ('60000000-0000-0000-0000-000000000201', '10000000-0000-0000-0000-000000000002', '{"sentiment": "cool", "seller_disclosures": ["See https://example.com/lot/7025550134.html"]}', 'neutral');
INSERT INTO public.observation_discoveries (id, vehicle_id, raw_extraction) VALUES
  ('70000000-0000-0000-0000-000000000101', '10000000-0000-0000-0000-000000000001', '{}'), ('70000000-0000-0000-0000-000000000301', '10000000-0000-0000-0000-000000000003', '{}');

-- The two reads of the live pop-up, word for word. It runs as its caller.
CREATE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT jsonb_build_object(
    'comment_intel', (
      SELECT jsonb_build_object(
        'sentiment', raw_extraction->'sentiment',
        'seller_disclosures', raw_extraction->'seller_disclosures',
        'overall_sentiment', overall_sentiment
      )
      FROM comment_discoveries
      WHERE vehicle_id = p_vehicle_id
      ORDER BY discovered_at DESC
      LIMIT 1
    ),
    'description_intel', (
      SELECT jsonb_build_object(
        'mods', raw_extraction->'mods',
        'work_history', raw_extraction->'work'
      )
      FROM description_discoveries
      WHERE vehicle_id = p_vehicle_id
      ORDER BY discovered_at DESC
      LIMIT 1
    )) INTO _res;
  RETURN _res;
END;
$function$;
CREATE TABLE public.t_popup_before AS SELECT pg_get_functiondef('public.popup_vehicle_intel(uuid)'::regprocedure) AS def;
CREATE FUNCTION public.t_popup(p_who text, p_car integer) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.t_as(p_who, format('SELECT public.popup_vehicle_intel(''10000000-0000-0000-0000-00000000000%s'')::text', p_car))::jsonb $$;
SELECT public.t_assert(public.t_popup('anon', 1)::text ~ '0134' AND public.t_seen('stranger', 'observation_discoveries') = '101 301', 'the stand-ins read as live');

\ir ../migrations/20261230064500_contact_withheld_readings.sql
\ir ../migrations/20261230064500_contact_withheld_readings.sql
SET statement_timeout = '30s';

SELECT public.t_assert(public.contact_withheld_scan_readings('description_discoveries', (SELECT array_agg(id) FROM public.description_discoveries)) = '{"asked": 3, "held": 1, "added": 1}',
  'the scan lists the one description reading with a contact');
SELECT public.t_assert(public.contact_withheld_scan_readings('comment_discoveries', (SELECT array_agg(id) FROM public.comment_discoveries)) = '{"asked": 2, "held": 1, "added": 1}',
  'and the one comment reading; a number inside a link is not a contact');
SELECT public.t_assert(public.contact_withheld_scan_readings('comment_discoveries', (SELECT array_agg(id) FROM public.comment_discoveries)) = '{"asked": 2, "held": 1, "added": 0}', 'again adds nothing');
SELECT public.t_assert(public.t_error($$SELECT public.contact_withheld_scan_readings('vehicles', ARRAY[gen_random_uuid()])$$) ~ 'description_discoveries or comment_discoveries'
  AND public.t_error($$SELECT public.contact_withheld_scan_readings('comment_discoveries', '{}')$$) ~ '1 to 500', 'the scan takes the two tables only');

-- Read directly.
SELECT public.t_assert(public.t_seen(w, 'description_discoveries') = '201' AND public.t_seen(w, 'comment_discoveries') = '201', w || ' reads the ordinary readings of public cars')
  FROM unnest(ARRAY['anon', 'stranger']) w;
SELECT public.t_assert(public.t_seen(w, 'description_discoveries') = '101 201' AND public.t_seen(w, 'comment_discoveries') = '101 201', w || ' also reads what is held back')
  FROM unnest(ARRAY['owner', 'contributor']) w;
SELECT public.t_assert(public.t_seen('service_role', 'description_discoveries') = '101 201 301', 'the service role reads every row');
SELECT public.t_assert(public.t_seen('stranger', 'observation_discoveries') = '101' AND public.t_seen('anon', 'observation_discoveries') = '-', 'a signed-in stranger no longer reads a private car''s findings');

-- Through the pop-up.
SELECT public.t_assert(public.t_popup(w, 1) = '{"comment_intel": {"sentiment": "warm", "seller_disclosures": ["No rust", "Write to [contact through Nuke]"], "overall_sentiment": "positive"},
    "description_intel": {"mods": ["disc brakes"], "work_history": "rebuilt, ask Ann [contact through Nuke]"}}', w || ' keeps the summary without the contact: ' || public.t_popup(w, 1)::text)
  FROM unnest(ARRAY['anon', 'stranger']) w;
SELECT public.t_assert(public.t_popup(w, 1)::text ~ '702-555-0134' AND public.t_popup(w, 1)::text ~ 'ann@example.com', w || ' reads it as landed') FROM unnest(ARRAY['owner', 'contributor', 'service_role']) w;
SELECT public.t_assert(public.t_popup('anon', 2)::text ~ 'LS swap' AND public.t_popup('anon', 2)::text ~ 'lot/7025550134.html', 'an ordinary reading is not touched');
SELECT public.t_assert(public.t_popup(w, 3) = '{"comment_intel": null, "description_intel": null}', w || ' gets nothing of a private car') FROM unnest(ARRAY['anon', 'stranger', 'owner']) w;
UPDATE public.vehicles SET deleted_at = now() WHERE id = '10000000-0000-0000-0000-000000000002';
SELECT public.t_assert(public.t_popup('anon', 2) = '{"comment_intel": null, "description_intel": null}', 'nor of a deleted one');
UPDATE public.vehicles SET deleted_at = NULL WHERE id = '10000000-0000-0000-0000-000000000002';

-- As it lands.
INSERT INTO public.comment_discoveries (id, vehicle_id, raw_extraction) VALUES
  ('60000000-0000-0000-0000-000000000102', '10000000-0000-0000-0000-000000000002', '{"key_quotes": [{"quote": "Text me at (702) 555-0134"}]}'),
  ('60000000-0000-0000-0000-000000000104', '10000000-0000-0000-0000-000000000002', '{"seller_phone": "a key the redactor drops by its name"}'),
  ('60000000-0000-0000-0000-000000000202', '10000000-0000-0000-0000-000000000002', '{"key_quotes": [{"quote": "350 V8 @ $42,500, built 1969, 1 of 500"}]}'),
  ('60000000-0000-0000-0000-000000000203', '10000000-0000-0000-0000-000000000002', NULL), ('60000000-0000-0000-0000-000000000204', NULL, '"a plain string"');
SELECT public.t_assert(public.t_seen('anon', 'comment_discoveries') = '201 202 203', 'a new one is held back in the statement that lands it: ' || public.t_seen('anon', 'comment_discoveries'));
UPDATE public.description_discoveries SET raw_extraction = '{"dealer": {"phone": "702.555.0134"}}' WHERE id = '50000000-0000-0000-0000-000000000201';
SELECT public.t_assert(public.t_seen('anon', 'description_discoveries') = '-', 'and one that gains a contact later');
ALTER TABLE public.contact_withheld_rows RENAME TO t_gone;
INSERT INTO public.comment_discoveries (id, vehicle_id, raw_extraction) VALUES ('60000000-0000-0000-0000-000000000103', '10000000-0000-0000-0000-000000000002', '{"q": "702-555-0134"}');
ALTER TABLE public.t_gone RENAME TO contact_withheld_rows;
SELECT public.t_assert(EXISTS (SELECT 1 FROM public.comment_discoveries WHERE id = '60000000-0000-0000-0000-000000000103'), 'a register that is missing fails no writer');

-- Nobody but the service role runs the scan or reads the list.
SELECT public.t_assert(public.t_as(w, $$SELECT public.contact_withheld_scan_readings('comment_discoveries', ARRAY[gen_random_uuid()])::text$$) = 'refused'
  AND public.t_as(w, 'SELECT count(*)::text FROM public.contact_withheld_rows') = 'refused', w || ' neither scans nor lists') FROM unnest(ARRAY['anon', 'stranger', 'owner']) w;

-- A pop-up that has changed is not patched blindly.
CREATE OR REPLACE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{}'::jsonb $$;
\set patch `cat supabase/migrations/20261230064500_contact_withheld_readings.sql`
\set ON_ERROR_STOP off
BEGIN;
:patch
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert(position('is not read where this patch expects it' IN :'LAST_ERROR_MESSAGE') > 0 OR :'LAST_ERROR_MESSAGE' ~ 'aborted', 'it refuses a pop-up it does not know');
DROP FUNCTION public.popup_vehicle_intel(uuid);
SELECT def FROM public.t_popup_before \gexec
\ir ../migrations/20261230064500_contact_withheld_readings.sql

\ir ../rollbacks/20261230064500_contact_withheld_readings_down.sql
\ir ../rollbacks/20261230064500_contact_withheld_readings_down.sql
SELECT public.t_assert((SELECT def FROM public.t_popup_before) = pg_get_functiondef('public.popup_vehicle_intel(uuid)'::regprocedure), 'undone, the pop-up is the text it was');
SELECT public.t_assert(public.t_seen('anon', 'comment_discoveries') = '101 102 103 104 201 202 203' AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_reading_contact_withheld')
  AND NOT EXISTS (SELECT 1 FROM public.contact_withheld_rows WHERE relation <> 'vehicle_observations') AND to_regprocedure('viewer_text.comment_reading(uuid)') IS NULL, 'and nothing of it is left');
SELECT 'PASS contact_withheld_readings' AS result;
