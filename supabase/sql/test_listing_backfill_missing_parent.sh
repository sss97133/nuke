#!/usr/bin/env bash
# Run against an isolated local Postgres 17 server. Always creates a fresh database.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PGDATABASE="listing_parent_test_$$"
createdb "$PGDATABASE"
trap 'dropdb "$PGDATABASE"' EXIT
base=supabase/migrations/20261209280000_listing_observation_layer.sql
{
  cat <<'SQL'
create table public.vehicles (id uuid primary key);
create table public.condition_taxonomy(descriptor_id uuid primary key);
create table public.marketplace_listings(
id uuid primary key, vehicle_id uuid, platform text,url text,title text,description text, current_price numeric,price numeric,all_images text[],image_url text,status text,mileage int,removed_at timestamptz,location text,seller_name text,seller_profile_url text,first_seen_at timestamptz,created_at timestamptz default now(),last_seen_at timestamptz,parsed_year int,extracted_year int,parsed_make text, parsed_model text, transmission text, exterior_color text,listed_days_ago int,facebook_id text,removal_reason text);
create table public.marketplace_listing_event_log (run_id text, listing_id uuid,vehicle_id uuid,action text, detail text);
SQL
  # Use the actual original constraints, trigger, buckets, rules and cursor helpers.
  sed -n '/^CREATE TABLE IF NOT EXISTS public.listing_observation_types /,/^CREATE INDEX IF NOT EXISTS idx_listing_obs_read /p;
          /^CREATE TABLE IF NOT EXISTS public.listing_obs_cursors /,/^-- Archive lots /p;
          /^CREATE OR REPLACE FUNCTION public.listing_snapshot_capture_row(/,/^-- Pattern mining:/p' "$base"
} | psql -X -q -v ON_ERROR_STOP=1
psql -X -v ON_ERROR_STOP=1 -f supabase/migrations/20261213030445_listing_backfill_missing_parent.sql \
  -f supabase/sql/test_listing_backfill_missing_parent.sql
