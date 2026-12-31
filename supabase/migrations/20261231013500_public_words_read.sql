-- The API functions read a public car's words through the contact label too.
--
-- WHY. 20261231002500 made every reader in the database follow the label on a contact type (observation_properties.visibility). The API functions read rows with
--   the service key, because the row policy hides a whole row where a caller may have the rest of it, and masked the words themselves: every contact, whatever the
--   label said. The rule is in viewer_text, which the API does not expose.
-- WHAT. public.public_words_read(items): the words of each row as a visitor reads them, a list in one call. The service role only: the function in front has
--   already settled whether the caller may see the car, and whether they are tied to it.
-- NOT HERE. No table, policy or stored word changes. Undo: supabase/rollbacks/20261231013500_public_words_read_down.sql.
--   Contract: supabase/sql/test_public_words_read.sql.
SET statement_timeout = '30s';
SET lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regprocedure('viewer_text.public_words(jsonb,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'public_words_read: 20261231002500 must be live first';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.public_words_read(p_items jsonb) RETURNS jsonb
LANGUAGE sql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
  -- One answer for every item, in the order they came. An item without a row it can name keeps its contacts masked.
  SELECT coalesce(jsonb_agg(viewer_text.public_words(jsonb_build_object('w', i.item -> 'words'), i.item ->> 'relation',
                                                     CASE WHEN pg_input_is_valid(i.item ->> 'id', 'uuid') THEN (i.item ->> 'id')::uuid END) -> 'w' ORDER BY i.n), '[]'::jsonb)
    FROM jsonb_array_elements(p_items) WITH ORDINALITY i (item, n);
$f$;
COMMENT ON FUNCTION public.public_words_read(jsonb) IS
  'The words of rows as a signed-out visitor reads them. p_items: a list of {words (text or captured JSON), relation, id}, the row each stands in. Returns a list of the same length and order: a public page''s words follow the label of each contact type (viewer_text.public_words), any other row''s contacts are masked. service_role: the API functions call it for a caller who is not tied to the car.';
REVOKE ALL ON FUNCTION public.public_words_read(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.public_words_read(jsonb) TO service_role;

NOTIFY pgrst, 'reload schema';
RESET lock_timeout;
RESET statement_timeout;
