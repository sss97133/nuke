-- actor_profile_read spans every house. A person is matched by their own house and handle, ranked within that house, and
-- each row from their handles says its house; a rank also carries the date its house counts to.
--
--   Bidding: the row is mv_bidder_profiles (house, handle), the date is bidder_profile_houses.as_of. A house whose load
--   has not finished shows nothing. Before this only one house's people had a bidding section with values.
--   Organizations: a linked handle's house comes from auction_source_identity_platforms, not from names typed here.
--   Selling: the method names the person's own house (observation_sources.display_name); it named one house for all.
--   Speed: the rank reads idx_mv_bidder_profiles_house_ranked, not the whole table three times; an organization's
--   vehicles are fetched together, and market_pulse is read once for years and once for makes.
--
-- For a person at the first house nothing but the added keys changes. The one-house key goes, so one handle can bid at
-- two houses; mv_bidder_profiles_house_handle_uq (20261225070700, required here) is the key now.
-- Contract: supabase/sql/test_actor_profile_read.sql. Undo: supabase/sql/revert_20261225071000_actor_profile_read_by_house.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
-- pg_get_functiondef qualifies a type name only when the search path does not reach it; the md5s depend on this path.
SET LOCAL search_path = "$user", public, extensions;

CREATE OR REPLACE FUNCTION pg_temp.swap_definition(p_fn text, p_from text, p_to text, p_definition text) RETURNS void
LANGUAGE plpgsql AS $swap$
DECLARE
  v_now text := md5(pg_get_functiondef(to_regprocedure(p_fn)));
BEGIN
  IF v_now = p_to THEN RETURN; END IF;  -- already there: write nothing
  IF NOT coalesce(v_now = ANY (string_to_array(p_from, ' ')), false) THEN
    RAISE EXCEPTION '% changed since this file was written (md5 %)', p_fn, coalesce(v_now, 'missing');
  END IF;
  EXECUTE p_definition;
  IF md5(pg_get_functiondef(to_regprocedure(p_fn))) IS DISTINCT FROM p_to THEN
    RAISE EXCEPTION '% did not become the reviewed definition', p_fn;
  END IF;
END $swap$;

DO $need$ BEGIN
  IF (SELECT count(*) FROM pg_index WHERE indisvalid AND indexrelid IN (
        to_regclass('public.mv_bidder_profiles_house_handle_uq'), to_regclass('public.idx_mv_bidder_profiles_house_ranked'))) <> 2 THEN
    RAISE EXCEPTION 'an mv_bidder_profiles house index is missing or INVALID: run 20261225070700 first';
  END IF;
END $need$;

ALTER TABLE public.mv_bidder_profiles DROP CONSTRAINT IF EXISTS mv_bidder_profiles_pkey;

SELECT pg_temp.swap_definition('public.actor_profile_read(text,uuid)', '99ee7c29315e32c37fb01161db1d327e', '5fa931f8868a6fb8bbf1c21b33611e10', $def$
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
  t_comments int := 0; t_lots int := 0; t_answers int := 0;
  -- bidding
  b_entered bigint; b_bids bigint; b_wins bigint; b_snap timestamptz;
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

  -- 2. Bidding (identity only): the house's dated profiles.
  IF NOT is_org THEN
    items := '[]'::jsonb;
    SELECT h.as_of INTO b_snap FROM public.bidder_profile_houses h WHERE h.house = e.platform AND h.finished_at IS NOT NULL;
    IF b_snap IS NOT NULL THEN
      SELECT p.auctions_entered, p.total_bids, p.wins INTO b_entered, b_bids, b_wins
        FROM public.mv_bidder_profiles p WHERE p.house = e.platform AND lower(p.bat_username) = lower(e.handle);
    END IF;
    IF coalesce(b_entered, 0) > 0 THEN
      -- ranked within the house; one row a handle whatever its case (mv_bidder_profiles_house_handle_uq)
      SELECT count(*) AS n,
             count(*) FILTER (WHERE c.auctions_entered < b_entered) AS lt_entered,
             count(*) FILTER (WHERE c.wins < coalesce(b_wins, 0)) AS lt_wins,
             count(*) FILTER (WHERE c.wins::numeric / c.auctions_entered < coalesce(b_wins, 0)::numeric / b_entered) AS lt_rate
        INTO k
        FROM public.mv_bidder_profiles c WHERE c.house = e.platform AND c.auctions_entered >= 5;
      items := items || jsonb_build_object(
        'label', 'Auctions entered', 'house', v_house, 'unit', 'auctions', 'value', b_entered,
        'method', 'auctions the handle bid in, from the bidder profile snapshot, ranked among handles with five or more',
        'coverage', jsonb_build_object('n', b_entered, 'of', b_entered, 'grain', 'auctions entered', 'as_of', b_snap),
        'rank', CASE WHEN b_entered >= 5 AND k.n >= 2 THEN jsonb_build_object('p', round(100.0 * k.lt_entered / (k.n - 1), 1), 'n', k.n, 'house', v_house, 'as_of', b_snap) END);
      items := items || jsonb_build_object(
        'label', 'Wins', 'house', v_house, 'unit', 'auctions', 'value', coalesce(b_wins, 0),
        'method', 'auctions the handle won, from the bidder profile snapshot, ranked among handles with five or more auctions',
        'coverage', jsonb_build_object('n', b_entered, 'of', b_entered, 'grain', 'auctions entered', 'as_of', b_snap),
        'rank', CASE WHEN b_entered >= 5 AND k.n >= 2 THEN jsonb_build_object('p', round(100.0 * k.lt_wins / (k.n - 1), 1), 'n', k.n, 'house', v_house, 'as_of', b_snap) END);
      items := items || jsonb_build_object(
        'label', 'Win rate', 'house', v_house, 'unit', '%', 'value', round(100.0 * coalesce(b_wins, 0) / b_entered, 1),
        'method', 'wins ÷ auctions entered, from the bidder profile snapshot, ranked among handles with five or more auctions',
        'coverage', jsonb_build_object('n', b_entered, 'of', b_entered, 'grain', 'auctions entered', 'as_of', b_snap),
        'rank', CASE WHEN b_entered >= 5 AND k.n >= 2 THEN jsonb_build_object('p', round(100.0 * k.lt_rate / (k.n - 1), 1), 'n', k.n, 'house', v_house, 'as_of', b_snap) END);
    END IF;
    sections := sections || jsonb_build_object(
      'kind', 'measures', 'stack', 'bidding', 'title', 'Bidding', 'house', v_house,
      'coverage', jsonb_build_object('n', coalesce(b_entered, 0), 'of', coalesce(b_entered, 0), 'grain', 'auctions entered in the bidder snapshot', 'as_of', b_snap),
      'items', items);
  END IF;

  -- 3. Talking: comments by the actor's identities; answers to bidders counted on its own listings only.
  IF ids IS NOT NULL THEN
    SELECT count(*), count(DISTINCT vehicle_id),
           count(*) FILTER (WHERE comment_type = 'seller_response' AND vehicle_id = ANY (coalesce(l_vehicle_ids, '{}'::uuid[])))
      INTO t_comments, t_lots, t_answers
      FROM public.auction_comments WHERE author_external_identity_id = ANY (ids)
      AND (auction_comments.auction_event_id IS NULL OR EXISTS (SELECT 1 FROM public.auction_events_canonical canonical_event WHERE canonical_event.id = auction_comments.auction_event_id OFFSET 0));
    items := '[]'::jsonb;
    IF t_comments > 0 THEN
      items := items || jsonb_build_object(
        'label', 'Comments', 'house', v_house, 'unit', 'comments', 'value', t_comments,
        'method', 'auction comments attributed to this actor''s handle',
        'coverage', jsonb_build_object('n', t_lots, 'of', t_lots, 'grain', 'lots commented on', 'as_of', v_now), 'rank', NULL);
      IF l_total > 0 THEN
        items := items || jsonb_build_object(
          'label', 'Answers to bidders per listing', 'house', v_house, 'unit', 'answers', 'value', round(t_answers::numeric / l_total, 1),
          'method', 'seller responses on the actor''s own listed vehicles ÷ its listings',
          'coverage', jsonb_build_object('n', t_answers, 'of', t_comments, 'grain', 'comments that answer bidders on its listings', 'as_of', v_now), 'rank', NULL);
      END IF;
    END IF;
    sections := sections || jsonb_build_object(
      'kind', 'measures', 'stack', 'talking', 'title', 'Talking', 'house', v_house,
      'coverage', jsonb_build_object('n', t_comments, 'of', t_comments, 'grain', 'attributed comments', 'as_of', v_now),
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
$function$
$def$);
COMMIT;
