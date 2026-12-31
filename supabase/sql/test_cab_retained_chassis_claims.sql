-- Synthetic labels, with the reviewed IDs only. The test covers a shared
-- number, an out-of-range claim and a five-character identifier.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
CREATE TABLE fixture AS
WITH reviewed(lot,vehicle,auction,event_id,observation,snapshot,sha,chassis,yr,marque,model) AS (VALUES
  ('KVQ42wEl','396281b2-425d-4d40-bc50-4df2c1134e2e'::uuid,'8e97adf2-1f10-4627-a5d4-125c0965c412'::uuid,'32da431b-7992-47a3-b6fe-3572f0f0d775'::uuid,
   '56586556-cfdf-4ca9-930b-b5a238f04ebc'::uuid,'5ad929fa-6107-4d09-b727-9a72149742c1'::uuid,'140cc79894e5d6306866d8f4613f3a7da9bbb9807de13b7de7e6b9054726b2ee',
   'Z12500001',1950,'Oldsmobile','Rocket 88 Sedan'),
  ('K1mbwdlM','4d5cefa9-843e-427d-9cd6-8382dbba612a','9974d41a-b380-457d-ab43-b4a596505365','971ae8ac-54bb-4d45-b8d1-c166ebda49f1',
   '007e9a9a-ca91-439c-aae7-e497dbf88b27','72ca7e26-1cd3-473a-87a9-08c6bd654574','b5518ba11615b465fefb32264458c23b50580bc1fff53f4ee8d3ba235e5fa65e',
   'Y179999990',1976,'Porsche','914 2.0'),
  ('36dl8Azl','e94a75b2-cc1d-4a96-8d87-c11c70b5d025','91cf75a1-4b9e-4e29-8b0d-ed3f98e06b86','ca93c159-429a-49a2-b533-ddc95bbd7c14',
   '4c95b085-f5dc-4242-8baa-c0a4527739bd','3345fa14-187a-420f-aa41-f14c0d507fb4','b18eadf208977ca9d49245a870ba5108f61c1e94e94df4af37e016cf0ff9c118',
   'XN000057',1974,'Volkswagen','Type 2 Kombi 23-Window Bus Conversion'),
  ('9WgX1WN1','ca6c91ae-d930-48b4-89b2-60461c3e5f1e','25a6cfda-3cfb-42c0-8996-35f33e4e50be','8356d217-7f37-4759-bda5-0e89c8cb0a93',
   '12968479-bc9d-4768-80a6-c503cfab1e04','ee78394e-eac5-4ac0-ba15-c3071ab5a983','b2d1e1fc8e5fe69f3db8cc77ceab5055fc10f205b4a9bed287bd2d749edc8241',
   '59045',1957,'Turner','803 Roadster')
)
SELECT x.*,'https://carsandbids.com/auctions/'||lot||'/example' AS url,
       '2026-12-19 10:10:00+00'::timestamptz AS captured,'ok'::text AS fault FROM reviewed x;

CREATE TABLE public.vehicles AS
SELECT vehicle id,url listing_url,url||'/' discovery_url,yr AS year,marque make,model,'CAR' canonical_vehicle_type,
       'active' status,true is_public,'vehicle' listing_kind,NULL::uuid merged_into_vehicle_id,NULL::timestamptz deleted_at,
       NULL::text vin,NULL::text vin_source,NULL::uuid vin_source_image_id,NULL::uuid user_id,NULL::uuid owner_id,
       NULL::uuid created_by_user_id,NULL::uuid imported_by,NULL::uuid uploaded_by,false ownership_verified,
       'not_sold' sale_status,'reserve_not_met' auction_outcome,24000 high_bid,NULL::numeric sale_price,
       'COUPE' canonical_body_style,NULL::text numbers_state,NULL::boolean is_replica
  FROM fixture;
ALTER TABLE public.vehicles ADD PRIMARY KEY(id);
CREATE VIEW fixture_vehicles AS SELECT * FROM public.vehicles;
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY);
CREATE TABLE public.auction_events AS
SELECT auction id,vehicle vehicle_id,url source_url,lot source_listing_id,'cars_and_bids' AS source,
       captured+interval '8 seconds' scraped_at,NULL::uuid duplicate_of,NULL::uuid merged_from_vehicle_id FROM fixture;
CREATE VIEW public.vehicle_events AS
SELECT event_id id,vehicle vehicle_id,url source_url,lot source_listing_id,'cars_and_bids' AS source_platform,
       NULL::uuid duplicate_of_event_id,NULL::uuid merged_from_vehicle_id FROM fixture;
CREATE VIEW public.observation_sources AS SELECT 1 id,'cars-and-bids' slug;
CREATE VIEW public.vehicle_observations AS
SELECT observation id,vehicle vehicle_id,1 source_id,url source_url,lot source_identifier,
       'listing' kind,'dom_parse' extraction_method,fault='superseded' is_superseded,
       captured+interval '1 second' observed_at,
       jsonb_build_object('year',yr,'make',marque,'model',model) structured_data,
       jsonb_build_object('raw',jsonb_build_object('source_captured_at',captured+interval '1 second')) extraction_metadata
  FROM fixture;
CREATE TABLE public.listing_page_snapshots AS
SELECT snapshot id,url||'/' listing_url,captured fetched_at,true success,200 http_status,
       'carsandbids' platform,'firecrawl' fetch_method,sha html_sha256,
       '<h1>'||yr||' '||marque||' '||model||'</h1><dl><dt>VIN</dt><dd>'||chassis||'</dd></dl>' AS html
  FROM fixture;
CREATE TABLE public.vehicle_vin_evidence(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.field_evidence(vehicle_id uuid REFERENCES public.vehicles(id),field_name text);
CREATE TABLE public.superseded_rows(source_table text,row_id uuid,row_data jsonb);
CREATE TABLE public.vehicle_ownerships(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.ownership_verifications(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_user_permissions(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_documents(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_identifiers(
  vehicle_id uuid REFERENCES public.vehicles(id),kind text,value text,value_norm text GENERATED ALWAYS AS (upper(value)) STORED,
  source_url text,source_kind text,rule_status text,quote text,extractor text,run_id uuid,source_image_id uuid REFERENCES public.vehicle_images(id),
  superseded_at timestamptz,confidence numeric
);

-- Match the identifier writer's interface, including its response shape.
CREATE FUNCTION public.identifier_rule_for_vehicle(text,text,text,text,integer,text)
RETURNS TABLE(rule_status text) LANGUAGE sql STABLE AS $$
 SELECT CASE WHEN $1='Volkswagen' THEN 'out_of_range' ELSE 'no_rule' END
$$;
CREATE FUNCTION public.land_identifier_claims(uuid,jsonb,text,text,text,uuid,uuid)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c jsonb := $2#>'{identifiers,0}';
BEGIN
  ASSERT jsonb_array_length($2->'identifiers')=1 AND $5='listing_text' AND $6 IS NULL;
  ASSERT $2=jsonb_build_object('identifiers',jsonb_build_array(c));
  ASSERT c->>'kind'='chassis' AND (c->>'confidence')::numeric=0.75;
  INSERT INTO public.vehicle_identifiers
     (vehicle_id,kind,value,source_url,source_kind,rule_status,quote,extractor,run_id,confidence)
  SELECT $1,c->>'kind',c->>'value',$3,$5,r.rule_status,c->>'quote',$4,$7,(c->>'confidence')::numeric
    FROM fixture f
   CROSS JOIN LATERAL public.identifier_rule_for_vehicle(f.marque,f.model,'chassis',f.chassis,f.yr,'CAR') r
   WHERE f.vehicle=$1;
  RETURN '{"status":"ok","field_evidence":0,"identifiers":1}';
END $$;

UPDATE public.listing_page_snapshots SET html_sha256=encode(sha256(convert_to(html,'UTF8')),'hex');
UPDATE fixture f SET sha=p.html_sha256 FROM public.listing_page_snapshots p WHERE p.id=f.snapshot;
-- Real pins cannot authorize these synthetic pages.
\ir ../migrations/20261222065325_cab_retained_chassis_claims.sql
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.vehicle_identifiers); END $$;
CREATE VIEW test_manifest AS
SELECT jsonb_agg(jsonb_build_object('lot',lot,'vehicle',vehicle,'auction',auction,
                 'event_id',event_id,'observation',observation,'snapshot',snapshot,'sha',sha)) AS body
  FROM fixture;

-- A typed claim may not replace an existing value or a superseded source.
-- Even when the stored hash is unchanged, byte drift must fail closed.
UPDATE public.listing_page_snapshots SET html=html||' ';
SELECT pg_temp.land_cab_chassis_review(body) FROM test_manifest;
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.vehicle_identifiers); END $$;
UPDATE public.listing_page_snapshots SET html=rtrim(html);

UPDATE fixture_vehicles SET vin='ORIGINAL' WHERE make='Oldsmobile';
UPDATE fixture SET fault='superseded' WHERE marque='Porsche';
UPDATE public.listing_page_snapshots SET html_sha256='different'
 WHERE id=(SELECT snapshot FROM fixture WHERE marque='Volkswagen');
UPDATE public.listing_page_snapshots SET html=html||'<dt>VIN</dt><dd>OTHER</dd>'
 WHERE id=(SELECT snapshot FROM fixture WHERE marque='Turner');
UPDATE public.listing_page_snapshots SET html_sha256=encode(sha256(convert_to(html,'UTF8')),'hex')
 WHERE id=(SELECT snapshot FROM fixture WHERE marque='Turner');
UPDATE fixture f SET sha=p.html_sha256 FROM public.listing_page_snapshots p WHERE p.id=f.snapshot AND f.marque='Turner';
SELECT pg_temp.land_cab_chassis_review(body) FROM test_manifest;
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.vehicle_identifiers); END $$;

UPDATE fixture_vehicles SET vin=NULL;
UPDATE fixture SET fault='ok';
UPDATE public.listing_page_snapshots p SET html_sha256=f.sha,html=split_part(p.html,'</dl>',1)||'</dl>'
  FROM fixture f WHERE p.id=f.snapshot;
UPDATE public.listing_page_snapshots SET html_sha256=encode(sha256(convert_to(html,'UTF8')),'hex');
UPDATE fixture f SET sha=p.html_sha256 FROM public.listing_page_snapshots p WHERE p.id=f.snapshot;
INSERT INTO public.vehicle_ownerships SELECT vehicle FROM fixture WHERE marque='Oldsmobile';
INSERT INTO public.field_evidence SELECT vehicle,'vin' FROM fixture WHERE marque='Porsche';
INSERT INTO public.superseded_rows SELECT 'vehicles',vehicle,'{"field":"vin"}' FROM fixture WHERE marque='Volkswagen';
UPDATE public.auction_events SET scraped_at=scraped_at+interval '2 days' WHERE source_listing_id='9WgX1WN1';
SELECT pg_temp.land_cab_chassis_review(body) FROM test_manifest;
DO $$ BEGIN ASSERT NOT EXISTS (SELECT FROM public.vehicle_identifiers); END $$;

TRUNCATE public.vehicle_ownerships,public.field_evidence,public.superseded_rows;
UPDATE public.auction_events SET scraped_at=scraped_at-interval '2 days' WHERE source_listing_id='9WgX1WN1';
-- An existing number on a separate vehicle cannot redirect the source.
INSERT INTO fixture_vehicles (id,vin,make,year)
SELECT gen_random_uuid(),chassis,marque,yr FROM fixture WHERE marque='Porsche';
CREATE TABLE before_vehicles AS SELECT * FROM public.vehicles;
SELECT pg_temp.land_cab_chassis_review(body) FROM test_manifest;
CREATE TABLE after_one AS SELECT * FROM public.vehicle_identifiers;
SELECT pg_temp.land_cab_chassis_review(body) FROM test_manifest;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM public.vehicle_identifiers)=4;
  ASSERT (SELECT count(*) FROM public.vehicle_identifiers i JOIN fixture f ON f.vehicle=i.vehicle_id
           WHERE i.kind='chassis' AND i.value=f.chassis AND i.quote='VIN '||f.chassis AND i.source_url=f.url
             AND i.source_kind='listing_text' AND i.source_image_id IS NULL AND i.superseded_at IS NULL
             AND i.rule_status=CASE WHEN f.marque='Volkswagen' THEN 'out_of_range' ELSE 'no_rule' END)=4;
  ASSERT NOT EXISTS ((SELECT * FROM public.vehicle_identifiers EXCEPT SELECT * FROM after_one)
                    UNION ALL (SELECT * FROM after_one EXCEPT SELECT * FROM public.vehicle_identifiers));
  ASSERT NOT EXISTS ((SELECT * FROM public.vehicles EXCEPT SELECT * FROM before_vehicles)
                    UNION ALL (SELECT * FROM before_vehicles EXCEPT SELECT * FROM public.vehicles));
END $$;
