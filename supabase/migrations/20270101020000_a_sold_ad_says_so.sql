-- What Facebook shows of an ad reaches the car: "Sold", with the day it was read, and an ad that is up again.
--
-- Measured live 2026-12-31, listings beside the event each one landed (by car, site and ad number):
--   437 ads a saved list showed as "Sold": the event says "ended" and not why. Five of them had been up on record before (all five turned
--       today), and their end is dated by the last day they were for sale, not by the day they showed Sold (one: up on Dec 29 7:49 pm,
--       Sold on Dec 31 3:23 pm, event ended Dec 29 7:49 pm).
--   158 ads a look found Sold or gone: ended, and not why.
--   41 ads that were up again at their next look: still ended.
--   1,274 ads up at their last look: for 1,228 the event's change clock did not move, so the market feed counts from the day before.
-- A car's page could only say "The ad has ended. Sale outcome unknown."
--
--   1. marketplace_listing_sold_clock(): a listing that turns "Sold" has the day it did and the reason, and loses both when it is for sale
--      again. One that arrives as "Sold" has the reason alone: it was never seen up, so nobody knows the day, and a life of 0 days is false.
--   2. land_marketplace_listing_event(): copies why an ad ended (metadata.removal, the shape direct.ts writes) and when that was read; opens
--      an ad again that is seen up after its end; does not date an end before the listing's own; carries the posting time of either capture;
--      a listing dated by its posting day says when it was last seen up; and every landing moves the clock the feed follows.
--   3. ad_marked_sold(): what such an event says of the sale: by when, and within what time of being listed.
--   4. vehicle_ad_ask_claim(): "Last ask · marked sold", and the sentence behind it. An asking price is never a sale price: nothing here
--      writes a sale, an outcome or an amount.
-- Tables touched: marketplace_listings (a trigger; removal_reason of the 437, removed_at of the five), listing_outcomes (the day of the five),
-- vehicle_events (about 1,900 Facebook events through their writer: ended_at, event_status, metadata, updated_at),
-- marketplace_listing_event_log, done_checks (a row).
SET lock_timeout = '5s';
SET statement_timeout = '55s';

DO $guard$
DECLARE v text;
BEGIN
  SELECT string_agg(p.proname, ', ') INTO v FROM pg_proc p
  WHERE p.oid IN (to_regprocedure('public.land_marketplace_listing_event(uuid,text,boolean)'), to_regprocedure('public.vehicle_ad_ask_claim(uuid,jsonb)'))
    AND md5(p.prosrc) NOT IN ('a65ca29273dd4090feff726667d9fea2', '7e644fc44e42041aeb114ea39b46a32e', 'f161045c0e4510a2531e8b28e0457171', 'e533bc14cf83561a48b8d0be03b7ed6e');
  IF v IS NOT NULL THEN RAISE EXCEPTION '% changed since this was written: build this file on the current body', v; END IF;
END
$guard$;

BEGIN;
-- 1. The day a listing showed Sold.
CREATE OR REPLACE FUNCTION public.marketplace_listing_sold_clock() RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $function$
BEGIN
  -- "Sold" is the word as the site shows it. Our own writers say "sold" and bring their day and reason along.
  IF TG_OP = 'INSERT' THEN
    IF NEW.status = 'Sold' THEN NEW.removal_reason := coalesce(NEW.removal_reason, 'displayed_sold'); END IF;
  ELSIF NEW.status = 'Sold' AND OLD.status IS DISTINCT FROM 'Sold' THEN
    -- For sale on record until now: this is when it was seen to have sold. An ad a look had not found keeps the day of that look.
    NEW.removed_at := coalesce(NEW.removed_at, now());
    NEW.last_seen_at := greatest(NEW.last_seen_at, now());
    IF NEW.removal_reason IS NOT DISTINCT FROM OLD.removal_reason THEN NEW.removal_reason := 'displayed_sold'; END IF;
  ELSIF NEW.status = 'Sold' THEN
    -- Said again, by a writer that may send every column: what we have stays.
    NEW.removed_at := coalesce(NEW.removed_at, OLD.removed_at);
    NEW.removal_reason := coalesce(NEW.removal_reason, OLD.removal_reason);
  ELSIF OLD.status = 'Sold' AND lower(coalesce(NEW.status, '')) NOT IN ('sold', 'removed', 'ended')
        AND NEW.removal_reason = 'displayed_sold' AND NEW.removed_at IS NOT DISTINCT FROM OLD.removed_at THEN
    -- For sale again, said by a writer that does not know of the day.
    NEW.removed_at := NULL;
    NEW.removal_reason := NULL;
    NEW.last_seen_at := greatest(NEW.last_seen_at, now());
  END IF;
  RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION public.marketplace_listing_sold_clock() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.marketplace_listing_sold_clock() IS
'Trigger of marketplace_listings: a listing whose status turns to Sold gets removed_at (now, unless a look had already not found it), last_seen_at and removal_reason displayed_sold. One that arrives as Sold gets the reason alone: it was never seen up, so removed_at stays empty. One that is for sale again loses both and was seen now.';
DROP TRIGGER IF EXISTS trg_01_sold_clock ON public.marketplace_listings;
CREATE TRIGGER trg_01_sold_clock BEFORE INSERT OR UPDATE OF status ON public.marketplace_listings
  FOR EACH ROW EXECUTE FUNCTION public.marketplace_listing_sold_clock();

-- 2. The writer of a Facebook ad's event.
-- guardrail-allow(testimony-write): land_marketplace_listing_event: the sanctioned writer of these events, replaced on its live text.
CREATE OR REPLACE FUNCTION public.land_marketplace_listing_event(
  p_listing_id uuid,
  p_run_id text DEFAULT NULL,
  p_raise boolean DEFAULT true
) RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  m public.marketplace_listings%ROWTYPE;
  v_run text;
  v_url text;
  v_posted_at timestamptz;
  v_sighted_at timestamptz;
  v_observed_at timestamptz;
  v_price numeric;
  v_gone boolean;
  v_ended_at timestamptz;
  v_prior timestamptz;
  v_event_id uuid;
  v_status text;
  v_live_status text;
  v_sold_at timestamptz;
  v_ended_live timestamptz;
  v_meta jsonb;
  v_locked boolean;
  v_action text;
  v_prior_for_sale boolean;
  v_for_sale_set boolean := false;
  v_seen_recently boolean;
  v_listed_at timestamptz;
  v_removal jsonb;
  v_back boolean := false;
BEGIN
  SELECT * INTO m FROM public.marketplace_listings WHERE id = p_listing_id;
  IF NOT FOUND THEN
    RETURN 'skipped_missing_listing';
  END IF;

  IF m.vehicle_id IS NULL OR btrim(coalesce(m.facebook_id, '')) = '' THEN
    RETURN 'skipped_no_vehicle';
  END IF;

  IF coalesce(m.platform, 'facebook_marketplace') NOT IN ('facebook_marketplace', 'facebook-marketplace', 'facebook') THEN
    RETURN 'skipped_platform';
  END IF;

  v_run := nullif(btrim(coalesce(p_run_id, current_setting('app.run_id', true), '')), '');
  IF v_run IS NULL THEN
    v_run := 'land_marketplace_listing_event:' || to_char(timezone('UTC', now()), 'YYYY-MM-DD') || ':' || txid_current()::text;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = m.vehicle_id) THEN
    INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, vehicle_id, action, detail)
    VALUES (v_run, m.id, m.vehicle_id, 'skipped_missing_vehicle', 'vehicle_id not in vehicles');
    RETURN 'skipped_missing_vehicle';
  END IF;

  v_url := 'https://www.facebook.com/marketplace/item/' || btrim(m.facebook_id) || '/';

  v_posted_at := public.marketplace_listing_posted_at(m.raw_scrape_data);
  -- When the seller listed it, by either capture. Only the first of the two is also the board's clock (below).
  v_listed_at := coalesce(v_posted_at, CASE WHEN pg_input_is_valid(substring(m.raw_scrape_data #>> '{original_direct_input,posted_at}' FROM '^\d{4}-\d\d-\d\d.*'), 'timestamptz')
                                            THEN (m.raw_scrape_data #>> '{original_direct_input,posted_at}')::timestamptz END);

  BEGIN
    v_sighted_at := coalesce(
      greatest((nullif(btrim(m.raw_scrape_data->>'retrieved_at_utc'), ''))::timestamptz, m.last_seen_at),
      m.first_seen_at,
      m.scraped_at,
      m.created_at,
      now()
    );
  EXCEPTION WHEN others THEN
    v_sighted_at := coalesce(m.last_seen_at, m.first_seen_at, m.scraped_at, m.created_at, now());
  END;

  -- Board window (classified_listing_seen_at reads source_observed_at / extracted_at).
  -- Use the listing's own posted time when Muse provided it; never treat save time as the post date.
  v_observed_at := coalesce(v_posted_at, v_sighted_at);

  v_price := coalesce(m.current_price, m.price::numeric);
  IF v_price IS NOT NULL AND v_price <= 0 THEN
    v_price := NULL;
  END IF;

  v_gone := lower(coalesce(m.status, '')) IN ('sold', 'removed', 'ended')
            OR m.removed_at IS NOT NULL;
  v_ended_at := CASE WHEN v_gone THEN coalesce(m.removed_at, m.last_seen_at, v_sighted_at) END;
  -- Why it ended, as the listing has it, and when that was read: "Sold" can follow a look that did not find the page.
  IF v_gone AND m.removal_reason IS NOT NULL THEN
    v_removal := jsonb_build_object('reason', m.removal_reason, 'observed_at',
      to_char(greatest(v_ended_at, m.last_seen_at) AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
  END IF;

  SELECT ve.id, ve.event_status, ve.sold_at, ve.ended_at, ve.metadata
    INTO v_event_id, v_live_status, v_sold_at, v_ended_live, v_meta
  FROM public.vehicle_events ve
  WHERE ve.vehicle_id = m.vehicle_id
    AND ve.source_platform = 'facebook_marketplace'
    AND ve.source_listing_id = btrim(m.facebook_id)
  LIMIT 1;

  IF v_event_id IS NOT NULL THEN
    -- Sighting freshness, not the posted-at board clock.
    v_prior := CASE
      WHEN v_meta ? 'source_sighted_at'
           AND (v_meta->>'source_sighted_at') ~ '^[0-9]{4}-'
      THEN (v_meta->>'source_sighted_at')::timestamptz
      WHEN v_meta ? 'source_observed_at'
           AND (v_meta->>'source_observed_at') ~ '^[0-9]{4}-'
           AND coalesce(v_meta->>'source_observed_at_is_posted_at', '') IS DISTINCT FROM 'true'
      THEN (v_meta->>'source_observed_at')::timestamptz
    END;
    IF v_prior IS NOT NULL AND v_sighted_at < v_prior THEN
      INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, event_id, vehicle_id, action, detail)
      VALUES (v_run, m.id, v_event_id, m.vehicle_id, 'skipped_older_observation', v_prior::text);
      RETURN 'skipped_older_observation';
    END IF;

    v_locked := coalesce((v_meta->>'clock_locked_by_supersession')::boolean, false)
                OR (jsonb_typeof(v_meta->'episode_supersessions') = 'array'
                    AND jsonb_array_length(v_meta->'episode_supersessions') > 0) IS TRUE;

    -- Seen up after its end: the ad is open again. The end it had is kept beside it.
    v_back := NOT v_gone AND v_ended_live IS NOT NULL AND v_sighted_at > v_ended_live AND NOT v_locked AND coalesce(v_live_status, '') <> 'sold';
    v_meta := coalesce(v_meta, '{}'::jsonb);
    IF v_back THEN
      v_meta := (v_meta - 'removal') || jsonb_build_object('reopened', coalesce(v_meta->'reopened', '[]'::jsonb) || jsonb_build_array(jsonb_strip_nulls(
        jsonb_build_object('ended_at', v_ended_live, 'removal', v_meta->'removal', 'up_at', v_sighted_at))));
    ELSIF v_removal IS NOT NULL AND v_meta #>> '{removal,reason}' IS DISTINCT FROM m.removal_reason THEN
      v_meta := v_meta || jsonb_build_object('removal', v_removal);
    END IF;

    v_meta := v_meta || jsonb_build_object(
      'source', 'marketplace_listings',
      'source_observed_at', to_char(v_observed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
      'source_sighted_at', to_char(v_sighted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
      'source_observed_at_is_posted_at', (v_posted_at IS NOT NULL),
      'marketplace_listing_id', m.id
    );
    -- An ad on its posting clock lives from its last sighting all the same.
    IF v_posted_at IS NOT NULL THEN
      v_meta := v_meta || jsonb_build_object(
        'listing_posted_at', to_char(v_posted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'last_checked_at', to_char(v_sighted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
      );
    ELSIF v_listed_at IS NOT NULL AND NOT v_meta ? 'listing_posted_at' THEN
      v_meta := v_meta || jsonb_build_object('listing_posted_at', to_char(v_listed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
    END IF;

    UPDATE public.vehicle_events
    SET source_url = v_url,
        current_price = COALESCE(v_price, current_price),
        event_status = CASE
          WHEN v_gone AND coalesce(event_status, '') NOT IN ('ended', 'sold') THEN 'ended'
          WHEN v_back THEN 'active'
          ELSE event_status
        END,
        -- An end is not dated before the listing's own.
        ended_at = CASE
          WHEN v_locked THEN ended_at
          WHEN v_back THEN NULL
          WHEN v_gone AND (ended_at IS NULL OR m.removed_at > ended_at) THEN v_ended_at
          ELSE ended_at
        END,
        extracted_at = COALESCE(extracted_at, v_observed_at),
        metadata = v_meta,
        -- The market feed follows this clock (classified_asks_live_refold_stage): seen up at the same price is news to it too.
        updated_at = now()
    WHERE id = v_event_id;

    v_action := CASE WHEN v_gone THEN 'ended' WHEN v_back THEN 'reopened' ELSE 'updated' END;
  ELSE
    v_status := CASE WHEN v_gone THEN 'ended' ELSE 'unknown' END;
    INSERT INTO public.vehicle_events (
      vehicle_id,
      source_platform,
      source_listing_id,
      source_url,
      event_type,
      event_status,
      current_price,
      ended_at,
      extracted_at,
      extraction_method,
      extraction_run_id,
      metadata
    ) VALUES (
      m.vehicle_id,
      'facebook_marketplace',
      btrim(m.facebook_id),
      v_url,
      'listing',
      v_status,
      v_price,
      v_ended_at,
      v_observed_at,
      'land_marketplace_listing_event',
      v_run,
      jsonb_build_object(
        'source', 'marketplace_listings',
        'source_observed_at', to_char(v_observed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'source_sighted_at', to_char(v_sighted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'source_observed_at_is_posted_at', (v_posted_at IS NOT NULL),
        'marketplace_listing_id', m.id
      ) || CASE WHEN v_listed_at IS NOT NULL THEN jsonb_build_object(
        'listing_posted_at', to_char(v_listed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
      ) ELSE '{}'::jsonb END || CASE WHEN v_posted_at IS NOT NULL THEN jsonb_build_object(
        'last_checked_at', to_char(v_sighted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
      ) ELSE '{}'::jsonb END || CASE WHEN v_removal IS NOT NULL THEN jsonb_build_object('removal', v_removal) ELSE '{}'::jsonb END
    )
    RETURNING id INTO v_event_id;
    v_action := CASE WHEN v_gone THEN 'inserted_ended' ELSE 'inserted' END;
  END IF;

  -- Only mark the vehicle for sale when this listing was seen recently.
  -- A late backfill of October (or older) rows must not flip is_for_sale.
  -- Use the sighting clock, not the posted-at board clock.
  v_seen_recently := coalesce(m.last_seen_at, v_sighted_at) >= now() - interval '14 days';
  IF NOT v_gone AND v_seen_recently THEN
    SELECT is_for_sale INTO v_prior_for_sale
    FROM public.vehicles
    WHERE id = m.vehicle_id;

    IF v_prior_for_sale IS NOT TRUE THEN
      UPDATE public.vehicles
      SET is_for_sale = true
      WHERE id = m.vehicle_id
        AND is_for_sale IS NOT TRUE;
      IF FOUND THEN
        v_for_sale_set := true;
      END IF;
    END IF;
  END IF;

  INSERT INTO public.marketplace_listing_event_log (
    run_id, listing_id, event_id, vehicle_id, action, prior_is_for_sale, detail
  ) VALUES (
    v_run, m.id, v_event_id, m.vehicle_id, v_action,
    CASE WHEN v_for_sale_set THEN v_prior_for_sale END,
    CASE WHEN v_back OR (v_gone AND m.removed_at > v_ended_live AND NOT v_locked) THEN 'ended_at was ' || v_ended_live::text END
  );

  IF v_for_sale_set THEN
    INSERT INTO public.marketplace_listing_event_log (
      run_id, listing_id, event_id, vehicle_id, action, prior_is_for_sale
    ) VALUES (
      v_run, m.id, v_event_id, m.vehicle_id, 'for_sale_set', v_prior_for_sale
    );
  END IF;

  RETURN v_action;
EXCEPTION WHEN others THEN
  INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, vehicle_id, action, detail)
  VALUES (coalesce(v_run, p_run_id, 'error'), p_listing_id, m.vehicle_id, 'error', SQLERRM);
  IF p_raise THEN
    RAISE;
  END IF;
  RAISE WARNING 'land_marketplace_listing_event %: %', p_listing_id, SQLERRM;
  RETURN 'error';
END;
$fn$;

-- 3. What the event says of the sale.
CREATE OR REPLACE FUNCTION public.ad_marked_sold(p_metadata jsonb) RETURNS jsonb
LANGUAGE sql STABLE PARALLEL SAFE
SET search_path TO ''
AS $function$
  SELECT jsonb_strip_nulls(jsonb_build_object('by', t.sold, 'listed_at', t.listed, 'within', CASE
    WHEN t.listed >= t.sold THEN NULL
    WHEN t.sold - t.listed <= interval '1 hour' THEN '1 hour'
    WHEN t.sold - t.listed <= interval '72 hours' THEN ceil(extract(epoch FROM t.sold - t.listed) / 3600)::int || ' hours'
    WHEN t.sold - t.listed <= interval '30 days' THEN ceil(extract(epoch FROM t.sold - t.listed) / 86400)::int || ' days' END))
  FROM (SELECT
    CASE WHEN pg_input_is_valid(substring(p_metadata #>> '{removal,observed_at}' FROM '^\d{4}-\d\d-\d\d.*'), 'timestamptz') THEN (p_metadata #>> '{removal,observed_at}')::timestamptz END AS sold,
    CASE WHEN pg_input_is_valid(substring(p_metadata->>'listing_posted_at' FROM '^\d{4}-\d\d-\d\d.*'), 'timestamptz') THEN (p_metadata->>'listing_posted_at')::timestamptz END AS listed) t
  WHERE p_metadata #>> '{removal,reason}' = 'displayed_sold' AND t.sold <= now()
$function$;
REVOKE ALL ON FUNCTION public.ad_marked_sold(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ad_marked_sold(jsonb) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.ad_marked_sold(jsonb) IS
'From a listing event''s metadata: the seller marked the ad Sold by this time (by: when the site was read as showing it), listed at listed_at, so within this time of listing it (within: hours up to 72, days up to 30, absent when the posting time is unknown or longer ago). Null for an ad that is up, or gone for a reason nobody stated. It says nothing of the price.';

-- 4. The words on the car's page.
CREATE OR REPLACE FUNCTION public.vehicle_ad_ask_claim(p_vehicle_id uuid, p_head jsonb)
RETURNS jsonb
LANGUAGE sql STABLE
SET search_path TO ''
AS $function$
  WITH ads AS MATERIALIZED (SELECT * FROM public.vehicle_ask_ads(ARRAY[p_vehicle_id]) a WHERE a.amount > 0),
  car AS MATERIALIZED (
    SELECT v.user_id IS NOT NULL OR v.owner_id IS NOT NULL OR v.uploaded_by IS NOT NULL AS held,
      (p_head#>>'{price,value}')::numeric AS amount, (p_head#>>'{price,observed_at}')::timestamptz AS as_of
    FROM public.vehicles v WHERE v.id = p_vehicle_id),
  ad AS (
    SELECT a.*, c.amount IS NULL AS blank FROM ads a CROSS JOIN car c
    WHERE CASE WHEN c.amount IS NULL
          -- A header without a price: what was asked last. An ad that is up states the price of the car itself (vehicle_price_facts).
          THEN NOT c.held AND NOT EXISTS (SELECT FROM ads o WHERE o.state = 'seen')
          ELSE a.amount = c.amount END
    ORDER BY a.state = 'seen' DESC, a.checked_at DESC NULLS LAST, a.event_id DESC
    LIMIT 1),
  -- An ad that ended because the seller marked it sold (ad_marked_sold).
  told AS (
    SELECT a.*, public.ad_marked_sold(e.metadata) AS sold FROM ad a LEFT JOIN public.vehicle_events e ON e.id = a.event_id AND a.state = 'ended')
  SELECT jsonb_build_object(
    'priceLabel', replace(CASE WHEN a.blank THEN 'Last ask' || CASE WHEN a.currency IS NULL THEN ' · currency unrecorded' ELSE '' END
                       WHEN a.state = 'seen' THEN p_head->>'priceLabel' ELSE replace(p_head->>'priceLabel', 'Asking', 'Last ask') END,
                    'Last ask', CASE WHEN a.sold IS NULL THEN 'Last ask' ELSE 'Last ask · marked sold' END),
    'price', CASE WHEN a.blank THEN jsonb_build_object('value', a.amount, 'unit', coalesce(a.currency, ''), 'trust', 0.5, 'observed_at', a.amount_at,
                    'source', jsonb_build_object('kind', 'listing', 'method', 'ask', 'url', a.url, 'label', upper(translate(a.site, '-_', '  '))))
                  ELSE p_head->'price' END
      || CASE WHEN a.amount_at IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('observed_at', a.amount_at) END
      -- The header's own link stays when it opens this ad.
      || CASE WHEN a.blank OR a.url IS NULL
                OR rtrim(replace(a.url, '://www.', '://'), '/') = rtrim(replace(p_head#>>'{price,source,url}', '://www.', '://'), '/')
              THEN '{}'::jsonb
              ELSE jsonb_build_object('source', (p_head#>'{price,source}')
                || jsonb_build_object('url', a.url, 'label', upper(translate(a.site, '-_', '  ')))) END
      || CASE a.state WHEN 'seen' THEN '{}'::jsonb ELSE jsonb_build_object('qualification', jsonb_build_object('role', 'Last observed ask',
           'limitation', CASE WHEN a.sold IS NOT NULL THEN 'The seller marked it sold' || coalesce(' within ' || (a.sold->>'within') || ' of listing it', '')
                                                             || '. What it sold for is not stated.'
                              WHEN a.state = 'ended' THEN 'The ad has ended. Sale outcome unknown.'
                              ELSE 'The ad has not been seen since. Sale outcome unknown.' END)) END,
    'header_form', jsonb_build_object('kind', 'classified_ask', 'method', 'ad_ask_v1', 'vehicle_id', p_vehicle_id, 'event_id', a.event_id,
      'site', a.site, 'url', a.url, 'checked_at', a.checked_at, 'status', a.state)
      || CASE WHEN a.sold IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('sold', a.sold) END)
  FROM told a
  UNION ALL
  -- No ad on file states the price: it was read once, and nothing says that it is still asked.
  SELECT jsonb_build_object(
    'priceLabel', replace(p_head->>'priceLabel', 'Asking', 'Last ask'),
    'price', (p_head->'price') || jsonb_build_object('qualification', jsonb_build_object('role', 'Last observed ask',
      'limitation', 'No ad on file states this price now. Sale outcome unknown.')))
  FROM car c
  WHERE c.amount IS NOT NULL AND public.ask_is_up(NULL, c.as_of, c.held) IS FALSE
    AND NOT EXISTS (SELECT FROM ads a WHERE a.amount = c.amount)
$function$;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days)
VALUES ('facebook-ads-say-what-was-seen',
  'What Facebook showed of an ad stands on the car''s event: Sold or gone with its reason, up when it was up at the last look, and the market feed told',
  $q$with l as materialized (
    select m.vehicle_id, btrim(m.facebook_id) as ad, m.removed_at is not null or m.status = 'Sold' as gone, m.removal_reason, m.last_seen_at from public.marketplace_listings m
    where m.vehicle_id is not null and btrim(m.facebook_id) <> '' and m.id in (
      select x.id from public.marketplace_listings x where x.status = 'Sold' union
      select s.listing_id from public.fb_listing_sightings s where s.source = 'revisit_sweep' and s.seen_at >= now() - interval '3 days'))
  select count(*) filter (where case when l.gone then e.ended_at is null or e.metadata #>> '{removal,reason}' is distinct from l.removal_reason
      else e.ended_at is not null or e.updated_at < l.last_seen_at end)::bigint as left_n, count(*)::bigint as of_n
  from l join public.vehicle_events e on e.vehicle_id = l.vehicle_id and e.source_platform = 'facebook_marketplace' and e.source_listing_id = l.ad
  where e.event_status <> 'sold' and not e.metadata ?| array['clock_locked_by_supersession', 'episode_supersessions']$q$,
  '20270101020000_a_sold_ad_says_so', 3)
ON CONFLICT (key) DO NOTHING;
COMMIT;

-- 5. What is on file already, through the same trigger and writer. The Sold ads that had been up on record before: dated by the landing that
-- found them so. Their outcome in the listing log had the day they were last for sale.
UPDATE public.marketplace_listings m SET removed_at = t.turned, removal_reason = coalesce(m.removal_reason, 'displayed_sold')
FROM (SELECT g.listing_id, min(g.created_at) FILTER (WHERE g.action = 'ended') AS turned FROM public.marketplace_listing_event_log g
  WHERE g.listing_id IN (SELECT x.id FROM public.marketplace_listings x WHERE x.status = 'Sold' AND x.removed_at IS NULL)
  GROUP BY g.listing_id HAVING count(*) FILTER (WHERE g.action = 'inserted_ended') = 0) t
WHERE m.id = t.listing_id AND t.turned > m.last_seen_at AND m.status = 'Sold' AND m.removed_at IS NULL;
UPDATE public.listing_outcomes o SET outcome_at = m.removed_at, days_from_first_seen = extract(epoch FROM m.removed_at - coalesce(m.first_seen_at, m.created_at)) / 86400.0
FROM public.marketplace_listings m
WHERE m.status = 'Sold' AND m.removal_reason = 'displayed_sold' AND o.marketplace_listing_id = m.id AND o.outcome_kind = 'sold' AND o.outcome_at < m.removed_at;
-- The ones that arrived as Sold: the reason, and no day.
UPDATE public.marketplace_listings SET removal_reason = 'displayed_sold' WHERE status = 'Sold' AND removal_reason IS NULL;

-- Every Sold ad, every ad that was looked at and the saved ones seen up this week, landed again: four parts of about 480.
DO $land$ DECLARE r record; BEGIN
  FOR r IN SELECT s.listing_id FROM public.fb_listing_sightings s WHERE s.source = 'revisit_sweep' AND hashtext(s.listing_id::text) & 3 = 0
    UNION SELECT m.id FROM public.marketplace_listings m WHERE hashtext(m.id::text) & 3 = 0
      AND (m.status = 'Sold' OR m.user_saved AND m.removed_at IS NULL AND m.last_seen_at > now() - interval '8 days') LOOP
    PERFORM public.land_marketplace_listing_event(r.listing_id, '20270101020000', false);
  END LOOP;
END $land$;
DO $land$ DECLARE r record; BEGIN
  FOR r IN SELECT s.listing_id FROM public.fb_listing_sightings s WHERE s.source = 'revisit_sweep' AND hashtext(s.listing_id::text) & 3 = 1
    UNION SELECT m.id FROM public.marketplace_listings m WHERE hashtext(m.id::text) & 3 = 1
      AND (m.status = 'Sold' OR m.user_saved AND m.removed_at IS NULL AND m.last_seen_at > now() - interval '8 days') LOOP
    PERFORM public.land_marketplace_listing_event(r.listing_id, '20270101020000', false);
  END LOOP;
END $land$;
DO $land$ DECLARE r record; BEGIN
  FOR r IN SELECT s.listing_id FROM public.fb_listing_sightings s WHERE s.source = 'revisit_sweep' AND hashtext(s.listing_id::text) & 3 = 2
    UNION SELECT m.id FROM public.marketplace_listings m WHERE hashtext(m.id::text) & 3 = 2
      AND (m.status = 'Sold' OR m.user_saved AND m.removed_at IS NULL AND m.last_seen_at > now() - interval '8 days') LOOP
    PERFORM public.land_marketplace_listing_event(r.listing_id, '20270101020000', false);
  END LOOP;
END $land$;
DO $land$ DECLARE r record; BEGIN
  FOR r IN SELECT s.listing_id FROM public.fb_listing_sightings s WHERE s.source = 'revisit_sweep' AND hashtext(s.listing_id::text) & 3 = 3
    UNION SELECT m.id FROM public.marketplace_listings m WHERE hashtext(m.id::text) & 3 = 3
      AND (m.status = 'Sold' OR m.user_saved AND m.removed_at IS NULL AND m.last_seen_at > now() - interval '8 days') LOOP
    PERFORM public.land_marketplace_listing_event(r.listing_id, '20270101020000', false);
  END LOOP;
END $land$;

-- Said out loud in the release's log. A row that failed stays in the count above.
DO $say$ DECLARE v text; BEGIN
  SELECT string_agg(x.action || ' ' || x.n, ', ' ORDER BY x.n DESC) INTO v
  FROM (SELECT g.action, count(*) AS n FROM public.marketplace_listing_event_log g WHERE g.run_id = '20270101020000' GROUP BY 1) x;
  RAISE NOTICE 'landed again: %', v;
END $say$;
