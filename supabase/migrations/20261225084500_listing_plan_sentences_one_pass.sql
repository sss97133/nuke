-- listing_plan_sentences(text): split a listing description into sentences in one pass instead of one character at a time.
--
-- Why: the old loop called substr(p_text, p, 1) for every character, and each call walks the text from its start, so the
-- cost grows with the square of the length. listing_work_plan_read runs the splitter once itself and once more for every
-- pattern match in listing_plan_text_values. A public car with a 13,221-character description hit the statement timeout
-- inside this loop.
--
-- Same rows. A sentence is any first character, then everything up to and including a run of . ! ? that is followed by
-- whitespace or the end of the text, or up to and including a newline. No text gives no rows. In the pattern, a run
-- followed by anything else is taken as part of the sentence, and a regular expression match is the longest one, so the
-- closing run is always the one followed by whitespace or the end.
--
-- Unchanged: signature, volatility, search_path, grants and every caller (listing_work_plan_read,
-- listing_plan_text_values, post_work_request, publish_work_order).
-- Contract: supabase/sql/test_listing_plan_sentences_one_pass.sql
-- Undo: supabase/rollbacks/20261225084500_listing_plan_sentences_one_pass_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $guard$
BEGIN
  IF (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.listing_plan_sentences(text)'::regprocedure)
      NOT IN ('d9b596e8d77d3559151811d48ddac3b9', 'ff7770aa46633deb9d205bd9b73872c3') THEN
    RAISE EXCEPTION 'listing_plan_sentences(text) is not the body this change was written against';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.listing_plan_sentences(p_text text)
RETURNS TABLE(ord integer, quote text, start_cp integer, end_cp integer) LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
  RETURN QUERY
  SELECT z.n::integer, z.piece, (z.upto - char_length(z.piece))::integer, z.upto::integer
  FROM (SELECT m.n, m.a[1] AS piece, sum(char_length(m.a[1])) OVER (ORDER BY m.n) AS upto
    FROM regexp_matches(p_text, '.(?:[^.!?\n]|[.!?]+[^.!?\s])*(?:[.!?]+|\n)?', 'g') WITH ORDINALITY m(a, n)) z
  ORDER BY z.n;
END $$;
COMMIT;
