-- SBX Cars backfill from the Internet Archive (extract-sbx-wayback). sbxcars.com stopped running auctions in spring
-- 2026 (from 2026-05-01 every page is the "SBX Cars Private Sales" enquiry form); Nuke's last SBX vehicle was created
-- 2026-03-21. The Wayback Machine kept ~330 live listing pages captured January–April 2026.
--
-- Revert: select cron.unschedule('sbx-wayback-batch'); drop table public.sbx_wayback_targets;
--         (vehicles/episodes written stay: additive ingestion, fill-only on existing vehicles)

create table if not exists public.sbx_wayback_targets (
  listing_id      integer primary key,
  listing_url     text not null,
  captures        text[] not null,          -- "<timestamp> <original url>", newest first
  status          text not null default 'pending' check (status in ('pending', 'done', 'no_listing', 'failed')),
  attempts        integer not null default 0,
  vehicle_id      uuid,
  result          jsonb,
  discovered_from text,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
comment on table public.sbx_wayback_targets is 'SBX listing pages to read from the Wayback Machine (extract-sbx-wayback).';
alter table public.sbx_wayback_targets enable row level security;

-- Every 10 minutes, six listings (2.5 s between archive requests), only while the shared database gate is open.
-- Posts nothing once no target is pending.
select cron.unschedule(jobid) from cron.job where jobname = 'sbx-wayback-batch';
select cron.schedule('sbx-wayback-batch', '4-59/10 * * * *', $$
  select net.http_post(
    url := get_service_url() || '/functions/v1/extract-sbx-wayback',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "batch", "limit": 6}'::jsonb,
    timeout_milliseconds := 150000)
  where coalesce((public.firecrawl_io_gate() ->> 'open')::boolean, false)
    and exists (select 1 from public.sbx_wayback_targets where status = 'pending');
$$);
