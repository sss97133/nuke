-- Broad Arrow: fill vehicles.sale_date for sold lots where it is blank, from the lot's own auction_end_date.
--
-- Why: extract-broad-arrow never wrote sale_date (fixed in PR #4648). On 2026-12-09, 1,569 of 1,662 sold Broad Arrow
-- vehicles had no sale_date, so mv_family_sales (coalesce(sale_date, bat_sale_date)) dated only 94 Broad Arrow sales.
-- Fills blanks only: rows whose sale_date is already set are never touched. auction_end_date is text; only an ISO day
-- that is not after tomorrow is used (no future-dated sales). Lots with no auction_end_date are left to the extractor's
-- re-read pass (batch_from_targets "dating").
--
-- Every filled row is logged in public.broad_arrow_sale_date_fill_log. Revert:
--   update public.vehicles v set sale_date = null from public.broad_arrow_sale_date_fill_log l
--    where v.id = l.vehicle_id and v.sale_date = l.filled_sale_date;
--
-- Also: observation_sources broad-arrow / broad_arrow gain the 'sale_result' kind (additive), so observationWriter
-- stops skipping Broad Arrow results ("Source broad-arrow does not support kind sale_result"). Shared row: the
-- sync-live-auctions Broad Arrow board writes under the same source. Revert: array_remove(supported_observations, 'sale_result').
-- Idempotent: a re-run fills nothing already filled and adds nothing already present.
-- Applied by hand 2026-12-09 15:18 UTC before it reached main (1,229 rows logged); the deploy re-runs it, which fills
-- nothing new and adds the vehicle_id foreign key to the live log table.

set statement_timeout = '2min';
set lock_timeout = '5s';

create table if not exists public.broad_arrow_sale_date_fill_log (
  vehicle_id       uuid primary key references public.vehicles(id) on delete cascade,
  filled_sale_date date not null,
  auction_end_date text,
  filled_at        timestamptz not null default now()
);
comment on table public.broad_arrow_sale_date_fill_log is
  'Rows whose blank vehicles.sale_date was filled from auction_end_date by migration 20261209311000 (revert log).';
alter table public.broad_arrow_sale_date_fill_log enable row level security;

-- The live table predates the key (hand-applied); add it once.
do $$
begin
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.broad_arrow_sale_date_fill_log'::regclass and contype = 'f') then
    alter table public.broad_arrow_sale_date_fill_log
      add constraint broad_arrow_sale_date_fill_log_vehicle_id_fkey
      foreign key (vehicle_id) references public.vehicles(id) on delete cascade;
  end if;
end $$;

insert into public.broad_arrow_sale_date_fill_log (vehicle_id, filled_sale_date, auction_end_date)
select v.id, left(v.auction_end_date, 10)::date, v.auction_end_date
  from public.vehicles v
 where v.discovery_source = 'broad_arrow'
   and v.sale_status = 'sold'
   and v.sale_date is null
   and v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}'
   and left(v.auction_end_date, 10)::date <= current_date + 1
on conflict (vehicle_id) do nothing;

update public.vehicles v
   set sale_date = l.filled_sale_date
  from public.broad_arrow_sale_date_fill_log l
 where v.id = l.vehicle_id
   and v.sale_date is null;

update public.observation_sources
   set supported_observations = array_append(supported_observations, 'sale_result'::observation_kind),
       updated_at = now()
 where slug in ('broad-arrow', 'broad_arrow')
   and not ('sale_result'::observation_kind = any (coalesce(supported_observations, '{}')));
