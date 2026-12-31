-- Reuse the full caller gates and withdrawn-photo contract in an empty PG17 DB.
\ir test_atomic_photo_identifier_citation.sql
ALTER TABLE vehicles ADD COLUMN listing_url text;
CREATE TEMP TABLE original_reader AS
  SELECT proacl,prosecdef,proconfig FROM pg_proc WHERE oid='public.identifier_consensus(uuid,text)'::regprocedure;
\ir ../migrations/20261222073026_bind_listing_chassis_citation.sql
\ir ../migrations/20261222073026_bind_listing_chassis_citation.sql

DO $case$
DECLARE
  car uuid := 'aaaaaaa1-1111-1111-1111-111111111111';
  lot text := 'https://carsandbids.com/auctions/3xYp1AxQ/1972-example-coupe';
  later text := replace(lot,'3xYp1AxQ','3xYp1AxR');
  payload jsonb := '{"identifiers":[{"kind":"chassis","value":"CZ572081","quote":"VIN CZ572081","confidence":0.75}]}';
  result jsonb;
BEGIN
  ASSERT EXISTS (SELECT FROM original_reader a, pg_proc b WHERE b.oid='public.identifier_consensus(uuid,text)'::regprocedure
    AND (a.proacl,a.prosecdef,a.proconfig) IS NOT DISTINCT FROM (b.proacl,b.prosecdef,b.proconfig)), 'reader grants and search path';
  ASSERT identifier_consensus('11111111-1111-1111-1111-111111111111','vin') IS NULL, 'deleted fixture stays hidden';
  INSERT INTO vehicles(id,make,model,year,listing_url) VALUES(car,'Example','Coupe',1972,lot);
  PERFORM land_identifier_claims(car,payload,lot,'cab_quick_facts_chassis_v1','listing_text',NULL,gen_random_uuid());
  result:=identifier_consensus(car,'vin');
  ASSERT result#>>'{values,0,current_chassis_listing}'=lot, 'actual source';
  ASSERT result->>'status'='weak' AND result->>'canonical_value' IS NULL AND result#>>'{values,0,value}'='CZ572081', 'no promotion';
  ASSERT NOT (identifier_consensus(car,'chassis')#>'{values,0}' ? 'current_chassis_listing'), 'other readers unchanged';
  UPDATE vehicles SET listing_url=later WHERE id=car;
  ASSERT NOT (identifier_consensus(car,'vin')#>'{values,0}' ? 'current_chassis_listing'), 'different lot on same domain';
  UPDATE vehicles SET listing_url=lower(lot) WHERE id=car;
  ASSERT NOT (identifier_consensus(car,'vin')#>'{values,0}' ? 'current_chassis_listing'), 'case-sensitive lot';
  UPDATE vehicles SET listing_url=lot||'/', is_public=false, owner_id=car WHERE id=car;
  ASSERT identifier_consensus(car,'vin') IS NULL, 'private vehicle';
  PERFORM set_config('test.auth_uid',car::text,true);
  ASSERT NOT (identifier_consensus(car,'vin')#>'{values,0}' ? 'current_chassis_listing'), 'private owner keeps current view';
  UPDATE vehicles SET is_public=true WHERE id=car;
  ASSERT identifier_consensus(car,'vin')#>>'{values,0,current_chassis_listing}'=lot, 'terminal slash';
  PERFORM land_identifier_claims(car,payload,later,'cab_quick_facts_chassis_v1','listing_text',NULL,gen_random_uuid());
  result:=identifier_consensus(car,'vin');
  ASSERT result#>>'{values,0,citations}'='2' AND NOT (result#>'{values,0}' ? 'current_chassis_listing'), 'multiple sources';
END $case$;
