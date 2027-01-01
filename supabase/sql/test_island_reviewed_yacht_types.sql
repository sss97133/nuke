-- Fresh local PostgreSQL. Reuse the production reader and exercise the source embargo first.
\set ON_ERROR_STOP on
\ir test_island_positions_end_with_source_terms.sql
\ir ../migrations/20261230195700_island_reviewed_yacht_types.sql
CREATE TEMP TABLE vessels_before AS SELECT to_jsonb(v) j FROM public.v_island_vessel v;
\ir ../migrations/20270101053000_island_vessel_seasons_read_once.sql
DO $$ BEGIN
  IF EXISTS (SELECT j FROM vessels_before EXCEPT ALL SELECT to_jsonb(v) FROM public.v_island_vessel v)
     OR EXISTS (SELECT to_jsonb(v) FROM public.v_island_vessel v EXCEPT ALL SELECT j FROM vessels_before) THEN
    RAISE EXCEPTION 'reading the seasons once changed a row of v_island_vessel';
  END IF;
END $$;

BEGIN;
DO $$
DECLARE d uuid; book uuid;
BEGIN
  INSERT INTO island.document (path, sha1, byte_size) VALUES ('radio.gz',repeat('3',40),15) RETURNING id INTO d;
  INSERT INTO island.document (path, sha1, byte_size)
  VALUES ('scripts/island/reviewed_yacht_types.json',repeat('4',40),154) RETURNING id INTO book;
  PERFORM public.island_land_vessel_reads(jsonb_build_array(jsonb_build_object('box','bay','fetched_at',now(),
     'bbox',jsonb_build_array(17.84,-62.95,17.98,-62.77),'status','ok','vessels',7,'newest_seen',now()-interval '10 minutes','document_id',d)));
  PERFORM public.island_land_vessels(jsonb_agg(jsonb_build_object('mmsi', m, 'imo', i, 'name', nm, 'ais_type', code,
     'length_m', size, 'beam_m', 10, 'heard_at', now(), 'document_id', d)))
  FROM (VALUES (1, 1009120, 'TWIN', 90, 90), (2, NULL, 'TWIN', 37, 27), (3, 9800350, 'TYPE MISSING', NULL, 79),
     (4, 9779082, 'SUPPLY', 99, 55), (5, 9802798, 'TOO SMALL', 90, 17), (981000007, 9799020,'TENDER',99,75),
     (7, 9880776, 'NO CLASS CHECK', 90, 112), (8,1010129,'WRONG IMO',89,75)) t(m, i, nm, code, size);
  PERFORM public.island_land_vessel_positions(jsonb_agg(jsonb_build_object('mmsi', m,'seen',now()-interval '10 minutes',
     'lat',17.9,'lon',-62.86,'heading',31,'method','poll','document_id',d,'source','station','credit','Station',
     'position_at',now()-interval '16 hours','to_bow',16,'to_stern',CASE m WHEN 1 THEN 74 WHEN 2 THEN 11 ELSE 62 END,
     'to_port',4,'to_starboard',6)))
  FROM unnest(ARRAY[1,2,3,4,5,981000007,7,8]) AS m;
  ASSERT (SELECT count(*)=1 FROM public.v_island_vessel), 'the name alone never adds a hull';
  PERFORM public.island_land_vessel_profiles(jsonb_agg(jsonb_build_object('vessel_key','imo:'||i,
    'source_name','Registry','source_url','https://fixture.test/'||i,'source_imo',si,'source_length_m',length_m,
    'rig','motor','read_date',current_date,'document_id',CASE WHEN i=9880776 THEN d ELSE book END)))
  FROM (VALUES (1009120,1009120,82),(9800350,9800350,79),(9802798,9802798,50),(9799020,9799020,75),
    (9880776,9880776,112),(1010129,9521069,75)) t(i,si,length_m);
  ASSERT (SELECT count(*)=3 AND count(*) FILTER(WHERE name='TWIN')=2 FROM public.v_island_vessel),
    'two namesakes and one yacht with missing type, excluding the private boat, tender and unverified records';
  ASSERT (SELECT yachts_24m=3 AND yachts_60m=2 FROM public.v_island_vessel_day), 'day totals use the same gate';
  ASSERT (SELECT ais_type=90 AND length_m=90 FROM island.vessel WHERE imo=1009120), 'the broadcast remains original';
  ASSERT (SELECT profile_length_m=82 AND length_m=90 FROM public.v_island_vessel WHERE name='TWIN' AND length_m=90),
    'different lengths stay separate';
  ASSERT (SELECT fix_at=now()-interval '16 hours' AND last_heard=now()-interval '10 minutes'
      AND ais_reference_m=ARRAY[16,74,4,6]::smallint[] FROM public.v_island_vessel WHERE name='TWIN' AND length_m=90),
    'position time, signal and antenna remain distinct';
  ASSERT (SELECT fix_at IS NOT NULL AND ais_reference_m IS NULL FROM public.v_island_vessel WHERE name='TYPE MISSING'),
    'a different hull size cannot shift the marker';
  BEGIN
    PERFORM public.island_land_vessel_positions(jsonb_build_array(jsonb_build_object('mmsi',1,'seen',now(),'lat',17.9,
      'lon',-62.86,'method','poll','document_id',d,'source','station','position_at',now()+interval '1 hour')));
    RAISE EXCEPTION 'a future fix was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    PERFORM public.island_land_vessel_positions(jsonb_build_array(jsonb_build_object('mmsi',2,'seen',now(),'lat',17.9,
      'lon',-62.86,'method','poll','document_id',d,'source','station','to_bow',16,'to_stern',11,'to_port',4)));
    RAISE EXCEPTION 'an incomplete reference was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  PERFORM public.island_land_vessel_positions(jsonb_build_array(jsonb_build_object('mmsi',1,'seen',now(),'lat',18.1,
     'lon',-63.01,'heading',14,'method','poll','document_id',d,'source','station','credit','Station')));
  ASSERT (SELECT count(*)=1 FROM public.v_island_vessel WHERE presence='left' AND name='TWIN' AND length_m=90),
    'a later report outside the box ends only that visit';
  ASSERT (SELECT fix_at IS NULL AND ais_reference_m IS NULL FROM public.v_island_vessel WHERE presence='left'),
    'a previous visit must not publish the location reference';
  ASSERT (SELECT ais_reference_m=ARRAY[16,11,4,6]::smallint[] FROM public.v_island_vessel WHERE length_m=27),
    'the complete fix of a namesake remains available';
  UPDATE island.vessel_source SET share_ends_on=(now() AT TIME ZONE 'America/St_Barthelemy')::date,
    terms_url='https://fixture.test/terms' WHERE code='station';
  ASSERT (SELECT count(lat)=0 AND count(lon)=0 AND count(heading)=0 AND count(fix_at)=0 AND count(ais_reference_m)=0 FROM public.v_island_vessel), 'source expiry';
END
$$;
SET LOCAL ROLE anon;
DO $$ BEGIN
  ASSERT (SELECT count(*)=3 FROM public.v_island_vessel);
  ASSERT (SELECT yachts_24m=3 FROM public.v_island_vessel_day);
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT NOT has_function_privilege('anon','public.island_land_vessel_positions(jsonb)','EXECUTE');
  ASSERT has_function_privilege('service_role','public.island_land_vessel_positions(jsonb)','EXECUTE');
  ASSERT NOT has_table_privilege('anon','island.vessel_position','SELECT');
  ASSERT NOT has_table_privilege('anon','public.v_island_vessel','UPDATE');
END $$;
ROLLBACK;
