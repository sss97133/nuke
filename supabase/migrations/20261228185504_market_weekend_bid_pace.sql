-- Plot the same 48 elapsed hours for both groups. Extend the existing
-- caller-scoped answer. No extra reads of bids or underlying source pages.
-- A weekend reconstructed entirely after the cutoff can show raw receipts
-- but cannot establish a change in bidding pace.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '10s';

CREATE OR REPLACE FUNCTION public.market_weekend_read(p_sunday date, p_source text, p_view text DEFAULT 'bids')
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
SET statement_timeout = '8s'
SET plan_cache_mode = force_custom_plan
AS $read$
DECLARE
  zone_name constant text := 'America/Los_Angeles';
  cutoff timestamptz;
  result jsonb;
  ref_side text;
BEGIN
  IF p_source IS NULL OR p_source !~ '^[a-z0-9][a-z0-9_-]{0,62}$'
     OR p_view IS NULL OR p_view NOT IN ('board','bids','sales','sales_prior','sales_year') OR p_sunday IS NULL
     OR NOT isfinite(p_sunday) OR p_sunday < date '2000-01-01'
     OR p_sunday > (now() AT TIME ZONE zone_name)::date OR extract(isodow FROM p_sunday) <> 7 THEN
    RETURN NULL;
  END IF;
  cutoff := (p_sunday + time '10:15') AT TIME ZONE zone_name;
  IF cutoff > now() THEN RETURN NULL; END IF;

  IF p_view IN ('sales_prior','sales_year') THEN
    ref_side := split_part(p_view,'_',2);
    p_view := 'sales';
  END IF;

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
    FROM anchors
    WHERE (p_view='bids' AND k IN ('current','prior'))
       OR (p_view='sales' AND (k='current' OR (k IN ('prior','year') AND (ref_side IS NULL OR k=ref_side))))
  ), date_range AS MATERIALIZED (
    -- Separate indexed ranges for the selected week and its references.
    -- A single span would also read the year of unrelated auctions in between.
    -- Filter the source on the matching dates. An index scan of every auction
    -- for a large source would be more work than these three short ranges.
    -- An old import can carry a calendar date encoded at midnight UTC.
    -- The low bound admits both conventions. Only the exact day below
    -- decides membership. No timestamp is invented for date-only rows.
    SELECT e.id, e.vehicle_id, e.auction_end_date, e.source_url, e.created_at, e.outcome, e.winning_bid, e.currency_code,
           coalesce(nullif(e.canonical_listing_url,''),public.canonical_listing_url(e.source_url)) AS listing_key,
           CASE WHEN (e.auction_end_date AT TIME ZONE 'UTC')::time = time '00:00'
                THEN (e.auction_end_date AT TIME ZONE 'UTC')::date END AS midnight_day
    FROM public.auction_events_canonical e
    WHERE e.source IS NOT DISTINCT FROM p_source AND e.duplicate_of IS NULL
      AND ((e.auction_end_date >= (SELECT first_day::timestamp AT TIME ZONE 'UTC' FROM periods WHERE k='current')
         AND e.auction_end_date < (SELECT (last_day+1)::timestamp AT TIME ZONE zone_name FROM periods WHERE k='current'))
      OR (e.auction_end_date >= (SELECT first_day::timestamp AT TIME ZONE 'UTC' FROM periods WHERE k='prior')
         AND e.auction_end_date < (SELECT (last_day+1)::timestamp AT TIME ZONE zone_name FROM periods WHERE k='prior'))
      OR (e.auction_end_date >= (SELECT first_day::timestamp AT TIME ZONE 'UTC' FROM periods WHERE k='year')
         AND e.auction_end_date < (SELECT (last_day+1)::timestamp AT TIME ZONE zone_name FROM periods WHERE k='year')))
      AND e.source_url ~ '^https://[a-zA-Z0-9.-]+/[a-zA-Z0-9_./%~-]+$'
      AND e.outcome IN ('sold','reserve_not_met','bid_to','no_sale','live','pending')
      AND (e.lot_category IS NULL OR e.lot_category NOT IN ('parts','wheels','automobilia'))
  ), midnights AS MATERIALIZED (
    SELECT d.id,d.vehicle_id,d.source_url,d.auction_end_date,d.midnight_day,d.outcome,d.currency_code,
           EXISTS(SELECT 1 FROM periods p WHERE d.midnight_day IN (p.first_day,p.last_day+1)) AS boundary
    FROM date_range d WHERE d.midnight_day IS NOT NULL
  ), source_times AS MATERIALIZED (
    SELECT t.vehicle_id, rtrim(t.metadata->>'source_url','/') AS url, t.metadata->>'occurred_at' AS stamp
    FROM public.timeline_events t
    WHERE t.vehicle_id=ANY(ARRAY(SELECT vehicle_id FROM midnights))
      AND t.source=p_source AND t.source_type='system' AND t.user_id IS NULL
      AND t.event_type IN ('auction_sold','auction_reserve_not_met','auction_ended')
      AND t.event_date=ANY(ARRAY(SELECT DISTINCT midnight_day FROM midnights))
      AND t.metadata->>'occurred_at_source' IN ('data-ends','auction_record','result_stamp','countdown')
  ), source_sales AS MATERIALIZED (
    -- Inspect a second source when precision can change either the week
    -- or the currency evidence. A native post is not a general clock.
    SELECT c.auction_event_id,c.vehicle_id,c.posted_at,c.comment_text
    FROM public.auction_comments c
    WHERE (c.auction_event_id=ANY(ARRAY(SELECT id FROM midnights WHERE outcome='sold' AND boundary))
        OR c.auction_event_id=ANY(ARRAY(SELECT id FROM midnights WHERE outcome='sold' AND currency_code IS NULL)))
      AND c.platform=p_source AND c.comment_type='sold'
      AND coalesce(nullif(c.source_comment_id,''),c.bat_comment_id::text) IS NOT NULL
  ), precise AS MATERIALIZED (
    -- A countdown or result instant can actually be 00:00Z. Only accept
    -- an exact source time on this vehicle AND this listing. The system
    -- writer records UTC instants in ISO form. Never cast free-form JSON.
    SELECT a.id
    FROM source_times t JOIN midnights a ON t.vehicle_id=a.vehicle_id AND t.url=rtrim(a.source_url,'/')
    WHERE t.stamp ~ ('^'||to_char(a.midnight_day,'YYYY-MM-DD')||'T00:00:00([.]0+)?(Z|[+]00:00)$')
    UNION
    -- A native sale record must also name the preceding Pacific day.
    -- A post with only the imported date cannot promote that date to a time.
    SELECT a.id
    FROM source_sales c JOIN midnights a ON c.auction_event_id=a.id AND c.vehicle_id=a.vehicle_id
    WHERE c.posted_at BETWEEN a.auction_end_date-interval '12 seconds' AND a.auction_end_date+interval '12 seconds'
      AND c.comment_text ~ ('^Sold on 0?'||to_char(a.midnight_day-1,'FMMM')||'/0?'||to_char(a.midnight_day-1,'FMDD')
             ||'/('||to_char(a.midnight_day-1,'YY')||'|'||to_char(a.midnight_day-1,'YYYY')||') for ')
  ), scheduled AS MATERIALIZED (
    SELECT d.*, CASE WHEN p.id IS NULL THEN d.midnight_day END AS recorded_day
    FROM date_range d LEFT JOIN precise p ON p.id=d.id
  ), candidates AS MATERIALIZED (
    SELECT p.k, p.t, a.id, a.vehicle_id, a.auction_end_date AS ends,
           a.source_url, a.listing_key, a.recorded_day,
           count(*) OVER (PARTITION BY p.k,a.listing_key) AS claims,
           v.year, nullif(btrim(coalesce(m.display_name,v.make)),'') AS make,
           v.model AS profile_model, v.normalized_model,
           CASE WHEN rtrim(v.listing_url,'/')=rtrim(a.source_url,'/')
                THEN nullif(btrim(split_part(v.listing_title,' — ',1)),'') END AS caption,
           -- A profile can have changed hands or been relisted on another site.
           CASE WHEN rtrim(v.listing_url,'/')=rtrim(a.source_url,'/')
                     AND v.primary_image_url ~ '^https://[a-zA-Z0-9.-]+/'
                     AND ('.'||lower(split_part(v.primary_image_url,'/',3))) LIKE
                         '%.'||regexp_replace(lower(split_part(a.source_url,'/',3)),'^www[.]','')
                THEN v.primary_image_url END AS image,
           a.outcome, a.winning_bid, a.currency_code
    FROM periods p
    JOIN scheduled a ON coalesce(a.recorded_day,(a.auction_end_date AT TIME ZONE zone_name)::date)
                           BETWEEN p.first_day AND p.last_day
      AND (p_view='sales' OR a.created_at <= p.t - interval '48 hours')
    -- Auction visibility has already consulted the vehicle's primary key.
    -- Read that same row and apply the additional scope before admission.
    JOIN LATERAL (
      SELECT v0.id, v0.year, v0.make, v0.model, v0.normalized_model, v0.listing_title, v0.listing_url, v0.primary_image_url,
             v0.canonical_make_id, v0.is_public, v0.deleted_at, v0.listing_kind
      FROM public.vehicles v0 WHERE v0.id=a.vehicle_id OFFSET 0
    ) v ON v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind='vehicle' AND v.year IS NOT NULL
    LEFT JOIN LATERAL (SELECT cm.display_name FROM public.canonical_makes cm
                       WHERE cm.id=v.canonical_make_id OFFSET 0) m ON true
  ), eligible AS MATERIALIZED (
    -- An ambiguous link is held out of its week. One car at two different
    -- URLs is two independent episodes. Never join separate logs by name.
    SELECT a.k, a.t, a.id, a.vehicle_id, a.ends, a.source_url, a.recorded_day, a.year, a.make,
           -- Prefer the recorded model. Use an existing normalized model
           -- only when the full year, make and model match this auction's
           -- own title, modulo punctuation, spacing and case.
           CASE WHEN a.caption IS NOT NULL AND nullif(btrim(a.normalized_model),'') IS NOT NULL
                  AND a.normalized_model IS DISTINCT FROM a.profile_model
                  AND (nullif(btrim(a.profile_model),'') IS NULL OR strpos(lower(a.caption),lower(a.profile_model))=0)
                  AND regexp_replace(lower(a.caption),'[^[:alnum:]]','','g') =
                      regexp_replace(lower(a.year::text||a.make||a.normalized_model),'[^[:alnum:]]','','g')
                THEN a.normalized_model ELSE a.profile_model END AS model,
           a.image, a.outcome, a.winning_bid, a.currency_code
    FROM candidates a
    WHERE a.claims=1 AND a.listing_key IS NOT NULL
      -- A public profile with a model year is not, on its own, evidence
      -- of a whole vehicle. Use the same lot-class reader as comparisons.
      -- Hold explicit stand-alone items and tickets outside this measure.
      -- An included accessory must not disqualify an actual vehicle.
      AND (a.caption IS NULL OR a.caption ~* '(\m(with|including)\M|w/)' OR (
          coalesce(public.lot_class_from_title(a.caption)::text,'') NOT IN ('memorabilia','wheels','engine','part')
          AND a.caption !~* '\m(engine covers?|signs)$|\mvip (weekend )?experience\M'
      ))
  ), requested AS MATERIALIZED (
    SELECT l.k,l.id FROM eligible l WHERE p_view='bids'
      -- A date-only event cannot validate a post by a 12-second window.
      OR (p_view='sales' AND l.outcome='sold' AND l.currency_code IS NULL AND l.recorded_day IS NULL)
  ), receipt AS MATERIALIZED (
    -- Read only the union of the exact eligible event keys. A single bitmap
    -- scan can fetch each heap page once, in physical order, and prefetch
    -- pages. Per-lot probes repeated and serialized the same cold reads.
    SELECT c.auction_event_id AS event, c.vehicle_id, c.id, c.posted_at, c.created_at,
           coalesce(nullif(c.source_comment_id,''),c.bat_comment_id::text) AS post,
           c.external_identity_id AS account,
           CASE WHEN p_view='sales' THEN c.comment_text END AS closing
    FROM public.auction_comments c
    WHERE (c.auction_event_id=ANY(ARRAY(SELECT id FROM requested WHERE k='current'))
        OR c.auction_event_id=ANY(ARRAY(SELECT id FROM requested WHERE k<>'current')))
      AND c.platform=p_source
      AND ((p_view='bids' AND c.comment_type='bid' AND c.bid_amount>0)
           OR (p_view='sales' AND c.comment_type='sold'))
      AND coalesce(nullif(c.source_comment_id,''),c.bat_comment_id::text) IS NOT NULL
  ), bid_posts AS (
    -- Only a linked external identity contributes to account counts.
    SELECT DISTINCT ON (l.id,c.post) l.id, c.post, c.account, c.posted_at, c.created_at, l.t, l.k, l.make,
           c.posted_at>l.t-interval '48 hours' AND c.posted_at<=l.t AS inside
    FROM receipt c JOIN eligible l ON l.id=c.event AND l.vehicle_id=c.vehicle_id
    WHERE p_view='bids' AND c.posted_at > l.t-interval '17 days'
      AND c.posted_at<=least(l.t+interval '24 hours',l.ends,now())
    ORDER BY l.id,c.post,c.created_at,c.id
  ), events AS MATERIALIZED (
    -- Calculate the log totals once even if the date range planner
    -- expects only a single eligible auction.
    SELECT q.id,
           array_agg(extract(epoch FROM q.posted_at)::bigint ORDER BY q.posted_at,q.post)
               FILTER (WHERE q.inside) AS ticks,
           array_agg(DISTINCT q.account) FILTER (WHERE q.inside AND q.account IS NOT NULL) AS parties,
           count(*) FILTER (WHERE q.inside AND q.account IS NULL) AS unidentified,
           count(*) FILTER (WHERE q.inside AND q.created_at>q.t) AS late,
           max(q.posted_at) FILTER (WHERE q.posted_at<=q.t-interval '48 hours') AS before_at,
           min(q.posted_at) FILTER (WHERE q.posted_at>q.t) AS after_at
    FROM bid_posts q GROUP BY q.id
  ), terminal AS MATERIALIZED (
    SELECT l.id, CASE WHEN count(*)=1 THEN
        max(replace(substring(c.closing FROM '^Sold on [0-9/]+ for USD [$]([0-9,]+[.][0-9]{2})(?: |$)'),',','')::numeric)
      END AS usd
    FROM receipt c JOIN eligible l ON l.id=c.event AND l.vehicle_id=c.vehicle_id
    WHERE p_view='sales' AND l.outcome='sold' AND l.currency_code IS NULL
      AND c.posted_at BETWEEN l.ends-interval '12 seconds' AND l.ends+interval '12 seconds'
    GROUP BY l.id
  ), observations AS MATERIALIZED (
    SELECT l.*, b.ticks, b.parties, (b.id IS NOT NULL) AS has_log,
           coalesce(b.unidentified,0) AS unidentified, coalesce(b.late,0) AS late, b.before_at, b.after_at,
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
    LEFT JOIN events b ON b.id=l.id
    LEFT JOIN terminal ON terminal.id=l.id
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
    SELECT m.*, coalesce(a.people,0) AS people,
           CASE WHEN p_view='bids' THEN
             CASE WHEN m.logged=0 OR max(m.bids) OVER (PARTITION BY m.k)=0 THEN 'missing'
                  WHEN (m.bids>0 AND m.bids=m.late)
                    OR max(m.bids-m.late) OVER (PARTITION BY m.k)=0 THEN 'after_cutoff'
                  ELSE 'recorded' END
           END AS capture,
           100.0*m.active/m.lots AS reach,
           100.0*m.sold/nullif(m.sold + m.unsold,0) AS clearance
    FROM measures m LEFT JOIN accounts a ON m.k=a.k AND m.make IS NOT DISTINCT FROM a.make
  ), hourly AS MATERIALIZED (
    -- Group the same deduplicated posts used by the lot drill. (start, end]
    -- assigns an exact hourly boundary to the hour that just finished.
    SELECT q.k,q.make,ceil(extract(epoch FROM (q.posted_at-(q.t-interval '48 hours')))/3600)::int AS h,
           count(*) AS bids
    FROM bid_posts q
    WHERE p_view='bids' AND q.inside
    GROUP BY q.k,h,GROUPING SETS ((),(q.make))
    HAVING grouping(q.make)=1 OR q.make IS NOT NULL
  ), running AS (
    -- Hour zero anchors each line. Keep quiet vehicles in every denominator.
    SELECT r.k,r.make,r.lots,hour.h,
           sum(coalesce(b.bids,0)) OVER (PARTITION BY r.k,r.make ORDER BY hour.h) AS n
    FROM rates r CROSS JOIN generate_series(0,48) hour(h)
    LEFT JOIN hourly b ON b.k=r.k AND b.make IS NOT DISTINCT FROM r.make AND b.h=hour.h
    WHERE p_view='bids' AND r.capture='recorded'
  ), pace AS (
    SELECT k,make,jsonb_agg(jsonb_build_array(n,round(n/lots,6)) ORDER BY h) AS hours
    FROM running GROUP BY k,make
  ), totals AS (
    -- Compare like groups to the selected week. Each reference row carries
    -- its own change. Rate movements are points, other movements percentages.
    -- A missing observation or a zero base cannot supply relative change.
    SELECT m.k, m.make, m.lots,
           CASE WHEN p_view='bids' THEN jsonb_build_object(
             'capture',m.capture, 'hours',p.hours,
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
             WHEN m.capture='recorded' AND n.capture='recorded' THEN jsonb_build_object(
                  'bids',round(100.0*(n.bids-m.bids)/nullif(m.bids,0),5),
                  'people',CASE WHEN m.unidentified+n.unidentified=0 THEN
                    round(100.0*(n.people-m.people)/nullif(m.people,0),5) END,
                  'activeShare',round(n.reach-m.reach,5),
                  'perLot',round(100.0*(n.bids*m.lots-n.lots*m.bids)/nullif(n.lots*m.bids,0),5))
             ELSE '{}'::jsonb END
           END AS changes
    FROM rates m LEFT JOIN rates n ON m.k<>'current' AND n.k='current' AND n.make IS NOT DISTINCT FROM m.make
    LEFT JOIN pace p ON p.k=m.k AND p.make IS NOT DISTINCT FROM m.make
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
      'make',s.make,'model',s.model,'image',s.image,'ends',extract(epoch FROM s.ends)::bigint,
      'closeDay',s.recorded_day
    ) || CASE WHEN p_view='bids' THEN jsonb_build_object(
      'ticks',coalesce(to_jsonb(s.ticks),'[]'::jsonb),'logged',s.has_log,'people',s.people,'late',s.late,
      'before',extract(epoch FROM s.before_at)::bigint,'after',extract(epoch FROM s.after_at)::bigint)
      ELSE jsonb_build_object('outcome',s.result_kind,'usd',s.usd) END)
      ORDER BY s.bids DESC, s.usd DESC NULLS LAST, s.ends, s.id) FROM scope s),'[]'::jsonb)
  ) INTO result;
  RETURN result;
END
$read$;
-- CREATE OR REPLACE keeps the original signature and execution privileges.
COMMENT ON FUNCTION public.market_weekend_read(date,text,text) IS
  'Dated public auction comparisons under caller RLS. Pacific Sunday. Each recorded bid group includes 49 hourly [posts, posts per eligible vehicle] points from hour 0 to 48. Missing and entirely late groups have no pace. Close days retain calendar precision.';
COMMIT;
