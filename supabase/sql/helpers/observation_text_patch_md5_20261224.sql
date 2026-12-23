-- Sets the psql variables migration_here and undo_here: 20261224010000 and its undo, with the stand-ins' md5s in place of the live
-- functions' md5s. The pairs are read from the migration's own list, so the test applies the file's own replacements.
-- Needs observation_text_readers_fixture_20261224.sql. Run from the repository root.
\set migration `cat supabase/migrations/20261224010000_observation_text_reads_by_id.sql`
\set undo `cat supabase/sql/revert_20261224010000_observation_text_reads_by_id.sql`
CREATE TABLE public.t_md5 (fn text, was text, becomes text, here_was text, here_becomes text);
CREATE FUNCTION public.t_pairs(p_migration text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; body text; i int;
BEGIN
  FOR r IN EXECUTE 'SELECT * FROM (VALUES' || split_part(split_part(p_migration, 'FOR r IN SELECT * FROM (VALUES', 2), 'LOOP', 1) LOOP
    SELECT prosrc INTO STRICT body FROM pg_proc WHERE oid = r.fn::regprocedure;
    INSERT INTO public.t_md5 VALUES (r.fn, r.was, r.becomes, md5(body), NULL);
    FOR i IN 1 .. array_length(r.old_text, 1) LOOP
      ASSERT position(r.old_text[i] IN body) > 0, r.fn || ': the fixture lacks replaced line ' || i;
      body := replace(body, r.old_text[i], r.new_text[i]);
    END LOOP;
    UPDATE public.t_md5 SET here_becomes = md5(body) WHERE fn = r.fn;
  END LOOP;
  ASSERT (SELECT count(*) FROM public.t_md5) = 10, 'ten functions';
END $$;
SELECT public.t_pairs(:'migration');
CREATE FUNCTION public.t_here(p text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r record; BEGIN
  FOR r IN SELECT * FROM public.t_md5 LOOP
    ASSERT position(r.was IN p) > 0 AND position(r.becomes IN p) > 0, r.fn || ': the file names both live md5s';
    p := replace(replace(p, r.was, r.here_was), r.becomes, r.here_becomes);
  END LOOP;
  RETURN p;
END $$;
SELECT public.t_here(:'migration') AS migration_here, public.t_here(:'undo') AS undo_here \gset
