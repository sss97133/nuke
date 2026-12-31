-- Test the seeded range and typed writer behind the actual public reader.
\ir test_listing_chassis_citation.sql
CREATE TEMP TABLE range_case(car uuid, lot text, before_report jsonb);
DO $setup$
DECLARE
  car uuid := 'b202689c-a1e2-4962-9524-b6cec214f836';
  lot text := 'https://carsandbids.com/auctions/3xYp1AxQ/1965-example-type-3';
  payload jsonb := '{"identifiers":[{"kind":"chassis","value":"365000123","quote":"VIN 365000123","confidence":0.75}]}';
BEGIN
  INSERT INTO vehicles(id,make,model,year,listing_url) VALUES(car,'Volkswagen','Type 3',1965,lot);
  PERFORM land_identifier_claims(car,payload,lot,'cab_quick_facts_chassis_v1','listing_text',NULL,gen_random_uuid());
  ASSERT (SELECT rule_status='in_range' FROM vehicle_identifiers WHERE vehicle_id=car), 'seeded rule';
  INSERT INTO range_case VALUES(car,lot,identifier_consensus(car,'vin'));
END $setup$;
\ir ../migrations/20261222081331_cab_chassis_range_citation.sql
\ir ../migrations/20261222081331_cab_chassis_range_citation.sql

DO $case$
DECLARE
  sample range_case;
  result jsonb;
BEGIN
  SELECT * INTO STRICT sample FROM range_case;
  ASSERT EXISTS (SELECT FROM original_reader a, pg_proc b WHERE b.oid='public.identifier_consensus(uuid,text)'::regprocedure
    AND (a.proacl,a.prosecdef,a.proconfig) IS NOT DISTINCT FROM (b.proacl,b.prosecdef,b.proconfig)), 'reader grants and search path';
  result:=identifier_consensus(sample.car,'vin');
  ASSERT result#>>'{values,0,current_chassis_listing}'=sample.lot AND result#>>'{values,0,current_chassis_rule}'='in_range', 'rule bound to actual source';
  ASSERT (result #- '{values,0,current_chassis_rule}')=sample.before_report, 'existing responses, including weak status and null flags, remain intact';
  ASSERT result->>'status'='weak' AND result->>'canonical_value' IS NULL AND result#>'{values,0,rule_flags}'='null'::jsonb, 'no promotion';
  ASSERT NOT (identifier_consensus(sample.car,'chassis')#>'{values,0}' ? 'current_chassis_rule'), 'other readers unchanged';
  UPDATE vehicles SET listing_url=lower(sample.lot) WHERE id=sample.car;
  ASSERT NOT (identifier_consensus(sample.car,'vin')#>'{values,0}' ?| ARRAY['current_chassis_listing','current_chassis_rule']), 'no current lot';
  UPDATE vehicles SET listing_url=sample.lot,is_public=false WHERE id=sample.car;
  ASSERT identifier_consensus(sample.car,'vin') IS NULL, 'no private claim';
END $case$;
