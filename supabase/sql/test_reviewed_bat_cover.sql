-- Only synthetic fixtures in a disposable PostgreSQL 17 database.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%'
    OR current_setting('server_version_num')::integer / 10000 <> 17
    OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE TYPE public.vision_gate_status AS ENUM
  ('pending','approved','rejected_personal','rejected_misattributed','review_needed');
CREATE TABLE public.vehicles AS
  SELECT md5(i::text)::uuid id, i, i<>10 is_public, NULL::timestamptz deleted_at,
    NULL::uuid merged_into_vehicle_id,'vehicle'::text listing_kind, NULL::text primary_image_url, 3 image_count,
    'https://bringatrailer.com/listing/fixture-' || i lot
  FROM generate_series(1,14) t(i);
CREATE TABLE public.listing_page_snapshots AS
  SELECT md5(lot)::uuid id,lot||'/' listing_url,'bat'::text platform,true success, repeat('f',64) html_sha256
  FROM public.vehicles;
CREATE VIEW public.auction_events_canonical AS
  SELECT id vehicle_id,'bat'::text source,lot source_url FROM public.vehicles WHERE i<>9;
CREATE FUNCTION public.junk_classifier_image_is_protected(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT $1=md5(md5('14')::uuid::text||2)::uuid
$$;
CREATE TABLE public.vehicle_images AS
  SELECT md5(v.id::text || k)::uuid id, v.id vehicle_id, NULL::uuid user_id,
    CASE WHEN i=5 AND k=2 THEN 'https://test.invalid/storage/v1/object/public/vehicle-images/' || v.id || '/photo.jpg'
         ELSE u END image_url,u source_url, v.id||'/photo.jpg' storage_path, repeat('9',64) file_hash,
    CASE WHEN k=1 OR (i=5 AND k=2) THEN 'organization_import' WHEN i=6 AND k=3 THEN 'user_upload' ELSE 'bat_import' END AS source,
    CASE WHEN k=1 THEN jsonb_build_object('discovery_url',v.lot)
         ELSE jsonb_build_object('original_url',u,'source_url',CASE WHEN i=11 AND k=2 THEN 'other' ELSE v.lot END) END exif_data,
    k=CASE WHEN i=7 THEN 3 ELSE 1 END is_primary, false user_confirmed_vehicle,
    NULL::vision_gate_status vision_gate_status, NULL::text vision_gate_agent_reasoning, NULL::timestamptz vision_gate_processed_at,
    CASE WHEN i=3 AND k=3 THEN 'confirmed' END image_vehicle_match_status,
    false is_duplicate,false is_superseded,i=4 AND k=2 is_sensitive,false doc_flag,
    'auto_approved'::text approval_status, true is_approved,'none'::text redaction_level,
    k<>1 AND NOT (i=5 AND k=2) is_external,
    CASE WHEN i=5 THEN 0 ELSE 48+k END AS position,CASE WHEN i=5 THEN 0 ELSE 48+k END AS display_order,
    timestamptz '2025-01-01' + k * interval '1 second' created_at, NULL::timestamptz taken_at,
    NULL::text vehicle_zone, NULL::jsonb ai_scan_metadata,1::bigint file_size
  FROM public.vehicles v CROSS JOIN generate_series(1,3) t(k)
  CROSS JOIN LATERAL (SELECT CASE WHEN k=1 THEN
       'https://bringatrailer.com/wp-content/themes/bringatrailer/assets/img/countries/us.svg'
      ELSE 'https://bringatrailer.com/wp-content/uploads/'||i||'/'||k||'.jpg' END AS u) x;
ALTER TABLE public.vehicle_images ADD PRIMARY KEY(id);
CREATE UNIQUE INDEX one_per_vehicle ON public.vehicle_images(vehicle_id) WHERE is_primary;
CREATE VIEW public.vehicle_images_public AS SELECT * FROM public.vehicle_images;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT ($1).image_url NOT LIKE 'file://%'
    AND lower(btrim(($1).image_url)) NOT IN ('jpg','jpeg','png')
    AND coalesce(($1).vision_gate_status::text,'approved')='approved'
$$;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images_public) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT ($1).image_url NOT LIKE 'file://%'
    AND lower(btrim(($1).image_url)) NOT IN ('jpg','jpeg','png')
    AND coalesce(($1).vision_gate_status::text,'approved')='approved'
$$;
\ir ../migrations/20260622050000_image_hero_score_quality_primary.sql
\ir helpers/recompute_vehicle_primary_image_live_20261015.sql
\ir ../migrations/20261016151000_device_triage_holds_and_public_cover.sql
\ir ../migrations/20261020001000_vehicle_image_review_holds.sql
\ir ../migrations/20261109220000_cover_score_observed_framing.sql
\ir ../migrations/20261221185000_gallery_extension_placeholders.sql
\ir ../migrations/20261222003300_bat_gallery_review.sql
\ir ../migrations/20261222003300_bat_gallery_review.sql

\ir ../migrations/20261222013500_reviewed_bat_cover.sql
\ir ../migrations/20261222013500_reviewed_bat_cover.sql
-- The production image sync invokes the selector again both while clearing
-- the old primary and after setting the new one in the same statement.
CREATE FUNCTION fixture_primary_sync() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF pg_trigger_depth()=1 AND NEW.is_primary IS DISTINCT FROM OLD.is_primary THEN
    PERFORM public.recompute_vehicle_primary_image(NEW.vehicle_id);
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER primary_sync AFTER UPDATE OF is_primary ON public.vehicle_images
  FOR EACH ROW EXECUTE FUNCTION fixture_primary_sync();
DO $$
DECLARE v record; lead vehicle_images; prev vehicle_images; flag vehicle_images;
        items jsonb; outp jsonb; run_id text; action text; expect uuid;
BEGIN
  FOR v IN SELECT * FROM vehicles ORDER BY i LOOP
    SELECT * INTO STRICT flag FROM vehicle_images WHERE id=md5(v.id::text||1)::uuid;
    SELECT * INTO STRICT lead FROM vehicle_images WHERE id=md5(v.id::text||2)::uuid;
    SELECT * INTO STRICT prev FROM vehicle_images WHERE vehicle_id=v.id AND is_primary;
    run_id := 'fixture-'||v.i;
    action := CASE WHEN v.i=2 THEN 'ordinary' ELSE 'retained_bat_gallery_review_v2' END;
    items := jsonb_build_array(jsonb_build_object('image_id',flag.id,'signals',
      jsonb_build_object('manifest_sha256',repeat('a',64),'reviewed_cover',jsonb_build_object(
        'previous_id',CASE WHEN v.i=12 THEN lead.id ELSE prev.id END,
        'previous_kind',CASE WHEN v.i=7 THEN 'listing_document' ELSE 'site_flag' END,
        'previous_source_url',prev.source_url,
        'image_id',CASE WHEN v.i=13 THEN md5(md5('1')::uuid::text||2)::uuid ELSE lead.id END,
        'snapshot_id',md5(v.lot)::uuid,'snapshot_sha256',repeat(CASE WHEN v.i=8 THEN 'b' ELSE 'f' END,64),
        'source_url',lead.source_url,'bytes_sha256',lead.file_hash,'position',lead.position))));
    IF v.i IN (4,8,9,10,11,12,13,14) THEN
      BEGIN
        PERFORM hold_vehicle_images_for_review(v.id,items,action,'test hold',run_id,true);
        RAISE EXCEPTION 'unsafe review accepted, case %',v.i;
      EXCEPTION WHEN no_data_found THEN NULL; END;
      IF EXISTS (SELECT FROM vehicle_image_gate_changes WHERE vehicle_id=v.id)
        OR EXISTS (SELECT FROM vehicle_images WHERE vehicle_id=v.id AND vision_gate_status IS NOT NULL)
        THEN RAISE EXCEPTION 'failed hold did not roll back'; END IF;
      CONTINUE;
    END IF;
    outp := hold_vehicle_images_for_review(v.id,items,action,'test hold',run_id,true);
    -- Other methods, confirmed frames and owner images retain precedence.
    expect := CASE WHEN v.i IN (2,3,6) THEN md5(v.id::text||3)::uuid ELSE lead.id END;
    IF outp#>>'{cover,chosen_image_id}' IS DISTINCT FROM expect::text OR NOT EXISTS
      (SELECT FROM vehicle_images WHERE id=expect AND is_primary AND vehicle_image_gallery_eligible(vehicle_images))
      THEN RAISE EXCEPTION 'unexpected cover case % %',v.i,outp; END IF;
    IF v.i=7 AND NOT EXISTS (SELECT FROM vehicle_images h WHERE h.id=prev.id AND vehicle_image_gallery_eligible(h))
      THEN RAISE EXCEPTION 'document should remain visible'; END IF;
  END LOOP;
END $$;
-- A later statement uses the usual selector. No permanent override.
DO $$
DECLARE r jsonb;
BEGIN
  r := recompute_vehicle_primary_image(md5('1')::uuid);
  IF r->>'tier' IS DISTINCT FROM 'any_approved' THEN RAISE EXCEPTION 'stale nomination'; END IF;
  PERFORM revert_vehicle_image_review_hold('fixture-1',NULL,true);
  IF EXISTS (SELECT FROM vehicle_images WHERE vehicle_id=md5('1')::uuid AND vision_gate_status IS NOT NULL)
    THEN RAISE EXCEPTION 'review reversal'; END IF;
END $$;
