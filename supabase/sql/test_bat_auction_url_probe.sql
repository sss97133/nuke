-- Empty PostgreSQL 17 only. The earlier guard and anonymous contracts
-- run first. Keep both vehicle records unchanged for every URL case.
\ir test_bat_relisted_native_bid.sql
\ir ../migrations/20261223204918_bat_relisted_native_bid.sql
SELECT set_config('test.previous_profile',pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;
SET test.relist='ok';
SET test.money='EUR';
SET test.closed='reserve_not_met';
SET test.lot_case='ok';

ALTER VIEW auction_events RENAME TO recorded_lots;
CREATE TABLE auction_events AS
 SELECT * FROM recorded_lots
 UNION ALL
 SELECT (jsonb_populate_record(e,jsonb_build_object('id',md5(x.tag)::uuid,'vehicle_id',md5('extra')::uuid,
            'source',CASE WHEN x.tag='foreign' THEN 'other' ELSE 'bat' END,'source_url',x.url))).*
 FROM recorded_lots e
 CROSS JOIN (VALUES
   ('exact',lot()),('slash',lot()||'/'),('mixed',replace(lot(),'-test-','-Test-')),
   ('query',lot()||'?a=1'),('fragment',lot()||'#comment-1'),
   ('path',lot()||'/contact'),('extra_slash',lot()||'//'),
   ('alias',replace(lot(),'https://','http://www.')||'/contact?ref=2'),
   ('private',lot()||'?private'),('foreign',lot()),('nearby',lot()||'4'),
   ('other_slug',lot()||'4?ref=1'),('missing',NULL::text),('empty','https://bringatrailer.com/listing/'),
   ('redirect','https://example.test/redirect?url='||lot()),
   ('unrelated','https://example.test/listing/not-a-match'),
   ('deep_path',lot()||'/'||repeat('x',6000))
 ) x(tag,url) WHERE e.id=md5('result')::uuid;
CREATE INDEX idx_auction_events_source_url ON auction_events(source_url) WHERE source_url IS NOT NULL;
ALTER TABLE auction_events ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_lots ON auction_events FOR SELECT USING (
  EXISTS (SELECT FROM vehicles v WHERE v.id=auction_events.vehicle_id)
  OR (id=md5(current_setting('test.lot_case'))::uuid AND id<>md5('private')::uuid));
GRANT SELECT ON auction_events,recorded_lots TO anon;

CREATE FUNCTION check_auction_url_cases() RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  key text;
  sub text;
  doc jsonb;
BEGIN
  FOREACH key IN ARRAY ARRAY['ok','private','nearby','other_slug','missing','empty','unrelated',
    'exact','slash','mixed','query','fragment','path','extra_slash','alias','foreign','redirect','deep_path'] LOOP
    PERFORM set_config('test.lot_case',key,false);
    FOREACH sub IN ARRAY ARRAY['car','watch'] LOOP
      doc:=vehicle_profile_read(md5(sub)::uuid)#>'{sections,0}';
      IF key IN ('ok','private','nearby','other_slug','missing','empty','unrelated') THEN
        ASSERT doc->>'priceLabel'='High bid' AND doc#>>'{price,value}'='24000',key||sub||doc::text;
        ASSERT doc#>>'{price,unit}'='EUR' AND doc#>>'{price,source,url}'=lot(),key||sub;
        IF sub='car' THEN ASSERT doc#>>'{header_form,prior_sale,unit}'='USD',key||sub;
        ELSE ASSERT doc#>'{header_form,prior_sale}' IS NULL,key||sub; END IF;
      ELSE
        ASSERT doc->>'priceLabel'='original' AND doc->'header_form'='null'::jsonb,key||sub||doc::text;
      END IF;
    END LOOP;
  END LOOP;
  PERFORM set_config('test.lot_case','ok',false);
  RAISE NOTICE 'Both addresses, seven eligible states and eleven conflicting auction URL forms verified';
END $$;

SET ROLE anon;
SELECT check_auction_url_cases();
RESET ROLE;
\ir ../migrations/20261223231132_bat_auction_url_probe.sql
\ir ../migrations/20261223231132_bat_auction_url_probe.sql
SET ROLE anon;
SELECT check_auction_url_cases();
RESET ROLE;
\ir ../rollbacks/20261223231132_bat_auction_url_probe_down.sql
\ir ../rollbacks/20261223231132_bat_auction_url_probe_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.previous_profile');
  ASSERT has_function_privilege('anon','public.vehicle_profile_read(uuid)','execute');
  ASSERT to_regclass('public.idx_auction_events_bat_url_variants') IS NULL;
END $$;
