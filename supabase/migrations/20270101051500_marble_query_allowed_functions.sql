-- marble_query runs one select as the person who asks, under row security. It now names the functions such a select may call:
-- counting, arithmetic, text, dates and json. Any other call, a comment, a quoted name or a backslash is refused before
-- anything runs, so a query can only read what the person's own rows and the public tables give. It reads the public schema
-- and information_schema only.
--
-- Changes: function public.marble_query(text), same signature, grants and answer. No table is touched.
SET statement_timeout = '30s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.marble_query(p_sql text)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE v jsonb; bare text; bad text; me text := current_setting('request.jwt.claims', true);
  allowed constant text[] := ARRAY[
    -- words that stand before a bracket without being a call
    'select','from','where','and','or','not','in','any','all','some','exists','as','on','using','join','lateral','when','then','else','case','by','having',
    'with','values','over','filter','within','group','distinct','union','intersect','except','between','like','ilike','is','materialized','partition','order','limit','offset','array','row',
    -- types with a length
    'numeric','decimal','varchar','char','character','varying','timestamp','timestamptz','time','interval',
    -- counting and ranking
    'count','sum','avg','min','max','stddev','stddev_samp','variance','corr','percentile_cont','percentile_disc','mode','bool_and','bool_or','every',
    'array_agg','string_agg','json_agg','jsonb_agg','json_object_agg','jsonb_object_agg','row_number','rank','dense_rank','ntile','lag','lead','first_value','last_value','percent_rank','cume_dist','width_bucket',
    -- arithmetic
    'abs','round','ceil','ceiling','floor','trunc','power','sqrt','ln','log','exp','mod','sign','greatest','least','coalesce','nullif','cast',
    -- text
    'lower','upper','initcap','length','char_length','trim','btrim','ltrim','rtrim','left','right','substring','substr','position','strpos','replace','regexp_replace','regexp_match','regexp_matches',
    'split_part','concat','concat_ws','starts_with','to_char','to_number','similarity',
    -- dates
    'now','date','date_trunc','date_part','extract','age','to_date','to_timestamp','make_date','make_interval',
    -- arrays and json
    'unnest','array_length','cardinality','array_position','array_to_string','string_to_array','jsonb_array_elements','jsonb_array_elements_text','jsonb_array_length','jsonb_object_keys',
    'jsonb_each','jsonb_each_text','jsonb_typeof','jsonb_extract_path_text','jsonb_build_object','jsonb_build_array','json_build_object','to_jsonb','to_json','generate_series'];
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in first' USING errcode = '28000'; END IF;
  IF length(p_sql) > 6000 OR p_sql !~* '^\s*(select|with)\M' OR position(';' IN p_sql) > 0 THEN
    RAISE EXCEPTION 'one select, no semicolon, under 6000 characters' USING errcode = '22023';
  END IF;
  -- what could hide a name from the check below
  IF p_sql ~ '--|/\*|"|\\' THEN
    RAISE EXCEPTION 'no comments, double quotes or backslashes' USING errcode = '22023';
  END IF;
  bare := regexp_replace(p_sql, '''([^'']|'''')*''', ' ', 'g');
  IF bare ~ '[''$]' OR bare ~ '[^\x01-\x7f]' THEN
    RAISE EXCEPTION 'only plain names and closed strings' USING errcode = '22023';
  END IF;
  SELECT string_agg(DISTINCT m[1], ', ') INTO bad FROM regexp_matches(lower(bare), '([a-z_][a-z0-9_]*(?:\s*\.\s*[a-z_][a-z0-9_]*)*)\s*\(', 'g') m WHERE m[1] <> ALL (allowed);
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'not a function this can call: %', bad USING errcode = '42501'; END IF;
  -- the public schema and information_schema, nothing of the database's own
  IF lower(bare) ~ '\m(pg_[a-z_]+|net|extensions|storage|realtime|supabase_functions|supabase_migrations|vault|auth|cron|private|graphql|graphql_public|pgsodium|pgmq|viewer_text)\s*\.' OR lower(bare) ~ '\mpg_[a-z_]+' THEN
    RAISE EXCEPTION 'only tables of the public schema' USING errcode = '42501';
  END IF;
  PERFORM set_config('transaction_read_only', 'on', true);
  EXECUTE 'SELECT coalesce(jsonb_agg(to_jsonb(r)), ''[]''::jsonb) FROM (SELECT * FROM (' || p_sql || E'\n) q LIMIT 50) r' INTO v;
  IF current_setting('request.jwt.claims', true) IS DISTINCT FROM me THEN RAISE EXCEPTION 'the person changed while it ran' USING errcode = '42501'; END IF;
  RETURN v;
END $function$;

REVOKE ALL ON FUNCTION public.marble_query(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.marble_query(text) TO authenticated;
