-- Exercise the migration and its inverse in an empty PostgreSQL 17 database.
-- This fixture has no customer data and only the catalog fields required by this migration.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
  IF current_database() !~ '^dm_refinement_' THEN
    RAISE EXCEPTION 'Use an empty dm_refinement_ test database';
  END IF;
END;
$guard$;
-- Only the catalog fields needed by these comments are present.
CREATE TABLE public.facility_asset_occupancy (
  "reservation_id" uuid,
  "asset_id" uuid,
  "slot" integer,
  "occupied" tstzrange,
  "released_at" timestamp with time zone
);
COMMENT ON TABLE public.facility_asset_occupancy IS 'Existing table note';
CREATE TABLE public.facility_reservation_cancellations (
  "id" uuid,
  "reservation_id" uuid,
  "signer_user_id" uuid,
  "signer_role" text,
  "cancelled_at" timestamp with time zone,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.facility_reservation_cancellations IS 'Existing table note';
CREATE TABLE public.facility_reservation_confirmations (
  "id" uuid,
  "reservation_id" uuid,
  "reservation_hash" text,
  "signer_user_id" uuid,
  "signer_role" text,
  "offer_id" uuid,
  "confirmed_at" timestamp with time zone,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.facility_reservation_confirmations IS 'Existing table note';
CREATE TABLE public.facility_reservations (
  "id" uuid,
  "work_order_id" uuid,
  "asset_id" uuid,
  "organization_id" uuid,
  "requirement_id" uuid,
  "requested_by_user_id" uuid,
  "requester_role" text,
  "window_from" timestamp with time zone,
  "window_until" timestamp with time zone,
  "terms" jsonb,
  "reservation_hash" text,
  "requested_at" timestamp with time zone,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.facility_reservations IS 'Facility reservation requests (reserve_facility), one per owner-input work_record; immutable. State is derived: confirmed, cancelled, expired or requested.';
CREATE TEMP VIEW field_text AS
  SELECT c.oid, a.attnum, col_description(c.oid, a.attnum) AS description
    FROM pg_class c JOIN pg_attribute a ON c.oid = a.attrelid
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('facility_asset_occupancy',
      'facility_reservation_cancellations', 'facility_reservation_confirmations', 'facility_reservations')
     AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
  UNION ALL
  SELECT c.oid, 0, obj_description(c.oid, 'pg_class') FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('facility_asset_occupancy',
      'facility_reservation_cancellations', 'facility_reservation_confirmations', 'facility_reservations') AND c.relkind = 'r';
CREATE TEMP TABLE original AS TABLE field_text;
\ir ../migrations/20261230233749_facility_evidence_descriptions.sql
CREATE TEMP TABLE first_pass AS TABLE field_text;
\ir ../migrations/20261230233749_facility_evidence_descriptions.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM (TABLE first_pass EXCEPT TABLE original) changed) <> 33 THEN
    RAISE EXCEPTION 'Expected 32 new descriptions and one correction';
  END IF;
  IF EXISTS (TABLE first_pass EXCEPT TABLE field_text) OR EXISTS (TABLE field_text EXCEPT TABLE first_pass) THEN
    RAISE EXCEPTION 'Reapplication changed descriptions';
  END IF;
END;
$verify$;
-- Read only the catalog.
BEGIN READ ONLY;
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog;
DO $check$
DECLARE
  relation_id regclass;
  missing text;
BEGIN
  FOREACH relation_id IN ARRAY ARRAY[
    'public.facility_asset_occupancy'::regclass,
    'public.facility_reservation_cancellations'::regclass,
    'public.facility_reservation_confirmations'::regclass,
    'public.facility_reservations'::regclass
  ] LOOP
    IF coalesce(obj_description(relation_id, 'pg_class'), '') !~ '[^[:space:]]' THEN
      RAISE EXCEPTION 'Missing table description for %', relation_id;
    END IF;
    SELECT string_agg(attname, ', ' ORDER BY attnum) INTO missing
      FROM pg_attribute
     WHERE attrelid = relation_id AND attnum > 0 AND NOT attisdropped
       AND coalesce(col_description(relation_id, attnum), '') !~ '[^[:space:]]';
    IF missing IS NOT NULL THEN
      RAISE EXCEPTION 'Missing descriptions on % for %', relation_id, missing;
    END IF;
  END LOOP;
END;
$check$;
ROLLBACK;
\ir ../rollbacks/20261230233749_facility_evidence_descriptions_down.sql
DO $verify$
BEGIN
  IF EXISTS (TABLE original EXCEPT TABLE field_text) OR EXISTS (TABLE field_text EXCEPT TABLE original) THEN
    RAISE EXCEPTION 'Rollback must restore the original descriptions';
  END IF;
END;
$verify$;
COMMENT ON COLUMN public.facility_reservations.window_until IS 'Independent correction';
\ir ../migrations/20261230233749_facility_evidence_descriptions.sql
DO $verify$
BEGIN
  IF NOT EXISTS (SELECT FROM field_text WHERE description = 'Independent correction') THEN
    RAISE EXCEPTION 'Migration overwrote a newer correction';
  END IF;
END;
$verify$;
COMMENT ON TABLE public.facility_reservations IS 'Newer table note';
\ir ../rollbacks/20261230233749_facility_evidence_descriptions_down.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM field_text WHERE description IN ('Independent correction', 'Newer table note')) <> 2 THEN
    RAISE EXCEPTION 'Independent edits must survive both directions';
  END IF;
END;
$verify$;
