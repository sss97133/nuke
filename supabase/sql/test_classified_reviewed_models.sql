-- Real correction and full eligibility check against synthetic pages.
-- Replace only the eight archive hashes, never the checks on those hashes.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
 END IF;
END $$;
\set migration `cat supabase/migrations/20261223105908_classified_reviewed_models.sql`
SELECT 'WITH reviewed('||split_part(split_part(:'migration','WITH reviewed(',2),E'\n  SELECT k.*,e.source_url',1) AS manifest \gset
CREATE TABLE cases AS :manifest
 SELECT r.*, 'https://www.craigslist.org/view/d/fixture/'||post AS url FROM reviewed r;
CREATE TABLE vehicles AS
 SELECT vid id,yr AS year,mk make,old_model model,NULL::text normalized_model,legacy model_source,
   'discovered' status,true is_public,NULL::timestamptz deleted_at,NULL::uuid merged_into_vehicle_id,
   NULL::uuid owner_id,NULL::uuid uploaded_by,false ownership_verified,NULL::text vin,
   'vehicle' listing_kind,'craigslist' listing_source,'craigslist' canonical_platform,
   NULL::text title,NULL::text listing_title,replace(url,'https://www.','https://') listing_url,
   'available' sale_status,true is_for_sale,NULL::numeric sale_price,NULL::numeric sold_price,
   amount asking_price FROM cases;
CREATE TABLE ad_samples AS
 SELECT eid id,vid vehicle_id,post source_listing_id,amount current_price,url source_url,
   'craigslist' source_platform,'listing' event_type,'active' event_status,
   NULL::timestamptz ended_at,NULL::timestamptz sold_at,NULL::uuid duplicate_of_event_id,
   NULL::uuid merged_from_vehicle_id,NULL::text identity_check,NULL::text source_suspect,
   jsonb_build_object('source','ingest','snapshot_id',first_id,'observation_id',oid) metadata FROM cases
 UNION ALL
 SELECT gen_random_uuid(),vid,'card:'||post,amount,url,'craigslist','listing','unknown',NULL,NULL,NULL,NULL,NULL,NULL,
   jsonb_build_object('card_title',headline) FROM cases WHERE legacy IS NOT NULL;
SET fixture.scenario='normal';
CREATE VIEW vehicle_events AS
 SELECT * FROM ad_samples AS s
 WHERE current_setting('fixture.scenario')<>'conflicts'
    OR NOT EXISTS (SELECT FROM cases c WHERE c.proposal='Corona' AND c.eid=s.id);
CREATE TABLE classified_asks_live AS
 SELECT vid vehicle_id,eid event_id,oid observation_id,amount current_price,'craigslist' source_platform,
   jsonb_build_object('model',old_model) card,now()+interval '1 day' live_until FROM cases;
CREATE VIEW vehicle_observations AS
 SELECT vid vehicle_id,oid id,1 source_id,post source_identifier,url source_url,'listing' kind,
   current_setting('fixture.scenario')='conflicts' AND proposal='C10 Scottsdale' AS is_superseded,NULL::uuid superseded_by,'html_parse' extraction_method,
   jsonb_build_object('listing_asking_price',amount) structured_data,phrase content_text FROM cases;
CREATE TABLE classified_ask_sources AS SELECT 'craigslist' source_platform,true admitted,1 observation_source_id;
CREATE VIEW field_evidence AS SELECT vid AS vehicle_id,'model'::text field_name FROM cases
 WHERE current_setting('fixture.scenario')='conflicts' AND proposal='Fiero';
CREATE VIEW vehicle_field_provenance AS SELECT vid AS vehicle_id,'model'::text field_name FROM cases
 WHERE current_setting('fixture.scenario')='conflicts' AND proposal='Diplomat';
CREATE TABLE superseded_rows(source_table text,row_id uuid,row_data jsonb,asserted_by text,source jsonb,reason text);

CREATE TABLE fixture AS
 SELECT p.id,'craigslist' platform,'direct' fetch_method,200 http_status,true success,
   url listing_url,p.hash,p.at fetched_at,'<meta property="og:title" content="'||meta_title||'">'||
   '<span id="titletextonly">'||headline||'</span>post id: '||post||
   coalesce(phrase,'')||coalesce(photo,'')||p.id::text AS html
 FROM cases CROSS JOIN LATERAL (VALUES
   (first_id,first_hash,now()-interval '2 days'),(page_id,page_hash,now()-interval '1 day')
 ) p(id,hash,at);
CREATE VIEW listing_page_snapshots AS
 SELECT id,platform,fetch_method,http_status,success,listing_url,hash,fetched_at,
   CASE WHEN current_setting('fixture.scenario')='bad_bytes' AND id IN (SELECT first_id FROM cases)
     THEN html||'!' ELSE html END AS html,encode(sha256(convert_to(html,'UTF8')),'hex') html_sha256 FROM fixture;
CREATE FUNCTION pg_temp.substitute_pages(src text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE p record;
BEGIN
 FOR p IN SELECT * FROM listing_page_snapshots LOOP
   ASSERT strpos(src,p.hash)>0;
   src:=replace(src,p.hash,p.html_sha256);
 END LOOP;
 RETURN src;
END $$;
SELECT pg_temp.substitute_pages(:'migration') AS run \gset

-- Include the checked-in writer. Exercise the normalizer boundary and verify the resulting field.
\set owner `cat supabase/migrations/20261017170000_correct_vehicle_identity.sql`
SELECT 'CREATE OR REPLACE FUNCTION public.correct_vehicle_identity('||
  split_part(split_part(:'owner','CREATE OR REPLACE FUNCTION public.correct_vehicle_identity(',2),
  'REVOKE ALL ON FUNCTION',1) AS writer \gset
:writer
CREATE FUNCTION normalize_vehicle_model(text,text,int) RETURNS TABLE(canonical_model text,confidence int)
 LANGUAGE sql AS $$ SELECT canonical,100 FROM cases WHERE (mk,proposal,yr)=($1,$2,$3) $$;
CREATE FUNCTION fake_fold() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 SELECT canonical_model INTO NEW.normalized_model FROM normalize_vehicle_model(NEW.make,NEW.model,NEW.year);
 RETURN NEW;
END $$;
CREATE TRIGGER fixture_normalize BEFORE UPDATE ON vehicles FOR EACH ROW EXECUTE FUNCTION fake_fold();
CREATE FUNCTION pg_temp.untouched() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 ASSERT NOT EXISTS (SELECT FROM superseded_rows);
 ASSERT NOT EXISTS (SELECT FROM vehicles v JOIN cases c ON c.vid=v.id WHERE v.model IS DISTINCT FROM c.old_model);
END $$;

-- The real page digests must reject all synthetic pages.
\ir ../migrations/20261223105908_classified_reviewed_models.sql
SELECT pg_temp.untouched();
SET fixture.scenario='bad_bytes';
:run
SELECT pg_temp.untouched();
SET fixture.scenario='conflicts';
:run
SELECT pg_temp.untouched();
SET fixture.scenario='normal';
:run
:run
DO $$ BEGIN
 ASSERT (SELECT count(*) FROM superseded_rows)=4;
 ASSERT (
   SELECT count(*) FROM cases c JOIN vehicles v ON v.id=c.vid JOIN superseded_rows s ON s.row_id=c.vid
   WHERE (v.year,v.make,v.model,v.normalized_model,v.asking_price)=(c.yr,c.mk,c.proposal,c.canonical,c.amount)
    AND s.row_data#>>'{value,model}'=c.old_model AND s.row_data#>>'{replacement,model}'=c.proposal
    AND s.source->>'source_snapshot_id'=c.page_id::text AND s.source->>'ref'=c.url
    AND s.source->>'post_id'=c.post AND s.source->>'headline'=c.headline
    AND s.source->>'title'=CASE WHEN c.phrase IS NULL THEN c.meta_title ELSE c.headline END
 )=4;
END $$;
