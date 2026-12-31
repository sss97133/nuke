-- What a person's own scrolling says, so the feed can answer it.
--
-- WHY. The app's Cars feed has kept every pause since 22 November 2026 (feed_signals, 20261122063000), and nothing brought
-- them back into what the person sees next: get_my_research_activity lists makes, feed-query reads none of it.
--
-- SHAPE. One fold over feed_signals, no table. A person's look at a car is the sum of their pauses on it, each counted at
-- most a minute. Their leaning to a group of cars is how much longer than is usual for them they stop at its cars, on a
-- log scale, with eight cars' worth of "no leaning" added, so that two long looks do not make a taste. 1 is neutral, 1.5
-- is half as long again. A group needs five cars.
--
-- WHICH GROUPS. The decade a car is from, and nothing else yet. Measured before it was built (31 December 2026, 869 cars,
-- the one account that has signals; learned on the earlier part of the history, tested on the cars seen after it, four
-- splits): the leaning by decade follows the later looks each time (rank correlation +0.15, +0.16, +0.14, +0.05). The
-- make (-0.14, -0.10, 0.00), the price band, the body style and the venue do not. Another group goes in when it passes the
-- same test, and p_as_of is there to run it: the leanings as they stood at a moment, against the looks after it.
--
-- WHO. my_feed_leanings() answers the signed-in person about themself. feed_leanings(person, moment) is the server's, to
-- order that person's feed. A visitor can call neither. It moves an order; it is not a filter and not a fact about a car.
--
-- Contract: supabase/sql/test_feed_leanings.sql. Undo: supabase/rollbacks/20270101001500_feed_leanings_down.sql.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.feed_leanings(p_user uuid, p_as_of timestamptz DEFAULT now())
RETURNS TABLE (dimension text, value text, cars integer, typical_ms integer, lean numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $fn$
  WITH look AS (
    SELECT f.vehicle_id, sum(least(f.dwell_ms, 60000))::numeric AS ms
    FROM public.feed_signals f
    WHERE f.user_id = p_user AND f.kind = 'dwell' AND f.dwell_ms > 0 AND f.vehicle_id IS NOT NULL
      AND f.at <= p_as_of AND f.at > p_as_of - interval '180 days'
    GROUP BY f.vehicle_id
  ), car AS (
    SELECT 'decade'::text AS dimension, (v.year / 10 * 10)::text AS value, l.ms,
           ln(l.ms) - avg(ln(l.ms)) OVER () AS over_usual
    FROM look l JOIN public.vehicles v ON v.id = l.vehicle_id
    WHERE v.year IS NOT NULL
  )
  SELECT c.dimension, c.value, count(*)::integer,
         (percentile_cont(0.5) WITHIN GROUP (ORDER BY c.ms))::integer,
         round(exp(sum(c.over_usual) / (count(*) + 8)), 3)
  FROM car c
  GROUP BY c.dimension, c.value
  HAVING count(*) >= 5
  ORDER BY 5 DESC, 2
$fn$;

CREATE OR REPLACE FUNCTION public.my_feed_leanings()
RETURNS TABLE (dimension text, value text, cars integer, typical_ms integer, lean numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $fn$
  SELECT l.dimension, l.value, l.cars, l.typical_ms, l.lean FROM public.feed_leanings(auth.uid(), now()) l
$fn$;

REVOKE ALL ON FUNCTION public.feed_leanings(uuid, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.my_feed_leanings() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.feed_leanings(uuid, timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.my_feed_leanings() TO authenticated;

COMMENT ON FUNCTION public.feed_leanings(uuid, timestamptz) IS
  'Server only. How much longer than usual for them a person stops at cars of a group, folded from their pauses in feed_signals up to p_as_of (180 days back). One row per decade with at least five cars: cars, typical_ms (middle look), lean (1 neutral, above 1 longer). Multiply a car''s place in that person''s feed by its decade''s lean; not a filter.';
COMMENT ON FUNCTION public.my_feed_leanings() IS
  'The signed-in person''s own leanings, as feed_leanings gives them now. No rows without a session.';

COMMIT;
