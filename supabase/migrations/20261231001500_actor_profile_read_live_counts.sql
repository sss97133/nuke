-- actor_profile_read counts an auction name from the rows that are still being written.
--
--   Talking  counted auction_comments.author_external_identity_id. That key stopped: of the 200,000 comments of December
--            2026, 59 carry it and 199,448 carry external_identity_id, which holds every one the old key had (sample of
--            12,785: none only on the old key, none different). Bids are stored as comments too and are now left out.
--   Bidding  read the house's dated profiles; the largest house's are from 2026-02-09 and nothing reloads them. The
--            figures now come from external_auction_bids and the lots' winning bidder: over 60 sampled handles 442 auctions
--            instead of 267, none lower. PCarMarket's bids are stored only as comments (in a sample of 300 names 239 had
--            bid, on 431 auctions, every row naming its auction), so they are counted from there: those pages showed none.
--            The rank still compares the dated profiles with each other and carries their date.
--   Speed    the busiest handle (81,158 comments) ran into the 5 s limit, so its page failed. The comment count reads the
--            index alone; rows are opened only up to 2,000 comments, or 10,000 bids.
--
-- Selling and everything about organizations' vehicles are unchanged.
-- Contract: supabase/sql/test_actor_profile_read.sql. Undo: run 20261225071000's definition again.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
-- pg_get_functiondef qualifies a type name only when the search path does not reach it; the md5 depends on this path.
SET LOCAL search_path = "$user", public, extensions;

DO $guard$
DECLARE v_now regprocedure := to_regprocedure('public.actor_profile_read(text,uuid)');
BEGIN
  IF v_now IS NULL OR position('external_auction_bids' IN pg_get_functiondef(v_now)) > 0 THEN RETURN; END IF;
  IF md5(pg_get_functiondef(v_now)) <> '5fa931f8868a6fb8bbf1c21b33611e10' THEN
    RAISE EXCEPTION 'actor_profile_read changed since this file was written (md5 %)', md5(pg_get_functiondef(v_now));
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.actor_profile_read(p_kind text, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '5s'
AS $function$
DECLARE
  v_now timestamptz := now();
  subject jsonb;
  sections jsonb := '[]'::jsonb;
  items jsonb;
  ids uuid[];
  is_org boolean := p_kind = 'organization';
  venue boolean := false;
  v_house text; v_house_name text;  -- the house of the actor's handles (null when they span several), and what to call it
  o record; e record; s record; k record; r record;
  -- selling from listing pages
  l_total int := 0; l_sold int := 0; l_unsold int := 0; l_last timestamptz; l_vehicle_ids uuid[];
  -- talking
  t_comments bigint := 0; t_lots int := 0; t_answers int := 0; t_opened boolean := true;
  -- bidding: what the rows say now; and what the house's dated profiles say, which only the rank uses
  b_rows bigint := 0; b_entered bigint := 0; b_won_ids uuid[]; b_won int := 0; b_won_of bigint := 0; b_as_of timestamptz := now();
  p_entered bigint; p_wins bigint; b_snap timestamptz;
  -- organization vehicles
  c_links int := 0; c_total int := 0; c_year int := 0; c_make int := 0; c_sold int := 0; c_sold_amt int := 0;
  c_held int := 0; c_held_cost int := 0; c_both int := 0; top_decades jsonb; top_makes jsonb;
BEGIN
  IF p_kind = 'organization' THEN
    SELECT id, business_name, business_type, city, state, zip_code INTO o
      FROM public.organizations WHERE id = p_id AND is_public = true;
    IF NOT FOUND THEN RETURN NULL; END IF;
    venue := coalesce(o.business_type, '') IN ('auction_house', 'marketplace', 'platform');
    SELECT array_agg(DISTINCT ei.id) INTO ids
      FROM public.organization_external_profiles op
      JOIN public.auction_source_identity_platforms sp ON sp.source = op.platform
      JOIN public.external_identities ei ON ei.platform = sp.platform AND lower(ei.handle) = lower(op.username)
     WHERE op.organization_id = p_id;
    subject := jsonb_build_object('kind', 'organization', 'id', o.id, 'name', o.business_name, 'type', o.business_type,
      'place', nullif(concat_ws(', ', nullif(o.city, ''), nullif(o.state, '')), ''), 'zip', o.zip_code, 'venue', venue,
      'handles', coalesce(array_length(ids, 1), 0));
  ELSIF p_kind = 'identity' THEN
    SELECT id, platform, handle, display_name INTO e FROM public.external_identities WHERE id = p_id;
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT array_agg(id) INTO ids FROM public.external_identities WHERE platform = e.platform AND lower(handle) = lower(e.handle);
    subject := jsonb_build_object('kind', 'identity', 'id', e.id, 'name', coalesce(nullif(e.display_name, ''), e.handle),
      'type', e.platform, 'place', NULL, 'zip', NULL, 'handle', e.handle, 'venue', false,
      'handles', coalesce(array_length(ids, 1), 0));
  ELSE
    RETURN NULL;
  END IF;

  SELECT CASE WHEN count(DISTINCT ei.platform) = 1 THEN min(ei.platform) END,
         string_agg(DISTINCT coalesce(os.display_name, ei.platform), ', ')
    INTO v_house, v_house_name
    FROM public.external_identities ei LEFT JOIN public.observation_sources os ON os.slug = ei.platform
   WHERE ei.id = ANY (ids);

  -- 1. Selling from the lot rows, for any actor with identities: one per listing page.
  IF ids IS NOT NULL THEN
    SELECT count(*), count(*) FILTER (WHERE sold), count(*) FILTER (WHERE NOT sold AND ended), max(last_at)
      INTO l_total, l_sold, l_unsold, l_last
      FROM (SELECT lower(regexp_replace(regexp_replace(ae.source_url, '[?#].*$', ''), '/+$', '')) AS u,
                   bool_or(ae.outcome = 'sold') AS sold,
                   bool_or(ae.outcome IN ('reserve_not_met', 'bid_to', 'no_sale')) AS ended,
                   max(coalesce(ae.scraped_at, ae.updated_at)) AS last_at
              FROM public.auction_events_canonical ae
             WHERE ae.seller_external_identity_id = ANY (ids) AND ae.source_url IS NOT NULL
             GROUP BY 1) l;
    -- The vehicle records behind those lots (a duplicate record of one car counts as its own), for answers to bidders.
    SELECT array_agg(DISTINCT ae.vehicle_id) FILTER (WHERE ae.vehicle_id IS NOT NULL) INTO l_vehicle_ids
      FROM public.auction_events_canonical ae
     WHERE ae.seller_external_identity_id = ANY (ids) AND ae.source_url IS NOT NULL;
  END IF;

  items := '[]'::jsonb;
  IF l_total > 0 THEN
    items := items || jsonb_build_object(
      'label', 'Listings', 'house', v_house, 'unit', 'listings', 'value', l_total,
      'method', v_house_name || ' lots whose lot row names this actor''s handle as seller, one per listing page; a relist counts as its own listing; live lots count, without an outcome',
      'coverage', jsonb_build_object('n', l_total, 'of', l_total, 'grain', 'listing pages', 'as_of', l_last), 'rank', NULL);
    IF l_sold + l_unsold > 0 THEN
      items := items || jsonb_build_object(
        'label', 'Sell-through', 'house', v_house, 'unit', '%', 'value', round(100.0 * l_sold / (l_sold + l_unsold), 1),
        'method', 'sold ÷ (sold + ended without a sale: reserve not met, bid to, no sale) on listing pages with a recorded outcome; no peer rank until a per-seller fold exists',
        'coverage', jsonb_build_object('n', l_sold + l_unsold, 'of', l_total, 'grain', 'listings with a recorded outcome', 'as_of', l_last), 'rank', NULL);
    END IF;
    sections := sections || jsonb_build_object(
      'kind', 'measures', 'stack', 'performance', 'title', 'Selling', 'house', v_house,
      'coverage', jsonb_build_object('n', l_sold + l_unsold, 'of', l_total, 'grain', 'listings with a recorded outcome', 'as_of', l_last),
      'items', items);
  ELSIF is_org THEN
    -- Fallback for an organization with no linked identity: the organization's seller-stats fold.
    SELECT * INTO s FROM public.organization_seller_stats WHERE organization_id = p_id;
    IF FOUND AND coalesce(s.total_sold, 0) + coalesce(s.total_unsold, 0) > 0 THEN
      SELECT count(*) FILTER (WHERE c.st IS NOT NULL) AS n, count(*) FILTER (WHERE c.st < me.st) AS lt,
             bool_or(c.organization_id = p_id) AS in_cohort,
             count(*) FILTER (WHERE c.st IS NOT NULL AND c.bt IN ('', 'other')) AS untyped
        INTO k
        FROM (SELECT ss.organization_id, coalesce(po.business_type, '') AS bt, ss.total_sold::numeric / nullif(coalesce(ss.total_sold, 0) + coalesce(ss.total_unsold, 0), 0) AS st
                FROM public.organization_seller_stats ss
                JOIN public.organizations po ON po.id = ss.organization_id AND po.is_public = true
                     AND coalesce(po.business_type, '') NOT IN ('auction_house', 'marketplace', 'platform')
               WHERE coalesce(ss.total_sold, 0) + coalesce(ss.total_unsold, 0) >= 5) c
        CROSS JOIN (SELECT s.total_sold::numeric / nullif(coalesce(s.total_sold, 0) + coalesce(s.total_unsold, 0), 0) AS st) me;
      items := items || jsonb_build_object(
        'label', 'Sell-through', 'unit', '%',
        'value', round(100.0 * s.total_sold / (coalesce(s.total_sold, 0) + coalesce(s.total_unsold, 0)), 1),
        'method', 'sold ÷ (sold + unsold) on organization-attributed listings with a recorded outcome (listing_activity_v1); '
                  || coalesce(s.evidence_summary->>'outcome_conflicts', '0') || ' outcome and '
                  || coalesce(s.evidence_summary->>'identity_conflicts', '0') || ' identity conflicts in its inputs; '
                  || CASE WHEN k.in_cohort AND k.n >= 2
                          THEN 'ranked among ' || k.n || ' public selling organizations with five or more recorded outcomes, venues excluded; '
                               || k.untyped || ' of the ' || k.n || ' carry no business type, so this is not a dealer-only peer group'
                          ELSE 'not ranked: fewer than five recorded outcomes' END,
        'coverage', jsonb_build_object('n', coalesce(s.total_sold, 0) + coalesce(s.total_unsold, 0), 'of', coalesce(s.total_listings, 0),
                                       'grain', 'listings with a recorded outcome',
                                       'as_of', coalesce(s.evidence_summary->>'latest_input_extracted_at', s.calculated_at::text)),
        'rank', CASE WHEN k.in_cohort AND k.n >= 2 THEN jsonb_build_object('p', round(100.0 * k.lt / (k.n - 1), 1), 'n', k.n) END);
    END IF;
    sections := sections || jsonb_build_object(
      'kind', 'measures', 'stack', 'performance', 'title', 'Selling',
      'coverage', jsonb_build_object('n', coalesce(s.total_sold, 0) + coalesce(s.total_unsold, 0), 'of', coalesce(s.total_listings, 0),
                                     'grain', 'listings with a recorded outcome',
                                     'as_of', coalesce(s.evidence_summary->>'latest_input_extracted_at', s.calculated_at::text)),
      'items', items);
  ELSE
    sections := sections || jsonb_build_object(
      'kind', 'measures', 'stack', 'performance', 'title', 'Selling', 'house', v_house,
      'coverage', jsonb_build_object('n', 0, 'of', 0, 'grain', 'listings', 'as_of', NULL), 'items', '[]'::jsonb);
  END IF;

  -- The actor's bids and its comment rows, counted from their indexes. Every house stores a bid as a comment too, so
  -- Talking takes bids off its own count; PCarMarket stores them nowhere else.
  IF ids IS NOT NULL THEN
    SELECT count(*) INTO b_rows FROM public.external_auction_bids b
     WHERE b.bidder_external_identity_id = ANY (ids) AND b.superseded_by IS NULL;
    SELECT count(*) INTO t_comments FROM public.auction_comments c WHERE c.external_identity_id = ANY (ids);
  END IF;

  -- 2. Bidding (identity only): the handle's own bids and won lots as they stand now. The rank compares the counts the
  -- house's dated profiles hold for everyone, this handle included, and carries their date; it never ranks today's count.
  IF NOT is_org THEN
    items := '[]'::jsonb;
    SELECT h.as_of INTO b_snap FROM public.bidder_profile_houses h WHERE h.house = e.platform AND h.finished_at IS NOT NULL;
    IF b_snap IS NOT NULL THEN
      SELECT p.auctions_entered, coalesce(p.wins, 0) INTO p_entered, p_wins
        FROM public.mv_bidder_profiles p WHERE p.house = e.platform AND lower(p.bat_username) = lower(e.handle);
    END IF;
    SELECT array_agg(w.id) INTO b_won_ids FROM public.auction_events_canonical w
     WHERE w.winning_bidder_external_identity_id = ANY (ids) AND w.outcome = 'sold';
    b_won := coalesce(array_length(b_won_ids, 1), 0);
    IF b_rows BETWEEN 1 AND 10000 THEN
      SELECT count(DISTINCT b.auction_event_id), count(DISTINCT b.auction_event_id) FILTER (WHERE b.auction_event_id = ANY (b_won_ids))
        INTO b_entered, b_won_of
        FROM public.external_auction_bids b WHERE b.bidder_external_identity_id = ANY (ids) AND b.superseded_by IS NULL;
    ELSIF b_rows > 10000 THEN
      -- too many bids to open at read time: the dated profile's count, under its own date
      b_entered := coalesce(p_entered, 0); b_won_of := coalesce(p_wins, 0); b_as_of := coalesce(b_snap, v_now);
    ELSIF t_comments BETWEEN 1 AND 2000 THEN
      -- no row in external_auction_bids: the bids stored as comments, each with the auction it was made in
      SELECT count(DISTINCT c.auction_event_id), count(DISTINCT c.auction_event_id) FILTER (WHERE c.auction_event_id = ANY (b_won_ids))
        INTO b_entered, b_won_of
        FROM public.auction_comments c WHERE c.external_identity_id = ANY (ids) AND c.comment_type = 'bid'
         AND EXISTS (SELECT 1 FROM public.auction_events_canonical canonical_event WHERE canonical_event.id = c.auction_event_id OFFSET 0);
    END IF;
    IF p_entered >= 5 THEN
      -- ranked within the house; one row a handle whatever its case (mv_bidder_profiles_house_handle_uq)
      SELECT count(*) AS n,
             count(*) FILTER (WHERE c.auctions_entered < p_entered) AS lt_entered,
             count(*) FILTER (WHERE c.wins < p_wins) AS lt_wins,
             count(*) FILTER (WHERE c.wins::numeric / c.auctions_entered < p_wins::numeric / p_entered) AS lt_rate
        INTO k
        FROM public.mv_bidder_profiles c WHERE c.house = e.platform AND c.auctions_entered >= 5;
    ELSE
      SELECT 0::bigint AS n, 0::bigint AS lt_entered, 0::bigint AS lt_wins, 0::bigint AS lt_rate INTO k;
    END IF;
    IF b_entered > 0 THEN
      items := items || jsonb_build_object(
        'label', 'Auctions entered', 'house', v_house, 'unit', 'auctions', 'value', b_entered,
        'method', 'auctions with a stored bid from this handle'
                  || CASE WHEN b_rows > 10000 THEN ', from the dated bidder profiles because it has more than 10,000 bids' ELSE '' END
                  || '; ranked on the dated bidder profiles, among handles with five or more',
        'coverage', jsonb_build_object('n', b_entered, 'of', b_entered, 'grain', 'auctions entered', 'as_of', b_as_of),
        'rank', CASE WHEN k.n >= 2 THEN jsonb_build_object('p', round(100.0 * k.lt_entered / (k.n - 1), 1), 'n', k.n, 'house', v_house, 'as_of', b_snap) END);
    END IF;
    IF b_entered > 0 OR b_won > 0 THEN
      items := items || jsonb_build_object(
        'label', 'Wins', 'house', v_house, 'unit', 'auctions', 'value', b_won,
        'method', 'sold lots whose lot row names this handle as the winning bidder; ranked on the dated bidder profiles, among handles with five or more auctions',
        'coverage', CASE WHEN b_entered >= b_won THEN jsonb_build_object('n', b_entered, 'of', b_entered, 'grain', 'auctions entered', 'as_of', b_as_of)
                         ELSE jsonb_build_object('n', b_won, 'of', b_won, 'grain', 'lots won', 'as_of', v_now) END,
        'rank', CASE WHEN k.n >= 2 THEN jsonb_build_object('p', round(100.0 * k.lt_wins / (k.n - 1), 1), 'n', k.n, 'house', v_house, 'as_of', b_snap) END);
    END IF;
    IF b_entered > 0 THEN
      items := items || jsonb_build_object(
        'label', 'Win rate', 'house', v_house, 'unit', '%', 'value', round(100.0 * b_won_of / b_entered, 1),
        'method', 'auctions entered that this handle won ÷ auctions entered; ranked on the dated bidder profiles, among handles with five or more auctions',
        'coverage', jsonb_build_object('n', b_entered, 'of', b_entered, 'grain', 'auctions entered', 'as_of', b_as_of),
        'rank', CASE WHEN k.n >= 2 THEN jsonb_build_object('p', round(100.0 * k.lt_rate / (k.n - 1), 1), 'n', k.n, 'house', v_house, 'as_of', b_snap) END);
    END IF;
    sections := sections || jsonb_build_object(
      'kind', 'measures', 'stack', 'bidding', 'title', 'Bidding', 'house', v_house,
      'coverage', CASE WHEN b_entered > 0 OR b_won = 0 THEN jsonb_build_object('n', b_entered, 'of', b_entered, 'grain', 'auctions entered', 'as_of', b_as_of)
                       ELSE jsonb_build_object('n', b_won, 'of', b_won, 'grain', 'lots won', 'as_of', v_now) END,
      'items', items);
  END IF;

  -- 3. Talking: comments keyed to the actor's identities by external_identity_id, the key every new comment gets
  -- (author_external_identity_id stopped: 59 of the 200,000 comments of December 2026). The count reads the index alone, so
  -- the busiest handle answers in time. Up to 2,000 rows each is opened as well: bids and comments on a duplicate lot row
  -- are left out, and lots and answers to bidders on the actor's own listings are counted.
  IF ids IS NOT NULL THEN
    t_opened := t_comments <= 2000;
    IF t_opened THEN
      SELECT count(*), count(DISTINCT c.vehicle_id),
             count(*) FILTER (WHERE c.comment_type = 'seller_response' AND c.vehicle_id = ANY (coalesce(l_vehicle_ids, '{}'::uuid[])))
        INTO t_comments, t_lots, t_answers
        FROM public.auction_comments c WHERE c.external_identity_id = ANY (ids) AND c.comment_type IS DISTINCT FROM 'bid'
        AND (c.auction_event_id IS NULL OR EXISTS (SELECT 1 FROM public.auction_events_canonical canonical_event WHERE canonical_event.id = c.auction_event_id OFFSET 0));
    ELSE
      t_comments := greatest(t_comments - b_rows, 0);
    END IF;
    items := '[]'::jsonb;
    IF t_comments > 0 THEN
      items := items || jsonb_build_object(
        'label', 'Comments', 'house', v_house, 'unit', 'comments', 'value', t_comments,
        'method', 'auction comments keyed to this actor''s handle, bids left out'
                  || CASE WHEN t_opened THEN '' ELSE '; more than 2,000, so comments stored on a duplicate lot row are still in the count' END,
        'coverage', CASE WHEN t_opened THEN jsonb_build_object('n', t_lots, 'of', t_lots, 'grain', 'lots commented on', 'as_of', v_now)
                         ELSE jsonb_build_object('n', t_comments, 'of', t_comments, 'grain', 'comments', 'as_of', v_now) END, 'rank', NULL);
      IF l_total > 0 AND t_opened THEN
        items := items || jsonb_build_object(
          'label', 'Answers to bidders per listing', 'house', v_house, 'unit', 'answers', 'value', round(t_answers::numeric / l_total, 1),
          'method', 'seller responses on the actor''s own listed vehicles ÷ its listings',
          'coverage', jsonb_build_object('n', t_answers, 'of', t_comments, 'grain', 'comments that answer bidders on its listings', 'as_of', v_now), 'rank', NULL);
      END IF;
    END IF;
    sections := sections || jsonb_build_object(
      'kind', 'measures', 'stack', 'talking', 'title', 'Talking', 'house', v_house,
      'coverage', jsonb_build_object('n', t_comments, 'of', t_comments, 'grain', 'comments', 'as_of', v_now),
      'items', items);
  END IF;

  IF NOT is_org THEN
    RETURN jsonb_build_object('subject', subject, 'viewer', 'anon', 'read_at', v_now, 'sections', sections);
  END IF;

  -- 4. Organization vehicles: specialization, open books, roles. A venue or a very large organization is not
  -- aggregated at read time.
  SELECT count(*) INTO c_links FROM public.organization_vehicles WHERE organization_id = p_id;
  IF venue OR c_links > 5000 THEN
    sections := sections || jsonb_build_object(
      'kind', 'measures', 'stack', 'specialization', 'title', 'What they handle',
      'coverage', jsonb_build_object('n', 0, 'of', c_links,
                                     'grain', CASE WHEN venue THEN 'vehicle links; a venue lists other sellers'' vehicles, not aggregated'
                                                   ELSE 'vehicle links; more than 5,000, not aggregated at read time' END,
                                     'as_of', v_now),
      'items', '[]'::jsonb);
    RETURN jsonb_build_object('subject', subject, 'viewer', 'anon', 'read_at', v_now, 'sections', sections);
  END IF;

  WITH links AS MATERIALIZED (
    SELECT ov.vehicle_id, bool_or(ov.relationship_type = 'sold_by' OR ov.status IN ('sold', 'past')) AS sold
      FROM public.organization_vehicles ov
     WHERE ov.organization_id = p_id AND ov.relationship_type IN ('owner', 'sold_by', 'consigner')
     GROUP BY ov.vehicle_id),
  cars AS MATERIALIZED (
    -- sold OR held: an OR of two id lists runs as one bitmap scan, so the vehicle pages are fetched together
    SELECT ve.id, ve.year, ve.make, ve.sale_price, ve.sold_price, ve.bat_sold_price, ve.purchase_price
      FROM public.vehicles ve
     WHERE (ve.id = ANY (ARRAY(SELECT l.vehicle_id FROM links l WHERE l.sold))
            OR ve.id = ANY (ARRAY(SELECT l.vehicle_id FROM links l WHERE l.sold IS NOT TRUE)))
       AND ve.is_public = true AND ve.deleted_at IS NULL),
  av AS (
    SELECT ve.id,
           CASE WHEN ve.year BETWEEN 1885 AND 2100 THEN (ve.year / 10) * 10 END AS decade,
           nullif(lower(btrim(ve.make)), '') AS make,
           links.sold,
           (coalesce(ve.sale_price, 0) > 0 OR coalesce(ve.sold_price, 0) > 0 OR coalesce(ve.bat_sold_price, 0) > 0) AS has_amount,
           coalesce(ve.purchase_price, 0) > 0 AS has_cost
      FROM cars ve JOIN links ON links.vehicle_id = ve.id),
  dec AS (SELECT decade, count(*) AS n FROM av WHERE decade IS NOT NULL GROUP BY decade ORDER BY count(*) DESC, decade LIMIT 3),
  mk AS (SELECT make, count(*) AS n FROM av WHERE make IS NOT NULL GROUP BY make ORDER BY count(*) DESC, make LIMIT 3)
  SELECT count(*), count(decade), count(make),
         count(*) FILTER (WHERE sold), count(*) FILTER (WHERE sold AND has_amount),
         count(*) FILTER (WHERE NOT sold), count(*) FILTER (WHERE NOT sold AND has_cost),
         count(*) FILTER (WHERE has_amount AND has_cost),
         (SELECT jsonb_agg(jsonb_build_object('key', decade, 'n', n) ORDER BY n DESC, decade) FROM dec),
         (SELECT jsonb_agg(jsonb_build_object('key', make, 'n', n) ORDER BY n DESC, make) FROM mk)
    INTO c_total, c_year, c_make, c_sold, c_sold_amt, c_held, c_held_cost, c_both, top_decades, top_makes
    FROM av;

  items := '[]'::jsonb;
  IF top_decades IS NOT NULL THEN
    FOR r IN
      WITH m AS MATERIALIZED (SELECT name::int AS year, count FROM public.market_pulse('year', 300) WHERE name ~ '^[0-9]{4}$')
      SELECT (SELECT sum(m.count) FROM m WHERE m.year BETWEEN 1885 AND 2100) AS mkt_all,
             (d->>'key')::int AS decade, (d->>'n')::int AS n,
             (SELECT sum(m.count) FROM m WHERE (m.year / 10) * 10 = (d->>'key')::int) AS mkt
        FROM jsonb_array_elements(top_decades) d
    LOOP
      IF coalesce(r.mkt, 0) > 0 AND coalesce(r.mkt_all, 0) > 0 THEN
        items := items || jsonb_build_object(
          'label', r.decade::text || 's', 'unit', '× market', 'value', round((r.n::numeric / c_year) / (r.mkt / r.mkt_all), 1),
          'method', 'share of the organization''s public vehicles from the decade ÷ the decade''s share of public vehicle records (market_pulse year counts)',
          'coverage', jsonb_build_object('n', r.n, 'of', c_year, 'grain', 'vehicles with a year', 'as_of', v_now), 'rank', NULL);
      END IF;
    END LOOP;
  END IF;
  IF top_makes IS NOT NULL THEN
    FOR r IN
      WITH m AS MATERIALIZED (SELECT lower(btrim(name)) AS make, count FROM public.market_pulse('make', 400))
      SELECT (SELECT sum(m.count) FROM m WHERE m.make <> 'unresolved') AS mkt_all,
             d->>'key' AS make, (d->>'n')::int AS n,
             (SELECT sum(m.count) FROM m WHERE m.make = d->>'key') AS mkt
        FROM jsonb_array_elements(top_makes) d
    LOOP
      IF coalesce(r.mkt, 0) > 0 AND coalesce(r.mkt_all, 0) > 0 THEN
        items := items || jsonb_build_object(
          'label', initcap(r.make), 'unit', '× market', 'value', round((r.n::numeric / c_make) / (r.mkt / r.mkt_all), 1),
          'method', 'share of the organization''s public vehicles of the make ÷ the make''s share of public vehicle records (market_pulse make counts)',
          'coverage', jsonb_build_object('n', r.n, 'of', c_make, 'grain', 'vehicles with a make', 'as_of', v_now), 'rank', NULL);
      END IF;
    END LOOP;
  END IF;
  sections := sections || jsonb_build_object(
    'kind', 'measures', 'stack', 'specialization', 'title', 'What they handle',
    'coverage', jsonb_build_object('n', c_year, 'of', c_total, 'grain', 'public vehicles linked as owner, seller or consigner', 'as_of', v_now),
    'items', items);

  items := '[]'::jsonb;
  IF c_sold > 0 THEN
    items := items || jsonb_build_object(
      'label', 'Sales with a recorded amount', 'unit', '%', 'value', round(100.0 * c_sold_amt / c_sold, 1),
      'method', 'sold vehicles whose record carries a sale amount (sale, sold or auction result price); amounts are not shown',
      'coverage', jsonb_build_object('n', c_sold_amt, 'of', c_sold, 'grain', 'sold vehicles', 'as_of', v_now), 'rank', NULL);
  END IF;
  IF c_held > 0 THEN
    items := items || jsonb_build_object(
      'label', 'Holdings with a recorded cost', 'unit', '%', 'value', round(100.0 * c_held_cost / c_held, 1),
      'method', 'held vehicles whose record carries an acquisition cost; amounts are not shown',
      'coverage', jsonb_build_object('n', c_held_cost, 'of', c_held, 'grain', 'held vehicles', 'as_of', v_now), 'rank', NULL);
  END IF;
  IF c_total > 0 THEN
    items := items || jsonb_build_object(
      'label', 'Return computable', 'unit', 'vehicles', 'value', c_both,
      'method', 'vehicles whose record carries both an acquisition cost and a sale amount',
      'coverage', jsonb_build_object('n', c_both, 'of', c_total, 'grain', 'public vehicles', 'as_of', v_now), 'rank', NULL);
  END IF;
  sections := sections || jsonb_build_object(
    'kind', 'measures', 'stack', 'open_books', 'title', 'Open books',
    'coverage', jsonb_build_object('n', c_sold_amt + c_held_cost, 'of', c_total, 'grain', 'public vehicles with money recorded', 'as_of', v_now),
    'items', items);

  SELECT coalesce(jsonb_agg(jsonb_build_array(
           jsonb_build_object('value', t.role, 'source', jsonb_build_object('kind', 'legacy', 'label', 'organization_vehicles'), 'observed_at', NULL, 'trust', 1),
           jsonb_build_object('value', t.active, 'source', jsonb_build_object('kind', 'legacy', 'label', 'organization_vehicles'), 'observed_at', NULL, 'trust', 1),
           jsonb_build_object('value', t.other, 'source', jsonb_build_object('kind', 'legacy', 'label', 'organization_vehicles'), 'observed_at', NULL, 'trust', 1))
           ORDER BY t.active + t.other DESC, t.role), '[]'::jsonb),
         coalesce(sum(t.active + t.other), 0)
    INTO items, c_links
    FROM (WITH links AS MATERIALIZED (
            SELECT ov.vehicle_id, ov.relationship_type, ov.status FROM public.organization_vehicles ov WHERE ov.organization_id = p_id),
          shown AS MATERIALIZED (
            SELECT ve.id FROM public.vehicles ve
             WHERE ve.id = ANY (ARRAY(SELECT links.vehicle_id FROM links)) AND ve.is_public = true AND ve.deleted_at IS NULL)
          SELECT ov.relationship_type AS role,
                 count(*) FILTER (WHERE ov.status = 'active') AS active,
                 count(*) FILTER (WHERE ov.status IS DISTINCT FROM 'active') AS other
            FROM links ov JOIN shown ON shown.id = ov.vehicle_id
           GROUP BY ov.relationship_type) t;
  sections := sections || jsonb_build_object(
    'kind', 'table', 'title', 'Vehicles by role',
    'coverage', jsonb_build_object('n', c_links, 'of', c_links, 'grain', 'links to public vehicles', 'as_of', v_now),
    'columns', jsonb_build_array('Role', 'Active', 'Past or sold'),
    'rows', items);

  RETURN jsonb_build_object('subject', subject, 'viewer', 'anon', 'read_at', v_now, 'sections', sections);
END;
$function$;

COMMENT ON FUNCTION public.actor_profile_read(text, uuid) IS
  'An actor (organization or market identity) as a kit document of measures: selling from its listing pages, bidding from its stored bids and won lots (the rank is dated, among the house''s profiles), talking from the comments keyed to it; for organizations also specialization against the market, open books as presence only and vehicles by role, not aggregated for venues or more than 5,000 links. One public projection; no amounts. Case ledger 13.11. 2026-12-30.';
COMMENT ON COLUMN public.auction_comments.author_external_identity_id IS
  'Superseded by external_identity_id, which every new comment gets. Kept for the rows that have it; read external_identity_id.';

COMMIT;
