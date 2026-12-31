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
  SELECT md5(i::text)::uuid id, i, true is_public, NULL::timestamptz deleted_at,
    'vehicle'::text listing_kind, NULL::text primary_image_url, 3 image_count
  FROM generate_series(1,6) t(i);
CREATE TABLE public.vehicle_images AS
  SELECT md5(v.id::text || k)::uuid id, v.id vehicle_id, NULL::uuid user_id,
    'https://example.test/' || i || '/' || k || '.jpg' image_url,
    CASE WHEN k=1 THEN 'organization_import' WHEN i=6 AND k=2 THEN 'user_upload' ELSE 'bat_import' END AS source,
    (k=1 AND i=1) OR (k=2 AND i=2) is_primary,
    CASE WHEN i=5 AND k=3 THEN 'review_needed'::vision_gate_status END AS vision_gate_status,
    NULL::text vision_gate_agent_reasoning, NULL::timestamptz vision_gate_processed_at,
    CASE WHEN i=3 AND k=2 THEN 'confirmed' END AS image_vehicle_match_status,
    false is_duplicate,false is_superseded,false is_sensitive,false doc_flag,
    k<>1 AND NOT (i=6 AND k=2) is_external,3-k AS position,3-k AS display_order,
    CASE WHEN k=1 THEN timestamptz '2025-01-01' WHEN i=4 AND k=2 THEN timestamptz '2026-02-01'
      ELSE timestamptz '2026-01-01' END created_at, NULL::timestamptz taken_at,
    NULL::text vehicle_zone, NULL::jsonb ai_scan_metadata,1::bigint file_size
  FROM public.vehicles v CROSS JOIN generate_series(1,3) t(k);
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

DO $$
DECLARE target uuid := md5('1')::uuid; items jsonb; h jsonb;
BEGIN
  IF EXISTS (SELECT FROM public.vehicle_image_gate_changes) THEN RAISE EXCEPTION 'unrelated row affected'; END IF;
  SELECT jsonb_agg(jsonb_build_object('image_id',id)) INTO items
    FROM public.vehicle_images WHERE vehicle_id=target AND is_primary;
  h := public.hold_vehicle_images_for_review(target,items,'fixture','site control','case1',false);
  IF (h->>'would_hold')::int<>1 OR EXISTS (SELECT FROM public.vehicle_image_gate_changes)
    THEN RAISE EXCEPTION 'dry run'; END IF;
  h := public.hold_vehicle_images_for_review(target,items,'fixture','site control','case1',true);
  IF (h->>'held')::int IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'hold'; END IF;
  PERFORM public.recompute_vehicle_primary_image(id) FROM public.vehicles WHERE id<>target;
  -- Without a prior eligible primary the source's leading frame wins a tie.
  -- Existing primary, confirmed, newer, only available and owner frames keep precedence.
  IF EXISTS (SELECT FROM public.vehicles v WHERE NOT EXISTS (
      SELECT FROM public.vehicle_images pic WHERE pic.vehicle_id=v.id AND pic.is_primary
      AND pic.image_url=v.primary_image_url AND public.vehicle_image_gallery_eligible(pic)
      AND pic.position=CASE WHEN v.i=1 THEN 0 ELSE 1 END))
    THEN RAISE EXCEPTION 'cover selection'; END IF;
  PERFORM public.revert_vehicle_image_review_hold('case1',NULL,true);
  IF (SELECT count(*) FROM public.vehicle_image_gate_changes WHERE reverted_at IS NOT NULL)<>1
    OR (SELECT count(*) FROM public.vehicle_images WHERE vehicle_id=target
        AND vision_gate_status IS NULL)<>3
    THEN RAISE EXCEPTION 'reversal failed'; END IF;
END $$;
