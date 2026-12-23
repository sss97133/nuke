-- auction_comments (~25.5M rows: bids, questions and comments captured from auction lots) was readable by anyone for every
-- car: its read policy was USING (true). Live, 2026-12-23, of 5,298 rows sampled 30 belong to cars that are not public and
-- 43 name a car that no longer has a row in vehicles.
--
-- What changes
--   1. A row is readable when its car is. The lookup runs under the policies on vehicles, so a visitor reads public cars
--      (merged ones included), a tied user also reads their own private cars, and service_role reads everything.
--   2. in_market_buyers_v1 runs as its owner, so the policy does not reach it. It tested deleted_at but never is_public:
--      a signed-in owner of one car got bidder names, amounts and comment ids from other people's private cars (160 of
--      3,000 recent BaT events sampled sit on a car that is not public). Its lots must now be public and not deleted, or
--      be the caller's own subject car, which the function has already checked. The rest is the live body, md5-guarded.
--   3. private_row_probes gets the table, so private-row-exposure-watch (hourly) fails if it reopens.
--
-- Rows without a car become service-only: 452 rows with no vehicle_id (no lot, event or source URL either) and the rows
-- whose vehicle_id has no vehicles row (the foreign key is NOT VALID). Nothing can say whether their car was private.
-- No row is written, moved or deleted, so re-attributing one brings it back.
--
-- Write grants are left alone: no policy lets anon or authenticated write, and unmerge_vehicle runs as its caller.
-- Tables touched: auction_comments (policy only) and private_row_probes (one row).
-- Contract: supabase/sql/test_auction_comments_follow_vehicle_visibility.sql
DO $g$
DECLARE bad text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies x WHERE x.schemaname = 'public' AND x.tablename = 'auction_comments'
                    AND x.policyname = 'Public read auction comments' AND x.cmd = 'SELECT'
                    AND x.permissive = 'PERMISSIVE' AND (x.qual = 'true' OR x.qual LIKE '%FROM vehicles v%')) THEN
    RAISE EXCEPTION 'read policy is not the one this migration was written for';
  END IF;
  SELECT string_agg(x.policyname, ', ') INTO bad FROM pg_policies x
   WHERE x.schemaname = 'public' AND x.tablename = 'auction_comments' AND x.permissive = 'PERMISSIVE'
     AND x.cmd IN ('SELECT', 'ALL') AND x.policyname <> 'Public read auction comments'
     AND x.roles <> '{service_role}'
     AND x.qual IS DISTINCT FROM '((auth.jwt() ->> ''role''::text) = ''service_role''::text)';
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'another read policy would keep rows open: %', bad; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure('public.in_market_buyers_v1(uuid,integer)')
                    AND md5(p.prosrc) IN ('57977dba6875692180cdb6e8cbd5d902', 'eae69f75df20014ae91a6b2a3cd77b96')) THEN
    RAISE EXCEPTION 'in_market_buyers_v1 is not the body this migration was built on';
  END IF;
END $g$;

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.in_market_buyers_v1(p_vehicle_id uuid, p_limit integer DEFAULT 25)
 RETURNS TABLE(reader text, match_rank integer, username text, score integer, lots_bid integer, max_bid numeric, wins integer, losses integer, serious_lost_close integer, already_on_subject boolean, subject_max_bid numeric, still_in_market boolean, recent_winner boolean, latest_activity timestamp with time zone, reasons text, evidence text, evidence_comment_ids uuid[], source_mark_label text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_role text := auth.role();
  v_lim integer := least(greatest(coalesce(p_limit, 25), 1), 50);
BEGIN
  IF p_vehicle_id IS NULL THEN
    RETURN;
  END IF;

  IF v_role IS DISTINCT FROM 'service_role' THEN
    IF v_uid IS NULL OR NOT EXISTS (
      SELECT 1
        FROM public.vehicles v
       WHERE v.id = p_vehicle_id
         AND v.deleted_at IS NULL
         AND (
           v.owner_id = v_uid
           OR v.user_id = v_uid
           OR v.uploaded_by = v_uid
           OR EXISTS (
             SELECT 1 FROM public.vehicle_ownerships o
              WHERE o.vehicle_id = v.id
                AND o.owner_profile_id = v_uid
                AND o.is_current IS TRUE
           )
           OR EXISTS (
             SELECT 1 FROM public.listing_exports le
              WHERE le.vehicle_id = v.id
                AND le.user_id = v_uid
           )
         )
    ) THEN
      RETURN;
    END IF;
  END IF;

  RETURN QUERY
  WITH subject AS (
    SELECT
      v.id,
      v.make,
      v.year,
      v.model,
      v.trim,
      v.listing_title,
      v.bat_listing_title,
      v.engine_size,
      v.transmission,
      v.is_replica,
      v.high_bid,
      v.sale_price,
      lower(nullif(trim(v.bat_seller), '')) AS seller,
      lower(concat_ws(' ', v.model, v.trim, v.listing_title, v.bat_listing_title, v.engine_size)) AS hay,
      coalesce(v.high_bid, v.sale_price, v.sold_price, v.winning_bid)::numeric AS anchor
    FROM public.vehicles v
    WHERE v.id = p_vehicle_id
      AND v.deleted_at IS NULL
    LIMIT 1
  ),
  subject_flags AS (
    SELECT
      s.*,
      (s.hay ~* 'replica|clone|tribute|trans am-style|trans am style') OR (s.is_replica IS TRUE) AS want_style,
      (s.hay ~* '455') AS want_455,
      (s.hay ~* 'trans am|firebird') AS want_ta_family,
      (s.hay ~* 'manual|4-speed|4 speed|5-speed') AS want_manual,
      CASE
        WHEN s.anchor IS NULL THEN 20000::numeric
        WHEN s.anchor >= 20000 THEN greatest(20000, round(s.anchor * 0.5 / 1000) * 1000)
        ELSE greatest(5000, round(s.anchor * 0.5 / 1000) * 1000)
      END AS band_lo,
      CASE
        WHEN s.anchor IS NULL THEN 60000::numeric
        ELSE greatest(
          CASE
            WHEN s.anchor >= 20000 THEN greatest(20000, round(s.anchor * 0.5 / 1000) * 1000)
            ELSE greatest(5000, round(s.anchor * 0.5 / 1000) * 1000)
          END + 10000,
          least(round(s.anchor * 2.5 / 1000) * 1000, 150000)
        )
      END AS band_hi
    FROM subject s
  ),
  lots AS (
    SELECT
      e.id AS event_id,
      e.vehicle_id,
      e.source_url,
      e.outcome,
      e.winning_bidder,
      e.auction_end_date,
      v.year,
      v.listing_title,
      coalesce(v.sale_price, e.winning_bid, e.high_bid) AS price,
      (
        v.is_replica IS TRUE
        OR coalesce(v.listing_title, '') ~* 'replica|clone|tribute|trans am-style|trans am style'
        OR coalesce(v.bat_listing_title, '') ~* 'replica|clone|tribute|trans am-style|trans am style'
      ) AS is_style_clone,
      (coalesce(v.engine_size, '') ILIKE '%455%' OR coalesce(v.listing_title, '') ILIKE '%455%') AS is_455,
      (
        coalesce(v.model, '') ~* 'trans am|firebird'
        OR coalesce(v.trim, '') ~* 'trans am|firebird'
        OR coalesce(v.listing_title, '') ~* 'trans am|firebird'
      ) AS is_ta_family,
      (coalesce(v.transmission, '') ~* 'manual|4-speed|4 speed|5-speed') AS is_manual,
      (v.year = f.year) AS is_same_year,
      (e.vehicle_id = f.id) AS is_subject,
      (coalesce(v.sale_price, e.winning_bid, e.high_bid) BETWEEN f.band_lo AND f.band_hi) AS in_band,
      f.seller,
      f.want_style,
      f.want_455,
      f.want_ta_family,
      f.want_manual
    FROM public.auction_events e
    JOIN public.vehicles v ON v.id = e.vehicle_id
    JOIN subject_flags f ON TRUE
    WHERE f.make IS NOT NULL
      AND v.make ILIKE f.make
      AND f.year IS NOT NULL
      AND v.year BETWEEN f.year - 8 AND f.year + 8
      AND e.auction_end_date >= (now() - interval '24 months')
      AND (e.source = 'bat' OR e.source_url ILIKE '%bringatrailer.com%')
      AND ((v.is_public = true AND v.deleted_at IS NULL) OR (v.id = f.id AND v.deleted_at IS NULL))
      AND coalesce(v.status, '') NOT IN ('merged', 'deleted')
      AND (
        (
          f.want_ta_family
          AND (
            v.model ~* 'firebird|trans am'
            OR coalesce(v.trim, '') ~* 'firebird|trans am'
            OR coalesce(v.listing_title, '') ~* 'firebird|trans am'
            OR coalesce(v.bat_listing_title, '') ~* 'firebird|trans am'
            OR (f.want_455 AND (coalesce(v.engine_size, '') ILIKE '%455%' OR coalesce(v.listing_title, '') ILIKE '%455%'))
          )
        )
        OR (
          NOT f.want_ta_family
          AND f.model IS NOT NULL
          AND (
            v.model ILIKE '%' || f.model || '%'
            OR coalesce(v.listing_title, '') ILIKE '%' || f.model || '%'
          )
        )
      )
  ),
  user_lot AS (
    SELECT
      lower(c.author_username) AS uname,
      max(c.author_username) AS username,
      c.auction_event_id AS event_id,
      max(c.bid_amount) AS max_bid,
      max(c.posted_at) AS last_bid_at,
      (array_agg(c.id ORDER BY c.bid_amount DESC, c.posted_at DESC))[1] AS evidence_comment_id,
      bool_or(l.is_subject) AS on_subject,
      bool_or(l.is_style_clone) AS on_style_clone,
      bool_or(l.is_455) AS on_455,
      bool_or(l.is_ta_family) AS on_ta_family,
      bool_or(l.is_manual) AS on_manual,
      bool_or(l.is_same_year) AS on_same_year,
      bool_or(l.in_band) AS in_band,
      bool_or(l.want_style) AS want_style,
      bool_or(l.want_455) AS want_455,
      bool_or(l.want_ta_family) AS want_ta_family,
      bool_or(l.want_manual) AS want_manual,
      max(l.outcome) AS outcome,
      max(l.winning_bidder) AS winning_bidder,
      max(l.price) AS lot_price,
      max(l.source_url) AS source_url,
      max(left(l.listing_title, 55)) AS title,
      max(l.year) AS year
    FROM public.auction_comments c
    JOIN lots l ON l.event_id = c.auction_event_id
    WHERE c.comment_type IN ('bid', 'bat-bid')
      AND c.bid_amount > 0
      AND c.author_username IS NOT NULL
      AND trim(c.author_username) <> ''
      AND lower(c.author_username) NOT IN ('anonymous', 'unknown')
      AND lower(c.author_username) NOT LIKE '%(the seller)%'
      AND (l.seller IS NULL OR lower(c.author_username) IS DISTINCT FROM l.seller)
    GROUP BY lower(c.author_username), c.auction_event_id
  ),
  sl AS (
    SELECT
      u.*,
      (u.winning_bidder IS NOT NULL AND lower(u.winning_bidder) = u.uname) AS won,
      (u.outcome = 'sold' AND NOT (u.winning_bidder IS NOT NULL AND lower(u.winning_bidder) = u.uname)) AS lost_sold,
      (u.outcome IN ('reserve_not_met', 'bid_to', 'no_sale')
        AND NOT (u.winning_bidder IS NOT NULL AND lower(u.winning_bidder) = u.uname)) AS lost_unsold,
      (
        (u.want_ta_family AND u.on_ta_family)
        OR (u.want_455 AND u.on_455)
        OR (u.want_style AND u.on_style_clone)
        OR ((NOT u.want_ta_family) AND u.on_ta_family)
      ) AS close_comp,
      (u.max_bid >= 10000) AS serious
    FROM user_lot u
  ),
  prof AS (
    SELECT
      s.uname,
      max(s.username) AS username,
      count(*)::integer AS lots_bid,
      max(s.max_bid) AS max_bid,
      max(s.last_bid_at) AS latest_activity,
      count(*) FILTER (WHERE s.won)::integer AS wins,
      count(*) FILTER (WHERE (s.lost_sold OR s.lost_unsold) AND NOT s.on_subject)::integer AS losses,
      count(*) FILTER (
        WHERE (s.lost_sold OR s.lost_unsold) AND s.in_band AND s.close_comp AND NOT s.on_subject AND s.serious
      )::integer AS serious_lost_close,
      count(*) FILTER (
        WHERE (s.lost_sold OR s.lost_unsold) AND s.on_same_year AND s.on_455 AND NOT s.on_subject AND s.serious
      )::integer AS lost_same_year_455,
      count(*) FILTER (
        WHERE (s.lost_sold OR s.lost_unsold) AND s.on_same_year AND s.on_455 AND s.on_manual AND NOT s.on_subject AND s.serious
      )::integer AS lost_same_year_455_manual,
      count(*) FILTER (WHERE s.on_style_clone AND NOT s.on_subject)::integer AS style_clone_lots,
      bool_or(s.on_subject) AS already_on_subject,
      max(s.max_bid) FILTER (WHERE s.on_subject) AS subject_max_bid,
      max(s.last_bid_at) FILTER (WHERE s.won AND NOT s.on_subject) AS last_win_at,
      bool_or(s.won AND NOT s.on_subject AND s.last_bid_at >= (now() - interval '90 days')) AS recent_winner,
      array_remove(array_agg(
        CASE
          WHEN (s.lost_sold OR s.lost_unsold) AND s.close_comp AND NOT s.on_subject AND s.serious
            THEN s.evidence_comment_id
          ELSE NULL
        END
        ORDER BY s.last_bid_at DESC
      ), NULL) AS evidence_comment_ids,
      string_agg(
        CASE
          WHEN (s.lost_sold OR s.lost_unsold) AND s.close_comp AND NOT s.on_subject AND s.serious
            THEN s.year::text || ' ' || s.title || ' lost $' || trim(to_char(s.max_bid, 'FM999999'))
                 || ' cid=' || s.evidence_comment_id::text
          ELSE NULL
        END,
        ' || ' ORDER BY s.last_bid_at DESC
      ) AS evidence
    FROM sl s
    GROUP BY s.uname
  ),
  scored AS (
    SELECT
      p.*,
      (p.last_win_at IS NULL OR p.latest_activity > p.last_win_at) AS still_in_market,
      (
        least(p.serious_lost_close, 8) * 40
        + p.lost_same_year_455 * 25
        + p.lost_same_year_455_manual * 20
        + CASE WHEN p.style_clone_lots > 0 THEN 15 ELSE 0 END
        + CASE
            WHEN p.latest_activity >= (now() - interval '30 days') THEN 30
            WHEN p.latest_activity >= (now() - interval '90 days') THEN 20
            WHEN p.latest_activity >= (now() - interval '180 days') THEN 10
            ELSE 0
          END
        + CASE WHEN p.last_win_at IS NULL OR p.latest_activity > p.last_win_at THEN 20 ELSE 0 END
        + CASE WHEN p.already_on_subject AND coalesce(p.subject_max_bid, 0) >= 10000 THEN 15 ELSE 0 END
        - CASE WHEN p.recent_winner THEN 35 ELSE 0 END
        - CASE
            WHEN p.max_bid < 5000 THEN 50
            WHEN p.max_bid < 10000 THEN 20
            ELSE 0
          END
      )::integer AS score,
      concat_ws(
        '; ',
        CASE
          WHEN p.serious_lost_close > 0
            THEN 'Lost ' || p.serious_lost_close::text || ' serious bid'
                 || CASE WHEN p.serious_lost_close = 1 THEN '' ELSE 's' END
                 || ' on close comps in the vehicle''s price band'
        END,
        CASE
          WHEN p.lost_same_year_455 > 0
            THEN 'Lost a serious bid on a same-year 455 car'
                 || CASE WHEN p.lost_same_year_455_manual > 0 THEN ' with a manual gearbox' ELSE '' END
        END,
        CASE WHEN p.style_clone_lots > 0 THEN 'Has bid on a Trans Am-style, clone, or tribute lot' END,
        CASE
          WHEN p.last_win_at IS NULL OR p.latest_activity > p.last_win_at THEN 'Still in market after a loss'
        END,
        CASE
          WHEN p.recent_winner THEN 'Won a similar car in the last 90 days — scored lower'
        END,
        CASE
          WHEN p.already_on_subject AND p.subject_max_bid IS NOT NULL
            THEN 'Already bidding on this listing ($' || trim(to_char(p.subject_max_bid, 'FM999999')) || ')'
        END
      ) AS reasons
    FROM prof p
    WHERE p.serious_lost_close > 0
       OR (p.already_on_subject AND coalesce(p.subject_max_bid, 0) >= 10000)
  )
  SELECT
    'in_market_buyers_v1'::text,
    (row_number() OVER (ORDER BY s.score DESC, s.latest_activity DESC NULLS LAST, s.username))::integer,
    s.username,
    s.score,
    s.lots_bid,
    s.max_bid,
    s.wins,
    s.losses,
    s.serious_lost_close,
    s.already_on_subject,
    s.subject_max_bid,
    s.still_in_market,
    s.recent_winner,
    s.latest_activity,
    s.reasons,
    s.evidence,
    s.evidence_comment_ids[1:8],
    'bat'::text
  FROM scored s
  ORDER BY s.score DESC, s.latest_activity DESC NULLS LAST, s.username
  LIMIT v_lim;
END;
$function$;

INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter)
VALUES (47, 'auction_comments', 'id', 'vehicle', 'vehicle_id', 'profile-backfill',
        'rows of private cars, or of deleted cars with no keeper: none readable outside their insiders; merged public cars stay readable, as on vehicles (20261224090000)',
        'NOT EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = x.vehicle_id AND m.is_public AND m.merged_into_vehicle_id IS NOT NULL)')
ON CONFLICT (relation, subject_kind, subject_column, reader) DO UPDATE SET active = true;

-- last, so the lock on auction_comments is held only until the commit that follows
ALTER POLICY "Public read auction comments" ON public.auction_comments
  USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = auction_comments.vehicle_id));

COMMIT;
