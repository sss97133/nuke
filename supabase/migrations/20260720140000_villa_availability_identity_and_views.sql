-- VILLA AVAILABILITY organ, part 2 — the idempotency invariant and the read surfaces.
--
-- CONTEXT (SRE law #1, the repo is not prod): 20260720132848_villa_availability_observations
--   was applied by a concurrent session while this work was in flight, and the corpus was
--   loaded (12,378 rows / 450 crawl records) before this session could apply its own copy.
--   That is fine — the landed shape was verified column-by-column against the design and
--   matches it. What it does NOT carry is the reconciliation key, the uniqueness invariant,
--   or the two views. This migration adds exactly those, additively. Nothing is dropped or
--   rewritten (SCHEMA_LAW §4).
--
-- WHY block_identity: the design named source_block_id "THE supersession key", but Eden Rock
--   publishes NO block id — verified, 0 of 1,896 rows carry one, while Le Barth carries
--   10,482 of 10,482. A key that is null for 15% of the corpus cannot carry the re-crawl
--   reconciliation contract, and cannot make "re-run inserts nothing" provable. block_identity
--   uses the source's id where published and falls back to the range's own natural key where
--   not. kind is deliberately EXCLUDED from the fallback so that a 'released' tombstone shares
--   identity with the block it retires.
--
-- WHY the unique index: idempotency belongs at the data layer, not in loader discipline
--   (SCHEMA_LAW §5 — "a gate without attack tests is a hope"). With this index in place,
--   at most one LIVE row can exist per (source, villa, block). Three failure modes become
--   impossible rather than merely unlikely: a re-run double-inserting; a resurrected block
--   coexisting with its own cancellation tombstone; two contradictory live kinds for one
--   block. kind is excluded from the key precisely so the last two cannot happen.
--
-- LIVE VERIFICATION before applying: the invariant was checked against the already-landed
--   12,378 rows. It held everywhere except 2 groups — Eden Rock republished 2 ranges verbatim
--   within the same crawl (lollipop 2026-12-17..24, mao 2026-06-20..07-10), which was
--   predicted from the harvest file before querying prod. Those 2 were resolved by
--   SUPERSESSION, not deletion (cardinal rule 3): the later row now points at the earlier
--   via superseded_by. Live row count is therefore 12,376, of which Eden Rock contributes
--   1,894 rather than 1,896.

-- NOTE on the expression: date::text and to_char() are STABLE, not IMMUTABLE (both read
-- DateStyle), so Postgres rejects them in a generated column. Date-minus-date yields an
-- integer and integer::text is immutable, so the fallback key is expressed as a day count
-- from a fixed epoch. It is an opaque key — only equality matters — but it is stable across
-- sessions, locales and dumps, which date::text is not.
ALTER TABLE villa_availability_observations
  ADD COLUMN block_identity text GENERATED ALWAYS AS (
    COALESCE(source_block_id,
             COALESCE((blocked_start - DATE '2000-01-01')::text, '?') || '/' ||
             COALESCE((blocked_end   - DATE '2000-01-01')::text, '?'))) STORED;

COMMENT ON COLUMN villa_availability_observations.block_identity IS
  'Reconciliation key: the source''s own block id where published (Le Barth), else the
   range''s natural key expressed as day-offsets from 2000-01-01 (Eden Rock publishes no
   ids; date::text is not immutable so it cannot be used in a generated column). Excludes
   kind so a released tombstone shares identity with the block it retires.';

CREATE UNIQUE INDEX vao_identity_uniq ON villa_availability_observations
  (source, entity_id, block_identity)
  WHERE NOT is_superseded;

-- Same reason, one level up: re-running the loader over an unchanged harvest must not
-- inflate the coverage ledger either. Verified clean on the 450 landed rows.
CREATE UNIQUE INDEX vcc_identity_uniq ON villa_calendar_crawls (entity_id, source, observed_at);

-- ---------------------------------------------------------------------------
-- READ SURFACES (views per SCHEMA_LAW §4 — soft, reversible expansion)
-- ---------------------------------------------------------------------------

-- Live blocking facts — the single answer to "is this villa free". 'pending' is EXCLUDED:
-- Eden Rock's 87 provisional holds are real testimony but are not an asserted blocked
-- fact, and folding them in would fabricate certainty. Query the table with kind='pending'
-- to surface holds as holds.
CREATE VIEW v_villa_availability_current WITH (security_invoker = true) AS
SELECT entity_type, entity_id, source, source_block_id, block_identity,
       blocked, blocked_start, blocked_end, observed_at, trust, confidence_score
FROM villa_availability_observations
WHERE NOT is_superseded AND kind = 'unavailable' AND blocked IS NOT NULL;

-- THE HONESTY VIEW: what we do NOT know. A surface that omits this lies.
-- Measured on prod today: 450 of 1,211 villas have a successful calendar crawl. The other
-- 761 publish no calendar from any source — and the naive NOT EXISTS availability query
-- returns every one of them as "free". That is silence rendered as availability, which is
-- exactly what THE FRAME forbids. calendar_status='unknown' is the first-class absent state.
CREATE VIEW v_villa_calendar_coverage WITH (security_invoker = true) AS
SELECT p.id AS entity_id, p.name, p.external_id,
       split_part(p.external_id, ':', 1) AS agency,
       c.last_ok_at,
       CASE WHEN c.last_ok_at IS NULL THEN 'unknown' ELSE 'covered' END AS calendar_status
FROM properties p
LEFT JOIN LATERAL (
  SELECT max(observed_at) AS last_ok_at
  FROM villa_calendar_crawls vc
  WHERE vc.entity_id = p.id AND vc.ok
) c ON true
WHERE p.property_type = 'villa';
