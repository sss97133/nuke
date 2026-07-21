-- WHY: Le Barth publishes 10,482 blocked ranges over 180 villas; Eden Rock 1,896 more,
--   currently trapped in properties.metadata.availability_observations JSONB with NO
--   provenance (verified: all 1,896 entries carry exactly {start,end,kind}).
-- SCHEMA_LAW §1 search performed live on qkgaybvrernstplzjaam: no availability/booking/
--   calendar/blackout organ exists. Candidates read and rejected: concierge_trip_events
--   (demand-side client trip timeline), patient_zero_calendar (day_of_week content
--   schedule), price_observations (distinct fact class; rate is NOT NULL),
--   villa_inventory / v_villa_canonical (views over properties, no calendar).
-- SCHEMA_LAW §2 earned: range-overlap is a window-scan predicate — the same reason
--   price_observations earned its table.
-- SCHEMA_LAW §3: DNA columns verbatim. trust speaks T1/T2/T3 ONLY.
-- SCHEMA_LAW §10: copies the grammar of price_observations, shares no rows with it.
-- RLS: deny-by-default with no policies, mirroring price_observations/properties.
--   Intended reader = service role (edge function concierge-ground / villa dossier).
--
-- CORRECTION vs the design spec: the spec declared villa_availability_observations
--   BEFORE villa_calendar_crawls while FK-referencing it. That ordering cannot execute.
--   The crawl ledger is created first here. No semantic change.
--
-- CORRECTION 2 vs the design spec: the spec's kind vocabulary was ('unavailable',
--   'available','released'). Eden Rock publishes 87 ranges as kind='pending' — a
--   PROVISIONAL hold. Collapsing those into 'unavailable' fabricates certainty;
--   dropping them destroys testimony. 'pending' is added to the vocabulary. It is
--   indexed (it bears on offerability) but EXCLUDED from v_villa_availability_current,
--   which speaks only to facts the source asserts as blocked.
--
-- CORRECTION 3 vs the design spec: the spec named source_block_id as "THE supersession
--   key" but Eden Rock publishes NO block id (verified: all 1,896 entries are bare
--   {start,end,kind}). A key that is null for 15% of the corpus cannot carry the
--   reconciliation contract or make re-runs provably idempotent. Added block_identity —
--   a generated column that uses the source's id where published and falls back to the
--   range's own natural key where not — plus a partial UNIQUE index over it. This moves
--   idempotency from loader discipline to a data-layer invariant (SCHEMA_LAW §5).
--   kind is deliberately EXCLUDED from the fallback so a 'released' tombstone shares
--   identity with the block it retires; kind is excluded from the unique key so two
--   contradictory live kinds for one block cannot coexist.
--
-- EDEN ROCK PROVENANCE RECOVERY: the spec flagged that the 1,896 JSONB entries' real
--   observed_at might be unrecoverable, and said to leave it honestly NULL if so. It IS
--   recoverable. output/villa-turnstile/edenrock/availability.ndjson carries full DNA
--   (source, method, trust, observed_at) per entry, and was verified to be a faithful
--   mirror of the JSONB: identical 1,896 total and identical per-slug counts across all
--   262 slugs (md5 of the sorted slug:count list matched after URL-decoding 3 accented
--   slugs). Nothing is invented. Note the file contains 2 exact duplicate ranges
--   (lollipop 2026-12-17..24, mao 2026-06-20..07-10) which the source republished; these
--   collapse to one row each under vao_identity_uniq, so Eden Rock lands 1,894 rows.

CREATE TABLE villa_calendar_crawls (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entity_type     text NOT NULL DEFAULT 'villa',
  entity_id       uuid NOT NULL REFERENCES properties(id) ON DELETE RESTRICT,
  source          text        NOT NULL,
  method          text        NOT NULL,
  source_url      text,
  observed_at     timestamptz NOT NULL,
  ok              boolean     NOT NULL,
  blocks_seen     integer     NOT NULL DEFAULT 0,
  blocks_landed   integer     NOT NULL DEFAULT 0,
  blocks_released integer     NOT NULL DEFAULT 0,
  error           text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT vcc_ok_error_check CHECK (ok OR error IS NOT NULL)
);
CREATE INDEX vcc_entity_observed ON villa_calendar_crawls (entity_id, observed_at DESC);
-- Same reason as vao_identity_uniq: one row per villa per fetch instant, so re-running
-- the loader over an unchanged harvest cannot inflate the coverage ledger either.
CREATE UNIQUE INDEX vcc_identity_uniq ON villa_calendar_crawls (entity_id, source, observed_at);
ALTER TABLE villa_calendar_crawls ENABLE ROW LEVEL SECURITY;

COMMENT ON TABLE villa_calendar_crawls IS
  'One row per villa per calendar fetch. Makes absence interpretable: a villa with a recent
   ok=true crawl and no live blocks is OPEN; a villa with no successful crawl is UNKNOWN.
   THE FRAME: absent data must surface as absent, never as availability.';

CREATE TABLE villa_availability_observations (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  entity_type       text NOT NULL DEFAULT 'villa',
  entity_id         uuid NOT NULL REFERENCES properties(id) ON DELETE RESTRICT,

  -- The source's OWN stable id for this block. THE supersession key.
  source_block_id   text,

  blocked_start     date,
  blocked_end       date,

  blocked           daterange GENERATED ALWAYS AS (
                      CASE WHEN blocked_start IS NOT NULL
                            AND blocked_end   IS NOT NULL
                            AND blocked_end   >  blocked_start
                           THEN daterange(blocked_start, blocked_end, '[)')
                           ELSE NULL END) STORED,
  defect            text GENERATED ALWAYS AS (
                      CASE WHEN blocked_start IS NULL          THEN 'null_start'
                           WHEN blocked_end   IS NULL          THEN 'null_end'
                           WHEN blocked_end   <  blocked_start THEN 'inverted'
                           WHEN blocked_end   =  blocked_start THEN 'zero_nights'
                           ELSE NULL END) STORED,

  -- THE RECONCILIATION / IDEMPOTENCY KEY (see CORRECTION 3 in the header).
  block_identity    text GENERATED ALWAYS AS (
                      COALESCE(source_block_id,
                               COALESCE(blocked_start::text, '?') || '/' ||
                               COALESCE(blocked_end::text,   '?'))) STORED,

  kind              text NOT NULL DEFAULT 'unavailable',
  crawl_id          uuid REFERENCES villa_calendar_crawls(id),

  source            text        NOT NULL,
  method            text        NOT NULL,
  observed_at       timestamptz NOT NULL,
  trust             text        NOT NULL,
  confidence_score  numeric,
  is_superseded     boolean     NOT NULL DEFAULT false,
  superseded_by     uuid        REFERENCES villa_availability_observations(id),
  structured_data   jsonb       NOT NULL DEFAULT '{}'::jsonb,
  created_at        timestamptz NOT NULL DEFAULT now(),

  --   kind:   'unavailable' (source asserts blocked) | 'available' (source asserts open)
  --         | 'pending' (source asserts provisional hold — Eden Rock publishes this)
  --         | 'released' (tombstone: a previously-live block is gone = cancellation)
  --   trust:  T1 operator/owner-confirmed | T2 attributed/relayed | T3 scraped/inferred
  CONSTRAINT vao_kind_check   CHECK (kind IN ('unavailable','available','pending','released')),
  CONSTRAINT vao_trust_check  CHECK (trust IN ('T1','T2','T3')),
  CONSTRAINT vao_entity_check CHECK (entity_type IN ('villa','yacht')),
  CONSTRAINT vao_supersede_check CHECK (NOT is_superseded OR superseded_by IS NOT NULL),
  CONSTRAINT vao_defect_not_blocking CHECK (
    kind NOT IN ('unavailable','pending') OR blocked IS NOT NULL OR defect IS NOT NULL)
);

-- IDEMPOTENCY AS AN INVARIANT, not as loader discipline (SCHEMA_LAW §5). At most one
-- LIVE row per (source, villa, block): a re-run cannot double-insert, a resurrected
-- block must supersede its own tombstone, and two contradictory live kinds for one
-- block cannot coexist. This is the constraint that makes "re-run = 0 inserts" provable
-- rather than asserted.
CREATE UNIQUE INDEX vao_identity_uniq ON villa_availability_observations
  (source, entity_id, block_identity)
  WHERE NOT is_superseded;

CREATE INDEX vao_blocked_gist ON villa_availability_observations
  USING gist (blocked)
  WHERE blocked IS NOT NULL AND NOT is_superseded AND kind IN ('unavailable','pending');

CREATE INDEX vao_entity ON villa_availability_observations (entity_id)
  WHERE NOT is_superseded;

CREATE INDEX vao_source_block ON villa_availability_observations (source, source_block_id)
  WHERE NOT is_superseded;

CREATE INDEX vao_observed_at ON villa_availability_observations (observed_at DESC);

ALTER TABLE villa_availability_observations ENABLE ROW LEVEL SECURITY;

COMMENT ON TABLE villa_availability_observations IS
  'Observed villa blocked-date testimony. One row per source-asserted block, keyed by the
   source''s own block id. Re-observation = new row + superseded_by on the old; a block that
   disappears from the source = a kind=''released'' tombstone (a cancellation). Never UPDATE
   a fact column, never DELETE. Defective source rows (null/inverted/zero-night) land with
   blocked IS NULL and a named defect — they are testimony, not garbage.
   CAUTION: blocked != booked. Agency blackout calendars conflate paid bookings, owner
   stays, maintenance and provisional holds. This is an offerability signal, never a
   revenue or demand statistic.
   structured_data.booking_created_at is the source''s own createdAt — the moment the
   block was written. It is the least replaceable field in the harvest and the ONLY
   basis for lead time. CAUTION: 6,835 of Le Barth''s 10,482 records share createdAt
   2025-01-06 (next-largest day: 170) — a CMS bulk migration, so their createdAt is a
   write timestamp, not a booking moment. Lead-time metrics MUST exclude that batch
   (structured_data.created_at_batch = ''migration_2025_01_06'') or 58.6% of lead times
   come out negative.';

COMMENT ON COLUMN villa_availability_observations.block_identity IS
  'Reconciliation key: the source''s own block id where published (Le Barth), else the
   range''s natural key (Eden Rock publishes no ids). Excludes kind so a released
   tombstone shares identity with the block it retires.';

-- ---------------------------------------------------------------------------
-- READ SURFACES (views, per SCHEMA_LAW §4 — soft and reversible expansion)
-- ---------------------------------------------------------------------------

-- Live blocking facts. 'pending' is EXCLUDED: a provisional hold is not an asserted
-- blocked fact. Query the table directly with kind='pending' for holds.
CREATE VIEW v_villa_availability_current WITH (security_invoker = true) AS
SELECT entity_type, entity_id, source, source_block_id,
       blocked, blocked_start, blocked_end, observed_at, trust, confidence_score
FROM villa_availability_observations
WHERE NOT is_superseded AND kind = 'unavailable' AND blocked IS NOT NULL;

-- THE HONESTY VIEW: what we do NOT know. A surface that omits this lies.
-- Measured today: 1,014 of 1,211 villas have no calendar from any source. The naive
-- NOT EXISTS availability query returns them as "free" — silence rendered as
-- availability, which is exactly what THE FRAME forbids.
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
