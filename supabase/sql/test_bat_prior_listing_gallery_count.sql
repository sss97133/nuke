-- Inherits the disposable database guard, original worker, conflict and
-- zero-count regressions. All vehicle and photo rows below are synthetic.
\set ON_ERROR_STOP on
\ir test_bat_late_listing_gallery_count.sql

ALTER TABLE public.vehicles ADD COLUMN bat_auction_url text;
UPDATE public.vehicles SET bat_auction_url = listing_url,
  listing_url = CASE WHEN i <> 1 THEN 'https://previous.example/' || i END,
  image_count = CASE i WHEN 12 THEN 2 WHEN 23 THEN 0 ELSE 1 END;
-- A monitor's initial vehicle need not be the canonical event owner.
CREATE OR REPLACE VIEW public.monitored_auctions AS
  SELECT CASE WHEN i = 1 THEN md5('5')::uuid ELSE id END vehicle_id,
         i NOT IN (14,20,23,24) is_live, now() + interval '1 day' auction_end_time,
         bat_auction_url AS external_auction_url FROM public.vehicles;
CREATE OR REPLACE VIEW public.auction_events_canonical AS
  SELECT md5(v.id::text || k)::uuid id, v.id vehicle_id,
         CASE WHEN i = 3 THEN v.bat_auction_url || 'wrong' ELSE v.bat_auction_url END AS source_url,
         CASE WHEN i = 18 THEN 'other' ELSE 'bat' END AS source,
         CASE WHEN i = 4 THEN timestamptz '2026-01-01' ELSE timestamptz '2026-01-03' END AS created_at
  FROM public.vehicles v CROSS JOIN LATERAL generate_series(1,CASE i WHEN 17 THEN 2 ELSE 1 END) g(k)
  WHERE i <> 2;
CREATE TABLE fixture_image_variant(i integer PRIMARY KEY, kind text);
CREATE OR REPLACE VIEW public.vehicle_images AS
  SELECT v.id vehicle_id,
    CASE WHEN k > 1 OR (i = 23 AND kind IS NULL) THEN 'bat_import'
      WHEN i = 9 THEN 'unknown' WHEN kind = 'alias' THEN 'organization_import'
      WHEN i = 14 THEN 'jamesedition' ELSE 'external_import' END AS source,
    CASE WHEN k > 1 OR (i = 23 AND kind IS NULL) THEN 'pending' END AS vision_gate_status,
    NOT ((i = 14 OR coalesce(kind = 'alias', false)) AND k = 1) AS is_external, CASE WHEN i = 7 AND k = 1 THEN id END user_id,
    i = 8 AND k = 1 AS is_sensitive,
    CASE WHEN i = 21 THEN NULL
      WHEN i = 23 AND kind IS NULL THEN timestamptz '2026-01-01'
      WHEN k = 1 THEN CASE i WHEN 16 THEN timestamptz '2026-01-02 23:59:59' ELSE timestamptz '2026-01-01' END
      WHEN i = 15 AND k = 2 THEN timestamptz '2026-01-02 23:59:57'
      WHEN i = 24 THEN timestamptz '2026-01-02 12:00'
      ELSE timestamptz '2026-01-02 23:59:58' END AS created_at,
    NOT (i = 10 AND k = 1) AS eligible,
    CASE WHEN k > 1 THEN jsonb_build_object('discovery_url', bat_auction_url,
      'source_url', CASE WHEN i = 20 THEN 'other' ELSE bat_auction_url END) END AS exif_data,
    CASE WHEN kind IN ('alias','stored') AND k = 1 THEN 'example/stored' END AS storage_path,
    CASE WHEN i = 14 THEN 'https://img.jamesedition.com/example.jpg' END AS image_url,
    CASE WHEN kind = 'graphic' AND k = 1 THEN 'https://example.com/flags/us.svg?cache=1' END AS source_url,
    kind = 'doc' AND k = 1 AS doc_flag
  FROM public.vehicles v LEFT JOIN fixture_image_variant USING (i) CROSS JOIN LATERAL
    generate_series(1, CASE i WHEN 11 THEN 801 WHEN 13 THEN 800 ELSE 3 END) AS z(k);

INSERT INTO public.vehicle_listing_photo_summary_queue
SELECT id, 'already_queued', now() - interval '1 hour' FROM public.vehicles WHERE i = 13;
\ir ../migrations/20261221233600_bat_prior_listing_gallery_count.sql
DO $$
BEGIN
  IF (SELECT run_id FROM public.vehicle_listing_photo_summary_queue WHERE vehicle_id = md5('13')::uuid)
     IS DISTINCT FROM 'already_queued' OR
     EXISTS (SELECT FROM public.vehicle_listing_photo_summary_queue q JOIN public.vehicles v ON v.id=q.vehicle_id
             WHERE v.i IN (2,3,5,6,11,14,18,19,20,22,23,24)) OR
     NOT EXISTS (SELECT FROM public.vehicle_listing_photo_summary_queue WHERE vehicle_id = md5('1')::uuid)
  THEN RAISE EXCEPTION 'queue conflict, eligibility, overflow or wrong event owner'; END IF;
  IF public.drain_listing_photo_summary_queue(20,-1) <> 0 OR public.drain_listing_photo_summary_queue(20,40) <> 1
    THEN RAISE EXCEPTION 'budget or first chunk'; END IF;
  PERFORM public.drain_listing_photo_summary_queue(20,40);
  IF EXISTS (SELECT FROM public.vehicle_listing_photo_summary_queue) OR
     EXISTS (SELECT FROM public.vehicles WHERE image_count <>
       CASE i WHEN 1 THEN 3 WHEN 12 THEN 2 WHEN 13 THEN 800 WHEN 23 THEN 0 ELSE 1 END) OR
     (SELECT count(*) FROM public.profile_fix_log WHERE rule='bat_gallery_after_prior_v1') <> 2 OR
     (SELECT count(*) FROM public.profile_fix_log WHERE rule='bat_gallery_after_prior_v1'
      AND before='1' AND after IN ('3','800') AND target_pk=vehicle_id AND column_name='image_count'
      AND evidence->>'auction_event_id'=md5(vehicle_id::text || '1')::uuid::text) <> 2
  THEN RAISE EXCEPTION 'gallery partition, timing, eligibility or audit mismatch'; END IF;
END $$;

\ir ../migrations/20261221233600_bat_prior_listing_gallery_count.sql
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.vehicle_listing_photo_summary_queue)
    THEN RAISE EXCEPTION 'requeued on reapply'; END IF;
  IF EXISTS (SELECT FROM pg_proc p, aclexplode(p.proacl) a
    WHERE p.oid='public.drain_listing_photo_summary_queue(integer,integer)'::regprocedure
    AND (p.prosecdef OR (a.grantee=0 AND a.privilege_type='EXECUTE')))
    THEN RAISE EXCEPTION 'privilege change'; END IF;
END $$;

-- Existing trigger can request later work without an active monitor. Include
-- a stale source URL, an old event, an overflow, a zero and a duplicate key.
UPDATE public.vehicles SET listing_url=bat_auction_url WHERE i=23;
INSERT INTO public.vehicle_listing_photo_summary_queue(vehicle_id, run_id)
SELECT id, 'listing_photo_summary_trigger' FROM public.vehicles WHERE i IN (1,11,13,14,20,23,24);
DO $$ BEGIN
  IF public.drain_listing_photo_summary_queue(20,40) <> 7 THEN RAISE EXCEPTION 'trigger chunk'; END IF;
  IF EXISTS (SELECT FROM public.vehicles WHERE image_count <>
       CASE WHEN i IN (1,14,23) THEN 3 WHEN i=12 THEN 2 WHEN i=13 THEN 800 ELSE 1 END)
     OR (SELECT count(*) FROM public.profile_fix_log WHERE rule='bat_gallery_after_prior_v1') <> 3
     OR (SELECT count(*) FROM public.profile_fix_log WHERE rule='bat_gallery_after_listing_v1') <> 4
    THEN RAISE EXCEPTION 'trigger, overflow, source mismatch or duplicate receipt'; END IF;
END $$;

-- Eligible rows alone are insufficient when an older image has been copied
-- into storage, bears a document flag or points back to site artwork.
UPDATE public.vehicles SET image_count=1 WHERE i IN (1,13,14,23);
INSERT INTO fixture_image_variant VALUES (1,'stored'), (13,'alias'), (14,'graphic'), (23,'doc');
INSERT INTO public.vehicle_listing_photo_summary_queue(vehicle_id, run_id)
SELECT id, 'listing_photo_summary_trigger' FROM public.vehicles WHERE i IN (1,13,14,23);
DO $$ BEGIN
  IF public.drain_listing_photo_summary_queue(20,40) <> 4
    OR EXISTS (SELECT FROM public.vehicles WHERE i IN (1,13,14,23) AND image_count <> 1)
    OR (SELECT count(*) FROM public.profile_fix_log WHERE rule='bat_gallery_after_prior_v1') <> 3
    THEN RAISE EXCEPTION 'counted a stored import, site graphic or document'; END IF;
END $$;
UPDATE fixture_image_variant SET kind = NULL;
