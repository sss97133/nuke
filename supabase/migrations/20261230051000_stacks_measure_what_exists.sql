-- Stack registry: three questions read what already exists instead of waiting for it, and two say what they still lack.
--
-- Defect 1: three building blocks were registered 2026-10-07 and never declared, so every night S13, S18 and S23 read as missing what the
-- ledger holds. Read live 2026-12-30:
--   market index series beyond BaT live bids  family_price_index: 59 model families by month or quarter, from sales at every venue, refitted
--                                             nightly (56 on 2026-12-29). market_index_values, which the block's note names, is not it: only
--                                             its BaT live-bid index is alive, and its ten others stopped in February 2026
--   outcome clocks                            monitored_lot_resolutions.first_resolved_at: when each watched lot's result was first known,
--                                             3,736 lots since 2026-12-02. BaT only: 1,816 of the 2,044 lots that closed there 2026-12-15 to
--                                             2026-12-28 have one, and none of the 262 at Cars & Bids
--   non-BaT intake                            66,395 listings from 34 sources other than BaT in seven days, 476 from BaT (market_source_hours).
--                                             The clock read here is listing_snapshots: Facebook Marketplace, one row of 174,651 excepted,
--                                             and it places each listing, which S13 needs
-- "dense dated sales" stays open. The sales are dated, but nobody has stated how many a cohort needs; its row now says so (20261230050000).
-- Defect 2: S18 asks about macro conditions (its path and external_dimensions name them) and S38 about outside events, and neither registered
-- them. The sale rule alone would have completed S38, and with it S18, without a single event or interest rate on file.
-- Fix: a new version of S13, S18, S23 and S38. Every need is carried or re-aimed, one for one; S18 also waits on the macro series S51 waits
-- on, and S38 on the events themselves. The re-aimed needs are measured, not declared: a declared table reads as met for good, while a clock
-- goes back to open when its writer stops. This moves the reading, not the data. Earlier versions stay.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Append-only, so no rollback file. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.stack_substrates (substrate, note, source, registered_by, nearest_lacks, nearest_checked_on) VALUES
  ('dated outside events',
   'Events outside the market with the day each became public: a film, a death, a recall, a rule, a maker''s announcement. Keyed to the makes or models they touch.',
   'S38''s own question. Registered with its version 2, 2026-12-30.', 'claude-code (Opus 5.6), for the owner', 'Nothing close.', '2026-12-30')
ON CONFLICT (substrate) DO NOTHING;

CREATE TEMP TABLE revised (stack_id text, was integer, now integer) ON COMMIT DROP;
INSERT INTO revised VALUES ('S13', 1, 2), ('S18', 1, 2), ('S23', 1, 2), ('S38', 1, 2);
CREATE TEMP TABLE moved (object text, new_object text, fresh_within interval, note text) ON COMMIT DROP;
INSERT INTO moved VALUES
  ('market index series beyond BaT live bids', 'family_price_index.fitted_at', '4 days', 'a price index per model family over sales at every venue, refitted nightly'),
  ('outcome clocks', 'monitored_lot_resolutions.first_resolved_at', '2 days', 'when each watched lot''s result became known; BaT lots only so far'),
  ('non-BaT intake', 'listing_snapshots.captured_at', '2 days', 'listings arriving from somewhere other than BaT, each with a place');
CREATE TEMP TABLE added (stack_id text, layer text, object text, note text) ON COMMIT DROP;
INSERT INTO added VALUES
  ('S18', 'dimension', 'macro series', 'interest rates and the other macro covariates its path names'),
  ('S38', 'dimension', 'dated outside events', 'the events the question asks about');

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, r.now, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261230051000: '
         || concat_ws('; ',
              (SELECT 'reads ' || string_agg(m.new_object || ' in place of ' || m.object, ', ') FROM public.stack_needs n JOIN moved m USING (object)
                WHERE n.stack_id = s.stack_id AND n.version = r.was),
              (SELECT 'registers what the question names: ' || a.object FROM added a WHERE a.stack_id = s.stack_id))
         || '. Version ' || r.was || ' source: ' || s.source,
       r.was, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s
  JOIN revised r ON r.stack_id = s.stack_id AND r.was = s.version
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
SELECT n.stack_id, r.now, n.layer, CASE WHEN m.object IS NULL THEN n.kind ELSE 'intake' END, coalesce(m.new_object, n.object), n.denominator,
       coalesce(m.fresh_within, n.fresh_within), coalesce(m.note, n.note)
  FROM public.stack_needs n
  JOIN revised r ON r.stack_id = n.stack_id AND r.was = n.version
  LEFT JOIN moved m ON n.kind = 'abstract' AND m.object = n.object
UNION ALL
SELECT a.stack_id, r.now, a.layer, 'abstract', a.object, NULL, NULL, a.note
  FROM added a JOIN revised r USING (stack_id)
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;

DO $check$
BEGIN
  IF EXISTS (
    SELECT 1 FROM revised r
     WHERE (SELECT count(*) FROM public.stack_needs n WHERE n.stack_id = r.stack_id AND n.version = r.now)
        <> (SELECT count(*) FROM public.stack_needs n WHERE n.stack_id = r.stack_id AND n.version = r.was)
         + (SELECT count(*) FROM added a WHERE a.stack_id = r.stack_id)) THEN
    RAISE EXCEPTION 'a new version does not carry one need for each need of the version it replaces, plus what was added';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.stack_needs n
      JOIN (SELECT DISTINCT ON (stack_id) stack_id, version FROM public.stacks ORDER BY stack_id, version DESC) c USING (stack_id, version)
      JOIN moved m ON m.object = n.object) THEN
    RAISE EXCEPTION 'a current question still waits on a building block that is measured directly';
  END IF;
END $check$;
COMMIT;
