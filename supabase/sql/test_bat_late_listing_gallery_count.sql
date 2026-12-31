-- Run only against an empty, disposable dm_refinement_* PG17 database.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job AS SELECT 'drain-listing-photo-summary-queue' jobname, true active,
  'select public.drain_listing_photo_summary_queue(20, 40)' command;
CREATE TABLE public.vehicles AS
  SELECT md5(i::text)::uuid id, i, CASE WHEN i = 12 THEN 7 ELSE 0 END image_count,
         'https://bringatrailer.com/listing/fixture-' || i AS listing_url,
         i <> 5 AS is_public, CASE WHEN i = 6 THEN gen_random_uuid() END merged_into_vehicle_id,
         CASE WHEN i = 19 THEN now() END deleted_at,
         CASE WHEN i = 22 THEN 'non_vehicle_item' END listing_kind
  FROM generate_series(1,24) AS g(i);
ALTER TABLE public.vehicles ADD PRIMARY KEY (id);
CREATE VIEW public.monitored_auctions AS
  SELECT id vehicle_id, i NOT IN (14,20,23,24) is_live, now() + interval '1 day' auction_end_time,
         listing_url AS external_auction_url FROM public.vehicles;
CREATE VIEW public.auction_events_canonical AS
  SELECT md5(v.id::text)::uuid id, v.id vehicle_id,
         CASE WHEN i = 3 THEN v.listing_url || 'wrong' ELSE v.listing_url END AS source_url,
         CASE WHEN i = 18 THEN 'other' ELSE 'bat' END AS source,
         CASE WHEN i = 4 THEN timestamptz '2026-01-01' ELSE timestamptz '2026-01-03' END AS created_at
  FROM public.vehicles v WHERE i <> 2;

-- All images are synthetic. One divergent row disqualifies the entire gallery.
CREATE VIEW public.vehicle_images AS
  SELECT id vehicle_id, 'bat_import'::text AS source,
    CASE WHEN i = 16 AND k = 1 THEN 'rejected' ELSE 'pending' END AS vision_gate_status,
    NOT (i = 9 AND k = 1) AS is_external, CASE WHEN i = 7 AND k = 1 THEN id END user_id,
    i = 8 AND k = 1 AS is_sensitive, CASE WHEN i <> 21 THEN timestamptz '2026-01-02' END created_at,
    CASE WHEN i = 15 AND k = 1 THEN NULL ELSE NOT (i = 10 AND k = 1) END AS eligible
  FROM public.vehicles CROSS JOIN LATERAL
    generate_series(1, CASE i WHEN 11 THEN 801 WHEN 13 THEN 800 WHEN 17 THEN 0 ELSE 3 END) AS z(k);
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean
  LANGUAGE sql STABLE AS $$ SELECT ($1).eligible $$;
CREATE TABLE public.vehicle_listing_photo_summary_queue(
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), run_id text NOT NULL, enqueued_at timestamptz DEFAULT now());
CREATE TABLE public.profile_fix_log(
  run_id uuid, rule text, vehicle_id uuid REFERENCES public.vehicles(id), target_table text, target_pk uuid, column_name text, op text,
  before jsonb, after jsonb, evidence jsonb);
CREATE TABLE refreshed(vehicle_id uuid REFERENCES public.vehicles(id), run_id text);
CREATE FUNCTION public.refresh_listing_photo_summary(uuid[], text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO refreshed SELECT unnest($1), $2
$$;

-- Baseline body from 20261028073000_listing_photo_summary.sql for the drift guard.
CREATE OR REPLACE FUNCTION public.drain_listing_photo_summary_queue(p_chunk integer DEFAULT 50, p_budget_s integer DEFAULT 40)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  t0 timestamptz := clock_timestamp();
  ids uuid[]; rid text; done int := 0;
begin
  loop
    exit when clock_timestamp() - t0 > make_interval(secs => p_budget_s);
    select run_id into rid from vehicle_listing_photo_summary_queue order by enqueued_at limit 1;
    exit when rid is null;
    select array_agg(vehicle_id) into ids from (
      select vehicle_id from vehicle_listing_photo_summary_queue where run_id = rid
       order by enqueued_at limit p_chunk for update skip locked) z;
    exit when ids is null;
    perform refresh_listing_photo_summary(ids, rid);
    delete from vehicle_listing_photo_summary_queue q where q.vehicle_id = any(ids) and q.run_id = rid;
    done := done + coalesce(array_length(ids,1),0);
  end loop;
  return done;
end $function$;
REVOKE ALL ON FUNCTION public.drain_listing_photo_summary_queue(integer,integer) FROM PUBLIC;
INSERT INTO public.vehicle_listing_photo_summary_queue
SELECT id, 'already_queued', now() - interval '1 hour' FROM public.vehicles WHERE i = 13;
\ir ../migrations/20261221224700_bat_late_listing_gallery_count.sql

DO $$
DECLARE n int;
BEGIN
  IF EXISTS (SELECT FROM public.vehicle_listing_photo_summary_queue q JOIN public.vehicles v ON v.id=q.vehicle_id
             WHERE v.i IN (2,3,5,6,12,14,17,18,19,20,22,23,24)) OR
     (SELECT run_id FROM public.vehicle_listing_photo_summary_queue WHERE vehicle_id=md5('13')::uuid)
       IS DISTINCT FROM 'already_queued' THEN RAISE EXCEPTION 'queue selection or conflict'; END IF;
  IF public.drain_listing_photo_summary_queue(20,-1) <> 0 THEN RAISE EXCEPTION 'ignored budget'; END IF;
  IF public.drain_listing_photo_summary_queue(20,40) <> 1 THEN RAISE EXCEPTION 'did not stop after repairs'; END IF;
  n := public.drain_listing_photo_summary_queue(20,40);
  IF n <> 10 OR n <> (SELECT count(*) - 1 FROM refreshed)
    THEN RAISE EXCEPTION 'lost ordinary refresh, got %', n; END IF;
  IF EXISTS (SELECT FROM public.vehicles WHERE image_count <>
      CASE i WHEN 1 THEN 3 WHEN 12 THEN 7 WHEN 13 THEN 800 ELSE 0 END)
    THEN RAISE EXCEPTION 'wrong gallery count or eligibility'; END IF;
  IF (SELECT count(*) FROM public.profile_fix_log WHERE rule='bat_gallery_after_listing_v1'
      AND before='0' AND after IN ('3','800') AND target_pk=vehicle_id AND column_name='image_count'
      AND evidence->>'auction_event_id'=md5(vehicle_id::text)::uuid::text) <> 2
    THEN RAISE EXCEPTION 'missing correction evidence'; END IF;
END $$;

-- A second deployment should not requeue any of the excluded keys.
\ir ../migrations/20261221224700_bat_late_listing_gallery_count.sql
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.vehicle_listing_photo_summary_queue)
    THEN RAISE EXCEPTION 'requeued on reapply'; END IF;
  IF EXISTS (SELECT FROM pg_proc p, aclexplode(p.proacl) a
    WHERE p.oid='public.drain_listing_photo_summary_queue(integer,integer)'::regprocedure
    AND a.grantee=0 AND a.privilege_type='EXECUTE')
    THEN RAISE EXCEPTION 'new public access'; END IF;
END $$;

-- Subsequent event trigger input, including a key another writer has fixed.
INSERT INTO public.vehicle_listing_photo_summary_queue(vehicle_id, run_id)
SELECT id, 'listing_photo_summary_trigger' FROM public.vehicles WHERE i IN (1,2,3,5,6,12,17,18,19,20,22);
DO $$ BEGIN
  IF public.drain_listing_photo_summary_queue(20,40) <> 11
     THEN RAISE EXCEPTION 'trigger refresh'; END IF;
  IF (SELECT count(*) FROM public.profile_fix_log) <> 3
     OR (SELECT image_count FROM public.vehicles WHERE i=20) <> 3
     OR EXISTS (SELECT FROM public.vehicles WHERE image_count <>
       CASE i WHEN 1 THEN 3 WHEN 12 THEN 7 WHEN 13 THEN 800 WHEN 20 THEN 3 ELSE 0 END)
    THEN RAISE EXCEPTION 'new event, privacy or duplicate receipt'; END IF;
END $$;
