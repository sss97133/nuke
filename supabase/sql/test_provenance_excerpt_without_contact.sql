-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_provenance_excerpt -f this-file.sql
-- Proves 20261230033500: a caller not tied to the car reads the quoted listing text without its phone number or email whatever the
-- field, a number cut by the length limit included; a tied caller reads it as landed; a second run changes nothing; the file refuses
-- when the reader has changed. The reader is a stand-in with the live line, over a table of its own. Every number here is invented.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.quoted_texts') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
-- The live redactor's two patterns, without the live one's exceptions for file names and part numbers.
CREATE FUNCTION public.text_redact_contact(p_text text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT regexp_replace(regexp_replace(p_text, '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}', '[contact through Nuke]', 'g'),
    '(\(\d{3}\)|\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g') $$;
CREATE TABLE public.quoted_texts (id integer PRIMARY KEY, content_text text);
INSERT INTO public.quoted_texts VALUES
  (1, 'Runs well, 350 V8, call 702-555-0134 or ann@example.com. VIN 124379N512345.'),
  (2, repeat('x', 393) || ' 702-555-0134 after the cut'),
  (3, repeat('y', 500));
CREATE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
  with viewer as (select coalesce(current_setting('t.tied', true) = 'yes', false) as privileged)
  select jsonb_agg(jsonb_build_object(
            'id',o.id,'content',left(o.content_text,400),
            'field',p_field) order by o.id)
    from quoted_texts o
$function$;
CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_text(p_tied text, p_id integer) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('t.tied', p_tied, true);
  RETURN (SELECT e ->> 'content' FROM jsonb_array_elements(public.get_field_provenance('00000000-0000-0000-0000-0000000000a1', 'mileage')) e WHERE (e ->> 'id')::int = p_id);
END $$;
SELECT public.t_assert(public.t_text('no', 1) ~ '0134' AND right(public.t_text('no', 2), 6) = '702-55', 'the stand-in quotes the text as it landed');
\ir ../migrations/20261230033500_provenance_excerpt_without_contact.sql
\ir ../migrations/20261230033500_provenance_excerpt_without_contact.sql
SELECT public.t_assert(public.t_text('no', 1) = 'Runs well, 350 V8, call [contact through Nuke] or [contact through Nuke]. VIN 124379N512345.', 'a visitor reads the words without the contact');
SELECT public.t_assert(public.t_text('no', 2) !~ '702' AND length(public.t_text('no', 2)) = 400, 'a number cut by the limit does not show its start');
SELECT public.t_assert(public.t_text('no', 3) = repeat('y', 400) AND public.t_text('yes', 3) = repeat('y', 400), 'ordinary text is as long as before');
SELECT public.t_assert(public.t_text('yes', 1) ~ '702-555-0134 or ann@example.com', 'a tied caller reads it as landed');
SELECT public.t_assert((SELECT prosecdef AND provolatile = 's' FROM pg_proc WHERE oid = 'public.get_field_provenance(uuid,text)'::regprocedure), 'the reader keeps its own settings');
-- A reader that has changed is not patched blindly.
CREATE OR REPLACE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER AS $$ SELECT '[]'::jsonb $$;
\set patch `cat supabase/migrations/20261230033500_provenance_excerpt_without_contact.sql`
\set ON_ERROR_STOP off
:patch
\set ON_ERROR_STOP on
SELECT public.t_assert(:'LAST_ERROR_MESSAGE' ~ 'the quoted text is not where', 'it refuses a reader it does not know');
