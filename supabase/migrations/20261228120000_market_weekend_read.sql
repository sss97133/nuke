-- A dated comparison inside Market. Same public record and privileges as the
-- board. One call for both sides, including the zeroes and the lot witnesses.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '10s';

CREATE FUNCTION public.market_weekend_read(p_sunday date, p_source text, p_view text DEFAULT 'bids')
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
SET statement_timeout = '8s'
AS $read$
DECLARE
  zone_name constant text := 'America/Los_Angeles';
  cutoff timestamptz;
  result jsonb;
BEGIN
  IF p_source IS NULL OR p_source !~ '^[a-z0-9][a-z0-9_-]{0,62}$'
     OR p_view IS NULL OR p_view NOT IN ('board','bids','sales') OR p_sunday IS NULL
     OR NOT isfinite(p_sunday) OR p_sunday < date '2000-01-01'
     OR p_sunday > (now() AT TIME ZONE zone_name)::date OR extract(isodow FROM p_sunday) <> 7 THEN
    RETURN NULL;
  END IF;
  cutoff := (p_sunday + time '10:15') AT TIME ZONE zone_name;
  IF cutoff > now() THEN RETURN NULL; END IF;

  -- Each cutoff is a wall clock in Pacific time. Each bidding interval is
  -- exactly 48 elapsed hours, including the weeks when the clocks change.
  WITH anchors AS MATERIALIZED (
    SELECT k, d, (d + time '10:15') AT TIME ZONE zone_name AS t
    FROM (VALUES ('current',p_sunday), ('prior',p_sunday-7), ('earlier',p_sunday-14),
                 ('year',(p_sunday - interval '1 year')::date)) w(k,d)
  ), boards AS MATERIALIZED (
    -- Board names and auction source keys have different spellings. A
    -- missing or ambiguous match is a gap, never a zero or an added house.
    SELECT a.k, a.d, a.t, CASE WHEN count(s.house)=1 THEN max(s.lots) END AS lots
    FROM anchors a LEFT JOIN public.live_board_snapshots s
      ON s.taken_at=a.t AND (public.platform_key_norm(s.house)=public.platform_key_norm(p_source)
          OR public.market_venue_label(s.house)=public.market_venue_label(p_source))
    WHERE a.k <> 'year'
    GROUP BY a.k,a.d,a.t
  ), periods AS MATERIALIZED (
    SELECT k, d, t,
           CASE WHEN p_view='bids' THEN d+1 ELSE d-7 END AS first_day,
           CASE WHEN p_view='bids' THEN d+4 ELSE d-1 END AS last_day
    -- The small board-only read can paint the opening while the lot evidence loads.
    -- No auction rows are visited for that request.
    FROM anchors WHERE (p_view IN ('bids','sales') AND k IN ('current','prior')) OR (p_view='sales' AND k='year')
  ), eligible AS MATERIALIZED (
    SELECT p.k, p.t, a.id, a.vehicle_id, a.auction_end_date AS ends,
           a.source_url,
           v.year, nullif(btrim(coalesce(m.display_name,v.make)),'') AS make, v.model,
           -- A profile can have changed hands or been relisted on another site.
           CASE WHEN rtrim(v.listing_url,'/')=rtrim(a.source_url,'/')
                     AND v.primary_image_url ~ '^https://[a-zA-Z0-9.-]+/'
                     AND ('.'||lower(split_part(v.primary_image_url,'/',3))) LIKE
                         '%.'||regexp_replace(lower(split_part(a.source_url,'/',3)),'^www[.]','')
                THEN v.primary_image_url END AS image,
           a.outcome, a.winning_bid, a.currency_code
    FROM periods p
    -- Keep the range indexable for each period under RLS. A join across
    -- the year between the two sales windows scans unrelated auction rows.
    CROSS JOIN LATERAL (
      SELECT e.id, e.vehicle_id, e.auction_end_date, e.source_url, e.outcome, e.winning_bid, e.currency_code
      FROM public.auction_events_canonical e
      WHERE e.source=p_source AND e.duplicate_of IS NULL
        AND e.auction_end_date >= p.first_day::timestamp AT TIME ZONE zone_name
        AND e.auction_end_date < (p.last_day+1)::timestamp AT TIME ZONE zone_name
        AND e.source_url ~ '^https://[a-zA-Z0-9.-]+/[a-zA-Z0-9_./%~-]+$'
        AND e.outcome IN ('sold','reserve_not_met','bid_to','no_sale','live','pending')
        AND (p_view='sales' OR e.created_at <= p.t - interval '48 hours')
      OFFSET 0
    ) a
    JOIN public.vehicles v ON v.id=a.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL
      AND v.listing_kind='vehicle' AND v.year IS NOT NULL
    LEFT JOIN LATERAL (SELECT cm.display_name FROM public.canonical_makes cm
                       WHERE cm.id=v.canonical_make_id OFFSET 0) m ON true
  ), observations AS MATERIALIZED (
    SELECT l.*, b.ticks, b.parties, b.has_log, b.unidentified, b.late, b.before_at, b.after_at,
           CASE WHEN p_view='sales' THEN
             CASE WHEN l.outcome='sold' THEN 'sold'
                  -- Fallback bid_to / no_sale do not witness a missed reserve.
                  WHEN l.outcome='reserve_not_met' THEN 'unsold'
                  ELSE 'unknown' END
           END AS result_kind,
           -- Use only an explicitly denominated winning bid. Some recent
           -- imports carry the unit solely on the lot's closing post.
           CASE WHEN p_view='sales' AND l.outcome='sold' AND l.winning_bid > 0 AND l.winning_bid < 'Infinity'::numeric
                AND (l.currency_code='USD' OR (l.currency_code IS NULL AND terminal.usd=l.winning_bid))
                THEN l.winning_bid END AS usd
    FROM eligible l
    -- The event key supplies the index probe. Keep vehicle agreement as
    -- a guard on those rows, not a second bitmap across the comment log.
    LEFT JOIN LATERAL (
      SELECT count(*)>0 AS has_log,
             array_agg(extract(epoch FROM q.posted_at)::bigint ORDER BY q.posted_at,q.post)
                   FILTER (WHERE q.inside) AS ticks,
             array_agg(DISTINCT q.account) FILTER (WHERE q.inside AND q.account IS NOT NULL) AS parties,
             count(*) FILTER (WHERE q.inside AND q.account IS NULL) AS unidentified,
             count(*) FILTER (WHERE q.inside AND q.created_at>l.t) AS late,
             max(q.posted_at) FILTER (WHERE q.posted_at<=l.t-interval '48 hours') AS before_at,
             min(q.posted_at) FILTER (WHERE q.posted_at>l.t) AS after_at
      FROM (
        -- The shared log has both native text keys and older numeric keys.
        -- Count only linked external identities, the same namespace for
        -- every bid. A missing link is unresolved, even with a publisher ID.
        SELECT DISTINCT ON (post) coalesce(nullif(c.source_comment_id,''),c.bat_comment_id::text) AS post,
               c.external_identity_id AS account,
               c.posted_at,c.created_at,
               c.posted_at>l.t-interval '48 hours' AND c.posted_at<=l.t AS inside
        FROM public.auction_comments c
        WHERE p_view='bids' AND c.auction_event_id=l.id AND c.vehicle_id IS NOT DISTINCT FROM l.vehicle_id
          AND c.platform=p_source AND c.comment_type='bid' AND c.bid_amount>0
          AND coalesce(nullif(c.source_comment_id,''),c.bat_comment_id::text) IS NOT NULL
          AND c.posted_at > l.t-interval '17 days' AND c.posted_at<=least(l.t+interval '24 hours',l.ends,now())
        ORDER BY post,c.created_at,c.id
      ) q
    ) b ON true
    LEFT JOIN LATERAL (
      SELECT CASE WHEN count(*)=1 THEN
        max(replace(substring(c.comment_text FROM '^Sold on [0-9/]+ for USD [$]([0-9,]+[.][0-9]{2})(?: |$)'),',','')::numeric)
      END AS usd
      FROM public.auction_comments c
      WHERE p_view='sales' AND l.outcome='sold' AND l.currency_code IS NULL
        AND c.auction_event_id=l.id AND c.vehicle_id IS NOT DISTINCT FROM l.vehicle_id
        AND c.platform=p_source AND c.comment_type='sold'
        AND coalesce(nullif(c.source_comment_id,''),c.bat_comment_id::text) IS NOT NULL
        AND c.posted_at BETWEEN l.ends-interval '12 seconds' AND l.ends+interval '12 seconds'
    ) terminal ON true
  ), scope AS MATERIALIZED (
    SELECT o.*, coalesce(cardinality(ticks),0) AS bids,
           coalesce(cardinality(parties),0) AS people
    FROM observations o
  ), accounts AS (
    -- Distinct across cars. No identifier or bidder history leaves the reader.
    SELECT s.k,s.make, count(DISTINCT person) AS people
    FROM scope s CROSS JOIN LATERAL unnest(s.parties) people(person)
    GROUP BY GROUPING SETS ((s.k), (s.k,s.make))
    HAVING grouping(s.make)=1 OR s.make IS NOT NULL
  ), measures AS (
    SELECT s.k, s.make, count(*) AS lots,
           count(*) FILTER (WHERE s.has_log) AS logged,
           sum(s.bids) AS bids, count(*) FILTER (WHERE s.bids>0) AS active,
           (array_agg(s.bids ORDER BY s.bids DESC))[1:2] AS leaders,
           round(avg(s.bids),6) AS per_lot, sum(s.late) AS late, sum(s.unidentified) AS unidentified,
           count(*) FILTER (WHERE s.result_kind='sold') AS sold,
           count(*) FILTER (WHERE s.result_kind='unsold') AS unsold,
           count(s.usd) AS priced, sum(s.usd) AS volume
    FROM scope s
    GROUP BY GROUPING SETS ((s.k), (s.k,s.make))
    HAVING grouping(s.make)=1 OR s.make IS NOT NULL
  ), rates AS MATERIALIZED (
    SELECT m.*, coalesce(a.people,0) AS people, max(m.bids) OVER (PARTITION BY m.k)>0 AS has_posts,
           100.0*m.active/m.lots AS reach,
           100.0*m.sold/nullif(m.sold + m.unsold,0) AS clearance
    FROM measures m LEFT JOIN accounts a ON m.k=a.k AND m.make IS NOT DISTINCT FROM a.make
  ), totals AS (
    -- Compare like groups to the selected week. Each reference row carries
    -- its own change. Rate movements are points, other movements percentages.
    -- A missing observation or a zero base cannot supply relative change.
    SELECT m.k, m.make, m.lots,
           CASE WHEN p_view='bids' THEN jsonb_build_object(
             'bids',m.bids, 'logged',m.logged, 'active',m.active, 'perLot',m.per_lot, 'late',m.late,
             'people',m.people, 'unidentified',m.unidentified,
             'activeShare',round(m.reach,5), 'quiet',m.logged-m.active, 'missing',m.lots-m.logged,
             'pairBids',m.leaders[1]+m.leaders[2])
           ELSE jsonb_build_object(
             'sold',m.sold, 'unsold',m.unsold, 'priced',m.priced, 'volume',m.volume,
             'known',m.sold+m.unsold, 'unknown',m.lots-m.sold-m.unsold,
             'sellThrough',round(m.clearance,5)) END AS metrics,
           CASE WHEN n.k IS NOT NULL THEN
             jsonb_build_object('lots',round(100.0*(n.lots-m.lots)/m.lots,5)) ||
             CASE WHEN p_view='sales' THEN jsonb_build_object(
                  'sold',round(100.0*(n.sold-m.sold)/nullif(m.sold,0),5),
                  'volume',round(100.0*(n.volume-m.volume)/nullif(m.volume,0),5),
                  'sellThrough',round(n.clearance-m.clearance,5))
             WHEN m.has_posts AND n.has_posts AND m.logged>0 AND n.logged>0 THEN jsonb_build_object(
                  'bids',round(100.0*(n.bids-m.bids)/nullif(m.bids,0),5),
                  'people',CASE WHEN m.unidentified+n.unidentified=0 THEN
                    round(100.0*(n.people-m.people)/nullif(m.people,0),5) END,
                  'activeShare',round(n.reach-m.reach,5),
                  'perLot',round(100.0*(n.bids*m.lots-n.lots*m.bids)/nullif(n.lots*m.bids,0),5))
             ELSE '{}'::jsonb END
           END AS changes
    FROM rates m LEFT JOIN rates n ON m.k<>'current' AND n.k='current' AND n.make IS NOT DISTINCT FROM m.make
  )
  SELECT jsonb_build_object(
    'asOf',extract(epoch FROM now())::bigint,'sunday',p_sunday,'view',p_view,'source',p_source,
    'board',(SELECT jsonb_agg(jsonb_build_object('day',b.d,'lots',b.lots,
                   'change',CASE WHEN b.k='current' THEN round(100.0*(b.lots-e.lots)/nullif(e.lots,0),5) END)
                   ORDER BY b.d) FROM boards b CROSS JOIN boards e WHERE e.k='earlier'),
    'periods',coalesce((SELECT jsonb_agg(jsonb_build_object('key',k,'first',first_day,'last',last_day,
                                'cut',extract(epoch FROM t)::bigint) ORDER BY d) FROM periods),'[]'::jsonb),
    'totals',coalesce((SELECT jsonb_agg(jsonb_build_object('key',k,'make',make,'lots',lots,'changes',changes)||metrics
                       ORDER BY k,make NULLS FIRST) FROM totals),'[]'::jsonb),
    'lots',coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'key',s.k,'event',s.id,'vehicle',s.vehicle_id,'url',s.source_url,'year',s.year,
      'make',s.make,'model',s.model,'image',s.image,'ends',extract(epoch FROM s.ends)::bigint
    ) || CASE WHEN p_view='bids' THEN jsonb_build_object(
      'ticks',coalesce(to_jsonb(s.ticks),'[]'::jsonb),'logged',s.has_log,'people',s.people,'late',s.late,
      'before',extract(epoch FROM s.before_at)::bigint,'after',extract(epoch FROM s.after_at)::bigint)
      ELSE jsonb_build_object('outcome',s.result_kind,'usd',s.usd) END)
      ORDER BY s.bids DESC, s.usd DESC NULLS LAST, s.ends, s.id) FROM scope s),'[]'::jsonb)
  ) INTO result;
  RETURN result;
END
$read$;
REVOKE ALL ON FUNCTION public.market_weekend_read(date,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_weekend_read(date,text,text) TO anon,authenticated,service_role;
COMMENT ON FUNCTION public.market_weekend_read(date,text,text) IS
  'Market comparison by auction source. Board snapshots, 48h bid posts on following Mon–Thu vehicle lots, or the preceding seven days of recorded outcomes. Pacific Sunday. Current public eligibility, caller RLS.';
COMMIT;
