-- Fixture for disposable PG17 contracts: public.vehicle_canonical exactly as production defines it on 2026-12-24
-- (pg_get_viewdef read-only; md5 67717086c75029049ffd87680d0b9fdc): the 2026-12-23 fixture with the two lines
-- 20261223230500_listing_text_readers_redact_contact.sql changed. text_for_viewer is a stand-in that returns the text.
-- Include after helpers/vehicle_canonical_live_20261223.sql.
CREATE FUNCTION public.text_for_viewer(o public.vehicle_observations) RETURNS text LANGUAGE sql STABLE AS $$ SELECT o.content_text $$;
DO $$ DECLARE d text := pg_get_viewdef('public.vehicle_canonical'::regclass); BEGIN
  d := replace(d, '            o.content_text,', '            o.o_row,');
  d := replace(d, '    w.content_text,', '    public.text_for_viewer(w.o_row) AS content_text,');
  EXECUTE 'CREATE OR REPLACE VIEW public.vehicle_canonical AS ' || d;
  IF md5(pg_get_viewdef('public.vehicle_canonical'::regclass)) <> '67717086c75029049ffd87680d0b9fdc' THEN
    RAISE EXCEPTION 'fixture does not print as production'; END IF;
END $$;
