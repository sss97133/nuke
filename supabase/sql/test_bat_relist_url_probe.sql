-- Empty PostgreSQL 17 only. The included contract enforces the database
-- guard, runs the earlier examples, then restores its fixture.
\ir test_bat_relisted_close_header.sql
\ir ../migrations/20261222232229_bat_relisted_close_header.sql
\ir ../migrations/20261223182745_bat_direct_terminal_header.sql
\ir ../migrations/20261223191212_bat_after_reserve_header.sql
SELECT set_config('test.previous_profile',pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;

SET test.closed='reserve_not_met';
SET test.relist='ok';
CREATE VIEW monitored_auctions AS SELECT false is_live,now() auction_end_time,false is_in_soft_close WHERE false;
ALTER VIEW vehicle_events RENAME TO original_events;
-- Keep the car and prior sale visible in every case. The other car has a
-- different event id and a different provenance but may share the same lot.
CREATE TABLE vehicle_events AS
 SELECT * FROM original_events
 UNION ALL
 SELECT (jsonb_populate_record(e,jsonb_build_object('id',md5(x.tag)::uuid,'vehicle_id',md5('another')::uuid,
            'source_platform',CASE WHEN x.tag='foreign' THEN 'other' ELSE 'bat' END,'source_url',x.url))).*
 FROM original_events e
 CROSS JOIN (VALUES
   ('exact',lot()),('slash',lot()||'/'),('mixed',replace(lot(),'-test-','-Test-')),
   ('query',lot()||'?a=1'),('fragment',lot()||'#comment-1'),
   ('path',lot()||'/contact'),('extra_slash',lot()||'//'),
   ('alias',replace(lot(),'https://','http://www.')||'/contact?ref=2'),
   ('private',lot()||'?private'),('foreign',lot()),('nearby',lot()||'4'),
   ('other_slug',lot()||'4?ref=1'),('missing',NULL::text)
 ) x(tag,url) WHERE e.id=md5('current')::uuid;
CREATE INDEX idx_vehicle_events_source_url ON vehicle_events(source_url);
ALTER TABLE vehicle_events ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_appearances ON vehicle_events FOR SELECT USING (
  id IN (md5('current')::uuid,md5('prior')::uuid)
  OR (id=md5(current_setting('test.relist'))::uuid AND id<>md5('private')::uuid));
GRANT SELECT ON vehicle_events TO anon;

CREATE FUNCTION check_relist_variants() RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  key text;
  v text;
  doc jsonb;
BEGIN
  FOREACH key IN ARRAY ARRAY['ok','private','foreign','nearby','other_slug','missing',
    'exact','slash','mixed','query','fragment','path','extra_slash','alias'] LOOP
    PERFORM set_config('test.relist',key,false);
    FOREACH v IN ARRAY ARRAY['car','watch'] LOOP
      doc:=vehicle_profile_read(md5(v)::uuid)#>'{sections,0}';
      IF key IN ('ok','private','foreign','nearby','other_slug','missing') THEN
        ASSERT doc->>'priceLabel'='High bid' AND doc#>>'{price,value}'='24000',key||v||doc::text;
        ASSERT doc#>>'{header_form,items,0,value,result_kind}'='reserve_not_met'
          AND doc#>>'{price,source,url}'=lot(),key||v;
        IF v='car' THEN ASSERT doc#>>'{header_form,prior_sale,value}'='19500',key||v;
        ELSE ASSERT doc#>'{header_form,prior_sale}' IS NULL,key||v; END IF;
      ELSE
        ASSERT doc->>'priceLabel'='original' AND doc->'header_form'='null'::jsonb,key||v||doc::text;
      END IF;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'Both addresses, prior sale, six eligible states and eight conflicting URL forms verified';
END $$;

SET ROLE anon;
SELECT check_relist_variants();
RESET ROLE;
\ir ../migrations/20261223194440_bat_relist_url_probe.sql
\ir ../migrations/20261223194440_bat_relist_url_probe.sql
SET ROLE anon;
SELECT check_relist_variants();
RESET ROLE;
\ir ../rollbacks/20261223194440_bat_relist_url_probe_down.sql
\ir ../rollbacks/20261223194440_bat_relist_url_probe_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.previous_profile');
  ASSERT has_function_privilege('anon','public.vehicle_profile_read(uuid)','execute');
  ASSERT to_regclass('public.idx_vehicle_events_bat_url_variants') IS NULL;
END $$;
