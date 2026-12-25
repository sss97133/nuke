-- Disposable PG17 only. Synthetic text. Proves 20261225084500_listing_plan_sentences_one_pass.sql returns the same rows as the body it replaces, on every short
-- string over the characters that matter and on long text, keeps the function's settings, is fast on long text, and that
-- the undo file restores the old body byte for byte.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regprocedure('public.listing_plan_sentences(text)') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable PG17 database required';
  END IF;
END $$;
CREATE FUNCTION public.t_assert(v boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; RAISE NOTICE 'PASS: %', label; END $$;
CREATE FUNCTION public.listing_plan_sentences(p_text text)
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
REVOKE ALL ON FUNCTION public.listing_plan_sentences(text) FROM PUBLIC;
-- the body being replaced, kept here to compare against
CREATE FUNCTION public.t_sentences_before(p_text text)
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
CREATE TABLE public.t_settings AS SELECT to_jsonb(p) - 'prosrc' - 'xmin' AS s FROM pg_proc p
  WHERE p.oid = 'public.listing_plan_sentences(text)'::regprocedure;

\ir ../migrations/20261225084500_listing_plan_sentences_one_pass.sql

SELECT t_assert((SELECT md5(prosrc) = 'ff7770aa46633deb9d205bd9b73872c3' FROM pg_proc WHERE oid = 'public.listing_plan_sentences(text)'::regprocedure),
  'the new body is installed');
SELECT t_assert((SELECT to_jsonb(p) - 'prosrc' - 'xmin' = (SELECT s FROM t_settings) FROM pg_proc p
  WHERE p.oid = 'public.listing_plan_sentences(text)'::regprocedure), 'signature, volatility, search_path, owner and grants are unchanged');

CREATE FUNCTION public.t_rows(before boolean, x text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE out jsonb := '[]'; r record;
BEGIN  -- in the order the function returns them, as listing_work_plan_read reads them
  IF before THEN FOR r IN SELECT * FROM t_sentences_before(x) LOOP out := out || jsonb_build_array(to_jsonb(r)); END LOOP;
  ELSE FOR r IN SELECT * FROM listing_plan_sentences(x) LOOP out := out || jsonb_build_array(to_jsonb(r)); END LOOP; END IF;
  RETURN out;
END $$;

-- every string of length 0 to 5 over ten characters: 111,111 strings
CREATE TABLE public.t_short AS WITH RECURSIVE s(x, n) AS (SELECT ''::text, 0 UNION ALL
  SELECT s.x || c, s.n + 1 FROM s, unnest(ARRAY['.', '!', '?', ' ', E'\n', E'\r', E'\t', 'a', U&'\00E9', U&'\00A0']) c WHERE s.n < 5) SELECT x FROM s;
SELECT t_assert((SELECT count(*) = 111111 AND count(*) FILTER (WHERE t_rows(true, x) IS DISTINCT FROM t_rows(false, x)) = 0 FROM t_short),
  'every string up to five characters splits the same');
SELECT t_assert(t_rows(false, NULL) = '[]' AND t_rows(true, NULL) = '[]' AND t_rows(false, '') = '[]', 'no text gives no rows');

-- 300 longer texts of 51 to 350 random pieces
SELECT setseed(0.42);
CREATE TABLE public.t_long AS SELECT g, (SELECT string_agg((ARRAY['.', '!', '?', ' ', ' ', E'\n', E'\r\n', '4.5L', 'brakes', U&'\00E9t\00E9', U&'\00A0', '...', 'a', ', ', U&'\2028', U&'\+01F697'])[1 + floor(random() * 16)::int], '')
  FROM generate_series(1, 50 + g)) AS x FROM generate_series(1, 300) g;
SELECT t_assert((SELECT count(DISTINCT x) = 300 AND count(*) FILTER (WHERE t_rows(true, x) IS DISTINCT FROM t_rows(false, x)) = 0 FROM t_long),
  '300 longer mixed texts split the same');

-- the longest description the readers accept is 32,000 bytes; these shapes are 50,000 characters
SET statement_timeout = '3s';
SELECT t_assert((SELECT count(*) = 1 AND min(end_cp) = 50000 FROM listing_plan_sentences(repeat('.', 50000))), '50,000 dots: one sentence, under 3 s');
SELECT t_assert((SELECT count(*) = 1 AND min(end_cp) = 50000 FROM listing_plan_sentences(repeat('a', 50000))), '50,000 letters: one sentence, under 3 s');
SELECT t_assert((SELECT count(*) = 25000 AND max(end_cp) = 50000 FROM listing_plan_sentences(repeat(E'\n', 50000))), '50,000 newlines under 3 s');
SELECT t_assert((SELECT count(*) = 1 AND max(end_cp) = 50000 FROM listing_plan_sentences(repeat('.a', 25000))), '25,000 dots inside words under 3 s');
RESET statement_timeout;

\ir ../migrations/20261225084500_listing_plan_sentences_one_pass.sql
SELECT t_assert(true, 'running the migration twice is harmless');
\ir ../rollbacks/20261225084500_listing_plan_sentences_one_pass_down.sql
SELECT t_assert((SELECT md5(prosrc) = 'd9b596e8d77d3559151811d48ddac3b9' FROM pg_proc WHERE oid = 'public.listing_plan_sentences(text)'::regprocedure)
  AND (SELECT to_jsonb(p) - 'prosrc' - 'xmin' = (SELECT s FROM t_settings) FROM pg_proc p WHERE p.oid = 'public.listing_plan_sentences(text)'::regprocedure),
  'the undo file restores the old body byte for byte, with its settings');
