-- These dedicated labels in the lot's quick facts were skipped by the
-- eleven-character minimum. All 18 original page bodies were hash-verified.
-- Each label is one listing claim. The writer applies the current model,
-- year and type rules, including a range conflict. Three numbers also appear
-- on other profiles. Never project a VIN, infer an owner or merge vehicles.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '1s';

-- Session-local, invoker rights. Exercise this same code on synthetic pages.
CREATE OR REPLACE FUNCTION pg_temp.land_cab_chassis_review(p_manifest jsonb)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog, public, pg_temp AS $apply$
DECLARE
  batch CONSTANT uuid := 'd2982aa3-05ab-4e7b-a699-c1c16b6dd95b';
  seen uuid[] := '{}';
  c record;
  receipt jsonb;
BEGIN
  IF jsonb_array_length(p_manifest)>18 THEN RAISE EXCEPTION 'Unexpected chassis batch'; END IF;
  FOR c IN
  SELECT x.*,q.chassis,v.year AS yr,v.make AS marque,v.model,a.source_url AS url,v.sale_status,v.auction_outcome,v.high_bid,v.sale_price,
         v.canonical_body_style,v.numbers_state,v.is_replica,r.rule_status
    FROM jsonb_to_recordset(p_manifest) AS x(lot text,vehicle uuid,auction uuid,event_id uuid,
                                             observation uuid,snapshot uuid,sha text)
    JOIN public.vehicles v ON v.id=x.vehicle
    JOIN public.auction_events a ON a.id=x.auction AND a.vehicle_id=v.id
    JOIN public.vehicle_events e ON e.id=x.event_id AND e.vehicle_id=v.id
    JOIN public.vehicle_observations o ON o.id=x.observation AND o.vehicle_id=v.id
    JOIN public.observation_sources s ON s.id=o.source_id AND s.slug='cars-and-bids'
    JOIN public.listing_page_snapshots p ON p.id=x.snapshot
   CROSS JOIN LATERAL (SELECT split_part(split_part(p.html,'<dt>VIN</dt><dd>',2),'</dd>',1) AS chassis) q
   CROSS JOIN LATERAL public.identifier_rule_for_vehicle(
      v.make,v.model,'chassis',q.chassis,v.year,v.canonical_vehicle_type) r
   WHERE v.status='active' AND v.is_public AND v.listing_kind='vehicle'
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
     AND v.year BETWEEN 1886 AND 1980
     AND v.vin IS NULL AND v.vin_source IS NULL AND v.vin_source_image_id IS NULL
     AND v.user_id IS NULL AND v.owner_id IS NULL AND v.created_by_user_id IS NULL
     AND v.imported_by IS NULL AND v.uploaded_by IS NULL AND v.ownership_verified IS NOT TRUE
     AND v.listing_url=a.source_url AND lower(rtrim(v.discovery_url,'/'))=lower(a.source_url)
     AND a.source='cars_and_bids' AND a.source_listing_id=x.lot
     AND a.source_url LIKE 'https://carsandbids.com/auctions/'||x.lot||'/%'
     AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL
     AND e.source_url=a.source_url AND e.source_listing_id=x.lot AND e.source_platform=a.source
     AND e.duplicate_of_event_id IS NULL AND e.merged_from_vehicle_id IS NULL
     AND o.source_url=a.source_url AND o.source_identifier=x.lot AND o.kind='listing'
     AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE
     AND o.structured_data->>'year'=v.year::text AND o.structured_data->>'make'=v.make
     AND o.structured_data->>'model'=v.model AND o.structured_data->>'vin' IS NULL
     AND (o.extraction_metadata#>>'{raw,source_captured_at}')::timestamptz=o.observed_at
     AND p.platform='carsandbids' AND p.success AND p.http_status=200 AND p.fetch_method='firecrawl'
     AND p.listing_url IN (a.source_url,a.source_url||'/') AND p.html_sha256=x.sha
     AND encode(sha256(convert_to(p.html,'UTF8')),'hex')=x.sha
     AND o.observed_at BETWEEN p.fetched_at AND p.fetched_at+interval '5 seconds'
     AND a.scraped_at BETWEEN p.fetched_at AND p.fetched_at+interval '30 seconds'
     AND q.chassis ~ '^[A-Z0-9]{5,10}$' AND q.chassis ~ '[0-9]' AND q.chassis !~ '(^0+$|X{5})'
     AND strpos(p.html,'<h1>'||v.year||' '||v.make||' '||v.model||'</h1>')>0
     AND strpos(p.html,'<dt>VIN</dt><dd>'||q.chassis||'</dd>')>0
     AND array_length(string_to_array(p.html,'<dt>VIN</dt>'),1)=2
     AND r.rule_status IN ('no_rule','out_of_range')
     AND NOT EXISTS (SELECT FROM public.vehicle_identifiers i
                      WHERE i.vehicle_id=v.id AND i.kind IN ('vin','chassis'))
     AND NOT EXISTS (SELECT FROM public.vehicle_vin_evidence z WHERE z.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.field_evidence f WHERE f.vehicle_id=v.id AND f.field_name='vin')
     AND NOT EXISTS (SELECT FROM public.superseded_rows z
                      WHERE z.source_table='vehicles' AND z.row_id=v.id AND z.row_data->>'field'='vin')
     AND NOT EXISTS (SELECT FROM public.vehicle_ownerships u WHERE u.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.ownership_verifications u WHERE u.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_user_permissions u WHERE u.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_documents d WHERE d.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.listing_page_snapshots alt
                      WHERE alt.listing_url IN (a.source_url,a.source_url||'/') AND alt.success
                        AND alt.id<>p.id AND alt.fetched_at>=p.fetched_at)
     AND NOT EXISTS (SELECT FROM public.auction_events alt WHERE alt.vehicle_id=v.id AND alt.id<>a.id)
     AND NOT EXISTS (SELECT FROM public.auction_events alt WHERE alt.source=a.source
                      AND alt.source_url IN (a.source_url,a.source_url||'/') AND alt.id<>a.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_events alt WHERE alt.vehicle_id=v.id AND alt.id<>e.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_events alt WHERE alt.source_platform=e.source_platform
                      AND alt.source_listing_id=x.lot AND alt.id<>e.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_observations alt
                      WHERE alt.source_identifier=x.lot AND alt.source_id=o.source_id AND alt.kind='listing'
                        AND alt.id<>o.id AND NOT alt.is_superseded)
   ORDER BY v.id
   FOR UPDATE OF v
   FOR SHARE OF a,e,o,s,p
  LOOP
    IF c.vehicle=ANY(seen) THEN RAISE EXCEPTION 'Duplicate chassis subject'; END IF;
    seen := array_append(seen,c.vehicle);

    -- One claim at the existing labeled pre-1981 prior. The writer applies
    -- its own rule adjustment. Neither a plate reading nor a verified VIN.
    receipt := public.land_identifier_claims(c.vehicle,
       jsonb_build_object('identifiers',jsonb_build_array(jsonb_build_object(
            'kind','chassis','value',c.chassis,'quote','VIN '||c.chassis,'confidence',0.75))),
       c.url,'cab_quick_facts_chassis_v1','listing_text',NULL,batch);
    IF (receipt @> '{"status":"ok","field_evidence":0,"identifiers":1}'::jsonb) IS NOT TRUE THEN
      RAISE EXCEPTION 'Unexpected chassis receipt for lot %',c.lot;
    END IF;
    IF NOT EXISTS (
      SELECT FROM public.vehicles v
        JOIN public.vehicle_identifiers i ON i.vehicle_id=v.id AND i.run_id=batch
       WHERE v.id=c.vehicle AND i.kind='chassis' AND i.value=c.chassis AND i.value_norm=c.chassis
         AND i.quote='VIN '||c.chassis AND i.source_url=c.url AND i.source_kind='listing_text'
         AND i.source_image_id IS NULL AND i.superseded_at IS NULL
         AND i.rule_status=c.rule_status AND i.extractor='cab_quick_facts_chassis_v1'
         AND v.vin IS NULL AND v.listing_url=c.url
         AND (v.year,v.make,v.model,v.sale_status,v.auction_outcome,v.high_bid,v.sale_price,
              v.canonical_body_style,v.numbers_state,v.is_replica)
               IS NOT DISTINCT FROM
             (c.yr,c.marque,c.model,c.sale_status,c.auction_outcome,c.high_bid,c.sale_price,
              c.canonical_body_style,c.numbers_state,c.is_replica)
    ) THEN RAISE EXCEPTION 'Missing citation or unexpected vehicle change for lot %',c.lot; END IF;
  END LOOP;
  RETURN cardinality(seen);
END
$apply$;

WITH reviewed(lot,vehicle,auction,event_id,observation,snapshot,sha) AS (VALUES
  ('KVQ42wEl','396281b2-425d-4d40-bc50-4df2c1134e2e'::uuid,'8e97adf2-1f10-4627-a5d4-125c0965c412'::uuid,'32da431b-7992-47a3-b6fe-3572f0f0d775'::uuid,
   '56586556-cfdf-4ca9-930b-b5a238f04ebc'::uuid,'5ad929fa-6107-4d09-b727-9a72149742c1'::uuid,'140cc79894e5d6306866d8f4613f3a7da9bbb9807de13b7de7e6b9054726b2ee'),
  ('KY5AXpJw','31e463a8-cc28-4db9-b1ef-9b8e69dd7593','f731a8ad-cd7b-479d-af38-431c92d4bd66','e102a5b4-b23a-4bcf-8b5a-d22f50e988b0',
   '8636aee2-2444-4cfb-bcab-11ddcd486923','c16e8e05-3882-4fa6-9d1c-9b9e6746b6ae','f4a6ceb6fdb746bd922c41737ad019164fa600cc37f600ff80ddb27707c34450'),
  ('9XRnQmzN','6dcd1ce1-3fad-4981-a033-94b1f922da1b','0c71673f-e355-4ef3-9708-f436b758b385','c0bd9ac0-f132-47dd-841b-b523011c4f45',
   '5b88be15-0d80-45ea-8aff-94c7244dac6b','42fca308-1030-4d6b-9823-89b3a99d98e3','0ae4a0d1f3f08ec61f6f573b4f172e1c7810488ba793e33d653aa3cb4b35cf4a'),
  ('rbjEZ6Dy','13b72e4a-eaa6-45ed-bb2a-162c89277fff','43e1fbf1-0f93-4c7e-b9f1-7edb35ed6c25','3e6111f4-5877-4740-a150-88db0cb8a03e',
   '78da1a67-f45a-4fe3-bbf4-950c19c08dac','27d409e0-7756-48e9-a7eb-d92dd8a357cb','2de9a815482de7e4b6a3dc30882af5fd3a67d15bc2a172cb22d473b0b26c6a5c'),
  ('K1Z4B5m2','e8786832-6516-47e5-8c35-83059f5ab6c4','acff598e-aca3-4a84-abc2-0e7b2c5e166b','55b95f09-953b-4595-a9db-403d81a6bae8',
   'f96b5cc7-e9e6-4a4f-8740-3d7051b7e766','359d913b-ee25-45d5-9ec9-5bdc115660b8','1e11a1085ac916da8a8548b14f68f76b3206a88247d089a8eed6bf10490cb994'),
  ('9e6e4dO6','b091b433-d52a-4a58-9430-fc7581b179f2','9c96f069-96d0-4b74-8002-16e950a6c715','ffae0127-cd55-43a4-b65f-c415ea5c0a66',
   'bdd61300-5474-4542-a144-623f57140342','1e17e207-7643-4450-bcb4-86380fca3ec3','4f12dce7ced0f7d16b0380c35a2b748e786fcb984302874fbc783e3ef5e9c38d'),
  ('K1mbwdlM','4d5cefa9-843e-427d-9cd6-8382dbba612a','9974d41a-b380-457d-ab43-b4a596505365','971ae8ac-54bb-4d45-b8d1-c166ebda49f1',
   '007e9a9a-ca91-439c-aae7-e497dbf88b27','72ca7e26-1cd3-473a-87a9-08c6bd654574','b5518ba11615b465fefb32264458c23b50580bc1fff53f4ee8d3ba235e5fa65e'),
  ('37MERBGD','d721f080-2f94-4922-8633-51c9e66b6920','27f2d033-9b29-4c7a-84af-396d3249e813','b0ceb476-8a7c-4fb3-a6a6-9903ac865bf9',
   'fe6d7da5-ca6e-4ff6-8b1b-0763ada41769','a0224249-ddf2-4eca-b3ac-968cdf4fa9b0','819e9094f37725c3547b7e32a7203510b3f3386b275ed17049830d3ab1d680c6'),
  ('3vpNpx6m','ae7adcb3-6ad0-46a6-b8e2-235c7e009087','67af2345-f9ae-415f-a5d1-06419bbd1546','05ae3fea-8c1b-4e49-bffb-edd05441b660',
   '571c6734-9be1-4351-9e1d-2df23bebae3e','aac68461-1e6c-4623-8095-e43a9c35e730','9a5c105d774e8c32527e070e4d8f2f3b67eacf0ac7ac23d9d33d39f7a2ca5b3c'),
  ('KZqzb0XN','a9561ad7-0c14-433c-bd76-607527c7b565','843d4266-13d7-4384-9160-0c8a583ea4bf','d2da1990-444f-4655-9eb2-b9584c63d0be',
   '0f7528ed-c8a6-4cc3-adb7-c4d6715e4b1f','9787d888-c26b-49e3-b89a-4b724c73ee00','7be3c70eaef34f97d5cf343b008228a357789ae9075f77f23158ab53cb574ae4'),
  ('KDVxVqyv','7585a224-792e-492c-ad2e-d0273d847856','1ecc9649-360d-4b5b-a4d1-9925d1f04372','39342487-1b7d-42f9-a77d-7d2fb8c9ba1d',
   'f8a27be9-3c68-4004-a4b9-2bf887cb87dc','2b530dbc-7dfb-4e51-8885-93bb6df3dd32','f2f59a336709efed0374f25abdd5436cc8250919b535e35756b2658bd22963ff'),
  ('9WgxNzvv','2bf1ae64-50f3-45c5-8a1f-f37c55a26f66','81628c25-fdc2-4af8-a82d-2e2ca94ae484','48f49b2f-bfa4-4c11-a1c9-8f2e819b0a41',
   '289b6f41-aab1-4f21-a38c-0fd3eb89c6b6','addb7589-3336-4480-9983-398fb3735372','deab19ade6f896388ec2eecf926b81d20bc27336a188dc78f3958da10c63a0d1'),
  ('K1dXzyY2','c194a9ab-de63-4929-bbe3-a25d2539537f','bd465564-26ef-4096-8156-781ede7b2ffb','56c45f59-da70-42d4-a7e0-487ea1ff1e4b',
   '4aed94c5-4461-46a6-835b-80c32525eea5','f1ab97a7-14a5-4d5c-9a8e-67ff9b7b0414','0d6526d76e71091ced3eed044f45c19b557424d1939121f1c747761529039974'),
  ('36dl8Azl','e94a75b2-cc1d-4a96-8d87-c11c70b5d025','91cf75a1-4b9e-4e29-8b0d-ed3f98e06b86','ca93c159-429a-49a2-b533-ddc95bbd7c14',
   '4c95b085-f5dc-4242-8baa-c0a4527739bd','3345fa14-187a-420f-aa41-f14c0d507fb4','b18eadf208977ca9d49245a870ba5108f61c1e94e94df4af37e016cf0ff9c118'),
  ('9Aj6xlMo','dba28e4a-0444-4021-9218-bf098d173506','4da6ebba-b528-414e-9998-5c3dbcbbaece','477bf74c-341c-4012-84c7-14d0b75ff7e2',
   '8922c045-f124-46ad-895f-32d7069cbe8e','35faed54-0eaa-41ef-86cd-403fa8272e8e','188121138b75129a571e796b3af1d1229dc4d3a3242a18e55fe3aef3e0c29fea'),
  ('3oEG4zqV','59268416-a4cc-4af7-be8d-e8356f867d9e','eeb5563f-0dbd-4276-b60e-a3c3c9bb572b','9e764878-53e8-428e-ae0d-5d54a71e7c37',
   '2bf1e4f3-21cd-4320-a90d-27def70b07fc','3b026c45-3abe-471a-85b6-538e8090019d','88ea45109796a6c332b53c46b973e903fc247b2aa5315e21125ef89014656ed6'),
  ('K1Ybpygx','462c8017-656d-4265-a6d9-4b091de7ddc6','31895531-91dd-448d-bda5-80e77799ece3','97c1edf8-ef87-4e63-9f65-1d3c0289dfec',
   '3cfa5a35-5a79-40d5-a0da-ecd65c7a63d8','890ea388-978e-44f8-a01e-2b49d908a1b7','9c188783c7601bf11923991adefe63ae0ad2d9094b4539fd49f4889eb66c9551'),
  ('9WgX1WN1','ca6c91ae-d930-48b4-89b2-60461c3e5f1e','25a6cfda-3cfb-42c0-8996-35f33e4e50be','8356d217-7f37-4759-bda5-0e89c8cb0a93',
   '12968479-bc9d-4768-80a6-c503cfab1e04','ee78394e-eac5-4ac0-ba15-c3071ab5a983','b2d1e1fc8e5fe69f3db8cc77ceab5055fc10f205b4a9bed287bd2d749edc8241')
)
SELECT pg_temp.land_cab_chassis_review(jsonb_agg(to_jsonb(r))) FROM reviewed r;
COMMIT;
