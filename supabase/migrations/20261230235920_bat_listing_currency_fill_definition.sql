-- vehicle_events_bat_listing_currency_fill: the definition production runs, recorded unchanged.
--
-- The function, its trigger on vehicle_events, the register it reads (bat_listing_currency_v1) and the key function
-- (bat_listing_url_key) were applied to production on 2026-11-08 and no migration carried them. Read from production
-- 2026-12-30 23:19 UTC with pg_get_functiondef and the catalog; md5(prosrc) = cac9486379edf1a7e1199f6490f87e22.
-- Nothing here changes production: the functions are replaced by themselves, the table and trigger are made only if absent.
-- The register's 52,967 rows are data and are not recorded here; all were observed on 2026-11-08, so a lot listed since is
-- not in it and gets no currency from this trigger.
-- Contract: supabase/sql/test_bat_listing_currency_fill.sql.
-- Undo: supabase/rollbacks/20261230235920_bat_listing_currency_fill_definition_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.bat_listing_currency_v1 (
  listing_url text PRIMARY KEY CHECK (listing_url ~ '^https://bringatrailer\.com/listing/[^/]+$'),
  currency_code text NOT NULL CHECK (currency_code ~ '^[A-Z]{3}$'),
  country_code text,
  source_url text NOT NULL,
  source_quote text NOT NULL,
  observed_at timestamptz NOT NULL DEFAULT now(),
  run_id text NOT NULL
);
ALTER TABLE public.bat_listing_currency_v1 ENABLE ROW LEVEL SECURITY;  -- no policy: only the service role reads it

CREATE OR REPLACE FUNCTION public.bat_listing_url_key(u text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select regexp_replace(rtrim(split_part(split_part(u,'?',1),'#',1),'/'),'^https?://(www\.)?bringatrailer\.com/','https://bringatrailer.com/') $function$;

CREATE OR REPLACE FUNCTION public.vehicle_events_bat_listing_currency_fill()
 RETURNS trigger
 LANGUAGE plpgsql
 -- house-ok: write-time fill for one house from a register of that house's own lots; no page reads it. Outside the body, so prosrc is unchanged.
AS $function$
declare r public.bat_listing_currency_v1;
begin
  if NEW.source_platform = 'bat' and NEW.currency_code is null and NEW.source_url is not null then
    select * into r from public.bat_listing_currency_v1 where listing_url = public.bat_listing_url_key(NEW.source_url);
    if found then
      NEW.currency_code := r.currency_code;
      NEW.currency_source := 'bat_listing_currency_v1 ('||r.run_id||'): '||r.source_quote||' ['||r.source_url||', observed '||r.observed_at::date||']';
    end if;
  end if;
  return NEW;
end $function$;

DO $do$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.vehicle_events'::regclass AND tgname = 'trg_vehicle_events_bat_listing_currency') THEN
    CREATE TRIGGER trg_vehicle_events_bat_listing_currency BEFORE INSERT OR UPDATE OF source_url, currency_code ON public.vehicle_events
      FOR EACH ROW WHEN (new.source_platform = 'bat'::text AND new.currency_code IS NULL)
      EXECUTE FUNCTION public.vehicle_events_bat_listing_currency_fill();
  END IF;
END $do$;
COMMIT;
