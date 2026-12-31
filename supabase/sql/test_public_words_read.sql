-- Contract for 20261231013500_public_words_read.sql: the words of rows as a visitor reads them, a list in one call, for the API functions.
--   scripts/ci/run-db-contracts.sh test_public_words_read.sql
-- The cars, rows and roles are those of the label contract: car 51 and row 381 are a page's, row 383 a person sent, car 52 has an account on it.
\ir test_contact_label_reaches_page_text.sql
\ir ../migrations/20261231013500_public_words_read.sql
SET client_min_messages = notice;
CREATE TEMP TABLE items AS SELECT jsonb_build_array(
  jsonb_build_object('words', 'Call 702-555-0101 or p01@example.com', 'relation', 'vehicles', 'id', pg_temp.car(51)),
  jsonb_build_object('words', jsonb_build_object('a', 'Call 702-555-0102 or p02@example.com', 'miles', 41000), 'relation', 'vehicle_observations', 'id', pg_temp.row_id(381)),
  jsonb_build_object('words', 'Call 702-555-0103', 'relation', 'vehicle_observations', 'id', pg_temp.row_id(383)),
  jsonb_build_object('words', 'Call 702-555-0104', 'relation', 'vehicles', 'id', pg_temp.car(52)),
  jsonb_build_object('words', 'Call 702-555-0105', 'relation', 'vehicle_observations'),
  jsonb_build_object('words', 'Call 702-555-0106', 'relation', 'vehicle_observations', 'id', 'none'),
  jsonb_build_object('words', 'Call 702-555-0107'),
  jsonb_build_object('words', NULL, 'relation', 'vehicles', 'id', pg_temp.car(51)),
  jsonb_build_object('relation', 'vehicles', 'id', pg_temp.car(51)),
  jsonb_build_object('words', 'A clean car', 'relation', 'vehicles', 'id', pg_temp.car(51))) AS list;
GRANT SELECT ON items TO anon, authenticated, service_role;
CREATE FUNCTION pg_temp.said() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(coalesce(nullif(pg_temp.contacts(w.v::text), ''), CASE jsonb_typeof(w.v) WHEN 'null' THEN 'null' ELSE '-' END), ' | ' ORDER BY w.n)
    FROM jsonb_array_elements(pg_temp.as_role('service_role', NULL, 'SELECT public.public_words_read((SELECT list FROM items))')::jsonb) WITH ORDINALITY w (v, n) $$;

SELECT pg_temp.is('phones shown: a page''s words open, a person''s, an account''s and a row it cannot name stay masked, in the order they came', pg_temp.said(), 't01 | t02 | - | - | - | - | - | null | null | -');
UPDATE public.observation_properties SET visibility = 'shown' WHERE property_key LIKE 'contact%';
SELECT pg_temp.is('both shown', pg_temp.said(), 'e01 t01 | e02 t02 | - | - | - | - | - | null | null | -');
UPDATE public.observation_properties SET visibility = 'masked' WHERE property_key LIKE 'contact%';
SELECT pg_temp.is('masked: what the mask alone made of the same list', pg_temp.as_role('service_role', NULL, 'SELECT public.public_words_read((SELECT list FROM items))')::jsonb::text,
  (SELECT public.jsonb_redact_contact(jsonb_agg(coalesce(i -> 'words', 'null') ORDER BY n))::text FROM items, jsonb_array_elements(list) WITH ORDINALITY x (i, n)));
SELECT pg_temp.is('an empty list is an empty list', pg_temp.as_role('service_role', NULL, 'SELECT public.public_words_read(''[]'')'), '[]');
SELECT pg_temp.is(who || ' may not call it', pg_temp.as_role(who, NULL, 'SELECT public.public_words_read(''[]'')'), '42501') FROM (VALUES ('anon'), ('authenticated')) x (who);

\ir ../migrations/20261231013500_public_words_read.sql
\ir ../rollbacks/20261231013500_public_words_read_down.sql
SELECT pg_temp.is('undone: it is gone', to_regprocedure('public.public_words_read(jsonb)')::text, NULL);
\ir ../rollbacks/20261231013500_public_words_read_down.sql
SELECT 'public words read contract passed' AS result;
