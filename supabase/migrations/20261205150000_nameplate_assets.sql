-- nameplate_assets: the vector nameplate library the vehicle card's
-- design zone renders instead of the typed make/model word.
--
-- WHY. The card rule (owner, 2026-12-05): in the design zone, the
-- nameplate artwork supersedes the typed make / model / sub-model
-- word; text is only the residue when no artwork resolves. There is
-- nowhere for that artwork to live today: measured live 2026-12-05,
-- public.nameplate_assets does not exist (PostgREST 404 PGRST205).
-- The identity fields the resolver can key on are the ones the feed
-- row actually carries: vehicle_valuation_feed exposes year, make,
-- model, series, trim (HTTP 200), and there is NO submodel column on
-- vehicles or on the feed (both selects return 42703). Trim is
-- populated past offset 50,000 in the feed; series between 50k and
-- 100k rows. Feed makes are inconsistently cased (FORD in the feed,
-- Chevrolet on vehicles), so identity is stored as given and matched
-- with lower() on both sides.
--
-- WHAT.
-- 1. Table nameplate_assets: one row per (identity, era, kind,
--    variant) artwork. asset_path is the Storage path of the SVG
--    master; raster renders for the iOS client live beside it
--    (seed step, not this migration).
-- 2. Storage bucket 'nameplates' (public read) with deterministic
--    paths derived from the row's natural key.
-- 3. Public read for anon/authenticated (the app reads with the
--    publishable key); writes are service role / migrations only.
--
-- This migration creates the library ONLY. The resolution fold
-- (vehicle_nameplate_resolution, resolver function, triggers, sweep)
-- is a separate follow-up migration so this table can be reviewed,
-- seeded and verified on its own. No existing table is altered, no
-- writer changes, no reader changes yet.
--
-- Tables: new public.nameplate_assets. Reads: none at runtime.
-- Writes: storage.buckets (one row, on conflict do nothing).
--
-- REVERT: supabase/rollbacks/20261205150000_nameplate_assets_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

create table if not exists public.nameplate_assets (
  id                  uuid primary key default gen_random_uuid(),
  -- identity key; matched with lower() on both sides (see WHY)
  make                text not null,
  model               text,               -- null = make-level script
  series              text,               -- null = not series-specific
  trim                text,               -- null = not trim-specific
  year_from           int  not null,
  year_to             int  not null,
  kind                text not null check (kind in ('script','badge','emblem')),
  variant             text not null default 'metal'
                      check (variant in ('light','dark','metal')),
  asset_path          text not null,      -- Storage path of the SVG master
  verification_status text not null default 'drawn'
                      check (verification_status in ('verified','drawn')),
  source_image_id     uuid references public.vehicle_images(id),
                                          -- banked photo the artwork was
                                          -- traced from; required for
                                          -- 'verified' (check below)
  source_note         text,               -- provenance in words
  priority            int  not null default 0,  -- hand tiebreak for the resolver
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  check (year_from <= year_to),
  check (verification_status <> 'verified' or source_image_id is not null)
);
comment on table public.nameplate_assets is
  'Vector nameplate artwork library for the vehicle card design zone. One row per (make, model, series, trim, era, kind, variant). Writers: migrations / service role only. Reader: the vehicle_nameplate_resolution fold (follow-up migration), then vehicle_card / feed-query.';
comment on column public.nameplate_assets.source_image_id is
  'Banked vehicle_images row the artwork was traced from. Required when verification_status = verified: verified means witnessed, and the witness is this photo.';
comment on column public.nameplate_assets.asset_path is
  'Path inside the nameplates Storage bucket, deterministic from the natural key: <make>/<model-or-make>/<year_from>-<year_to>-<kind>-<variant>.svg';

create unique index if not exists nameplate_assets_natural_key
  on public.nameplate_assets
     (lower(make), lower(coalesce(model,'')), lower(coalesce(series,'')),
      lower(coalesce(trim,'')), year_from, year_to, kind, variant);
create index if not exists nameplate_assets_lookup
  on public.nameplate_assets (lower(make), lower(coalesce(model,'')), year_from, year_to);

alter table public.nameplate_assets enable row level security;
revoke all on public.nameplate_assets from anon, authenticated;
-- Public read is column-scoped on purpose: source_image_id is a photo
-- key (a subject key to the PII guardrail) and source_note is reviewer
-- provenance; both stay service-role only. The app renders asset_path
-- and never needs the witness key. The table-level read policy below
-- is covered for source_image_id in
-- scripts/guardrails/pii-exposure-allowlist.json.
grant select (id, make, model, series, trim, year_from, year_to,
              kind, variant, asset_path, verification_status,
              priority, created_at, updated_at)
  on public.nameplate_assets to anon, authenticated;
drop policy if exists nameplate_assets_read on public.nameplate_assets;
create policy nameplate_assets_read on public.nameplate_assets
  for select to anon, authenticated using (true);

-- Storage: one public bucket, deterministic paths (see asset_path comment).
insert into storage.buckets (id, name, public)
values ('nameplates', 'nameplates', true)
on conflict (id) do nothing;

commit;
