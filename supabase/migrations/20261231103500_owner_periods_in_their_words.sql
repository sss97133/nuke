-- vehicle_ownerships: the years people say they had a car, beside the years the sales show.
--
-- 20261231085500 files what people say in comments about having had a car (ownership_claim_v1), 20261231051500 what a listing says about when
-- its seller got it (listing_observations seller.held). Until now both stood beside the ownership record. This file folds them in, as words:
-- never as a sale, never over one.
--
-- WHAT IT ADDS
--   vehicle_ownerships.start_earliest, start_latest, end_earliest, end_latest   the days between which the holder got the car and let it go, by
--       somebody's words; stated_by_claim_id, stated_by_listing_id, the two places those words can stand. start_at and end_at still hold only
--       what a sale shows, and start_unknown, end_unknown still say that no sale shows it.
--   basis 'stated'                       a period of its own for a person no sale names: a past owner, a family, a shop. One row a car, person and
--       way of having had it, authority 10 (a sale is 20), never current.
--   ownership_fold_plan_with_words(ids)  the plan the fold now applies: ownership_fold_plan() as it was, and on top of it
--       1. the start of a seller no sale shows buying the car: the days the listing and the seller's own comment both allow. When they do not
--          fit, the listing's, and a flag (stated_starts_differ). When a recorded sale to someone else comes after the stated start, no start,
--          and a flag (stated_start_before_sale).
--       2. the people the sales do not have. Someone the sales do have, on days that fit, gets no second row.
--          A family's years end when the one who speaks got the car, by their own words or their listing's, else with their sale of it.
--          Two others selling the car between them inside the stated days is marked on the row (sold_within) and flagged (sold_within_stated).
--   past_owners_to_ask(person, n)        who could tell most: of the people who say they had a public car, those whose stated years nobody
--       else covers, first on cars of the families that person has cars of. Nobody is written to; it is a list.
-- WHAT IT CHANGES
--   fold_vehicle_ownership_periods       applies that plan. Its walk comes to every car with a sold lot or with periods, so a car whose sales or
--       claims have gone lets go of its rows; a claim that stands under another car by now takes its period there in the same step.
--   fold_vehicle_ownership_periods_tick  takes, with the cars that just sold, those of the claims filed since the last one it took. After the first
--       walk a second goes on for a third of a run, for the listings read behind the first. From then on a page a run: what is new comes by itself.
--   v_vehicle_owner_periods              shows the stated days, the words and where they stand.
--   vehicle_graph_edges                  counts the stated ones apart (stated_n); n stays what it was, the records.
-- A row nobody spoke of keeps its hash, so the fold does not write it again.
--
-- MEASURED on production, read-only, 2026-12-31 04:00Z: the plan of a page of 100 cars takes 270 to 390 ms with the words, 35 to 48 without. On 120 cars
--   whose listing dates the seller's start, 80 of the 83 starts no sale shows get one. 27 of 7,019 cars (one thirty-second of them all) have periods
--   and no sold lot any more: the walk could not come back to those.
--   Picking the next 100 cars, by their sales and periods: 0.16 to 0.28 s. By the claims themselves it took 9.8 s to find none (11,836 pages of the index
--   on vehicle and property, which holds every other keyed reading), so the walk does not ask for them. The cars of the last two days' lots, planned in
--   every run: 288 cars, 0.4 s with the words, 0.16 without, 0.07 either way when they are in memory.
--   On a copy of 565 real cars with the 643 claims a random sample of comments makes of them: 329 owners, 193 families and 11 shops no sale names,
--   none against a sale. Of 32 owners taken at random and read by eye, one spoke of another car.
-- Contract: supabase/sql/test_owner_periods_in_their_words.sql. Undo: supabase/rollbacks/20261231103500_owner_periods_in_their_words_down.sql
SET statement_timeout = '60s';
SET lock_timeout = '3s';

BEGIN;
DO $guard$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      ('public.fold_vehicle_ownership_periods(uuid, integer, boolean, uuid[])', ARRAY['efa75719135911ad5cb93c4a0d89b7ad', 'c246e468f5d0ed83c2fbcdf23bf19ae6']),
      ('public.fold_vehicle_ownership_periods_tick(integer, integer)', ARRAY['cee79a0341d3e8c01b520f649a0dcb7e', '7f0f256693145559b174514b5bf70d9a']),
      ('public.vehicle_graph_edges(uuid)', ARRAY['5448064f0e33cbf12c094f98ddfb45f7', '1da81d4b4bc36d43626683e242778ca5'])) AS x (f, known) LOOP
    IF NOT coalesce((SELECT md5(p.prosrc) = ANY (r.known) FROM pg_proc p WHERE p.oid = to_regprocedure(r.f)), false) THEN
      RAISE EXCEPTION '%: the live body is not the one this was built from; build it again on that one', r.f;
    END IF;
  END LOOP;
  IF to_regprocedure('public.ownership_fold_plan(uuid[])') IS NULL OR to_regclass('public.comment_walks') IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.observation_properties p WHERE p.property_key = 'ownership_relation') THEN
    RAISE EXCEPTION 'owner periods in their words: the fold (20261020330000) and the claims (20261231085500) must be live first';
  END IF;
END $guard$;

-- 1. The plan with the words, and what applies it ---------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ownership_fold_plan_with_words(p_vehicle_ids uuid[])
RETURNS TABLE (kind text, vehicle_id uuid, owner_identity_id uuid, fold_key text, start_at timestamptz, end_at timestamptz, start_unknown boolean, end_unknown boolean, is_current boolean,
  start_clock_source text, end_clock_source text, acquired_via_lot_id uuid, disposed_via_lot_id uuid, chain_flag text, chain_peer_lot_id uuid, sale_confirmation text, listed_via_lot_id uuid,
  fold_hash text, flag_reason text, flag_lot_id uuid, flag_detail jsonb,
  held_as text, start_earliest date, start_latest date, end_earliest date, end_latest date, stated_by_claim_id uuid, stated_by_listing_id bigint)
LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' SET plan_cache_mode TO 'force_generic_plan'
AS $fn$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH rec AS MATERIALIZED (
  SELECT r.* FROM public.ownership_fold_plan(p_vehicle_ids) r
), period AS (
  SELECT r.*, (r.start_at AT TIME ZONE 'UTC')::date AS from_day, (r.end_at AT TIME ZONE 'UTC')::date AS to_day FROM rec r WHERE r.kind = 'period'
), sale AS (
  -- the sales in the record: the day, the lot, and who is known to have sold and bought
  SELECT q.vehicle_id, q.lot_id, min(q.day) AS day, array_agg(q.party) AS parties
    FROM (SELECT p.vehicle_id, p.acquired_via_lot_id AS lot_id, p.from_day AS day, p.owner_identity_id AS party FROM period p WHERE p.acquired_via_lot_id IS NOT NULL
          UNION ALL
          SELECT p.vehicle_id, p.disposed_via_lot_id, p.to_day, p.owner_identity_id FROM period p WHERE p.disposed_via_lot_id IS NOT NULL) q
   GROUP BY 1, 2
), claim AS MATERIALIZED (
  -- what people said in public about having had these cars
  SELECT o.vehicle_id, o.id AS claim_id, public.ownership_fold_party(o.observer_id) AS party, o.structured_data ->> 'ownership_relation' AS relation,
         CASE o.structured_data ->> 'ownership_relation' WHEN 'family' THEN 'family' WHEN 'shop' THEN 'shop' ELSE 'owner' END AS held_as, o.structured_data ->> 'relation_detail' AS detail,
         (o.structured_data ->> 'source_lot_id')::uuid AS lot_id, (o.observed_at AT TIME ZONE 'UTC')::date AS said_on,
         (o.structured_data ->> 'window_start_earliest')::date AS se, (o.structured_data ->> 'window_start_latest')::date AS sl,
         (o.structured_data ->> 'window_end_earliest')::date AS ee, (o.structured_data ->> 'window_end_latest')::date AS el
    FROM public.vehicle_observations o
   WHERE o.vehicle_id = ANY (p_vehicle_ids) AND o.is_superseded = false AND o.observer_id IS NOT NULL
     AND o.property_id = (SELECT op.id FROM public.observation_properties op WHERE op.property_key = 'ownership_relation')
     AND o.structured_data ->> 'claim_contract' = 'ownership_claim_v1'
     AND o.structured_data ->> 'ownership_relation' IN ('owner_current', 'owner_past', 'family', 'shop')
     AND o.structured_data ->> 'relation_detail' IS DISTINCT FROM 'inspector'   -- who looked at a car did not have it

-- 1. No sale shows how the seller got the car: the words of that listing, and the seller's own comment, on the same start
), told AS (
  SELECT p.vehicle_id, p.fold_key, p.owner_identity_id AS party, p.lot_id, p.to_day, p.after_day, p.after_lot, l.id AS listing_id, l.value_from AS l_from, l.value_to AS l_to, c.claim_id, c.se AS c_from, c.sl AS c_to,
         coalesce(l.value_from > c.sl OR c.se > l.value_to, false) AS differ
    FROM (SELECT p.*, coalesce(p.disposed_via_lot_id, p.listed_via_lot_id) AS lot_id, b.day AS after_day, b.lot_id AS after_lot
            FROM period p LEFT JOIN sale b ON b.vehicle_id = p.vehicle_id AND b.lot_id = p.chain_peer_lot_id
           WHERE p.start_unknown) p
    LEFT JOIN LATERAL (
      -- by the lot: with the bare key the planner, which has never seen this kind counted, reads every seller.held row there is for each period
      SELECT x.id, x.value_from, x.value_to FROM public.listing_observations x
       WHERE x.auction_event_id = p.lot_id AND x.type_key || '' = 'seller.held' AND x.read_id IS NULL AND x.value_from IS NOT NULL
       ORDER BY x.extractor DESC, x.id DESC LIMIT 1) l ON true
    LEFT JOIN LATERAL (
      SELECT k.claim_id, k.se, k.sl FROM claim k
       WHERE k.vehicle_id = p.vehicle_id AND k.party = p.owner_identity_id AND k.held_as = 'owner' AND k.sl IS NOT NULL AND k.se <= coalesce(p.to_day, k.said_on)
         -- "I had it in 2021" says no more of the start than the sale does
         AND (k.ee IS NULL OR k.sl < coalesce(p.to_day, k.said_on))
       ORDER BY (k.sl >= coalesce(p.after_day, '-infinity'::date)) DESC, (k.lot_id IS NOT DISTINCT FROM p.lot_id) DESC, k.sl - k.se, k.said_on, k.claim_id LIMIT 1) c ON true
   WHERE l.id IS NOT NULL OR c.claim_id IS NOT NULL
), start AS (
  -- both say it and fit: the days both allow. They differ: the listing's, and the car is flagged. Never before the sale before it, nor after their own
  SELECT t.*, greatest(t.f, t.after_day) AS from_day, least(t.u, t.to_day) AS until_day, coalesce(t.u < t.after_day, false) AS before_sale
    FROM (SELECT t.*, CASE WHEN t.claim_id IS NULL OR t.differ THEN t.l_from ELSE greatest(t.l_from, t.c_from) END AS f,
                      CASE WHEN t.claim_id IS NULL OR t.differ THEN t.l_to ELSE least(t.l_to, t.c_to) END AS u FROM told t) t

-- 2. People the record does not have, one row a person and way of having had the car
), person AS (
  SELECT c.vehicle_id, c.party, c.held_as, min(c.said_on) AS first_said, max(c.said_on) FILTER (WHERE c.relation = 'owner_current') AS still_on
    FROM claim c WHERE c.party IS NOT NULL GROUP BY 1, 2, 3
), spoken AS (
  -- the claim that gives most days speaks for them; another of theirs fills only the side it leaves open
  SELECT n.*, b.claim_id, b.detail, s.se, s.sl, e.ee, e.el
    FROM person n
   CROSS JOIN LATERAL (
      SELECT c.claim_id, c.detail FROM claim c WHERE c.vehicle_id = n.vehicle_id AND c.party = n.party AND c.held_as = n.held_as
       ORDER BY (c.sl IS NOT NULL)::integer + (c.ee IS NOT NULL)::integer DESC, coalesce(c.sl - c.se, 0) + coalesce(c.el - c.ee, 0), c.said_on, c.claim_id LIMIT 1) b
    LEFT JOIN LATERAL (
      SELECT c.se, c.sl FROM claim c WHERE c.vehicle_id = n.vehicle_id AND c.party = n.party AND c.held_as = n.held_as AND c.sl IS NOT NULL
       ORDER BY c.claim_id = b.claim_id DESC, c.sl - c.se, c.said_on, c.claim_id LIMIT 1) s ON true
    LEFT JOIN LATERAL (
      SELECT c.ee, c.el FROM claim c WHERE c.vehicle_id = n.vehicle_id AND c.party = n.party AND c.held_as = n.held_as AND c.ee IS NOT NULL
         AND coalesce(c.el, 'infinity'::date) >= coalesce(s.sl, '-infinity'::date)
       ORDER BY c.claim_id = b.claim_id DESC, c.el - c.ee, c.said_on, c.claim_id LIMIT 1) e ON true
), ends AS (
  SELECT k.*,
         CASE k.held_as WHEN 'owner' THEN coalesce(k.ee, k.still_on) WHEN 'family' THEN coalesce(k.ee, mine.from_day, own.day) ELSE k.ee END AS e_from,
         -- whoever speaks of it as past had parted with it by the day they said so; of a family that is known only by its words, the speaker's own start or their sale
         CASE k.held_as WHEN 'family' THEN coalesce(k.el, mine.until_day, own.day) ELSE least(k.el, past.day) END AS e_to
    FROM spoken k
    LEFT JOIN LATERAL (
      SELECT min(c.said_on) AS day FROM claim c WHERE c.vehicle_id = k.vehicle_id AND c.party = k.party AND c.held_as = k.held_as AND c.relation <> 'owner_current'
         AND c.said_on >= greatest(k.se, k.ee, k.still_on, '-infinity'::date)) past ON true
    LEFT JOIN LATERAL (
      -- "my father bought it new, until I got it in 2023": theirs ends when the speaker says their own began. Not a spouse's: they have it together
      SELECT x.from_day, x.until_day
        FROM (SELECT t.from_day, t.until_day, 1 AS n FROM start t WHERE t.vehicle_id = k.vehicle_id AND t.party = k.party AND NOT t.before_sale AND t.from_day <= t.until_day
              UNION ALL
              SELECT o.se, o.sl, 2 FROM spoken o WHERE o.vehicle_id = k.vehicle_id AND o.party = k.party AND o.held_as = 'owner' AND o.sl IS NOT NULL) x
       WHERE k.held_as = 'family' AND k.detail IS DISTINCT FROM 'spouse' AND x.until_day > coalesce(k.se, '-infinity'::date) ORDER BY x.n, x.until_day LIMIT 1) mine ON true
    LEFT JOIN LATERAL (
      -- a family's car, sold by the one who speaks: the sale in the record ends it
      SELECT min(s.day) AS day FROM sale s WHERE s.vehicle_id = k.vehicle_id AND k.held_as = 'family' AND s.day >= greatest(k.first_said, k.sl)
         AND EXISTS (SELECT 1 FROM period p WHERE p.vehicle_id = s.vehicle_id AND p.disposed_via_lot_id = s.lot_id AND p.owner_identity_id = k.party)) own ON true
), said AS (
  SELECT z.vehicle_id, z.party, z.held_as, z.claim_id, z.se AS start_earliest, CASE WHEN z.sl IS NOT NULL THEN least(z.sl, d.until) END AS start_latest,
         CASE WHEN z.e_from <= coalesce(d.until, 'infinity'::date) THEN z.e_from END AS end_earliest, d.until AS end_latest, w.lot_id AS within_lot, w.day AS within_day
    FROM ends z
    -- days that cannot be (parted with it before they got it) say nothing of the end
   CROSS JOIN LATERAL (SELECT CASE WHEN z.e_to < z.se THEN NULL ELSE z.e_to END AS until) d
    LEFT JOIN LATERAL (
      -- two other people sold it between them in the middle of the days stated
      SELECT s.lot_id, s.day FROM sale s WHERE z.held_as <> 'shop' AND s.vehicle_id = z.vehicle_id AND cardinality(s.parties) = 2 AND z.party <> ALL (s.parties)
         AND s.day > z.sl + 31 AND s.day < z.e_from - 31 ORDER BY s.day, s.lot_id LIMIT 1) w ON true
   -- an owner the sales already have, on days that fit: the record stands, and part 1 gives it its start
   WHERE NOT (z.held_as = 'owner' AND EXISTS (
      SELECT 1 FROM period p WHERE p.vehicle_id = z.vehicle_id AND p.owner_identity_id = z.party
         AND coalesce(p.from_day, '-infinity'::date) <= coalesce(z.e_to, 'infinity'::date) AND coalesce(p.to_day, 'infinity'::date) >= coalesce(z.se, z.e_from, '-infinity'::date)))
)
-- the record, a start added where the words give one; a row nobody spoke of keeps its hash, so it is not written again
SELECT r.kind, r.vehicle_id, r.owner_identity_id, r.fold_key, r.start_at, r.end_at, r.start_unknown, r.end_unknown, r.is_current, r.start_clock_source, r.end_clock_source,
       r.acquired_via_lot_id, r.disposed_via_lot_id, r.chain_flag, r.chain_peer_lot_id, r.sale_confirmation, r.listed_via_lot_id,
       CASE WHEN s.from_day IS NULL THEN r.fold_hash ELSE md5(concat_ws('|', r.fold_hash, s.from_day, s.until_day, coalesce(s.claim_id::text, '-'), coalesce(s.listing_id::text, '-'))) END,
       r.flag_reason, r.flag_lot_id, r.flag_detail, CASE WHEN r.kind = 'period' THEN 'owner' END, s.from_day, s.until_day, NULL::date, NULL::date, s.claim_id, s.listing_id
  FROM rec r
  LEFT JOIN (SELECT t.vehicle_id, t.fold_key, t.from_day, t.until_day, CASE WHEN NOT t.differ THEN t.claim_id END AS claim_id, t.listing_id
               FROM start t WHERE NOT t.before_sale AND t.from_day <= t.until_day) s ON r.kind = 'period' AND s.vehicle_id = r.vehicle_id AND s.fold_key = r.fold_key
UNION ALL
SELECT 'period', q.vehicle_id, q.party, 'said:' || q.held_as || ':' || q.party, NULL, NULL, true, true, false, NULL, NULL, NULL, NULL,
       CASE WHEN q.within_lot IS NOT NULL THEN 'sold_within' END, q.within_lot, NULL, NULL,
       md5(concat_ws('|', q.vehicle_id, q.party, q.held_as, q.claim_id, coalesce(q.start_earliest::text, '-'), coalesce(q.start_latest::text, '-'), coalesce(q.end_earliest::text, '-'),
                     coalesce(q.end_latest::text, '-'), coalesce(q.within_lot::text, '-'))),
       NULL, NULL, NULL, q.held_as, q.start_earliest, q.start_latest, q.end_earliest, q.end_latest, q.claim_id, NULL
  FROM said q
UNION ALL
SELECT 'flag', f.vehicle_id, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, f.reason, f.lot_id, f.detail,
       NULL, NULL, NULL, NULL, NULL, NULL, NULL
  FROM (
    SELECT t.vehicle_id, 'stated_starts_differ' AS reason, t.lot_id,
           jsonb_build_object('listing_observation', t.listing_id, 'listing', jsonb_build_array(t.l_from, t.l_to), 'claim', t.claim_id, 'comment', jsonb_build_array(t.c_from, t.c_to)) AS detail
      FROM start t WHERE t.differ
    UNION ALL
    SELECT t.vehicle_id, 'stated_start_before_sale', t.lot_id,
           jsonb_build_object('listing_observation', t.listing_id, 'claim', t.claim_id, 'stated', jsonb_build_array(t.f, t.u), 'sold_before', t.after_day, 'by_lot', t.after_lot)
      FROM start t WHERE t.before_sale
    UNION ALL
    SELECT q.vehicle_id, 'sold_within_stated', q.within_lot,
           jsonb_build_object('claim', q.claim_id, 'had_it_by', q.start_latest, 'still_had_it', q.end_earliest, 'sold_on', q.within_day)
      FROM said q WHERE q.within_lot IS NOT NULL) f;
END
$fn$;

CREATE OR REPLACE FUNCTION public.fold_vehicle_ownership_periods(p_after uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 400, p_apply boolean DEFAULT false, p_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_ids uuid[];
  v_last uuid;
  v_taken integer;
  v_now timestamptz := clock_timestamp();
  v_periods integer; v_insert integer; v_super integer; v_unchanged integer;
  v_flags jsonb; v_chain jsonb; v_unknown jsonb; v_links jsonb; v_conf jsonb; v_blocked integer; v_with_periods integer;
  v_skip_lots integer; v_skip_sold integer; v_skip_vehicles integer; v_ident_lots integer; v_ident_ids integer;
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 2000 THEN
    RAISE EXCEPTION 'p_limit must be between 1 and 2000';
  END IF;
  IF p_apply AND NOT pg_try_advisory_xact_lock(hashtext('fold_vehicle_ownership_periods')) THEN
    RETURN jsonb_build_object('applied', false, 'skipped', 'another fold run holds the lock', 'next_after', p_after);
  END IF;

  -- The next p_limit vehicles after the cursor that have a sold lot naming a seller or a winner.
  -- p_ids names the cars instead, each once.
  IF cardinality(p_ids) > 2000 THEN
    RAISE EXCEPTION 'p_ids takes 2000 cars at most';
  END IF;
  IF p_ids IS NOT NULL THEN
    SELECT array_agg(DISTINCT i.id) INTO v_ids FROM unnest(p_ids) AS i (id) WHERE i.id IS NOT NULL;
  ELSE
  SELECT array_agg(t.vehicle_id ORDER BY t.vehicle_id) INTO v_ids FROM (
    SELECT u.vehicle_id FROM (
      (SELECT a.vehicle_id FROM public.auction_events a
        WHERE a.vehicle_id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
          AND a.outcome = 'sold'
          AND (a.seller_external_identity_id IS NOT NULL OR a.winning_bidder_external_identity_id IS NOT NULL)
        GROUP BY a.vehicle_id ORDER BY a.vehicle_id LIMIT p_limit)
      UNION
      -- and a car with periods: one that only somebody's words speak of (the ten-minute run brings those in), and one whose sales or claims have gone to
      -- another car or are taken back, which lets go of them. Not by the claims themselves: no index gives them by car without all other keyed readings
      (SELECT h.vehicle_id FROM public.vehicle_ownerships h
        WHERE h.vehicle_id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid) AND h.basis IS NOT NULL AND h.superseded_at IS NULL
        GROUP BY h.vehicle_id ORDER BY h.vehicle_id LIMIT p_limit)) u
    ORDER BY u.vehicle_id LIMIT p_limit) t;
  END IF;
  IF v_ids IS NULL THEN
    RETURN jsonb_build_object('applied', p_apply, 'done', true, 'vehicles', 0, 'next_after', p_after);
  END IF;
  v_last := v_ids[array_upper(v_ids, 1)];
  v_taken := cardinality(v_ids);
  -- A claim that stands under another car by now (two cars found to be one, or taken apart again) takes its period along: that car is folded with these.
  v_ids := v_ids || ARRAY(SELECT DISTINCT c.vehicle_id FROM public.vehicle_ownerships h JOIN public.vehicle_observations c ON c.id = h.stated_by_claim_id
                           WHERE h.vehicle_id = ANY (v_ids) AND h.basis IS NOT NULL AND h.superseded_at IS NULL AND c.vehicle_id <> ALL (v_ids));

  DROP TABLE IF EXISTS _fold_plan;
  CREATE TEMP TABLE _fold_plan ON COMMIT DROP AS SELECT * FROM public.ownership_fold_plan_with_words(v_ids);
  DROP TABLE IF EXISTS _fold_live;
  CREATE TEMP TABLE _fold_live ON COMMIT DROP AS
    SELECT o.id, o.vehicle_id, o.fold_key, o.fold_hash FROM public.vehicle_ownerships o
     WHERE o.basis IS NOT NULL AND o.superseded_at IS NULL AND o.vehicle_id = ANY (v_ids);

  SELECT count(*), count(DISTINCT p.vehicle_id) INTO v_periods, v_with_periods FROM _fold_plan p WHERE p.kind = 'period';
  SELECT count(*) INTO v_insert FROM _fold_plan p WHERE p.kind = 'period'
     AND NOT EXISTS (SELECT 1 FROM _fold_live l WHERE l.vehicle_id = p.vehicle_id AND l.fold_key = p.fold_key AND l.fold_hash = p.fold_hash);
  SELECT count(*) INTO v_super FROM _fold_live l
   WHERE NOT EXISTS (SELECT 1 FROM _fold_plan p WHERE p.kind = 'period' AND p.vehicle_id = l.vehicle_id AND p.fold_key = l.fold_key AND p.fold_hash = l.fold_hash);
  v_unchanged := v_periods - v_insert;
  SELECT coalesce(jsonb_object_agg(f.flag_reason, f.n), '{}'::jsonb) INTO v_flags
    FROM (SELECT flag_reason, count(*) AS n FROM _fold_plan WHERE kind = 'flag' GROUP BY 1) f;
  SELECT coalesce(jsonb_object_agg(f.flag_reason, f.n), '{}'::jsonb) INTO v_links
    FROM (SELECT flag_reason, count(*) AS n FROM _fold_plan WHERE kind = 'link' GROUP BY 1) f;
  SELECT coalesce(jsonb_object_agg(c.chain_flag, c.n), '{}'::jsonb) INTO v_chain
    FROM (SELECT chain_flag, count(*) AS n FROM _fold_plan WHERE kind = 'period' AND chain_flag IS NOT NULL GROUP BY 1) c;
  SELECT coalesce(jsonb_object_agg(c.sale_confirmation, c.n), '{}'::jsonb) INTO v_conf
    FROM (SELECT sale_confirmation, count(*) AS n FROM _fold_plan WHERE kind = 'period' AND sale_confirmation IS NOT NULL GROUP BY 1) c;
  SELECT jsonb_build_object('start_unknown', count(*) FILTER (WHERE start_unknown), 'end_unknown', count(*) FILTER (WHERE end_unknown),
                            'current', count(*) FILTER (WHERE is_current), 'held_by_relisting_seller', count(*) FILTER (WHERE fold_key LIKE 'held:%'))
    INTO v_unknown FROM _fold_plan WHERE kind = 'period';
  SELECT count(DISTINCT vehicle_id) INTO v_blocked FROM _fold_plan
   WHERE kind = 'flag' AND flag_reason IN ('duplicate_lot_conflict', 'no_event_clock', 'same_clock');

  SELECT count(*), count(*) FILTER (WHERE flag_detail ->> 'outcome' = 'sold'), count(DISTINCT vehicle_id)
    INTO v_skip_lots, v_skip_sold, v_skip_vehicles FROM _fold_plan WHERE kind = 'skip' AND flag_reason = 'vehicle_missing';
  SELECT count(DISTINCT flag_lot_id), count(DISTINCT flag_detail ->> 'identity') INTO v_ident_lots, v_ident_ids
    FROM _fold_plan WHERE kind = 'skip' AND flag_reason = 'identity_missing';

  IF p_apply THEN
    -- the parents exist now and stay while the rows are written (the same lock a foreign key check takes)
    PERFORM 1 FROM public.vehicles WHERE id IN (SELECT p.vehicle_id FROM _fold_plan p WHERE p.kind = 'period' AND NOT EXISTS (SELECT 1 FROM _fold_live l WHERE l.vehicle_id = p.vehicle_id AND l.fold_key = p.fold_key AND l.fold_hash = p.fold_hash)) ORDER BY id FOR KEY SHARE;
    PERFORM 1 FROM public.external_identities
     WHERE id IN (SELECT p.owner_identity_id FROM _fold_plan p WHERE p.kind = 'period' AND NOT EXISTS (SELECT 1 FROM _fold_live l WHERE l.vehicle_id = p.vehicle_id AND l.fold_key = p.fold_key AND l.fold_hash = p.fold_hash)) ORDER BY id FOR KEY SHARE;
    -- 1. supersede what the plan no longer derives as written (the row is kept)
    UPDATE public.vehicle_ownerships o
       SET superseded_at = v_now, is_current = false,
           superseded_reason = CASE WHEN EXISTS (SELECT 1 FROM _fold_plan p WHERE p.kind = 'period' AND p.vehicle_id = l.vehicle_id AND p.fold_key = l.fold_key)
                                    THEN 'inputs_changed' ELSE 'no_longer_derived' END
      FROM _fold_live l
     WHERE o.id = l.id
       AND NOT EXISTS (SELECT 1 FROM _fold_plan p WHERE p.kind = 'period' AND p.vehicle_id = l.vehicle_id AND p.fold_key = l.fold_key AND p.fold_hash = l.fold_hash);
    -- 2. insert the periods that are new or changed
    INSERT INTO public.vehicle_ownerships (
      vehicle_id, owner_identity_id, role, is_current, start_date, end_date, proof_event_id, ownership_type, authority_score,
      basis, fold_key, fold_hash, start_unknown, end_unknown, start_at, end_at, start_clock_source, end_clock_source,
      acquired_via_lot_id, disposed_via_lot_id, chain_flag, chain_peer_lot_id, sale_confirmation, listed_via_lot_id, fold_run_at,
      start_earliest, start_latest, end_earliest, end_latest, stated_by_claim_id, stated_by_listing_id)
    SELECT p.vehicle_id, p.owner_identity_id, p.held_as, p.is_current,
           (p.start_at AT TIME ZONE 'UTC')::date, (p.end_at AT TIME ZONE 'UTC')::date,
           coalesce(p.acquired_via_lot_id, p.disposed_via_lot_id, p.listed_via_lot_id),
           CASE p.held_as WHEN 'shop' THEN 'operational_custody' ELSE 'claimed_unverified' END, CASE WHEN p.fold_key LIKE 'said:%' THEN 10 ELSE 20 END,
           CASE WHEN p.fold_key LIKE 'said:%' THEN 'stated' ELSE 'auction_sale' END, p.fold_key, p.fold_hash, p.start_unknown, p.end_unknown, p.start_at, p.end_at,
           p.start_clock_source, p.end_clock_source, p.acquired_via_lot_id, p.disposed_via_lot_id,
           p.chain_flag, p.chain_peer_lot_id, p.sale_confirmation, p.listed_via_lot_id, v_now,
           p.start_earliest, p.start_latest, p.end_earliest, p.end_latest, p.stated_by_claim_id, p.stated_by_listing_id
      FROM _fold_plan p
     WHERE p.kind = 'period'
       AND EXISTS (SELECT 1 FROM public.vehicles pv WHERE pv.id = p.vehicle_id)
       AND EXISTS (SELECT 1 FROM public.external_identities pi WHERE pi.id = p.owner_identity_id)
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_ownerships e
                        WHERE e.vehicle_id = p.vehicle_id AND e.fold_key = p.fold_key AND e.basis IS NOT NULL
                          AND e.superseded_at IS NULL AND e.fold_hash = p.fold_hash);
    -- 3. point each superseded row at its replacement
    UPDATE public.vehicle_ownerships o SET superseded_by = n.id
      FROM public.vehicle_ownerships n
     WHERE o.vehicle_id = ANY (v_ids) AND o.basis IS NOT NULL AND o.superseded_at = v_now AND o.superseded_by IS NULL
       AND n.vehicle_id = o.vehicle_id AND n.fold_key = o.fold_key AND n.basis IS NOT NULL AND n.superseded_at IS NULL;
    -- 4. flags: resolve the ones no longer raised, open the new ones
    UPDATE public.ownership_fold_flags f SET resolved_at = v_now
     WHERE f.vehicle_id = ANY (v_ids) AND f.resolved_at IS NULL
       AND NOT EXISTS (SELECT 1 FROM _fold_plan p WHERE p.kind = 'flag' AND p.vehicle_id = f.vehicle_id
                          AND p.flag_reason = f.reason AND p.flag_lot_id IS NOT DISTINCT FROM f.auction_event_id);
    INSERT INTO public.ownership_fold_flags (vehicle_id, auction_event_id, reason, detail, created_at)
    SELECT p.vehicle_id, p.flag_lot_id, p.flag_reason, p.flag_detail, v_now FROM _fold_plan p
     WHERE p.kind = 'flag'
       AND NOT EXISTS (SELECT 1 FROM public.ownership_fold_flags f WHERE f.vehicle_id = p.vehicle_id AND f.resolved_at IS NULL
                          AND f.reason = p.flag_reason AND f.auction_event_id IS NOT DISTINCT FROM p.flag_lot_id);
  END IF;

  RETURN jsonb_build_object(
    'applied', p_apply, 'done', false, 'vehicles', v_taken, 'followed', cardinality(v_ids) - v_taken, 'next_after', v_last,
    'periods', v_periods, 'vehicles_with_periods', v_with_periods, 'vehicles_not_folded', v_blocked,
    'stated', (SELECT count(*) FROM _fold_plan p WHERE p.kind = 'period' AND p.stated_by_claim_id IS NOT NULL OR p.stated_by_listing_id IS NOT NULL),
    'would_insert', v_insert, 'would_supersede', v_super, 'unchanged', v_unchanged,
    'periods_by_state', v_unknown, 'chain_flags', v_chain, 'sale_confirmation', v_conf, 'flags', v_flags, 'link_states', v_links,
    'lots_skipped_missing_vehicle', v_skip_lots, 'sold_lots_skipped_missing_vehicle', v_skip_sold,
    'vehicles_skipped_missing_vehicle', v_skip_vehicles, 'lots_with_missing_identity', v_ident_lots, 'identities_missing', v_ident_ids);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fold_vehicle_ownership_periods_tick(p_ms integer DEFAULT 4000, p_n integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_writer constant text := 'fold_vehicle_ownership_periods';
  c_from constant timestamptz := clock_timestamp();
  v_at public.listing_place_writer_cursors;
  v_new uuid[];
  c_said constant text := 'fold_vehicle_ownership_periods/said';
  v_said public.listing_place_writer_cursors;
  v_spoken uuid[];
  v_upto constant timestamptz := now() - interval '1 minute';
  v_page timestamptz;
  v_seen integer := 0;
  v_rows integer := 0;
  r jsonb;
BEGIN
  -- The writer's own lock, held to the end of this run: while another run writes, neither the periods nor the place move.
  IF NOT pg_try_advisory_xact_lock(hashtext(c_writer)) THEN
    RETURN jsonb_build_object('skipped', 'another fold run holds the lock');
  END IF;
  -- What just happened: the cars with a lot that ended in the last two days, whatever became of it.
  SELECT array_agg(z.id) INTO v_new FROM (
    SELECT a.vehicle_id AS id FROM public.auction_events a
     WHERE a.auction_end_date > now() - interval '2 days' AND a.auction_end_date <= now() AND a.vehicle_id IS NOT NULL
     GROUP BY a.vehicle_id ORDER BY max(a.auction_end_date) DESC LIMIT 1000) z;
  -- And the cars somebody says they had (land_comment_ownership_claims), by the claims filed since the last one taken here, oldest first; a minute old,
  -- so that none still being written is passed over.
  INSERT INTO public.listing_place_writer_cursors (writer, pass, updated_at) VALUES (c_said, 0, now()) ON CONFLICT (writer) DO NOTHING;
  SELECT * INTO v_said FROM public.listing_place_writer_cursors c WHERE c.writer = c_said FOR UPDATE;
  SELECT array_agg(DISTINCT q.vehicle_id), count(*), max(q.ingested_at), (array_agg(q.id ORDER BY q.ingested_at DESC, q.id DESC))[1]
    INTO v_spoken, v_said.last_seen, v_said.updated_at, v_said.after_id FROM (
    SELECT o.vehicle_id, o.ingested_at, o.id FROM public.vehicle_observations o
     WHERE o.kind = 'comment' AND o.ingested_at >= v_said.updated_at AND (o.ingested_at, o.id) > (v_said.updated_at, coalesce(v_said.after_id, '00000000-0000-0000-0000-000000000000'::uuid))
       AND o.ingested_at < v_upto AND o.is_superseded = false
       AND o.property_id = (SELECT op.id FROM public.observation_properties op WHERE op.property_key = 'ownership_relation')
     ORDER BY o.ingested_at, o.id LIMIT 300) q;
  IF v_said.last_seen < 300 THEN
    -- that was all of them: the next run begins here
    v_said.updated_at := v_upto;
    v_said.after_id := NULL;
  END IF;
  UPDATE public.listing_place_writer_cursors c SET after_id = v_said.after_id, last_seen = v_said.last_seen, updated_at = greatest(c.updated_at, v_said.updated_at) WHERE c.writer = c_said;
  IF v_spoken IS NOT NULL THEN
    v_new := ARRAY(SELECT x.id FROM unnest(v_new) x (id) UNION SELECT y.id FROM unnest(v_spoken) y (id));
  END IF;
  IF v_new IS NOT NULL THEN
    r := public.fold_vehicle_ownership_periods(p_apply => true, p_ids => v_new);
    v_rows := (r ->> 'would_insert')::integer + (r ->> 'would_supersede')::integer;
  END IF;

  -- Then the walk, from where the last run stopped.
  INSERT INTO public.listing_place_writer_cursors (writer, pass, updated_at) VALUES (c_writer, 0, now()) ON CONFLICT (writer) DO NOTHING;
  SELECT * INTO v_at FROM public.listing_place_writer_cursors c WHERE c.writer = c_writer FOR UPDATE;
  LOOP
    -- What comes first can take a slow hour's whole time. Then it is kept, and the walk waits for the next run, instead of both being cut off at ten seconds.
    EXIT WHEN p_ms > 0 AND clock_timestamp() > c_from + make_interval(secs => p_ms / 1000.0);
    v_page := clock_timestamp();
    r := public.fold_vehicle_ownership_periods(v_at.after_id, p_n, true);
    IF (r ->> 'done')::boolean THEN
      v_at.after_id := NULL;
      v_at.pass := v_at.pass + 1;
      EXIT;
    END IF;
    v_at.after_id := (r ->> 'next_after')::uuid;
    v_seen := v_seen + (r ->> 'vehicles')::integer;
    v_rows := v_rows + (r ->> 'would_insert')::integer + (r ->> 'would_supersede')::integer;
    -- Another page only when one as long as this one still fits: into p_ms on the first walk, into a third of it on the second, which picks up the listings
    -- read behind the first. From then on a page a run, to be sure: what is new comes by itself, above.
    EXIT WHEN v_at.pass > 1 OR clock_timestamp() + (clock_timestamp() - v_page) > c_from + make_interval(secs => p_ms / CASE v_at.pass WHEN 0 THEN 1000.0 ELSE 3000.0 END);
  END LOOP;
  UPDATE public.listing_place_writer_cursors c
     SET after_id = v_at.after_id, pass = v_at.pass, last_seen = v_seen, last_rows = v_rows, updated_at = now()
   WHERE c.writer = c_writer;
  RETURN jsonb_build_object('ended', coalesce(cardinality(v_new), 0), 'said', coalesce(cardinality(v_spoken), 0), 'walked', v_seen, 'rows', v_rows, 'pass', v_at.pass, 'after', v_at.after_id,
                            'ms', round(extract(epoch FROM clock_timestamp() - c_from) * 1000));
END $function$;


-- 2. The columns ------------------------------------------------------------------------------------------------------------------------
DO $lock$
BEGIN
  -- the keys need all three tables for a moment, and they are written all day: short tries, so nothing queues behind this one for long
  SET LOCAL lock_timeout = '1s';
  FOR i IN 1..20 LOOP
    BEGIN
      LOCK TABLE public.vehicle_ownerships IN ACCESS EXCLUSIVE MODE;
      LOCK TABLE public.vehicle_observations, public.listing_observations IN SHARE ROW EXCLUSIVE MODE;
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(0.5);
    END;
  END LOOP;
END $lock$;
ALTER TABLE public.vehicle_ownerships
  ADD COLUMN IF NOT EXISTS start_earliest date,
  ADD COLUMN IF NOT EXISTS start_latest date,
  ADD COLUMN IF NOT EXISTS end_earliest date,
  ADD COLUMN IF NOT EXISTS end_latest date,
  ADD COLUMN IF NOT EXISTS stated_by_claim_id uuid,
  ADD COLUMN IF NOT EXISTS stated_by_listing_id bigint;
DO $keys$
BEGIN
  -- the two keys stand for every new row from here; the rows that are there are read at the end, when no reader waits for it
  IF NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = 'public.vehicle_ownerships'::regclass AND k.conname = 'vehicle_ownerships_stated_by_claim_id_fkey') THEN
    ALTER TABLE public.vehicle_ownerships ADD CONSTRAINT vehicle_ownerships_stated_by_claim_id_fkey FOREIGN KEY (stated_by_claim_id) REFERENCES public.vehicle_observations (id) NOT VALID;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = 'public.vehicle_ownerships'::regclass AND k.conname = 'vehicle_ownerships_stated_by_listing_id_fkey') THEN
    ALTER TABLE public.vehicle_ownerships ADD CONSTRAINT vehicle_ownerships_stated_by_listing_id_fkey FOREIGN KEY (stated_by_listing_id) REFERENCES public.listing_observations (id) NOT VALID;
  END IF;
END $keys$;

COMMENT ON COLUMN public.vehicle_ownerships.start_earliest IS 'The first day the holder can have got the vehicle, by somebody''s words: the listing they sold it with, their own comment, or both. Null when nobody says. start_at stays what a sale shows.';
COMMENT ON COLUMN public.vehicle_ownerships.start_latest IS 'The last day they can have got it, by the same words: from here on they had it. "In 1982" is 1982-01-01 to 1982-12-31.';
COMMENT ON COLUMN public.vehicle_ownerships.end_earliest IS 'Of a stated period: until here they had it for certain, by their words, or because they had it on the day they spoke.';
COMMENT ON COLUMN public.vehicle_ownerships.end_latest IS 'Of a stated period: by this day they had parted with it, by their words, or because they spoke of it as past.';
COMMENT ON COLUMN public.vehicle_ownerships.stated_by_claim_id IS 'The comment whose words these days are, as the claim read from it (vehicle_observations, ownership_claim_v1). A stated period always has one.';
COMMENT ON COLUMN public.vehicle_ownerships.stated_by_listing_id IS 'The sentence of the listing whose words the start is (listing_observations, seller.held).';
COMMENT ON COLUMN public.vehicle_ownerships.owner_identity_id IS 'The external identity (a platform handle) a sold lot named as seller or winner, or, for a stated period, the one who said so: the owner, or a relative or shop that can tell (role). Set only by fold_vehicle_ownership_periods; an identity is a handle, not a person, so two handles of one party stay two keys until a bridge says otherwise (ownership_fold_party).';
COMMENT ON COLUMN public.vehicle_ownerships.basis IS 'What produced the row. Null: a user-keyed row written by verification or title review. auction_sale: folded from the sold lots of the vehicle. stated: folded from what a person said in public about having had it, where no sale names them. Fold rows are testimony of one platform, not title.';
COMMENT ON COLUMN public.vehicle_ownerships.fold_key IS 'Identity of a period inside its vehicle: acq:<lot> for a winner from that lot, sell:<lot> for a seller whose start is unknown, held:<lot> for a seller who relisted after a sale that did not hand the vehicle on, said:<owner, family or shop>:<identity> for a stated period. Unique per vehicle while not superseded.';
COMMENT ON COLUMN public.vehicle_ownerships.start_unknown IS 'The start is not observed: a first seller, a seller who was not the previous winner, or a stated period. start_at and start_date stay null; no date is guessed. What somebody says of it is in start_earliest and start_latest.';
COMMENT ON COLUMN public.vehicle_ownerships.chain_flag IS 'handover_unobserved: the neighbouring lot names a different identity than this period ends or starts with, so the chain has a gap (two handles of one party, or a private sale between, cannot be told apart yet). party_unkeyed: the neighbouring lot names no identity at all. sold_within: two other people sold the vehicle between them inside the days this one states.';
COMMENT ON COLUMN public.vehicle_ownerships.chain_peer_lot_id IS 'The sold lot the chain_flag is about: the neighbouring one, or for sold_within the one inside the stated days.';

DO $shape$
BEGIN
  ALTER TABLE public.vehicle_ownerships DROP CONSTRAINT IF EXISTS vehicle_ownerships_fold_shape;
  -- as it was, with the second basis, the third flag and the shape of a stated row
  ALTER TABLE public.vehicle_ownerships ADD CONSTRAINT vehicle_ownerships_fold_shape CHECK (
    (basis IS NULL) = (owner_identity_id IS NULL)
    AND (basis IS NULL OR basis IN ('auction_sale', 'stated'))
    AND (basis IS NULL OR (fold_key IS NOT NULL AND fold_hash IS NOT NULL))
    AND (NOT start_unknown OR (start_at IS NULL AND start_date IS NULL))
    AND (basis IS NULL OR start_unknown OR start_at IS NOT NULL)
    AND (NOT end_unknown OR (end_at IS NULL AND end_date IS NULL))
    AND (chain_flag IS NULL OR chain_flag IN ('handover_unobserved', 'party_unkeyed', 'sold_within'))
    AND (sale_confirmation IS NULL OR (basis IS NOT NULL AND sale_confirmation IN ('recorded', 'confirmed_next_lot')))
    AND (superseded_by IS NULL OR superseded_at IS NOT NULL)
    AND (superseded_at IS NULL OR NOT is_current)) NOT VALID;
  ALTER TABLE public.vehicle_ownerships DROP CONSTRAINT IF EXISTS vehicle_ownerships_stated_shape;
  ALTER TABLE public.vehicle_ownerships ADD CONSTRAINT vehicle_ownerships_stated_shape CHECK (
    (basis IS DISTINCT FROM 'stated' OR (stated_by_claim_id IS NOT NULL AND fold_key LIKE 'said:%' AND start_unknown AND end_unknown AND NOT is_current))
    AND (basis IS NOT NULL OR num_nonnulls(start_earliest, start_latest, end_earliest, end_latest, stated_by_claim_id, stated_by_listing_id) = 0)
    AND (start_earliest IS NULL) = (start_latest IS NULL)
    AND (start_latest IS NULL OR num_nonnulls(stated_by_claim_id, stated_by_listing_id) > 0)
    AND start_earliest <= start_latest AND end_earliest <= end_latest AND start_earliest <= end_latest
    AND (basis = 'stated' OR num_nonnulls(end_earliest, end_latest) = 0)) NOT VALID;
END $shape$;
ALTER TABLE public.ownership_fold_flags DROP CONSTRAINT IF EXISTS ownership_fold_flags_reason_check;
ALTER TABLE public.ownership_fold_flags ADD CONSTRAINT ownership_fold_flags_reason_check CHECK (reason IN ('duplicate_lot', 'duplicate_lot_conflict', 'no_event_clock',
  'same_clock', 'seller_is_winner', 'relist_same_seller', 'unsold_lot_unordered', 'stated_starts_differ', 'stated_start_before_sale', 'sold_within_stated')) NOT VALID;

CREATE OR REPLACE VIEW public.v_vehicle_owner_periods WITH (security_invoker = true) AS
SELECT vo.id, vo.vehicle_id, vo.role, vo.is_current, vo.basis, vo.ownership_type, vo.authority_score, vo.owner_profile_id, vo.owner_identity_id,
       COALESCE(vo.owner_profile_id, ei.claimed_by_user_id) AS resolved_profile_id, ei.claim_confidence, ei.platform AS owner_platform, ei.handle AS owner_handle,
       vo.start_at, vo.end_at, vo.start_date, vo.end_date, vo.start_unknown, vo.end_unknown, vo.start_clock_source, vo.end_clock_source,
       vo.acquired_via_lot_id, vo.disposed_via_lot_id, vo.proof_event_id, vo.chain_flag, vo.chain_peer_lot_id, vo.verification_id, vo.fold_run_at,
       h.value_from AS start_stated_from, h.value_to AS start_stated_to, h.excerpt AS start_stated_quote,
       vo.start_earliest, vo.start_latest, vo.end_earliest, vo.end_latest, vo.stated_by_claim_id, vo.stated_by_listing_id,
       w.structured_data ->> 'relation_detail' AS stated_detail, w.content_text AS stated_words, w.structured_data ->> 'window_quote' AS stated_days_quote, w.source_url AS stated_where, w.observed_at AS stated_at
  FROM public.vehicle_ownerships vo
  LEFT JOIN public.external_identities ei ON ei.id = vo.owner_identity_id
  LEFT JOIN LATERAL (
       SELECT o.value_from, o.value_to, o.excerpt FROM public.listing_observations o
        WHERE vo.start_unknown AND o.auction_event_id = vo.disposed_via_lot_id AND o.type_key || '' = 'seller.held' AND o.value_from IS NOT NULL AND o.read_id IS NULL
        ORDER BY o.extractor DESC, o.id DESC LIMIT 1) h ON true
  LEFT JOIN public.vehicle_observations w ON w.id = vo.stated_by_claim_id
 WHERE vo.superseded_at IS NULL;

-- the car page's count: a stated one counts while its claim stands on that car
CREATE OR REPLACE FUNCTION public.vehicle_graph_edges(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH v AS (
    SELECT id FROM public.vehicles
    WHERE id = p_vehicle_id AND deleted_at IS NULL AND coalesce(is_public, true)
  ),
  src AS (
    SELECT o.source_id, coalesce(s.slug, 'unknown') AS slug, coalesce(s.display_name, s.slug, 'Unknown source') AS name,
           o.kind, count(*) AS n, max(o.observed_at) AS latest
    FROM v JOIN public.vehicle_observations o ON o.vehicle_id = v.id AND o.is_superseded IS NOT TRUE
    LEFT JOIN public.observation_sources s ON s.id = o.source_id
    GROUP BY 1, 2, 3, 4
  ),
  ev AS (
    SELECT e.event_type, count(*) AS n, min(e.event_date) AS first_at, max(e.event_date) AS last_at
    FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id
    WHERE (e.user_id = (SELECT auth.uid()) OR viewer_text.timeline_row_open(e.vehicle_id, e.user_id, e.source, e.event_type, false)) /* timeline_kinds_v1 */
    GROUP BY 1
  ),
  org AS (
    SELECT o.id, coalesce(o.business_name, o.name) AS name, o.logo_url, o.slug, ov.relationship_type,
           ov.status, ov.sale_date, ov.sale_price
    FROM v JOIN public.organization_vehicles ov ON ov.vehicle_id = v.id AND coalesce(ov.hidden_from_public, false) = false
    JOIN public.organizations o ON o.id = ov.organization_id AND o.is_public
  ),
  own AS (
    SELECT count(*) FILTER (WHERE w.basis IS DISTINCT FROM 'stated') AS n, count(*) FILTER (WHERE w.is_current) AS current_n,
           count(*) FILTER (WHERE w.verification_id IS NOT NULL) AS verified_n, count(*) FILTER (WHERE w.basis = 'stated' AND c.id IS NOT NULL) AS stated_n
    FROM v JOIN public.vehicle_ownerships w ON w.vehicle_id = v.id AND w.superseded_at IS NULL
    LEFT JOIN public.vehicle_observations c ON c.id = w.stated_by_claim_id AND c.vehicle_id = w.vehicle_id AND c.is_superseded = false
  ),
  con AS (
    SELECT c.author_username AS username, count(*) AS n, max(c.posted_at) AS latest
    FROM v JOIN public.auction_comments c ON c.vehicle_id = v.id
    WHERE nullif(btrim(c.author_username), '') IS NOT NULL
    GROUP BY 1
  )
  SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM v) THEN NULL ELSE jsonb_build_object(
    'sources', (SELECT coalesce(jsonb_agg(to_jsonb(src) ORDER BY n DESC), '[]'::jsonb) FROM src),
    'events', (SELECT coalesce(jsonb_agg(to_jsonb(ev) ORDER BY n DESC), '[]'::jsonb) FROM ev),
    'organizations', (SELECT coalesce(jsonb_agg(to_jsonb(org)), '[]'::jsonb) FROM org),
    'owners', (SELECT to_jsonb(own) FROM own),
    'contributors', jsonb_build_object(
      'n', (SELECT count(*) FROM con),
      'comments', (SELECT coalesce(sum(n), 0) FROM con),
      'top', (SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.n DESC), '[]'::jsonb)
              FROM (SELECT * FROM con ORDER BY n DESC LIMIT 12) t))
  ) END;
$function$;

-- 3. Who could tell most ----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.past_owners_to_ask(p_person uuid DEFAULT NULL, p_limit integer DEFAULT 50)
RETURNS TABLE (vehicle_id uuid, car text, family text, of_their_families boolean, had_it_as text, detail text, identity_id uuid, platform text, handle text, profile_url text, last_seen_at timestamptz,
  start_earliest date, start_latest date, end_earliest date, end_latest date, sure_days integer, open_days integer, words text, days_quote text, said_at timestamptz, said_where text, claim_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $fn$
  WITH kinds AS MATERIALIZED (
    -- the model families of that person's own cars
    SELECT DISTINCT f.family_id FROM public.account_own_cars(p_person) c JOIN public.vehicles v ON v.id = c.vehicle_id
      JOIN public.mv_model_family_names f ON f.make_l = lower(btrim(v.make)) AND f.model_l = lower(btrim(v.model)) WHERE p_person IS NOT NULL AND f.family_id IS NOT NULL
  ), said AS (
    SELECT o.*, concat_ws(' ', v.year, v.make, v.model) AS car, v.make, v.model, q.content_text, q.structured_data, q.observed_at, q.source_url,
           -- the days they had it for certain, and how long they say it was
           datemultirange(CASE WHEN o.end_earliest > o.start_latest THEN daterange(o.start_latest, o.end_earliest) END) AS sure, (q.structured_data ->> 'window_length_days_min')::integer AS length
      FROM public.vehicle_ownerships o JOIN public.vehicles v ON v.id = o.vehicle_id AND v.is_public AND v.deleted_at IS NULL
      -- as long as they say so: a claim taken back, or gone to another car, asks nobody, though the row may stand until the walk comes by
      JOIN public.vehicle_observations q ON q.id = o.stated_by_claim_id AND q.vehicle_id = o.vehicle_id AND q.is_superseded = false
     WHERE o.basis = 'stated' AND o.superseded_at IS NULL AND o.chain_flag IS DISTINCT FROM 'sold_within'
  ), counted AS (
    SELECT s.*, greatest((SELECT sum(upper(r.x) - lower(r.x))::integer FROM unnest(s.sure) AS r (x)), s.length, 0) AS sure_days,
           -- of those days, the ones no sale and nobody else accounts for; of a length without years, what must be left of it
           greatest((SELECT sum(upper(r.x) - lower(r.x))::integer FROM unnest(s.sure - k.known) AS r (x)),
                    s.length - (SELECT coalesce(sum(upper(r.x) - lower(r.x)), 0)::integer FROM unnest(k.known * datemultirange(daterange(NULL, s.end_latest))) AS r (x)), 0) AS open_days
      FROM said s
     CROSS JOIN LATERAL (
       SELECT coalesce(range_agg(daterange(z.a, z.b)), '{}'::datemultirange) AS known FROM (
         SELECT coalesce(p.start_date, p.start_latest) AS a, coalesce(p.end_date, p.end_earliest, CASE WHEN p.is_current THEN current_date END) AS b
           FROM public.vehicle_ownerships p WHERE p.vehicle_id = s.vehicle_id AND p.basis IS NOT NULL AND p.superseded_at IS NULL AND p.id <> s.id) z
        WHERE z.a < z.b) k
  )
  SELECT c.vehicle_id, c.car, f.family, coalesce(f.family_id IN (SELECT k.family_id FROM kinds k), false), c.role, c.structured_data ->> 'relation_detail', c.owner_identity_id, i.platform, i.handle, i.profile_url, i.last_seen_at,
         c.start_earliest, c.start_latest, c.end_earliest, c.end_latest, c.sure_days, c.open_days, c.content_text, c.structured_data ->> 'window_quote', c.observed_at, c.source_url, c.stated_by_claim_id
    FROM counted c
    JOIN public.external_identities i ON i.id = c.owner_identity_id
    LEFT JOIN public.mv_model_family_names f ON f.make_l = lower(btrim(c.make)) AND f.model_l = lower(btrim(c.model))
   ORDER BY 4 DESC, c.open_days DESC, i.last_seen_at DESC, c.stated_by_claim_id
   LIMIT least(greatest(p_limit, 1), 1000)
$fn$;

COMMENT ON VIEW public.v_vehicle_owner_periods IS
  'Every current (not superseded) owner period of a vehicle, user-keyed and identity-keyed together, with the claimed user resolved (resolved_profile_id; claim_confidence says how sure) and the handle shown as the platform shows it. basis auction_sale: what the sold lots show. basis stated: what a person said in public about having had it (role owner, family or shop, stated_detail which relative or what the shop did; stated_words, stated_where, stated_at), between start_earliest .. start_latest and end_earliest .. end_latest. Where no sale shows the start of a seller, the same four columns hold what the listing or the seller''s comment says of it (start_stated_* is the listing alone). Order by coalesce(start_at, start_latest) with the unknown first, never by guessing a start. Testimony of one platform, not title. Granted to service_role only: fold rows are private by default (vehicle_ownerships_fold_rows_read_guard); publishing the stewardship chain is a product decision.';
COMMENT ON TABLE public.ownership_fold_flags IS
  'Lots and vehicles the owner-period fold refused to fold or declined to take at face value, with the reason (grain: vehicle x lot x reason, open while resolved_at is null). duplicate_lot: one lot held twice with the same parties, the sold copy is read. duplicate_lot_conflict, no_event_clock, same_clock: the vehicle is not folded because the order or the parties of a sold lot cannot be told. seller_is_winner: the lot names one identity on both sides, read as written. relist_same_seller: the same seller listed the vehicle again right after this sold lot, so the recorded sale did not hand it on and the winner holds no period; the lot stays the winner''s sale claim. unsold_lot_unordered: an unsold lot with no clock, or on another lot''s clock, is listed and not used as evidence. stated_starts_differ: the listing and its seller''s own comment name different days for how they got the car; the listing''s are used. stated_start_before_sale: they say they had it before a sale of it to someone else; no start is written. sold_within_stated: two other people sold it between them inside the days somebody says they had it. Writer: fold_vehicle_ownership_periods. Reader: operators; a flag is a to-do, not a verdict.';
COMMENT ON COLUMN public.ownership_fold_flags.reason IS 'Why: see the table. Checked by ownership_fold_flags_reason_check.';
COMMENT ON FUNCTION public.ownership_fold_plan_with_words(uuid[]) IS
  'ownership_fold_plan(), the owner periods the sales of the given vehicles support, and on top of it what people say: the start of a seller no sale shows buying the car (listing_observations seller.held of that lot, and the seller''s own ownership_claim_v1), and a period (fold_key said:..) for each person who says they had the car and whom no sale names on those days. Pure and read-only. A period nobody spoke of keeps the hash ownership_fold_plan() gave it. fold_vehicle_ownership_periods applies it. service_role.';
COMMENT ON FUNCTION public.fold_vehicle_ownership_periods(uuid, integer, boolean, uuid[]) IS
  'The only writer of identity-keyed owner periods. Takes the cars in p_ids, or the next p_limit cars after p_after that have a sold lot naming a party or periods already, and with them the car a claim of theirs has gone to (followed); computes ownership_fold_plan_with_words, and with p_apply supersedes changed or dropped periods (rows kept), inserts new ones and opens or resolves flags, in one transaction under an advisory lock. The parents of new rows are locked FOR KEY SHARE before the insert and a period whose vehicle or identity is gone is not written. Without p_apply it only reports the counts, including how every lot links to the lot before it and how many lots were skipped for a missing vehicle or identity. Returns next_after for the following page; done is true past the last car. Idempotent: unchanged periods are not rewritten. The job fold-ownership-periods runs it through fold_vehicle_ownership_periods_tick().';
COMMENT ON FUNCTION public.fold_vehicle_ownership_periods_tick(integer, integer) IS
  'One step of the job fold-ownership-periods: folds the cars with a lot that ended in the last two days and those somebody said they had since the last run, then the next p_n cars of a walk over every car with a sold lot or with periods, as many pages as fit into p_ms on the first walk and into a third of it on the second, one a run from then on. Its place is the row fold_vehicle_ownership_periods of listing_place_writer_cursors. service_role.';
COMMENT ON FUNCTION public.vehicle_graph_edges(uuid) IS
  'Exact edge groups for one public vehicle: sources, timeline events, public organizations, owner counts, comment contributors (iOS graph). owners.n counts the records (accounts and sales); owners.stated_n the people who say they had it and whom no sale names.';
COMMENT ON FUNCTION public.past_owners_to_ask(uuid, integer) IS
  'Who could tell most about a car''s past: people who say in public that they (or their family, or their shop) had a public car, from the stated periods of vehicle_ownerships. sure_days: the days they had it for certain by their own words. open_days: those of them that no sale and nobody else accounts for. of_their_families: the car is of a model family p_person has a car of; those come first, then the most open days, then who was seen last. A row two others sold inside its days is left out. It writes to nobody. service_role.';

DO $acl$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.ownership_fold_plan_with_words(uuid[])', 'public.past_owners_to_ask(uuid, integer)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END $acl$;

-- where the ten-minute run begins to take what people said: with the first claim of the walk that files them
INSERT INTO public.listing_place_writer_cursors (writer, pass, updated_at)
SELECT 'fold_vehicle_ownership_periods/said', 0, coalesce((SELECT w.pass_began FROM public.comment_walks w WHERE w.reader = 'ownership'), now()) ON CONFLICT (writer) DO NOTHING;

-- the agenda: how near these claims come to the two needs that wait for claims from text, and what is still missing
DO $agenda$
DECLARE v_since constant text := to_char((SELECT w.pass_began FROM public.comment_walks w WHERE w.reader = 'ownership') AT TIME ZONE 'UTC', 'YYYY-MM-DD');
BEGIN
  IF to_regclass('public.stack_substrates') IS NOT NULL THEN
    UPDATE public.stack_substrates SET nearest_table = 'vehicle_observations', nearest_checked_on = DATE '2026-12-31',
           nearest_lacks = 'One kind of claim: who had the car, and when (ownership_claim_v1), from auction comments, each with its speaker, exact words, days, trust and lot, landed by the job comment-ownership-walk. What else people claim of a car stands in evidence_claims (758,642 rows, Bring a Trailer only), mined by hand up to 2026-10-24.'
     WHERE substrate = 'claims table' AND declared_table IS NULL;
    UPDATE public.stack_substrates SET nearest_table = 'evidence_claims', nearest_checked_on = DATE '2026-12-31',
           nearest_lacks = 'Attributed claims from Bring a Trailer by six wide rules, mined by hand up to 2026-10-24. What would run them by themselves is there since ' || coalesce(v_since, '2026-12-31') || ': one read of all comments (contact_points_fill_tick) asks each every question there is and hands it on (comment_walk_waiting), so a second reader is its question there, its rules and its writer. Comments and listings share no vocabulary yet: listing_observations has the one for listings.'
     WHERE substrate = 'text fold' AND declared_table IS NULL;
  END IF;
END $agenda$;

-- found on the way: how long a seller had the car is read of every lot, the listing layer's other rules have stood still since the middle of December
INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('listing-rules-read-new-lots', 'The listing rules (mileage, rust, paint, records and the rest) read every lot, also those that ended after the December 2026 price list was drawn up.',
   'migration 20261231103500', 7,
   $q$SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.listing_observations o WHERE o.auction_event_id = a.id AND o.extractor IN ('txt-v1', 'derived-v1') AND o.read_id IS NULL)) AS left_n, count(*) AS of_n
        FROM public.auction_events a WHERE a.auction_end_date > greatest(timestamptz '2026-12-15 00:00+00', now() - interval '90 days') AND a.auction_end_date <= now() AND a.vehicle_id IS NOT NULL AND a.duplicate_of IS NULL$q$)
ON CONFLICT (key) DO UPDATE SET closed_at = NULL, closed_reason = NULL WHERE done_checks.closed_reason = 'The migration that added it was rolled back.';
COMMIT;

-- 4. On its own, with no lock on the tables the site reads: the indexes behind the two keys, and the checks proven on the rows that were there -------------
BEGIN;
CREATE INDEX IF NOT EXISTS idx_vehicle_ownerships_stated_by_claim ON public.vehicle_ownerships (stated_by_claim_id) WHERE stated_by_claim_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_vehicle_ownerships_stated_by_listing ON public.vehicle_ownerships (stated_by_listing_id) WHERE stated_by_listing_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_vehicle_ownerships_stated ON public.vehicle_ownerships (vehicle_id) WHERE basis = 'stated' AND superseded_at IS NULL;
ALTER TABLE public.vehicle_ownerships VALIDATE CONSTRAINT vehicle_ownerships_fold_shape;
ALTER TABLE public.vehicle_ownerships VALIDATE CONSTRAINT vehicle_ownerships_stated_shape;
ALTER TABLE public.vehicle_ownerships VALIDATE CONSTRAINT vehicle_ownerships_stated_by_claim_id_fkey;
ALTER TABLE public.vehicle_ownerships VALIDATE CONSTRAINT vehicle_ownerships_stated_by_listing_id_fkey;
ALTER TABLE public.ownership_fold_flags VALIDATE CONSTRAINT ownership_fold_flags_reason_check;
COMMIT;
RESET statement_timeout;
RESET lock_timeout;
