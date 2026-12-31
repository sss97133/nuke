-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_pcarmarket_currency_rule_citation -f this-file.sql (scripts/ci/run-db-contracts.sh)
-- Contract for 20261230235950: only the pcarmarket row is re-cited, its currency stays, applying twice changes nothing more,
-- and undo gives back the earlier row word for word.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.event_currency_rules') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
CREATE TABLE public.event_currency_rules (
  id bigint PRIMARY KEY, source_platform text NOT NULL, venue_pattern text NOT NULL, currency_code text NOT NULL CHECK (currency_code ~ '^[A-Z]{3}$'),
  scope_note text, source_url text NOT NULL CHECK (length(btrim(source_url)) > 0), source_quote text, cited_on date, created_at timestamptz DEFAULT now(),
  match_on text NOT NULL CHECK (match_on IN ('venue', 'source_url')), source_kind text CHECK (source_kind IN ('primary', 'registry', 'secondary')),
  UNIQUE (source_platform, match_on, venue_pattern));
INSERT INTO public.event_currency_rules (id, source_platform, venue_pattern, currency_code, scope_note, source_url, source_quote, cited_on, match_on) VALUES
  (5, 'pcarmarket', '.*', 'USD', 'PCARMARKET online platform; all bids and fees in US dollars regardless of seller location',
   'https://www.pcarmarket.com/buyer-agreement', '5% of the winning bid, $500 minimum, $7,500 maximum', '2026-10-24', 'venue'),
  (6, 'another-house', '.*', 'EUR', 'n', 'https://www.pcarmarket.com/buyer-agreement', 'q', '2026-10-24', 'venue');
CREATE TABLE public.before AS SELECT * FROM public.event_currency_rules;
\ir ../migrations/20261230235950_pcarmarket_currency_rule_citation.sql
CREATE TABLE public.once AS SELECT * FROM public.event_currency_rules;
\ir ../migrations/20261230235950_pcarmarket_currency_rule_citation.sql
DO $$ BEGIN
  IF EXISTS (SELECT * FROM public.once EXCEPT SELECT * FROM public.event_currency_rules) THEN RAISE EXCEPTION 'a second apply changed a row'; END IF;
  IF NOT EXISTS (SELECT FROM public.event_currency_rules WHERE id = 5 AND currency_code = 'USD' AND source_kind = 'primary' AND source_quote ~ 'currency:"USD"') THEN
    RAISE EXCEPTION 'the row must cite the stated currency'; END IF;
  IF (SELECT b FROM public.before b WHERE id = 6) IS DISTINCT FROM (SELECT b FROM public.event_currency_rules b WHERE id = 6)::text::public.before THEN
    RAISE EXCEPTION 'another house''s row changed'; END IF;
END $$;
\ir ../rollbacks/20261230235950_pcarmarket_currency_rule_citation_down.sql
DO $$ BEGIN
  IF EXISTS (SELECT * FROM public.before EXCEPT SELECT * FROM public.event_currency_rules) THEN RAISE EXCEPTION 'undo did not restore the rows'; END IF;
END $$;
SELECT 'pcarmarket_currency_rule_citation contract passed' AS result;
