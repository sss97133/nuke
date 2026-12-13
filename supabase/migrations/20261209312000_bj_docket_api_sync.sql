-- Barrett-Jackson docket and results from the docket page's own JSON (/api/docket, /api/previous-docket-results,
-- /api/non-past-events), read by extract-barrett-jackson actions docket_sync and docket_events. Owner decision
-- 2026-10-16: read the public catalog politely (identified agent, 3 s between requests, stop on the first block).
--
-- Why: no scheduled Barrett-Jackson discovery existed; the last auction in Nuke was 2026 Palm Beach (509 of its 609
-- lots). 2026 Columbus (550), 2026 Las Vegas (594), 2026 November Digital Select (16) and the 2027 Scottsdale docket
-- (817 so far) were absent on 2026-12-09.
--
-- Revert: select cron.unschedule('bj-docket-sync'); select cron.unschedule('bj-docket-events');
--         drop table public.bj_docket_sync_state;   (vehicles/episodes it wrote stay: additive ingestion)

create table if not exists public.bj_docket_sync_state (
  slug               text not null,
  mode               text not null check (mode in ('docket', 'results')),
  active             boolean not null default true,
  next_page          integer not null default 1,
  page_count         integer,
  total              integer,
  cycles             integer not null default 0,
  event_name         text,
  event_start        date,
  event_end          date,
  event_type         text,
  last_run_at        timestamptz,
  cycle_completed_at timestamptz,
  last_result        jsonb,
  created_at         timestamptz not null default now(),
  primary key (slug, mode)
);
comment on table public.bj_docket_sync_state is
  'Barrett-Jackson docket/results JSON read cursor per event (extract-barrett-jackson docket_sync / docket_events).';
alter table public.bj_docket_sync_state enable row level security;

insert into public.bj_docket_sync_state (slug, mode, event_name, event_start, event_end) values
  ('2026-palm-beach',              'results', '2026 Palm Beach',              '2026-04-15', '2026-04-18'),
  ('2026-columbus',                'results', '2026 Columbus',                '2026-06-25', '2026-06-27'),
  ('2026-las-vegas',               'results', '2026 Las Vegas',               '2026-09-10', '2026-09-12'),
  ('2026-november-digital-select', 'results', '2026 November Digital Select', '2026-11-12', '2026-11-12'),
  ('2027-scottsdale',              'docket',  '2027 Scottsdale',              '2027-01-23', '2027-01-31'),
  ('2027-palm-beach',              'docket',  '2027 Palm Beach',              null,         null)
on conflict (slug, mode) do nothing;

-- Every 5 minutes, two pages of 25 lots, only while the shared database gate is open.
select cron.unschedule(jobid) from cron.job where jobname in ('bj-docket-sync', 'bj-docket-events');
select cron.schedule('bj-docket-sync', '2-59/5 * * * *', $$
  select net.http_post(
    url := get_service_url() || '/functions/v1/extract-barrett-jackson',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "docket_sync", "pages": 2, "size": 25}'::jsonb,
    timeout_milliseconds := 150000)
  where coalesce((public.firecrawl_io_gate() ->> 'open')::boolean, false);
$$);
-- Hourly: the event list (new dockets; an ended event's docket becomes its results).
select cron.schedule('bj-docket-events', '41 * * * *', $$
  select net.http_post(
    url := get_service_url() || '/functions/v1/extract-barrett-jackson',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "docket_events"}'::jsonb,
    timeout_milliseconds := 60000);
$$);
