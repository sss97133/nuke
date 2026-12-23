-- Four model labels reviewed on each post's own retained pages. Leave
-- original text, other ads, the 1969/1970 conflict and every price alone.
-- Public model corrections go through the existing supersession writer.
-- Test in a disposable database with test_classified_reviewed_models.sql.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
  CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $models$
DECLARE
  r record;
  cited jsonb;
  result jsonb;
  repaired int := 0;
BEGIN
  FOR r IN
  WITH reviewed(vid,eid,post,oid,yr,mk,old_model,legacy,proposal,canonical,amount,
      first_id,first_hash,page_id,page_hash,headline,meta_title,phrase,photo,reason) AS (VALUES
    ('3e73158e-8dc8-4684-b8ba-02b142fa9564'::uuid,'76650989-34e2-4267-b135-8f2186812eb0'::uuid,'8014216152','848c132b-74ef-463c-add7-3dc11e4b5ce6'::uuid,
     1973,'Toyota','Corrona',NULL::text,'Corona','Corona',6500,
     'e83fac68-b2b1-446e-a988-aa7718d90158'::uuid,'6814a93188c362983d958d5bbe385cb3b0bb6ceb33fdc2d2a34c633074500340',
     '1ed75516-e31c-43d0-93ec-49f7074669f4'::uuid,'bcd9e43b487bb34d83803a03048ac53f2cfc8b350476f857b3cd5597321c07c3',
     'Toyota Corona 1973','1973 Toyota Corrona for sale by owner - Sacramento, CA - craigslist',
     'selling my Toyota Corona',
     '00S0S_fy4uwlo2g7K_0CI0t2',
     'The headline and description say Corona. The structured label adds an extra r. The photographed sedan is consistent with the headline.'),
    ('437cec50-a5cb-4d0e-9a06-1a6dad6d7ff0'::uuid,'28770ac2-bfee-4ae4-be62-980f4603ce71'::uuid,'8018532258','e28bc394-9c0a-440f-8318-a98194418e9a'::uuid,
     1986,'Pontiac','(Fiero)','title_only_card'::text,'Fiero','Fiero',5999,
     'c11dc109-42ce-4ed6-9077-bf58d6a92b40'::uuid,'b3c953eeb9a5c5f5992ffe6d41fa63550c3c8ec5fbbc9115e01b0dd0a7abcfe7',
     '0d2e88bd-63f7-458c-bf68-966cd4fa319d'::uuid,'e5a7141d87a5dc2f254f984cf1d1ab6556aa66b8a6c466d17e9a85bdadc7ff2f',
     '1986 Pontiac (Fiero) V 6, 4 Speed (Price Drop !!)','1986 pontiac fiero for sale by owner - Bay City, MI - craigslist',
     '1986 Pontiac ( Fiero )',
     '00k0k_AhCUzQBBlH_0t20CI',
     'The ad names the Fiero in its heading, details and description. The rear badge reads Fiero SE. Keep only the model and remove the surrounding punctuation.'),
    ('c6691174-5d33-41b9-9f77-5e85d80542e8'::uuid,'eff7622d-17ab-4e66-a73f-ef969d6d95d9'::uuid,'8019522903','bd19675a-2dc2-477c-8a8a-4283ffe64480'::uuid,
     1979,'Dodge','dipomat','title_only_card'::text,'Diplomat','DIPLOMAT',5950,
     '313b3468-f2c4-4729-8625-ba11f4323224'::uuid,'2ba81dfa7447dd8a1111cc0b8135b187bc15e575af6714f525642eab6727a12c',
     '5221a91b-697f-4e4a-954f-2531db75c1c4'::uuid,'55a3a5072bfcc1334c215fe7a14547eb2e50d21dd6765a2cf01c6fedba21f2e4',
     '1979 Dodge dipomat','1979 Dodge diplomat for sale by owner - Chesapeake, VA - craigslist',
     NULL,
     '00G0G_etYq3Y1lNn9_0CI0t2',
     'The detail page title names the Diplomat. The trunk badge supports that spelling. The seller headline omits the letter l.'),
    ('120e0609-01c4-4dd9-a61e-46ef874d29b7'::uuid,'1a42d475-4e58-4870-8da5-59879712e8cd'::uuid,'8005386687','c36237dd-ff71-44ec-9d1d-2eb5112638e2'::uuid,
     1985,'Chevrolet','scottsdale',NULL::text,'C10 Scottsdale','C10',7000,
     '3afa9e3f-9d47-4c66-9a4a-86bd404476c7'::uuid,'072004191e0b2755b2b4d9caf3b08ce4ba7abec997a2c6b803e15275808621cf',
     '3e56e28a-aaad-4c74-a607-04b8ce18c7c1'::uuid,'910b88d8b8993da9ce8015a7e957670375df964b089d2fd996023d5e3dda2ea1',
     '1985 Chevrolet C10 Scottsdale 305 V8 – $7,000 OBO','1985 chevy scottsdale for sale by owner - Hay Springs, NE - craigslist',
     '1985 Chevy C10 Scottsdale',
     NULL,
     'Both the headline and description give the truck model before Scottsdale. This review uses only this post and makes no connection to another ad.')
  )
  SELECT k.*,e.source_url,proof.seen,
    CASE WHEN k.phrase IS NULL THEN k.meta_title ELSE k.headline END AS cited_title
  FROM reviewed k
  JOIN public.vehicles v ON v.id=k.vid
  JOIN public.vehicle_events e ON e.id=k.eid AND e.vehicle_id=v.id AND e.source_listing_id=k.post
  JOIN public.classified_asks_live q ON q.vehicle_id=v.id AND q.event_id=e.id AND q.observation_id=k.oid
  JOIN public.vehicle_observations o ON o.vehicle_id=v.id AND o.id=k.oid
  JOIN public.classified_ask_sources src ON src.source_platform='craigslist' AND src.admitted
    AND o.source_id=src.observation_source_id
  CROSS JOIN LATERAL public.normalize_vehicle_model(k.mk,k.proposal,k.yr) norm
  -- Same publisher post at two dates. They document continuity, not independent votes.
  CROSS JOIN LATERAL (
    SELECT max(s.fetched_at) AS seen
    FROM (VALUES(k.first_id,k.first_hash),(k.page_id,k.page_hash)) d(id,sha)
    JOIN public.listing_page_snapshots s ON s.id=d.id
    WHERE s.platform='craigslist' AND s.fetch_method='direct' AND s.http_status=200 AND s.success
      AND s.listing_url=e.source_url AND s.html_sha256=d.sha
      AND encode(sha256(convert_to(s.html,'UTF8')),'hex')=d.sha
      AND strpos(s.html,'post id: '||k.post)>0
      AND strpos(s.html,'<span id="titletextonly">'||k.headline||'</span>')>0
      AND strpos(s.html,'<meta property="og:title" content="'||k.meta_title||'"')>0
      AND (k.phrase IS NULL OR strpos(s.html,k.phrase)>0)
      AND (k.photo IS NULL OR strpos(s.html,k.photo)>0)
    HAVING count(*)=2 AND max(s.fetched_at)<=now()
      AND min(s.fetched_at) FILTER(WHERE s.id=k.first_id)<max(s.fetched_at) FILTER(WHERE s.id=k.page_id)
  ) proof
  WHERE (v.year,v.make,v.model)=(k.yr,k.mk,k.old_model)
    AND v.model_source IS NOT DISTINCT FROM k.legacy
    AND v.status='discovered' AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND v.owner_id IS NULL AND v.uploaded_by IS NULL AND v.ownership_verified IS FALSE AND v.vin IS NULL
    AND v.listing_kind='vehicle' AND v.listing_source='craigslist' AND v.canonical_platform='craigslist'
    AND v.title IS NULL AND v.listing_title IS NULL AND v.listing_url=replace(e.source_url,'https://www.','https://')
    AND v.sale_status='available' AND v.is_for_sale AND v.sale_price IS NULL AND v.sold_price IS NULL
    AND v.asking_price=k.amount AND e.current_price=k.amount AND q.current_price=k.amount
    AND e.source_platform='craigslist' AND e.event_type='listing' AND e.event_status='active'
    AND e.source_url ~ '^https://www[.]craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$'
    AND e.ended_at IS NULL AND e.sold_at IS NULL AND e.duplicate_of_event_id IS NULL
    AND e.merged_from_vehicle_id IS NULL AND e.identity_check IS NULL AND e.source_suspect IS NULL
    AND e.metadata->>'source'='ingest' AND e.metadata->>'snapshot_id'=k.first_id::text
    AND e.metadata->>'observation_id'=k.oid::text AND NOT (e.metadata?'removal')
    AND q.source_platform='craigslist' AND q.card->>'model'=k.old_model AND q.live_until>now()
    AND o.source_identifier=k.post AND o.source_url=e.source_url AND o.kind='listing'
    AND o.is_superseded IS FALSE AND o.superseded_by IS NULL AND o.extraction_method='html_parse'
    AND o.structured_data->'listing_asking_price'=to_jsonb(k.amount)
    AND (k.phrase IS NULL OR strpos(o.content_text,k.phrase)>0)
    AND norm.canonical_model=k.canonical AND norm.confidence=100
    -- Another event, competing model evidence or an intervening correction cancels the repair.
    AND NOT EXISTS (SELECT FROM public.vehicle_events a WHERE a.vehicle_id=v.id AND a.id<>e.id
      AND (a.source_platform='craigslist' AND a.event_type='listing' AND a.source_url=e.source_url
        AND a.source_listing_id='card:'||substring(e.source_url FROM '/([A-Za-z0-9]+)$')
        AND a.event_status='unknown' AND a.metadata->>'card_title'=k.headline) IS NOT TRUE)
    AND NOT EXISTS (SELECT FROM public.field_evidence f WHERE f.vehicle_id=v.id AND f.field_name='model')
    AND NOT EXISTS (SELECT FROM public.vehicle_field_provenance f WHERE f.vehicle_id=v.id AND f.field_name='model')
    AND NOT EXISTS (SELECT FROM public.superseded_rows sr WHERE sr.source_table='vehicles'
      AND sr.row_id=v.id AND sr.row_data->>'field'='identity')
  ORDER BY k.vid
  FOR UPDATE OF v FOR SHARE OF e, q, o
  LOOP
    cited := jsonb_strip_nulls(jsonb_build_object(
      'type','listing_page_snapshot','ref',r.source_url,'title',r.cited_title,
      'asserted_by','migration:20261223105908','scope','reviewed_classified_model',
      'post_id',r.post,'event_id',r.eid,'observation_id',r.oid,'headline',r.headline,
      'page_title',r.meta_title,'seller_excerpt',r.phrase,'photo_key',r.photo,
      'source_snapshot_id',r.page_id,'html_sha256',r.page_hash,'observed_at',r.seen,
      'first_snapshot_id',r.first_id,'first_html_sha256',r.first_hash));
    result := public.correct_vehicle_identity(r.vid,
      jsonb_build_object('year',r.yr,'make',r.mk,'model',r.old_model),
      jsonb_build_object('model',r.proposal),cited,r.reason);
    IF result->>'status' IS DISTINCT FROM 'corrected' OR NOT EXISTS (
      SELECT FROM public.vehicles v
      JOIN public.superseded_rows sr ON sr.source_table='vehicles' AND sr.row_id=v.id
      WHERE v.id=r.vid AND (v.year,v.make,v.model)=(r.yr,r.mk,r.proposal)
        AND v.vin IS NULL AND v.normalized_model=r.canonical AND v.asking_price=r.amount
        AND sr.row_data->>'field'='identity' AND sr.row_data#>>'{value,model}'=r.old_model
        AND sr.row_data#>>'{replacement,model}'=r.proposal AND sr.source=cited
    ) THEN
      RAISE EXCEPTION 'Missing corrected model or source receipt for %',r.vid;
    END IF;
    repaired := repaired + 1;
  END LOOP;
  RAISE NOTICE 'Classified model review changed % of four vehicles',repaired;
END
$models$;
COMMIT;
