-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261231005310: a relisted BaT car shows the same close header before and after its watcher record is
-- merged into it. The BaT branch is production's, built by the included contracts; the price above it is their stand-in.
\ir test_bat_auction_url_probe.sql
\ir ../migrations/20261223231132_bat_auction_url_probe.sql
-- Take the synthetic lot and the 103-case check from test_bat_relist_report_clock.sql, without running that file twice.
\set lot `sed -n '/^SET jit=off;/,/^GRANT SELECT ON vehicles,/p' supabase/sql/test_bat_relist_report_clock.sql`
:lot
\set check `sed -n '/^CREATE FUNCTION pg_temp.check_relist_address/,/^END .contract.;/p' supabase/sql/test_bat_relist_report_clock.sql`
:check
\ir ../migrations/20261223233240_bat_relist_report_clock.sql
SELECT set_config('test.previous_profile',pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure),false) IS NOT NULL;

-- 1. Unmerged pairs: every accepted and every refused case of that contract is as it was, from both addresses.
\ir ../migrations/20261231005310_profile_close_header_merged_tracker.sql
\ir ../migrations/20261231005310_profile_close_header_merged_tracker.sql
SET ROLE anon;
SELECT pg_temp.check_relist_address('car');
SELECT pg_temp.check_relist_address('watch');
RESET ROLE;
\ir ../rollbacks/20261231005310_profile_close_header_merged_tracker_down.sql

-- The synthetic views become tables, so a merge is an UPDATE and the anonymous read goes through the row policies.
SELECT set_config('test.relist','ok',false), set_config('test.money','USD',false), set_config('test.closed','sold',false),
       set_config('test.shift','0 seconds',false), set_config('test.retired','no',false);
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['vehicles','vehicle_events','auction_events','vehicle_observations'] LOOP
    EXECUTE format('ALTER VIEW %I RENAME TO %I', t, 'made_'||t);
    EXECUTE format('CREATE TABLE %I AS SELECT * FROM %I WITH NO DATA', t, 'made_'||t);
    EXECUTE format('GRANT SELECT ON %I TO anon', t);
  END LOOP;
END $$;
ALTER TABLE vehicles ADD PRIMARY KEY (id);
ALTER TABLE vehicle_events ADD FOREIGN KEY (vehicle_id) REFERENCES vehicles(id) ON DELETE RESTRICT;
ALTER TABLE auction_events ADD FOREIGN KEY (vehicle_id) REFERENCES vehicles(id) ON DELETE RESTRICT;
ALTER TABLE vehicle_observations ADD FOREIGN KEY (vehicle_id) REFERENCES vehicles(id) ON DELETE RESTRICT;
ALTER VIEW auction_events_canonical RENAME TO made_canonical;
CREATE VIEW auction_events_canonical WITH (security_invoker=true) AS SELECT * FROM auction_events WHERE duplicate_of IS NULL;
GRANT SELECT ON auction_events_canonical TO anon;

-- The public-row rule and both anonymous policies on vehicles, as production has them (20261125174100, 20261125225000).
\set rule `sed -n '/^CREATE OR REPLACE FUNCTION public.vehicle_publicly_readable/,/^.function.;/p' supabase/migrations/20261125225500_profile_deleted_redirect.sql`
:rule
ALTER TABLE vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_public_select ON vehicles FOR SELECT
  USING (public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id));
CREATE POLICY vehicles_anon_public_only ON vehicles AS RESTRICTIVE FOR SELECT TO anon USING (is_public = true);

-- One lot, with its car, its watcher and its close receipt.
CREATE FUNCTION load_lot(p_outcome text, p_shift text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('test.closed',p_outcome,false), set_config('test.shift',p_shift,false), set_config('test.relist','ok',false);
  TRUNCATE vehicles, vehicle_events, auction_events, vehicle_observations;
  INSERT INTO vehicles SELECT * FROM made_vehicles;
  INSERT INTO vehicle_events SELECT * FROM made_vehicle_events;
  INSERT INTO auction_events SELECT * FROM made_auction_events;
  INSERT INTO vehicle_observations SELECT * FROM made_vehicle_observations;
END $$;
-- merge_into_primary, steps 2 and 11 (20261021200000): the watcher's own copy of a report the car already holds is
-- superseded and moved, then the watcher is marked merged. Its public flag, price, address and dates stay as they were.
CREATE FUNCTION merge_watcher(p_watch text, p_at timestamptz DEFAULT closed_at()+interval '1 day', p_into text DEFAULT 'car')
RETURNS void LANGUAGE sql AS $$
  UPDATE vehicle_observations SET is_superseded=true, superseded_by=md5('witness')::uuid WHERE vehicle_id=md5(p_watch)::uuid;
  UPDATE vehicle_observations SET vehicle_id=md5(p_into)::uuid WHERE vehicle_id=md5(p_watch)::uuid;
  UPDATE vehicles SET merged_into_vehicle_id=md5(p_into)::uuid, status='merged', deleted_at=p_at WHERE id=md5(p_watch)::uuid;
$$;
-- What a logged-out visitor gets for a record: the whole masthead.
CREATE FUNCTION seen(p_name text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE doc jsonb;
BEGIN
  SET LOCAL ROLE anon;
  doc := vehicle_profile_read(md5(p_name)::uuid)#>'{sections,0}';
  RESET ROLE;
  RETURN doc;
END $$;

-- Before this change the merge loses the header.
DO $before$ BEGIN
  PERFORM load_lot('sold','2 seconds');
  ASSERT seen('car')->>'priceLabel'='Last recorded sale', 'fixture: the unmerged pair has its close header';
  PERFORM merge_watcher('watch');
  ASSERT seen('car')->>'priceLabel'='original', 'the old reader was expected to lose the header';
END $before$;

\ir ../migrations/20261231005310_profile_close_header_merged_tracker.sql

DO $contract$
DECLARE
  outcome text; shift text; k text; before_merge jsonb; after_merge jsonb; same int:=0; kept int:=0;
BEGIN
  -- 2. The merged pair shows the header it had before the merge: price, close time, result and evidence.
  FOREACH outcome IN ARRAY ARRAY['sold','reserve_not_met'] LOOP
    FOREACH shift IN ARRAY ARRAY['0 seconds','2 seconds'] LOOP
      PERFORM load_lot(outcome,shift);
      INSERT INTO vehicle_observations SELECT (jsonb_populate_record(o,jsonb_build_object('id',md5('own copy')::uuid,'vehicle_id',md5('watch')::uuid))).*
        FROM vehicle_observations o;
      before_merge := seen('car');
      ASSERT before_merge#>>'{price,value}'='24000' AND (before_merge#>>'{price,observed_at}')::timestamptz=posted_at()
         AND before_merge#>>'{header_form,items,0,value,result_kind}'=outcome
         AND before_merge#>>'{header_form,evidence,tracker_id}'=md5('watch')::uuid::text, before_merge::text;
      PERFORM merge_watcher('watch');
      after_merge := seen('car');
      ASSERT after_merge=before_merge, outcome||' '||shift||' '||after_merge::text;
      -- The header prints no bid count. It needs the lot's two recorded counts to agree, and still does.
      ASSERT (SELECT array_agg(DISTINCT e.bid_count)=ARRAY[9] AND bool_and(a.total_bids=9)
                FROM vehicle_events e JOIN auction_events a USING (vehicle_id, source_url) WHERE e.vehicle_id=md5('car')::uuid);
      -- The merged record's own address is a redirect, with the ordinary header.
      ASSERT seen('watch')->>'priceLabel'='original';
      same:=same+1;
    END LOOP;
  END LOOP;

  -- Everything else that must not count, each from a merged pair that does.
  FOREACH outcome IN ARRAY ARRAY['sold','reserve_not_met'] LOOP
    FOREACH k IN ARRAY ARRAY['another car','before the close','private watcher','no pointer','not marked merged','watcher vin',
        'watcher owned','other post','other lot','watcher sold','wrong watcher','edited report','bid counts differ','lot still running',
        'second report','private car'] LOOP
      PERFORM load_lot(outcome,'2 seconds');
      PERFORM merge_watcher('watch');
      ASSERT seen('car')->>'priceLabel'<>'original', k;
      IF k='another car' THEN
        INSERT INTO vehicles SELECT (jsonb_populate_record(v,jsonb_build_object('id',md5('stranger')::uuid))).* FROM vehicles v WHERE id=md5('car')::uuid;
        UPDATE vehicles SET merged_into_vehicle_id=md5('stranger')::uuid WHERE id=md5('watch')::uuid;
      ELSIF k='before the close' THEN UPDATE vehicles SET deleted_at=closed_at()-interval '1 second' WHERE id=md5('watch')::uuid;
      ELSIF k='private watcher' THEN UPDATE vehicles SET is_public=false WHERE id=md5('watch')::uuid;
      ELSIF k='no pointer' THEN UPDATE vehicles SET merged_into_vehicle_id=NULL WHERE id=md5('watch')::uuid;
      ELSIF k='not marked merged' THEN UPDATE vehicles SET status='active' WHERE id=md5('watch')::uuid;
      ELSIF k='watcher vin' THEN UPDATE vehicles SET vin='ANOTHER-CHASSIS' WHERE id=md5('watch')::uuid;
      ELSIF k='watcher owned' THEN UPDATE vehicles SET owner_id=md5('someone')::uuid WHERE id=md5('watch')::uuid;
      ELSIF k='other post' THEN UPDATE vehicles SET origin_metadata=origin_metadata||'{"external_id":"55556"}' WHERE id=md5('watch')::uuid;
      ELSIF k='other lot' THEN UPDATE vehicles SET listing_url=lot()||'-4' WHERE id=md5('watch')::uuid;
      ELSIF k='watcher sold' THEN UPDATE vehicles SET sale_price=23800 WHERE id=md5('watch')::uuid;
      ELSIF k='wrong watcher' THEN UPDATE vehicle_observations SET vehicle_match_signals=vehicle_match_signals||jsonb_build_object('monitor_vehicle_id',md5('car')::uuid);
      ELSIF k='edited report' THEN UPDATE vehicle_observations SET structured_data=jsonb_set(structured_data,'{public_live_frame,data,comment,wasEdited}','true');
      ELSIF k='bid counts differ' THEN UPDATE auction_events SET total_bids=8;
      ELSIF k='lot still running' THEN
        UPDATE vehicle_events SET event_status='active',final_price=NULL,sold_at=NULL WHERE id=md5('current')::uuid;
        UPDATE auction_events SET outcome='live',winning_bid=NULL;
      ELSIF k='second report' THEN
        INSERT INTO vehicle_observations SELECT (jsonb_populate_record(o,jsonb_build_object('id',md5('another')::uuid))).* FROM vehicle_observations o;
      ELSIF k='private car' THEN UPDATE vehicles SET is_public=false WHERE id=md5('car')::uuid;
      END IF;
      ASSERT seen('car')->>'priceLabel'='original', outcome||': '||k;
      kept:=kept+1;
    END LOOP;
  END LOOP;

  -- A running lot reads the same whether or not its watcher was merged early.
  PERFORM load_lot('reserve_not_met','2 seconds');
  UPDATE vehicle_events SET event_status='active' WHERE id=md5('current')::uuid;
  UPDATE auction_events SET outcome='live';
  before_merge:=seen('car');
  ASSERT before_merge->>'priceLabel'='original';
  PERFORM merge_watcher('watch',closed_at()-interval '1 hour');
  ASSERT seen('car')=before_merge;
  RAISE NOTICE '% merged pairs show the unmerged header, % other cases keep the ordinary one', same, kept;
END
$contract$;

-- 3. The same car on two lots, each with its own watcher. Lot A closed at $15,000 in December 2023, lot B at $24,000 in June 2024.
CREATE FUNCTION as_lot_a(j jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE s text:=j::text; r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES ('1988-test-car-3','1988-test-car-2'),('55555','44444'),('24,000','15,000'),('24000','15000'),('23800','14800'),
      ('2024-06-01T20:0','2023-12-01T20:0'),('2024-06-01T19:','2023-12-01T19:'),('1717272002','1701460802'),('06/01/24','12/01/23'),
      (md5('watch')::uuid::text,md5('watch a')::uuid::text),(md5('current')::uuid::text,md5('current a')::uuid::text),
      (md5('result')::uuid::text,md5('result a')::uuid::text),(md5('witness')::uuid::text,md5('witness a')::uuid::text)) x(was,now_is) LOOP
    s:=replace(s,r.was,r.now_is);
  END LOOP;
  RETURN s::jsonb;
END $$;
DO $twice$
DECLARE merged_a boolean; merged_b boolean; lot_a jsonb; lot_b jsonb; first_a jsonb; first_b jsonb; running jsonb;
BEGIN
  SET LOCAL timezone='UTC';
  FOR merged_a, merged_b IN SELECT * FROM (VALUES (false,false),(true,false),(false,true),(true,true)) m LOOP
    -- Only lot A has closed.
    PERFORM load_lot('reserve_not_met','2 seconds');
    CREATE TEMP TABLE held_v AS SELECT * FROM vehicles; CREATE TEMP TABLE held_e AS SELECT * FROM vehicle_events;
    CREATE TEMP TABLE held_a AS SELECT * FROM auction_events; CREATE TEMP TABLE held_o AS SELECT * FROM vehicle_observations;
    TRUNCATE vehicles, vehicle_events, auction_events, vehicle_observations;
    INSERT INTO vehicles SELECT (jsonb_populate_record(v,as_lot_a(to_jsonb(v)))).* FROM held_v v;
    INSERT INTO vehicle_events SELECT (jsonb_populate_record(e,as_lot_a(to_jsonb(e)))).* FROM held_e e;
    INSERT INTO auction_events SELECT (jsonb_populate_record(a,as_lot_a(to_jsonb(a)))).* FROM held_a a;
    INSERT INTO vehicle_observations SELECT (jsonb_populate_record(o,as_lot_a(to_jsonb(o)))).* FROM held_o o;
    IF merged_a THEN PERFORM merge_watcher('watch a',timestamptz '2023-12-02T20:00:00Z'); END IF;
    lot_a:=seen('car');
    ASSERT lot_a#>>'{price,value}'='15000' AND lot_a#>>'{header_form,evidence,tracker_id}'=md5('watch a')::uuid::text
       AND lot_a#>>'{header_form,items,0,value,on}'='2023-12-01', lot_a::text;
    -- Lot B is running: its watcher is live, the car still carries lot A.
    INSERT INTO vehicles SELECT * FROM held_v WHERE id=md5('watch')::uuid;
    INSERT INTO vehicle_events SELECT (jsonb_populate_record(e,'{"event_status":"active"}')).* FROM held_e e WHERE id=md5('current')::uuid;
    running:=seen('car');
    ASSERT running->>'priceLabel'='original';
    -- Lot B closes and moves the car's own columns on.
    UPDATE vehicle_events SET event_status='ended' WHERE id=md5('current')::uuid;
    INSERT INTO auction_events SELECT * FROM held_a; INSERT INTO vehicle_observations SELECT * FROM held_o;
    UPDATE vehicles SET high_bid=24000, auction_end_date='2024-06-01T20:00:00Z' WHERE id=md5('car')::uuid;
    IF merged_b THEN PERFORM merge_watcher('watch'); END IF;
    lot_b:=seen('car');
    ASSERT lot_b#>>'{price,value}'='24000' AND lot_b#>>'{header_form,evidence,tracker_id}'=md5('watch')::uuid::text
       AND lot_b#>>'{header_form,items,0,value,on}'='2024-06-01', lot_b::text;
    first_a:=coalesce(first_a,lot_a); first_b:=coalesce(first_b,lot_b);
    ASSERT lot_a=first_a AND lot_b=first_b, format('merged a %s, merged b %s',merged_a,merged_b);
    -- The earlier lot keeps its own close, and its watcher cannot stand in for the later lot's.
    ASSERT (SELECT ended_at='2023-12-01T20:00:00Z' AND current_price=15000 FROM vehicle_events WHERE id=md5('current a')::uuid);
    UPDATE vehicle_observations SET vehicle_match_signals=vehicle_match_signals||jsonb_build_object('monitor_vehicle_id',md5('watch a')::uuid) WHERE id=md5('witness')::uuid;
    ASSERT seen('car')->>'priceLabel'='original';
    DROP TABLE held_v, held_e, held_a, held_o;
  END LOOP;
  RAISE NOTICE 'Two lots of one car keep their own closes, whichever watcher is merged';
END
$twice$;

\ir ../rollbacks/20261231005310_profile_close_header_merged_tracker_down.sql
\ir ../rollbacks/20261231005310_profile_close_header_merged_tracker_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure)=current_setting('test.previous_profile');
  ASSERT has_function_privilege('anon','public.vehicle_profile_read(uuid)','execute');
END $$;
