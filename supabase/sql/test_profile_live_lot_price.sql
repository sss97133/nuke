-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261230235741_profile_live_lot_price.sql: a car sold or passed before, and open now, leads with the open
-- lot's current bid; every other car's header is left alone. The profile reader is a stand-in that holds production's
-- text at the place the migration edits; the claim function is the real one, read as anon.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: production holds no foreign key on this column (read 2026-12-30); the stand-in matches it.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), is_public boolean DEFAULT true, deleted_at timestamptz,
  merged_into_vehicle_id uuid, listing_url text, sale_status text, sale_price integer, high_bid integer, origin_metadata jsonb);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE RESTRICT, source_platform text, source_url text,
  event_type text DEFAULT 'auction', event_status text DEFAULT 'active', ended_at timestamptz DEFAULT now() + interval '1 day',
  sold_at timestamptz, final_price numeric, current_price numeric, duplicate_of_event_id uuid, identity_check text, source_suspect text[]);
CREATE TABLE public.auction_events_canonical (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE RESTRICT, source text, source_url text, outcome text DEFAULT 'live',
  auction_end_date timestamptz DEFAULT now() + interval '1 day', high_bid numeric);
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon;

CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $function$
DECLARE
  relist_doc jsonb;
  relist_head jsonb;
  relist_change jsonb;
BEGIN
  relist_doc := (SELECT jsonb_build_object('vehicle_id', v.id, 'sections', jsonb_build_array(jsonb_build_object('kind', 'masthead', 'make', 'Kept',
    'header_form', CASE WHEN v.listing_url LIKE '%typed%' THEN '{}'::jsonb END,
    'price', jsonb_strip_nulls(jsonb_build_object('value', v.sale_price, 'qualification', CASE WHEN v.listing_url LIKE '%qualified%' THEN '{}'::jsonb END)),
    'priceLabel', 'Last recorded sale'), '"timeline"'::jsonb)) FROM public.vehicles v WHERE v.id = p_vehicle_id);
  relist_head := relist_doc#>'{sections,0}';
  -- active_relist_v1. A previous reserve miss can carry the next
  RETURN relist_doc;
END
$function$;
CREATE TEMP TABLE was AS SELECT prosrc FROM pg_proc WHERE proname = 'vehicle_profile_read';
\ir ../migrations/20261230235741_profile_live_lot_price.sql
\ir ../migrations/20261230235741_profile_live_lot_price.sql

-- One car sold at 17,500 whose next lot is open at 7,700; the monitor's row for that lot has seen 7,800.
CREATE FUNCTION public.relisted(p_name text, p_monitor jsonb DEFAULT '{"currency":"usd"}') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE car uuid;
BEGIN
  INSERT INTO public.vehicles (listing_url, sale_status, sale_price) VALUES ('https://h.test/' || p_name, 'sold', 17500) RETURNING id INTO car;
  INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, current_price) VALUES (car, 'some_house', 'https://h.test/' || p_name || '-2', 7700);
  INSERT INTO public.auction_events_canonical (vehicle_id, source, source_url, high_bid) VALUES (car, 'some_house', 'https://h.test/' || p_name || '-2/', 7700);
  INSERT INTO public.vehicles (listing_url, sale_status, high_bid, origin_metadata) VALUES ('https://h.test/' || p_name || '-2', 'auction_live', 7800, p_monitor);
  RETURN car;
END $$;
CREATE FUNCTION public.head(p uuid) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws('/', h#>>'{price,value}', h#>>'{price,unit}', h->>'priceLabel', h#>>'{price,source,label}', h#>>'{price,source,url}', h->>'make')
  FROM (SELECT public.vehicle_profile_read(p)#>'{sections,0}' AS h) x $$;
DO $t$
DECLARE car uuid; label text; got text; kept constant text := '17500/Last recorded sale/Kept';
BEGIN
  car := public.relisted('sold');
  SET LOCAL ROLE anon;
  got := public.head(car);
  RESET ROLE;
  IF got <> '7800/USD/Current bid/SOME HOUSE/https://h.test/sold-2/Kept' THEN RAISE EXCEPTION 'a relisted car leads with its open lot; got %', got; END IF;

  got := public.head(public.relisted('nounit', '{}'));
  IF got <> '7800//Current bid · currency unrecorded/SOME HOUSE/https://h.test/nounit-2/Kept' THEN RAISE EXCEPTION 'an unstated currency is said so; got %', got; END IF;

  FOREACH label IN ARRAY ARRAY['typed','qualified','closed','ended','two','same','claimed','mismatch','suspect','duplicate','norow','private','zero','left','unread'] LOOP
    car := public.relisted(label);
    CASE label
      WHEN 'closed' THEN UPDATE public.vehicle_events SET ended_at = now() - interval '1 minute' WHERE vehicle_id = car;
      WHEN 'ended' THEN UPDATE public.vehicle_events SET event_status = 'ended' WHERE vehicle_id = car;
      WHEN 'two' THEN INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, current_price) VALUES (car, 'other', 'https://o.test/1', 9);
      WHEN 'same' THEN UPDATE public.vehicle_events SET source_url = 'https://h.test/same/' WHERE vehicle_id = car;
      WHEN 'claimed' THEN INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, current_price)
        SELECT id, 'some_house', 'https://h.test/claimed-2/', 7700 FROM public.vehicles WHERE listing_url = 'https://h.test/claimed-2';
      WHEN 'mismatch' THEN UPDATE public.vehicle_events SET identity_check = 'mismatch' WHERE vehicle_id = car;
      WHEN 'suspect' THEN UPDATE public.vehicle_events SET source_suspect = '{vehicle_id}' WHERE vehicle_id = car;
      WHEN 'duplicate' THEN UPDATE public.vehicle_events SET duplicate_of_event_id = id WHERE vehicle_id = car;
      WHEN 'norow' THEN DELETE FROM public.auction_events_canonical WHERE vehicle_id = car;
      WHEN 'private' THEN UPDATE public.vehicles SET is_public = false WHERE id = car;
      WHEN 'zero' THEN UPDATE public.vehicle_events SET current_price = 0 WHERE vehicle_id = car;
        UPDATE public.auction_events_canonical SET high_bid = 0 WHERE vehicle_id = car;
        UPDATE public.vehicles SET high_bid = NULL WHERE listing_url = 'https://h.test/zero-2';
      WHEN 'left' THEN UPDATE public.vehicles SET sale_status = 'ended' WHERE listing_url = 'https://h.test/left-2';
      WHEN 'unread' THEN DELETE FROM public.vehicles WHERE listing_url = 'https://h.test/unread-2';
      ELSE NULL;
    END CASE;
    got := public.head(car);
    IF got <> kept THEN RAISE EXCEPTION '%: the header must stay as it was; got %', label, got; END IF;
  END LOOP;
END $t$;

\ir ../rollbacks/20261230235741_profile_live_lot_price_down.sql
\ir ../rollbacks/20261230235741_profile_live_lot_price_down.sql
DO $$ BEGIN
  IF (SELECT prosrc FROM was) <> (SELECT prosrc FROM pg_proc WHERE proname = 'vehicle_profile_read')
     OR to_regprocedure('public.vehicle_live_lot_claim(uuid)') IS NOT NULL THEN RAISE EXCEPTION 'the undo must restore the reader'; END IF;
END $$;
SELECT 'ok' AS profile_live_lot_price;
