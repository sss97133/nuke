-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Shared by test_auction_room_pace.sql, test_auction_room_events.sql and test_auction_room_read.sql.
-- The four small functions are the live text: text_redact_contact (20261223230500), external_auction_bid_currency
-- (20261018234500), normalize_listing_url_key (20260112000002). market_venue_label is cut to the houses used here.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
SET timezone = 'UTC';
DO $$
DECLARE r text;
BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.auction_comments') IS NOT NULL THEN RAISE EXCEPTION 'Empty disposable database required'; END IF;
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
CREATE FUNCTION pg_temp.ok(label text, yes boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF yes IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz, listing_kind text);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), source text,
  source_url text, outcome text, auction_end_date timestamptz, duplicate_of uuid REFERENCES public.auction_events(id));
CREATE INDEX idx_auction_events_end_date ON public.auction_events (auction_end_date);
CREATE VIEW public.auction_events_canonical WITH (security_invoker = true) AS SELECT * FROM public.auction_events;
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), platform text,
  source_url text, content_hash text, posted_at timestamptz, hours_until_close numeric, author_username text, is_seller boolean, comment_type text,
  comment_text text, bid_amount numeric, bat_comment_id bigint, source_comment_id text, created_at timestamptz DEFAULT now());
CREATE INDEX idx_auction_comments_created_at ON public.auction_comments (created_at DESC);
ALTER TABLE public.auction_comments ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.pipeline_registry (table_name text, column_name text, owned_by text, description text, do_not_write_directly boolean, write_via text);
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobname text PRIMARY KEY, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$ INSERT INTO cron.job VALUES ($1, $2, $3); SELECT 1::bigint $$;
CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = $1; SELECT true $$;
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text,
  boolean DEFAULT false, integer DEFAULT 3, text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ SELECT $$;
CREATE FUNCTION public.market_venue_label(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE regexp_replace(lower(p), '[^a-z0-9]', '', 'g') WHEN 'bat' THEN 'Bring a Trailer' WHEN 'bringatrailer' THEN 'Bring a Trailer'
    WHEN 'collectingcars' THEN 'Collecting Cars' ELSE p END $$;
CREATE OR REPLACE FUNCTION public.text_redact_contact(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  -- Same patterns as the email and phone rows of contact_redaction_rules.
  SELECT regexp_replace(regexp_replace(p_text,
    '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.(?!(?:jpe?g|png|webp|gif|avif|heic|svg)\M)[A-Za-z]{2,}', '[contact through Nuke]', 'g'),
    '(?i)(\(\d{3}\)|(?<!\m(?:(?:vin|vins|chassis)(?: ?(?:#|(?:no|num|nr|number|code|plate)\M\.?))?|(?:serial|engine|motor|frame|body|casting|part|stock|transmission|gearbox|lot|title)(?: ?#| (?:no|num|nr|number|code)\M\.?))(?: (?:is|was|as|of|reads))?[ 	:=#]{0,3})\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g')
$function$;
CREATE OR REPLACE FUNCTION public.external_auction_bid_currency(p_platform text, p_text text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT CASE
    WHEN p_text ~ '^\s*(USD|EUR|GBP|CHF|CAD|AUD|NZD|JPY|SEK|NOK|DKK|MXN)\M' THEN substring(p_text from '^\s*([A-Z]{3})')
    WHEN p_text ~ '^\s*(Bid\s+)?\$' THEN 'USD'
    WHEN p_text ~ '^\s*€' THEN 'EUR'
    WHEN p_text ~ '^\s*£' THEN 'GBP'
    WHEN p_platform = 'cars_and_bids' THEN 'USD'
    ELSE NULL END
$$;
CREATE OR REPLACE FUNCTION public.normalize_listing_url_key(p_url text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT
    CASE
      WHEN p_url IS NULL THEN NULL
      ELSE NULLIF(
        regexp_replace(
          regexp_replace(
            regexp_replace(
              regexp_replace(lower(trim(p_url)), '[?#].*$', ''),
              '^https?://', ''
            ),
            '^www\.', ''
          ),
          '/+$', ''
        ),
        ''
      )
    END
$$;
