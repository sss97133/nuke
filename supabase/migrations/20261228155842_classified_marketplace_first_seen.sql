-- Keep a repeat check distinct from the original Marketplace sighting.
-- Only change first_seen_at on the matched returned card. The seller's posting,
-- latest check, indexed selection clock, sort, limits and cursors are unchanged.
-- No data, job, index or permission changes. Use the paired down migration to revert.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $guard$
DECLARE
  target constant regprocedure := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  src text;
  replacement text;
  settings jsonb;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc' INTO STRICT src, settings
    FROM pg_proc p WHERE oid=target AND NOT prosecdef AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='fe77f12aa09c61ec21bca75c3aa1f4bc' THEN RETURN; END IF;
  replacement := replace(src,$was$            ), '{}'::jsonb) ELSE '{}'::jsonb END AS row_json$was$,$now$            ), '{}'::jsonb) ELSE '{}'::jsonb END
        -- A Marketplace revisit may replace the original ingest clock with its
        -- latest sighting. Only the original classified intake used the event's
        -- creation time as first seen. Never date a backfilled lander this way.
        || CASE WHEN m.source_platform='facebook_marketplace'
              AND m.card->>'source'=m.source_platform
              AND m.card->>'vehicle_id'=m.vehicle_id::text AND m.card->>'event_id'=m.event_id::text
              AND m.card->>'url' ~ '^https://www[.]facebook[.]com/marketplace/item/[0-9]+/$'
              AND m.current_price>0 AND m.card->'asking_price'=to_jsonb(m.current_price)
              AND m.card->>'first_seen_at'=m.card->>'witnessed_at'
              AND m.card->>'posted_at'=m.card->>'listed_at'
              AND m.listed_at < m.witnessed_at AND m.witnessed_at <= now()
              AND CASE WHEN pg_input_is_valid(m.card->>'first_seen_at','timestamptz')
                   THEN (m.card->>'first_seen_at')::timestamptz END=m.witnessed_at
              AND CASE WHEN pg_input_is_valid(m.card->>'posted_at','timestamptz')
                   THEN (m.card->>'posted_at')::timestamptz END=m.listed_at
            THEN coalesce((
              SELECT jsonb_build_object('first_seen_at',e.created_at)
              FROM public.vehicle_events e
              JOIN public.vehicles v ON v.id=e.vehicle_id
              WHERE e.id=m.event_id AND e.vehicle_id=m.vehicle_id AND e.source_platform=m.source_platform
                AND e.event_type='listing' AND e.event_status='active' AND e.ended_at IS NULL
                AND e.source_url=m.card->>'url' AND e.current_price=m.current_price
                AND e.source_url='https://www.facebook.com/marketplace/item/'||e.source_listing_id||'/'
                AND e.extraction_method='ingest:classified' AND e.metadata->>'source'='marketplace_listings'
                AND e.metadata->>'marketplace_listing_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                AND e.metadata->'source_observed_at_is_posted_at'='false'::jsonb
                AND e.metadata->>'source_observed_at'=e.metadata->>'source_sighted_at'
                AND e.metadata->>'source_sighted_at'=to_char(m.witnessed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
                AND CASE WHEN pg_input_is_valid(e.metadata->>'listing_posted_at','timestamptz')
                      THEN (e.metadata->>'listing_posted_at')::timestamptz END=m.listed_at
                AND e.extracted_at=e.created_at AND e.created_at>=m.listed_at AND e.created_at<m.witnessed_at
                AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
                AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
                AND rtrim(v.listing_url,'/') IN (rtrim(e.source_url,'/'),
                  'https://facebook.com/marketplace/item/'||e.source_listing_id)
            ), '{}'::jsonb) ELSE '{}'::jsonb END AS row_json$now$);
  IF md5(src)<>'704c2ceb614bbec0e31b43c13edf9390' OR md5(replacement)<>'fe77f12aa09c61ec21bca75c3aa1f4bc' THEN
    RAISE EXCEPTION 'Classified page reader changed';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=replacement AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected classified page body, execution settings or permissions';
  END IF;
END
$guard$;
COMMIT;
