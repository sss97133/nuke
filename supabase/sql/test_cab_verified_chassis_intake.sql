-- Reuse the pre-1981 writer fixture in a fresh disposable contract DB only.
\ir test_cab_retained_chassis_claims.sql
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
-- Reset this test's four synthetic claims and emulate the optional rule body.
TRUNCATE public.vehicle_identifiers;
DROP FUNCTION public.identifier_rule_for_vehicle(text,text,text,text,integer,text);
CREATE FUNCTION public.identifier_rule_for_vehicle(text,text,text,text,integer,text)
RETURNS TABLE(rule_status text,body_style text) LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN $1='Volkswagen' THEN 'out_of_range' WHEN $1='Porsche' THEN 'in_range' ELSE 'no_rule' END,
         CASE WHEN EXISTS (SELECT FROM fixture WHERE chassis=$4 AND fault='body') THEN 'COUPE' END
$$;

ALTER TABLE public.vehicles ADD COLUMN created_at timestamptz;
UPDATE public.vehicles v SET created_at=f.captured+interval '1 second' FROM fixture f WHERE f.vehicle=v.id;
ALTER TABLE public.auction_events ADD COLUMN outcome text DEFAULT 'reserve_not_met',ADD COLUMN auction_end_date timestamptz;
UPDATE public.auction_events a SET auction_end_date=f.captured-interval '2 days' FROM fixture f WHERE a.vehicle_id=f.vehicle;
CREATE OR REPLACE VIEW public.vehicle_events AS
SELECT event_id id,vehicle vehicle_id,url source_url,lot source_listing_id,'cars_and_bids' AS source_platform,
       NULL::uuid duplicate_of_event_id,NULL::uuid merged_from_vehicle_id,'reserve_not_met' event_status FROM fixture;
CREATE TABLE public.source_targets AS
  SELECT row_number() OVER (ORDER BY lot) id,url listing_url,'cars-and-bids' source_slug,captured-interval '2 days' sale_at FROM fixture;
CREATE TABLE public.import_queue AS
  SELECT gen_random_uuid() id, f.vehicle AS vehicle_id, f.url listing_url, jsonb_build_object('target_id',t.id) raw_data,
      'carsandbids-targets:1' extractor_version,'960d1c7f-f711-4f95-9eb5-8e57833f7e0a'::uuid source_id,
      'complete' status,NULL::text revision_reason,NULL::text locked_by,NULL::uuid snapshot_id,
      captured-interval '13 seconds' created_at,NULL::timestamptz last_attempt_at,captured+interval '12 seconds' processed_at
    FROM fixture f JOIN source_targets t ON f.url=t.listing_url;
CREATE TABLE page_bytes AS
  SELECT f.snapshot id,'<a href="'||f.url||'#">Auctions</a><h1>'||f.yr||' '||f.marque||' '||f.model||
     '</h1><div class="cnb-details-quick-facts"><dl><dt>Make</dt><dd>'||f.marque||'</dd><dt>Model</dt><dd>'||
     f.model||'</dd><dt>VIN</dt><dd>'||f.chassis||'</dd></dl></div>' AS html FROM fixture f;
UPDATE public.listing_page_snapshots p SET html=b.html FROM page_bytes b WHERE p.id=b.id;
CREATE OR REPLACE FUNCTION pg_temp.rehash() RETURNS void LANGUAGE sql AS $$
 UPDATE public.listing_page_snapshots SET html_sha256=encode(sha256(convert_to(html,'UTF8')),'hex');
 UPDATE fixture f SET sha=p.html_sha256 FROM public.listing_page_snapshots p WHERE p.id=f.snapshot;
$$;
SELECT pg_temp.rehash();
\ir ../migrations/20261222075502_cab_verified_chassis_intake.sql
\ir ../migrations/20261222075502_cab_verified_chassis_intake.sql
CREATE FUNCTION pg_temp.try_claims() RETURNS integer LANGUAGE sql AS $$
  SELECT count(*)::integer FROM fixture f JOIN import_queue l ON f.vehicle=l.vehicle_id
    WHERE public.land_cab_retained_chassis(l.id,f.vehicle,f.observation,f.snapshot,f.sha)
$$;
DO $$ BEGIN
  ASSERT has_function_privilege('service_role','public.land_cab_retained_chassis(uuid,uuid,uuid,uuid,text)','execute');
  ASSERT NOT has_function_privilege('anon','public.land_cab_retained_chassis(uuid,uuid,uuid,uuid,text)','execute');
  ASSERT NOT has_function_privilege('authenticated','public.land_cab_retained_chassis(uuid,uuid,uuid,uuid,text)','execute');
  ASSERT NOT (SELECT prosecdef FROM pg_proc WHERE oid='public.land_cab_retained_chassis(uuid,uuid,uuid,uuid,text)'::regprocedure);
  ASSERT NOT EXISTS (SELECT FROM vehicle_identifiers), 'manifest must not match unrelated fixtures';
  UPDATE listing_page_snapshots SET html=html||' ';
  ASSERT pg_temp.try_claims()=0,'changed bytes';
  UPDATE listing_page_snapshots SET html=rtrim(html)||'<dt>VIN</dt><dd>OTHER99</dd>';
  PERFORM pg_temp.rehash();
  ASSERT pg_temp.try_claims()=0,'competing field';
  UPDATE listing_page_snapshots p SET html=replace(b.html,'cnb-details-quick-facts','other-car') FROM page_bytes b WHERE p.id=b.id;
  PERFORM pg_temp.rehash();
  ASSERT pg_temp.try_claims()=0,'outside the native quick facts';
  UPDATE listing_page_snapshots p SET html=b.html FROM page_bytes b WHERE p.id=b.id;
  PERFORM pg_temp.rehash();
  UPDATE source_targets SET listing_url=lower(listing_url);
  ASSERT pg_temp.try_claims()=0,'wrong case-sensitive target';
  UPDATE source_targets t SET listing_url=l.listing_url FROM import_queue l WHERE l.raw_data->>'target_id'=t.id::text;
  UPDATE import_queue SET snapshot_id=gen_random_uuid();
  ASSERT pg_temp.try_claims()=0,'contradictory capture';
  UPDATE import_queue SET snapshot_id=NULL,last_attempt_at=processed_at;
  ASSERT pg_temp.try_claims()=0,'prior capture';
  UPDATE import_queue SET last_attempt_at=NULL,status='revision',revision_reason='bad_data';
  ASSERT pg_temp.try_claims()=0,'held identities';
  UPDATE import_queue SET revision_reason='thin_landing';
  UPDATE fixture SET fault='superseded' WHERE marque='Oldsmobile';
  UPDATE fixture SET fault='body' WHERE marque='Porsche';
  UPDATE fixture_vehicles SET vin='KEEP' WHERE make='Volkswagen';
  UPDATE import_queue l SET processed_at=l.processed_at+interval '10 minutes' FROM fixture f WHERE f.vehicle=l.vehicle_id AND f.marque='Turner';
  ASSERT pg_temp.try_claims()=0,'withdrawal, body inference, existing VIN or stale queue';
  UPDATE fixture SET fault='ok';
  UPDATE fixture_vehicles SET vin=NULL WHERE make='Volkswagen';
  UPDATE import_queue l SET processed_at=f.captured+interval '14 seconds',snapshot_id=f.snapshot FROM fixture f WHERE f.vehicle=l.vehicle_id;
  CREATE TEMP TABLE protected AS SELECT * FROM public.vehicles;
  CREATE TEMP TABLE queue_before AS SELECT * FROM public.import_queue;
  ASSERT pg_temp.try_claims()=4,'all qualified at the existing writer';
  ASSERT pg_temp.try_claims()=0,'replay safe';
  ASSERT (SELECT count(*) FROM vehicle_identifiers i JOIN fixture f ON i.vehicle_id=f.vehicle
    WHERE i.run_id=f.snapshot AND i.quote='VIN '||f.chassis AND i.source_url=f.url
      AND i.source_kind='listing_text' AND i.kind='chassis' AND i.value=f.chassis)=4;
  ASSERT NOT EXISTS (TABLE protected EXCEPT TABLE public.vehicles);
  ASSERT NOT EXISTS (TABLE queue_before EXCEPT TABLE public.import_queue);
END $$;
