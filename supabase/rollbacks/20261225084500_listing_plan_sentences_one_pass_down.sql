-- Undo 20261225084500_listing_plan_sentences_one_pass.sql: put back the character-by-character body, byte for byte.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $guard$
BEGIN
  IF (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.listing_plan_sentences(text)'::regprocedure)
      NOT IN ('ff7770aa46633deb9d205bd9b73872c3', 'd9b596e8d77d3559151811d48ddac3b9') THEN
    RAISE EXCEPTION 'listing_plan_sentences(text) is not the body this change was written against';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.listing_plan_sentences(p_text text)
RETURNS TABLE(ord integer, quote text, start_cp integer, end_cp integer) LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE len integer := char_length(COALESCE(p_text, '')); s integer := 1; p integer; k integer; e integer; n integer := 0; ch text;
BEGIN
  WHILE s <= len LOOP
    p := s + 1; e := NULL;
    WHILE e IS NULL LOOP
      IF p > len THEN e := len + 1; EXIT; END IF;
      ch := substr(p_text, p, 1);
      IF ch IN ('.', '!', '?') THEN
        k := p;
        WHILE k <= len AND substr(p_text, k, 1) IN ('.', '!', '?') LOOP k := k + 1; END LOOP;
        IF k > len OR substr(p_text, k, 1) ~ '\s' THEN e := k; EXIT; END IF;
      ELSIF ch = E'\n' THEN e := p + 1; EXIT;
      END IF;
      p := p + 1;
    END LOOP;
    n := n + 1;
    ord := n; quote := substr(p_text, s, e - s); start_cp := s - 1; end_cp := e - 1;
    RETURN NEXT;
    s := e;
  END LOOP;
END $$;
COMMIT;
