-- How long the seller had held the car: read from each listing's own text, in the layer that reads listings.
--
-- Defect, measured live on 2026-12-30.
--   * vehicle_ownerships knows the day an owner got the car only when that was another known sale. start_at is empty on 174,753 of 353,875 live periods. Of the
--     178,752 owners who sold at a known lot, 4,217 have both days (2%), and that is all that S02, S16 and S48 can say about how long people keep a car.
--   * The listing usually says it ("acquired by the seller in June 2015"). Nobody read it.
--   * The layer that reads listings (20261209280000) has read nothing since 2026-12-15. Its lanes walk two price lists and the ads of that day, came to the end and marked
--     themselves done; its job went on running every five minutes and reported success.
-- Fix, all in that layer.
--   * One more type, seller.held: value_num is the years, value_from and value_to the days between which the seller got the car (a month or a year stays a month or a year,
--     never its first day), excerpt the sentence. A listing that was read and does not say it is a row too (not_stated), so the share is always out of the listings read.
--   * One rule, listing_stated_start(text, sold on, model year), in SQL.
--   * One lane, held: every lot of every house, by its own text. What ended in the last three days comes first in each run, then the next page of the walk, which starts over
--     when it is through. It never marks itself done.
--   * v_vehicle_owner_periods says it beside a start that no sale shows. The period itself is not touched.
-- The lot's own text: the page or the restored text whose address is the lot's, or the car's description when that lot is the only one the car has. A car with several lots
--   and no such page is not read: its one description belongs to one of them, and nobody knows which.
-- How good the rule is, graded on the same day against sales we know, on owners who bought at one lot and sold at a later one: 1,161 of their listings name a month and
--   1,156 agree with the sale (3 say later, 2 earlier); the 7 that name only a year all agree. 149 more were read by eye, all right. It finds the day in 894 of 1,566
--   Bring a Trailer listings whose seller's start is unknown, in 229 of 260 on Cars & Bids, 35 of 160 on PCarMarket, 17 of 120 at Bonhams and none of 360 at Mecum and
--   Barrett-Jackson, who do not say it. 4 ms a text.
-- Cost: 800 lots a run of a job that ran empty: 2.7 s from a cold disk to find the texts, and the rule on the half of them that have one. About 693,000 lots, so the
--   first walk takes three days.
-- Contract: supabase/sql/test_listing_seller_held.sql. Undo: supabase/rollbacks/20261231051500_listing_seller_held_down.sql
SET statement_timeout = '60s';
SET lock_timeout = '5s';

BEGIN;

-- 1. The words for it -------------------------------------------------------------------------------------------------
INSERT INTO public.listing_observation_types (type_key, family, value_type, allowed_values, unit, description) VALUES
  ('seller.held', 'seller', 'enum', '{under_1y,y1_3,y3_10,y10_25,y25_plus,not_stated}'::text[], 'years',
   'How long the seller had held the car when the lot closed, by the day the listing says they got it; value_num = years, value_from and value_to = the days between which they got it. not_stated: the listing was read and does not say')
ON CONFLICT (type_key) DO NOTHING;

ALTER TABLE public.listing_observations ADD COLUMN IF NOT EXISTS value_from date, ADD COLUMN IF NOT EXISTS value_to date;
DO $window$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.listing_observations'::regclass AND conname = 'listing_observations_value_window') THEN
    -- not checked against the rows that stand there (3.2 million, none with a day); every new row is
    ALTER TABLE public.listing_observations ADD CONSTRAINT listing_observations_value_window
      CHECK ((value_from IS NULL) = (value_to IS NULL) AND value_from <= value_to) NOT VALID;
  END IF;
END $window$;
COMMENT ON COLUMN public.listing_observations.value_from IS 'A reading that names a day: the first day it can mean. "In June 2015" is 2015-06-01 to 2015-06-30, "in 2015" the whole year. Null for readings that name none.';
COMMENT ON COLUMN public.listing_observations.value_to IS 'The last day the reading can mean, never after the lot closed.';

ALTER TABLE public.listing_obs_cursors ADD COLUMN IF NOT EXISTS pass integer NOT NULL DEFAULT 0;
COMMENT ON COLUMN public.listing_obs_cursors.pass IS 'How many times a lane that starts over has been through. The held lane does; the lanes over the price lists end and are done.';
INSERT INTO public.listing_obs_cursors (source) VALUES ('held') ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.listing_bucket(p_type text, p_n numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE p_type
    WHEN 'listing.desc_len' THEN CASE WHEN p_n IS NULL OR p_n < 1 THEN 'none' WHEN p_n < 300 THEN 'short' WHEN p_n < 1500 THEN 'medium' ELSE 'long' END
    WHEN 'photo.count' THEN CASE WHEN p_n IS NULL OR p_n < 1 THEN 'p0' WHEN p_n < 10 THEN 'p1_9' WHEN p_n < 40 THEN 'p10_39' WHEN p_n < 100 THEN 'p40_99' ELSE 'p100_plus' END
    WHEN 'market.days_on_market' THEN CASE WHEN p_n < 8 THEN 'd0_7' WHEN p_n < 31 THEN 'd8_30' WHEN p_n < 91 THEN 'd31_90' ELSE 'd90_plus' END
    WHEN 'seller.held' THEN CASE WHEN p_n IS NULL THEN 'not_stated' WHEN p_n < 1 THEN 'under_1y' WHEN p_n < 3 THEN 'y1_3' WHEN p_n < 10 THEN 'y3_10' WHEN p_n < 25 THEN 'y10_25' ELSE 'y25_plus' END
  END
$function$;

-- 2. The rule ---------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.listing_stated_start(p_text text, p_left date, p_model_year integer DEFAULT NULL)
RETURNS TABLE (from_day date, to_day date, how text, quote text)
LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path = pg_catalog, public
AS $$
  WITH s AS (
    -- the sentences that name the person who is selling and say something about time
    SELECT x.s AS said, x.n,
           -- model names with digits in them (RS5, 911, 2500HD) must not look like a date
           regexp_replace(replace(lower(x.s), 'when new', 'new'), '\m(?:[a-z]+-?[0-9][a-z0-9-]*|[0-9]+(?:[a-mo-qu-z][a-z0-9-]*|[nrst][a-ce-gi-su-z0-9][a-z0-9-]*)|[03-9][0-9]{2,3}|1[0-8][0-9]{1,2}|2[1-9][0-9]{1,2})\M', 'x', 'g') AS low
      -- a heading, a bullet and bold type end a sentence too
      FROM regexp_split_to_table(replace(replace(replace(regexp_replace(p_text, '\s+', ' ', 'g'), 'Ownership History ', '. '), '**', '. '), ' - ', '. '), '(?<=[.!?]) ') WITH ORDINALITY AS x (s, n)
     WHERE lower(x.s) ~ 'seller|selling dealer|nt owner|consignor|vendor|current ownership|behalf of the owner' AND lower(x.s) ~ '(19|20)[0-9][0-9]| ago| new' AND length(x.s) < 2000
  ), piece AS (
    -- cut before every word that hands a car over, so each piece starts with one
    SELECT s.n, p.i, left(p.p, 230) AS p, right(lag(p.p) OVER (PARTITION BY s.n ORDER BY p.i), 110) AS b
      FROM s, regexp_split_to_table(s.low, '(?=\m(?:acquired|purchased|bought|obtained|sourced|inherited|acquisition|purchase|gifted|given|passed|transferred|handed|bequeathed|sold|delivered|ordered|since)\M)') WITH ORDINALITY AS p (p, i)
  ), got AS (
    -- got .. by the seller .. in June 2015 (or two years ago)
    SELECT p.*, 1 AS k, m[1] AS g1, m[2] AS g2, m[3] AS prep, m[4] AS mon, m[5] AS yr, m[6] AS ago
      FROM piece p, regexp_match(p.p, '^(?:acquired|purchased|bought|obtained|sourced|inherited)\M([^.;:!?0-9]*)\mby (?:the|its|their) (?:[a-z]+ and )?(?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)\M(?![''’])([^.;:!?0-9]*)\m(?:(in|on|during|circa|around|about) (?:an? |the )?(?:(?:early|late|mid|spring|summer|fall|autumn|winter)[ -](?:of )?)?(?:(january|february|march|april|may|june|july|august|september|october|november|december)\M,? (?:of )?(?:[0-9]{1,2}(?:st|nd|rd|th)?,? )?)?((?:19|20)[0-9][0-9])(?![0-9s-])|(a|one|two|three|four|five|six|seven|eight|nine|ten|[0-9]{1,2}) years? ago)') AS m WHERE m IS NOT NULL
    UNION ALL
    -- the seller got .. in June 2015 (or two years ago)
    SELECT p.*, 2, m[1], '', m[2], m[3], m[4], m[5]
      FROM piece p, regexp_match(p.p, '^(?:acquired|purchased|bought|obtained|sourced|inherited)\M([^.;:!?0-9]*)\m(?:(in|on|during|circa|around|about) (?:an? |the )?(?:(?:early|late|mid|spring|summer|fall|autumn|winter)[ -](?:of )?)?(?:(january|february|march|april|may|june|july|august|september|october|november|december)\M,? (?:of )?(?:[0-9]{1,2}(?:st|nd|rd|th)?,? )?)?((?:19|20)[0-9][0-9])(?![0-9s-])|(a|one|two|three|four|five|six|seven|eight|nine|ten|[0-9]{1,2}) years? ago)') AS m
     WHERE m IS NOT NULL AND p.b ~ '(?:\m(?:the|its|their) (?:[a-z]+ and )?(?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)(?: (?:also )?(?:reports|states|says|notes|indicates|claims|believes)(?: that)? (?:they|he|she|it|the car|the truck)| who|, who)?|on behalf of the owner,? who)(?: (?:[a-z]+ly|then|later|first|has|had))* $'
       AND m[1] !~ '^ (?:an?|another|some|several|parts|replacement|new|other|additional|the (?:engine|motor|transmission|gearbox|wheels|parts|hardtop|top|title|business|dealership|property|building|collection|company|remaining|necessary)|its? (?:engine|wheels|parts))\M'
    UNION ALL
    -- got .. in June 2015 by the seller
    SELECT p.*, 3, m[1], '', m[2], m[3], m[4], NULL
      FROM piece p, regexp_match(p.p, '^(?:acquired|purchased|bought|obtained|sourced|inherited)\M([^.;:!?0-9]*)\m(in|on|during|circa|around|about) (?:an? |the )?(?:(?:early|late|mid|spring|summer|fall|autumn|winter)[ -](?:of )?)?(?:(january|february|march|april|may|june|july|august|september|october|november|december)\M,? (?:of )?(?:[0-9]{1,2}(?:st|nd|rd|th)?,? )?)?((?:19|20)[0-9][0-9])(?![0-9s-])(?: bat auction| auction| sale)?,? by (?:the|its|their) (?:[a-z]+ and )?(?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)\M(?![''’])') AS m WHERE m IS NOT NULL
    UNION ALL
    -- until June 2015, when it was got by the seller
    SELECT p.*, 4, m[1], '', 'in', d[1], d[2], NULL
      FROM piece p, regexp_match(p.p, '^(?:acquired|purchased|bought|obtained|sourced|inherited)\M([^.;:!?0-9]*)\mby (?:the|its|their) (?:[a-z]+ and )?(?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)\M(?![''’])') AS m,
           regexp_match(p.b, '\m(?:until|in) (?:(?:early|late|mid|spring|summer|fall|autumn|winter)[ -](?:of )?)?(?:(january|february|march|april|may|june|july|august|september|october|november|december)\M,? (?:of )?(?:[0-9]{1,2}(?:st|nd|rd|th)?,? )?)?((?:19|20)[0-9][0-9])(?![0-9s-]),? when (?:it|the [a-z]+) was $') AS d WHERE m IS NOT NULL AND d IS NOT NULL
    UNION ALL
    -- the seller''s purchase in 2005
    SELECT p.*, 5, m[1], '', m[2], m[3], m[4], NULL
      FROM piece p, regexp_match(p.p, '^(?:acquisition|purchase)\M([^.;:!?0-9]*)\m(in|on|during|circa|around|about) (?:an? |the )?(?:(?:early|late|mid|spring|summer|fall|autumn|winter)[ -](?:of )?)?(?:(january|february|march|april|may|june|july|august|september|october|november|december)\M,? (?:of )?(?:[0-9]{1,2}(?:st|nd|rd|th)?,? )?)?((?:19|20)[0-9][0-9])(?![0-9s-])') AS m WHERE m IS NOT NULL AND p.b ~ '\m(?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)[''’]s? $'
    UNION ALL
    -- given (passed, sold) to the seller in 1984
    SELECT p.*, 6, m[1], m[2], m[3], m[4], m[5], NULL
      FROM piece p, regexp_match(p.p, '^(?:gifted|given|passed|transferred|handed|bequeathed|sold)\M([^.;:!?0-9]*)\mto (?:the|its|their) (?:[a-z]+ and )?(?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)\M(?![''’])([^.;:!?0-9]*)\m(in|on|during|circa|around|about) (?:an? |the )?(?:(?:early|late|mid|spring|summer|fall|autumn|winter)[ -](?:of )?)?(?:(january|february|march|april|may|june|july|august|september|october|november|december)\M,? (?:of )?(?:[0-9]{1,2}(?:st|nd|rd|th)?,? )?)?((?:19|20)[0-9][0-9])(?![0-9s-])') AS m WHERE m IS NOT NULL
    UNION ALL
    -- with the current owner since 1998; the seller has owned it since 1998
    SELECT p.*, 7, '', '', 'in', m[1], m[2], NULL
      FROM piece p, regexp_match(p.p, '^since (?:(?:early|late|mid)[ -])?(?:(january|february|march|april|may|june|july|august|september|october|november|december)\M,? (?:of )?(?:[0-9]{1,2}(?:st|nd|rd|th)?,? )?)?((?:19|20)[0-9][0-9])(?![0-9s-])') AS m
     WHERE m IS NOT NULL AND p.b ~ '(?:owned by the (?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)|the (?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?) has owned (?:it|(?:the|this) [^.;:!?0-9]{1,40})|(?:with|belonged to|(?:possession|care|hands|ownership) of) the (?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)|(?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)[''’]s? (?:possession|care|ownership|collection|hands)|(?:under|in) current ownership) (?:[a-z]+ ){0,3}$'
    UNION ALL
    -- the seller has added 2,000 miles since purchasing it in 2019
    SELECT p.*, 8, m[1], '', m[2], m[3], m[4], NULL
      FROM piece p, regexp_match(p.p, '^since (?:purchasing|acquiring|buying|obtaining|taking ownership)\M([^.;:!?0-9]*)\m(in|on|during|circa|around|about) (?:an? |the )?(?:(?:early|late|mid|spring|summer|fall|autumn|winter)[ -](?:of )?)?(?:(january|february|march|april|may|june|july|august|september|october|november|december)\M,? (?:of )?(?:[0-9]{1,2}(?:st|nd|rd|th)?,? )?)?((?:19|20)[0-9][0-9])(?![0-9s-])') AS m WHERE m IS NOT NULL AND p.b ~ '\mthe (?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?) (?:has|have|reports|states)\M'
    UNION ALL
    -- bought new by the seller, sold new to the seller, the seller bought it new
    SELECT p.*, 9, coalesce(m[1], ''), '', 'new', NULL, NULL, NULL
      FROM piece p, regexp_match(p.p, '^(?:(?:purchased|bought|acquired|ordered) new\M([^.;:!?0-9]*)\mby|(?:sold|delivered) new\M[^.;:!?0-9]*\mto) (?:the|its|their) (?:[a-z]+ and )?(?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)\M(?![''’])') AS m WHERE m IS NOT NULL
    UNION ALL
    SELECT p.*, 10, '', '', 'new', NULL, NULL, NULL
      FROM piece p WHERE p.p ~ '^(?:purchased|bought|acquired|ordered) (?:it|(?:this|the)(?: [a-z0-9-]+){1,4}) new(?:[.,]| (?:from|at|and|with)\M| ?$)' AND p.b ~ '\m(?:the|its) (?:current owners?|present owners?|selling dealer(?:ship)?s?|sellers?|consignors?|(?:current |present )?vendors?)(?: [a-z]+ly)? $'
  ), dated AS (
    SELECT g.*, g.yr::integer AS y,
           array_position(ARRAY['january','february','march','april','may','june','july','august','september','october','november','december'], g.mon) AS mo,
           coalesce(array_position(ARRAY['one','two','three','four','five','six','seven','eight','nine','ten'], g.ago),
                    CASE WHEN g.ago = 'a' THEN 1 WHEN g.ago ~ '^[0-9]+$' THEN g.ago::integer END) AS years
      FROM got g
     WHERE length(coalesce(g.g1, '')) <= 90 AND length(coalesce(g.g2, '')) <= 90
       AND coalesce(g.g1, '') || ' ' || coalesce(g.g2, '') !~ '\m(?:and|before|until|after|when|where|while|who|which|but|prior|by)\M'
  ), windowed AS (
    SELECT z.*, least(z.hi, p_left) AS b2 FROM (
      SELECT x.*,
             CASE WHEN x.prep = 'new' THEN 'bought_new' WHEN x.years IS NOT NULL THEN 'relative'
                  WHEN x.prep IN ('circa', 'around', 'about') THEN 'circa' WHEN x.mo IS NOT NULL THEN 'month' ELSE 'year' END AS how,
             CASE WHEN x.prep = 'new' THEN make_date(p_model_year - 1, 7, 1)
                  WHEN x.years IS NOT NULL THEN (p_left - make_interval(months => 12 * x.years + greatest(12, 2 * x.years)))::date
                  WHEN x.prep IN ('circa', 'around', 'about') THEN make_date(x.y - 1, 1, 1)
                  ELSE make_date(x.y, coalesce(x.mo, 1), 1) END AS lo,
             CASE WHEN x.prep = 'new' THEN make_date(p_model_year + 1, 12, 31)
                  WHEN x.years IS NOT NULL THEN (p_left - make_interval(months => 12 * x.years - greatest(12, 2 * x.years)))::date
                  WHEN x.prep IN ('circa', 'around', 'about') THEN make_date(x.y + 1, 12, 31)
                  WHEN x.mo IS NOT NULL THEN (make_date(x.y, x.mo, 1) + interval '1 month - 1 day')::date
                  ELSE make_date(x.y, 12, 31) END AS hi
        FROM dated x) z
  )
  -- the last time the seller got it, a stated date before a worked-out one
  SELECT v.lo, v.b2, v.how, left(btrim(s.said), 400)
    FROM windowed v JOIN s ON s.n = v.n
   WHERE v.lo <= p_left AND v.lo <= v.b2 AND (p_model_year IS NULL OR v.lo >= make_date(p_model_year - 2, 1, 1))
   ORDER BY (v.how IN ('month', 'year')) DESC, (v.how = 'circa') DESC, (v.how = 'relative') DESC, v.lo DESC, v.b2, v.n LIMIT 1
$$;

REVOKE ALL ON FUNCTION public.listing_stated_start(text, date, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.listing_stated_start(text, date, integer) TO service_role;
COMMENT ON FUNCTION public.listing_stated_start(text, date, integer) IS
  'When the seller got the car, by the words of the listing: the days between which it can have been, how it is said (month, year, circa, relative, bought_new) and the sentence. No row when the text does not say it of the person who sells. p_left is the day the lot closed, p_model_year bounds "bought new". Family, earlier owners, engines and parts are not the seller getting the car.';

-- 3. The lane ---------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.listing_obs_read_held(p_limit integer DEFAULT 800)
RETURNS integer
LANGUAGE plpgsql
SET search_path = public
SET statement_timeout = '60s'
AS $function$
DECLARE v_cur uuid; v_last uuid; v_n integer;
BEGIN
  SELECT coalesce(nullif(last_key, ''), '00000000-0000-0000-0000-000000000000')::uuid INTO v_cur
    FROM public.listing_obs_cursors WHERE source = 'held' FOR UPDATE;

  CREATE TEMP TABLE _held_page (id uuid PRIMARY KEY) ON COMMIT DROP;
  INSERT INTO _held_page SELECT a.id FROM public.auction_events a WHERE a.id > v_cur ORDER BY a.id LIMIT greatest(p_limit, 1);
  SELECT id INTO v_last FROM _held_page ORDER BY id DESC LIMIT 1;
  -- what just ended is read in the next run, wherever the walk is
  INSERT INTO _held_page SELECT a.id FROM public.auction_events a WHERE a.auction_end_date > now() - interval '3 days' AND a.auction_end_date <= now()
  ON CONFLICT DO NOTHING;
  -- read before: asked lot by lot. As a join it would load every reading of this kind in every run, once the walk has landed them.
  DELETE FROM _held_page p WHERE (SELECT count(*) FROM public.listing_observations o
     WHERE o.auction_event_id = p.id AND o.type_key = 'seller.held' AND o.extractor = 'held-v1' AND o.read_id IS NULL) > 0;

  INSERT INTO public.listing_observations (auction_event_id, vehicle_id, type_key, value_text, value_num, value_from, value_to, evidence_kind, source_field,
         span_start, excerpt, confidence, extractor)
  SELECT a.id, a.vehicle_id, 'seller.held', public.listing_bucket('seller.held', y.years), y.years, h.from_day, h.to_day, CASE WHEN h.how IS NULL THEN 'derived' ELSE 'text_span' END, t.field,
         nullif(strpos(t.txt, left(h.quote, 60)), 0), h.quote,
         -- as graded against known sales; not_stated: one listing in ten says it in words the rule does not know
         CASE h.how WHEN 'month' THEN 0.98 WHEN 'year' THEN 0.95 WHEN 'bought_new' THEN 0.9 WHEN 'circa' THEN 0.8 WHEN 'relative' THEN 0.6 ELSE 0.9 END,
         'held-v1'
    FROM _held_page p
    JOIN public.auction_events a ON a.id = p.id AND a.duplicate_of IS NULL AND a.auction_end_date <= now()
    JOIN public.vehicles v ON v.id = a.vehicle_id AND v.deleted_at IS NULL
   CROSS JOIN LATERAL (
         -- the lot's own text, never the car's other lot's
         SELECT x.txt, x.field FROM (
           SELECT d.description AS txt, 'vehicle_listing_description.description' AS field, 1 AS o FROM public.vehicle_listing_description d
            WHERE d.vehicle_id = a.vehicle_id AND d.retired_at IS NULL AND public.canonical_listing_url(d.source_url) = a.canonical_listing_url
           UNION ALL
           SELECT r.full_text, 'vehicle_description_restorations.full_text', 2 FROM public.vehicle_description_restorations r
            WHERE r.vehicle_id = a.vehicle_id AND r.retired_at IS NULL AND public.canonical_listing_url(r.source_url) = a.canonical_listing_url
           UNION ALL
           SELECT v.description, 'vehicles.description', 3
            WHERE a.canonical_listing_url IN (public.canonical_listing_url(v.listing_url), public.canonical_listing_url(v.discovery_url))
              AND v.description_source IS DISTINCT FROM 'composed_from_record'
              AND NOT EXISTS (SELECT 1 FROM public.auction_events b WHERE b.vehicle_id = a.vehicle_id AND b.id <> a.id
                                 AND b.canonical_listing_url IS DISTINCT FROM a.canonical_listing_url)) x
          WHERE length(x.txt) >= 300 ORDER BY x.o LIMIT 1) t
    LEFT JOIN LATERAL public.listing_stated_start(t.txt, a.auction_end_date::date, v.year) h ON true
   CROSS JOIN LATERAL (SELECT round(((a.auction_end_date::date - h.from_day) + (a.auction_end_date::date - h.to_day)) / 730.5, 1) AS years) y
  ON CONFLICT (auction_event_id, type_key, value_text, extractor) WHERE auction_event_id IS NOT NULL AND read_id IS NULL DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;

  -- past the last lot the walk starts over: a text that came later is read then
  UPDATE public.listing_obs_cursors SET last_key = coalesce(v_last::text, ''), pass = pass + (v_last IS NULL)::integer, updated_at = now() WHERE source = 'held';
  RETURN v_n;
END $function$;
REVOKE ALL ON FUNCTION public.listing_obs_read_held(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.listing_obs_read_held(integer) TO service_role;
COMMENT ON FUNCTION public.listing_obs_read_held(integer) IS
  'Lane held of the job listing-obs-backfill: reads how long the seller had the car (type seller.held) from the lot''s own text, by listing_stated_start(). One row a lot, not_stated included; a lot whose own text is not known gets none. The lots of the last three days first, then the next p_limit of the walk over auction_events, which starts over at the end. Returns the lots read.';

CREATE OR REPLACE FUNCTION public.listing_obs_backfill_next(p_limit integer DEFAULT 800)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'public'
 SET statement_timeout TO '170s'
AS $function$
DECLARE v_src text; v_n int;
BEGIN
  SELECT source INTO v_src FROM public.listing_obs_cursors WHERE NOT done
  -- Keep the v3 baseline first. Alternate the two remaining lanes on the existing
  -- five-minute schedule even if the previous transaction rolled back its cursor.
  ORDER BY CASE WHEN source = 'v3bt' THEN 0
                WHEN source = 'fb' AND mod(floor(extract(epoch FROM statement_timestamp()) / 300), 2) = 0 THEN 1
                WHEN source = 'sales' THEN 2 WHEN source = 'held' THEN 4 ELSE 3 END
  LIMIT 1;
  IF v_src IS NULL THEN RETURN 'all done'; END IF;
  IF v_src = 'fb' THEN v_n := public.listing_obs_backfill_fb(p_limit);
  ELSIF v_src = 'held' THEN v_n := public.listing_obs_read_held(p_limit);  -- never done: new lots come in every day
  ELSE v_n := public.listing_obs_backfill_lots(v_src, p_limit); END IF;
  RETURN v_src || ':' || v_n;
END $function$;

-- 4. Beside the owner -------------------------------------------------------------------------------------------------
CREATE OR REPLACE VIEW public.v_vehicle_owner_periods WITH (security_invoker = true) AS
SELECT vo.id, vo.vehicle_id, vo.role, vo.is_current, vo.basis, vo.ownership_type, vo.authority_score, vo.owner_profile_id, vo.owner_identity_id,
       COALESCE(vo.owner_profile_id, ei.claimed_by_user_id) AS resolved_profile_id, ei.claim_confidence, ei.platform AS owner_platform, ei.handle AS owner_handle,
       vo.start_at, vo.end_at, vo.start_date, vo.end_date, vo.start_unknown, vo.end_unknown, vo.start_clock_source, vo.end_clock_source,
       vo.acquired_via_lot_id, vo.disposed_via_lot_id, vo.proof_event_id, vo.chain_flag, vo.chain_peer_lot_id, vo.verification_id, vo.fold_run_at,
       h.value_from AS start_stated_from, h.value_to AS start_stated_to, h.excerpt AS start_stated_quote
  FROM public.vehicle_ownerships vo
  LEFT JOIN public.external_identities ei ON ei.id = vo.owner_identity_id
  LEFT JOIN LATERAL (
       SELECT o.value_from, o.value_to, o.excerpt FROM public.listing_observations o
        WHERE vo.start_unknown AND o.auction_event_id = vo.disposed_via_lot_id AND o.type_key = 'seller.held' AND o.value_from IS NOT NULL AND o.read_id IS NULL
        ORDER BY o.extractor DESC, o.id DESC LIMIT 1) h ON true
 WHERE vo.superseded_at IS NULL;
COMMENT ON VIEW public.v_vehicle_owner_periods IS
  'Every current (not superseded) owner period of a vehicle, user-keyed and identity-keyed together, with the claimed user resolved (resolved_profile_id; claim_confidence says how sure) and the handle shown as the platform shows it. Order by start_at with start_unknown first, never by guessing a start. Where no sale shows the start, start_stated_from and start_stated_to are the days between which the owner got the car by the words of the listing they sold it with (start_stated_quote): the seller''s claim, not a sale. Read as the sold lots of one platform say, not as title. Granted to service_role only: fold rows are private by default (vehicle_ownerships_fold_rows_read_guard); publishing the stewardship chain is a product decision.';

-- 5. What the job is for, and what is left ----------------------------------------------------------------------------
UPDATE public.job_registry SET purpose_source = 'stated', purpose =
  'Reads listings into typed, countable readings (listing_observations): the lanes over the price lists of December 2026 (done), and the lane held, which never ends: how long the seller had the car, from every lot''s own text, new lots first.'
 WHERE jobname = 'listing-obs-backfill';
-- Its command has always asked auction_close_yield whether to wait, but its name was never on the list that answers, so the answer was no. Now it has work again.
UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["listing-obs-backfill"]'::jsonb)
 WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array' AND NOT (config_value -> 'jobs') ? 'listing-obs-backfill';

INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('listings-read-for-how-long-the-seller-held', 'Every lot was looked at once for how long its seller had the car (listing_observations, seller.held). Counted: the lots the first walk has not come to.',
   'migration 20261231051500', 2, $q$SELECT (SELECT count(*) FROM public.auction_events a WHERE c.pass = 0 AND a.id > coalesce(nullif(c.last_key, ''), '00000000-0000-0000-0000-000000000000')::uuid) AS left_n, (SELECT greatest(reltuples, 0)::bigint FROM pg_class WHERE oid = 'public.auction_events'::regclass) AS of_n FROM public.listing_obs_cursors c WHERE c.source = 'held'$q$)
ON CONFLICT (key) DO UPDATE SET closed_at = NULL, closed_reason = NULL WHERE done_checks.closed_reason = 'The migration that added it was rolled back.';

COMMIT;
RESET statement_timeout;
RESET lock_timeout;
