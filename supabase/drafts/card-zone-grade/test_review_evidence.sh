#!/usr/bin/env bash
# Use a disposable local PostgreSQL database. The inputs are VALUES views
# over invented identifiers. No writes to testimony, even in the fixture.
set -euo pipefail
cd "$(dirname "$0")"
{
cat <<'SQL'
BEGIN;
SET LOCAL search_path = pg_temp, pg_catalog;
SET LOCAL statement_timeout = '5s';
\set a '''00000000-0000-0000-0000-000000000001''::uuid'
\set b '''00000000-0000-0000-0000-000000000002''::uuid'
\set c '''00000000-0000-0000-0000-000000000003''::uuid'
\set d '''00000000-0000-0000-0000-000000000004''::uuid'
\set e '''00000000-0000-0000-0000-000000000005''::uuid'
\set vehicle_ids '{00000000-0000-0000-0000-000000000001,00000000-0000-0000-0000-000000000002,00000000-0000-0000-0000-000000000003,00000000-0000-0000-0000-000000000004,00000000-0000-0000-0000-000000000005}'
CREATE TEMP TABLE fixture_clock AS SELECT 0 AS step;
CREATE TEMP VIEW vehicles AS
SELECT id, year, vin, is_public,
       CASE WHEN id=:b AND step=4 THEN now() END AS deleted_at,
       CASE WHEN id=:c AND step=4 THEN :e END AS merged_into_vehicle_id
FROM fixture_clock CROSS JOIN (VALUES
(:a,1972,NULL,true),(:b,1970,NULL,true),(:c,2025,'SYNTHETIC',true),
(:d,2026,NULL,false),(:e,1980,NULL,true)) v(id,year,vin,is_public);
CREATE TEMP VIEW vehicle_grades AS SELECT :a AS vehicle_id, 4.5 AS grade,
  true AS is_gradeable, 'high'::text AS confidence, now() AS calculated_at;
CREATE TEMP VIEW vehicle_vin_evidence AS
SELECT id, :b AS vehicle_id, vin_value, 'labeled_chassis_pre1981'::text AS vin_class, retired_at
FROM fixture_clock CROSS JOIN (VALUES (:a,'SHORT01',NULL,0),(:b,'RETIRED',now(),0),(:e,'DIFFERENT',NULL,3))
     v(id,vin_value,retired_at,since) WHERE step>=since;
CREATE TEMP VIEW vehicle_listing_documents AS
SELECT :b AS vehicle_id, * FROM (VALUES
(:c,'receipt_invoice',NULL),(:c,'service_record',NULL),(:d,'receipt_invoice',now()))
d(image_id,doc_type,revoked_at);
CREATE TEMP VIEW vehicle_observations AS
SELECT :a AS vehicle_id, 'https://ad.invalid/1'::text AS original_source_url,
       'https://copy.invalid/'||n AS source_url, now() AS ingested_at,
       'listing'::text AS kind, false AS is_superseded
FROM fixture_clock CROSS JOIN LATERAL generate_series(1,CASE WHEN step=4 THEN 5001 ELSE 132 END) n;
CREATE TEMP VIEW auction_events_canonical AS
SELECT id, vehicle_id, 'https://lot.invalid/'||lot AS canonical_listing_url,
       total_bids, unique_bidders, comments_count, step>=3 AND id=:d AS price_basis_conflict,
       now() AS updated_at, seller_name
FROM fixture_clock CROSS JOIN (VALUES
(:a,:b,1,10,3,NULL,'seller one',0),
(:b,:b,1,NULL,NULL,30,'seller one',0),
(:c,:c,2,20,8,7,'seller two',0),
(:d,:a,3,10,3,7,'seller three',1),
(:e,:c,4,2,2,1,'different seller',2),
('00000000-0000-0000-0000-000000000006'::uuid,:e,2,1,1,1,'sibling',3))
e(id,vehicle_id,lot,total_bids,unique_bidders,comments_count,seller_name,since) WHERE step>=since;
CREATE TEMP VIEW reviewed AS
SQL
cat review_evidence.sql
cat <<'SQL'
DO $$
BEGIN
  IF (SELECT count(*) FROM reviewed) <> 3 THEN RAISE EXCEPTION 'private row or over-cap key admitted'; END IF;
  IF NOT EXISTS (SELECT FROM reviewed WHERE legacy_confidence='high' AND next_check='no_direct_lot'
                  AND listing_captures=132 AND listing_urls=1 AND activity_keys=0)
  THEN RAISE EXCEPTION 'copies or legacy score counted as public activity'; END IF;
  IF NOT EXISTS (SELECT FROM reviewed WHERE identity_basis='early_chassis_label' AND lot_keys=1
                  AND activity_keys=0 AND next_check='no_measured_discussion' AND document_images=1)
  THEN RAISE EXCEPTION 'joined separate captures, missed the chassis or overcounted documents'; END IF;
  IF (SELECT count(*) FROM reviewed WHERE next_check='review_public_activity') <> 1
  THEN RAISE EXCEPTION 'missing keyed auction'; END IF;
END $$;
UPDATE fixture_clock SET step=1;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM reviewed WHERE legacy_value=4.5 AND next_check='check_identity' AND activity_keys=1)
  THEN RAISE EXCEPTION 'later public appearance must change the review without certifying identity'; END IF;
END $$;
UPDATE fixture_clock SET step=2;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM reviewed WHERE activity_keys=2 AND cardinality(event_ids)=2)
  THEN RAISE EXCEPTION 'repeat sale lost its separate receipt'; END IF;
END $$;
UPDATE fixture_clock SET step=3;
DO $$ BEGIN
  IF (SELECT count(*) FROM reviewed WHERE next_check='resolve_lot') <> 2
  THEN RAISE EXCEPTION 'overlapping vehicle or price conflict ignored'; END IF;
  IF NOT EXISTS (SELECT FROM reviewed WHERE next_check='resolve_identity')
  THEN RAISE EXCEPTION 'competing chassis labels ignored'; END IF;
END $$;
UPDATE fixture_clock SET step=4;
DO $$ BEGIN
  IF (SELECT count(*) FROM reviewed) <> 1 OR NOT EXISTS
     (SELECT FROM reviewed WHERE next_check='over_review_limit' AND listing_urls IS NULL AND listing_captures IS NULL)
  THEN RAISE EXCEPTION 'stale subject or partial history shown'; END IF;
END $$;
ROLLBACK;
SQL
} | psql -X -v ON_ERROR_STOP=1 "$@"
