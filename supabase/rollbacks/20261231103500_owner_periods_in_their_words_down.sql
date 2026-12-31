-- Undo of 20261231103500_owner_periods_in_their_words.sql: the fold reads the sales alone again.
-- The stated periods are superseded, not deleted, so the six columns, the wider checks and the three indexes stay: they hold those rows. The starts
-- taken from words go as the fold comes to each car again (its plan gives the row its old hash). The words themselves are untouched: they are in
-- vehicle_observations and listing_observations.
SET statement_timeout = '60s';
SET lock_timeout = '3s';
BEGIN;
-- the writer's own lock, so no run writes a stated row between this and the commit
SELECT pg_advisory_xact_lock(hashtext('fold_vehicle_ownership_periods'));
CREATE OR REPLACE FUNCTION public.fold_vehicle_ownership_periods(p_after uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 400, p_apply boolean DEFAULT false, p_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_ids uuid[];
  v_last uuid;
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
    SELECT a.vehicle_id FROM public.auction_events a
     WHERE a.vehicle_id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
       AND a.outcome = 'sold'
       AND (a.seller_external_identity_id IS NOT NULL OR a.winning_bidder_external_identity_id IS NOT NULL)
     GROUP BY a.vehicle_id ORDER BY a.vehicle_id LIMIT p_limit) t;
  END IF;
  IF v_ids IS NULL THEN
    RETURN jsonb_build_object('applied', p_apply, 'done', true, 'vehicles', 0, 'next_after', p_after);
  END IF;
  v_last := v_ids[array_upper(v_ids, 1)];

  DROP TABLE IF EXISTS _fold_plan;
  CREATE TEMP TABLE _fold_plan ON COMMIT DROP AS SELECT * FROM public.ownership_fold_plan(v_ids);
  DROP TABLE IF EXISTS _fold_live;
  CREATE TEMP TABLE _fold_live ON COMMIT DROP AS
    SELECT o.id, o.vehicle_id, o.fold_key, o.fold_hash FROM public.vehicle_ownerships o
     WHERE o.basis = 'auction_sale' AND o.superseded_at IS NULL AND o.vehicle_id = ANY (v_ids);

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
      acquired_via_lot_id, disposed_via_lot_id, chain_flag, chain_peer_lot_id, sale_confirmation, listed_via_lot_id, fold_run_at)
    SELECT p.vehicle_id, p.owner_identity_id, 'owner', p.is_current,
           (p.start_at AT TIME ZONE 'UTC')::date, (p.end_at AT TIME ZONE 'UTC')::date,
           coalesce(p.acquired_via_lot_id, p.disposed_via_lot_id, p.listed_via_lot_id), 'claimed_unverified', 20,
           'auction_sale', p.fold_key, p.fold_hash, p.start_unknown, p.end_unknown, p.start_at, p.end_at,
           p.start_clock_source, p.end_clock_source, p.acquired_via_lot_id, p.disposed_via_lot_id,
           p.chain_flag, p.chain_peer_lot_id, p.sale_confirmation, p.listed_via_lot_id, v_now
      FROM _fold_plan p
     WHERE p.kind = 'period'
       AND EXISTS (SELECT 1 FROM public.vehicles pv WHERE pv.id = p.vehicle_id)
       AND EXISTS (SELECT 1 FROM public.external_identities pi WHERE pi.id = p.owner_identity_id)
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_ownerships e
                        WHERE e.vehicle_id = p.vehicle_id AND e.fold_key = p.fold_key AND e.basis = 'auction_sale'
                          AND e.superseded_at IS NULL AND e.fold_hash = p.fold_hash);
    -- 3. point each superseded row at its replacement
    UPDATE public.vehicle_ownerships o SET superseded_by = n.id
      FROM public.vehicle_ownerships n
     WHERE o.vehicle_id = ANY (v_ids) AND o.basis = 'auction_sale' AND o.superseded_at = v_now AND o.superseded_by IS NULL
       AND n.vehicle_id = o.vehicle_id AND n.fold_key = o.fold_key AND n.basis = 'auction_sale' AND n.superseded_at IS NULL;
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
    'applied', p_apply, 'done', false, 'vehicles', array_length(v_ids, 1), 'next_after', v_last,
    'periods', v_periods, 'vehicles_with_periods', v_with_periods, 'vehicles_not_folded', v_blocked,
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
  IF v_new IS NOT NULL THEN
    r := public.fold_vehicle_ownership_periods(p_apply => true, p_ids => v_new);
    v_rows := (r ->> 'would_insert')::integer + (r ->> 'would_supersede')::integer;
  END IF;

  -- Then the walk, from where the last run stopped.
  INSERT INTO public.listing_place_writer_cursors (writer, pass, updated_at) VALUES (c_writer, 0, now()) ON CONFLICT (writer) DO NOTHING;
  SELECT * INTO v_at FROM public.listing_place_writer_cursors c WHERE c.writer = c_writer FOR UPDATE;
  LOOP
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
    -- Another page only on the first walk, and only when one as long as this one still fits.
    EXIT WHEN v_at.pass > 0 OR clock_timestamp() + (clock_timestamp() - v_page) > c_from + make_interval(secs => p_ms / 1000.0);
  END LOOP;
  UPDATE public.listing_place_writer_cursors c
     SET after_id = v_at.after_id, pass = v_at.pass, last_seen = v_seen, last_rows = v_rows, updated_at = now()
   WHERE c.writer = c_writer;
  RETURN jsonb_build_object('ended', coalesce(cardinality(v_new), 0), 'walked', v_seen, 'rows', v_rows, 'pass', v_at.pass, 'after', v_at.after_id,
                            'ms', round(extract(epoch FROM clock_timestamp() - c_from) * 1000));
END $function$;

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
    SELECT count(*) AS n, count(*) FILTER (WHERE w.is_current) AS current_n,
           count(*) FILTER (WHERE w.verification_id IS NOT NULL) AS verified_n
    FROM v JOIN public.vehicle_ownerships w ON w.vehicle_id = v.id AND w.superseded_at IS NULL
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

UPDATE public.vehicle_ownerships SET superseded_at = now(), superseded_reason = 'no_longer_derived' WHERE basis = 'stated' AND superseded_at IS NULL;
UPDATE public.ownership_fold_flags SET resolved_at = now() WHERE resolved_at IS NULL AND reason IN ('stated_starts_differ', 'stated_start_before_sale', 'sold_within_stated');
DELETE FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods/said';
DROP FUNCTION IF EXISTS public.past_owners_to_ask(uuid, integer);
DROP FUNCTION IF EXISTS public.ownership_fold_plan_with_words(uuid[]);
DROP VIEW IF EXISTS public.v_vehicle_owner_periods;
CREATE VIEW public.v_vehicle_owner_periods WITH (security_invoker = true) AS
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
REVOKE ALL ON public.v_vehicle_owner_periods FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_vehicle_owner_periods TO service_role;
COMMENT ON FUNCTION public.fold_vehicle_ownership_periods(uuid,integer,boolean,uuid[]) IS 'The only writer of identity-keyed owner periods. Takes the cars in p_ids, or the next p_limit cars after p_after that have a sold lot naming a party, computes ownership_fold_plan, and with p_apply supersedes changed or dropped periods (rows kept), inserts new ones and opens or resolves flags, in one transaction under an advisory lock. The parents of new rows are locked FOR KEY SHARE before the insert and a period whose vehicle or identity is gone is not written. Without p_apply it only reports the counts, including how every lot links to the lot before it and how many lots were skipped for a missing vehicle or identity. Returns next_after for the following page; done is true past the last car. Idempotent: unchanged periods are not rewritten. The job fold-ownership-periods runs it through fold_vehicle_ownership_periods_tick().';
COMMENT ON FUNCTION public.fold_vehicle_ownership_periods_tick(integer,integer) IS 'One step of the job fold-ownership-periods: folds the cars with a lot that ended in the last two days, then the next p_n cars of a walk over every car with a sold lot, on the first walk as many pages as fit p_ms. Its place is the row fold_vehicle_ownership_periods of listing_place_writer_cursors. service_role.';
COMMENT ON FUNCTION public.vehicle_graph_edges(uuid) IS 'Exact edge groups for one public vehicle: sources, timeline events, public organizations, owner counts, comment contributors (iOS graph).';
COMMENT ON COLUMN public.vehicle_ownerships.owner_identity_id IS 'The external identity (a platform handle) a sold lot named as seller or winner. Set only by fold_vehicle_ownership_periods; an identity is a handle, not a person, so two handles of one party stay two keys until a bridge says otherwise (ownership_fold_party).';
COMMENT ON COLUMN public.vehicle_ownerships.basis IS 'What produced the row. Null: a user-keyed row written by verification or title review. auction_sale: folded from the sold lots of the vehicle. Fold rows are testimony of one platform, not title.';
COMMENT ON COLUMN public.vehicle_ownerships.fold_key IS 'Identity of a period inside its vehicle: acq:<lot> for a winner from that lot, sell:<lot> for a seller whose start is unknown, held:<lot> for a seller who relisted after a sale that did not hand the vehicle on. Unique per vehicle while not superseded.';
COMMENT ON COLUMN public.vehicle_ownerships.start_unknown IS 'The start is not observed: a first seller, or a seller who was not the previous winner. start_at and start_date stay null; no date is guessed.';
COMMENT ON COLUMN public.vehicle_ownerships.chain_flag IS 'handover_unobserved: the neighbouring lot names a different identity than this period ends or starts with, so the chain has a gap (two handles of one party, or a private sale between, cannot be told apart yet). party_unkeyed: the neighbouring lot names no identity at all.';
COMMENT ON COLUMN public.vehicle_ownerships.chain_peer_lot_id IS 'The neighbouring sold lot the chain_flag is about.';
COMMENT ON COLUMN public.ownership_fold_flags.reason IS 'duplicate_lot, duplicate_lot_conflict, no_event_clock, same_clock or seller_is_winner.';
COMMENT ON TABLE public.ownership_fold_flags IS 'Lots and vehicles the owner-period fold refused to fold or declined to take at face value, with the reason (grain: vehicle x lot x reason, open while resolved_at is null). duplicate_lot: one lot held twice with the same parties, the sold copy is read. duplicate_lot_conflict, no_event_clock, same_clock: the vehicle is not folded because the order or the parties of a sold lot cannot be told. seller_is_winner: the lot names one identity on both sides, read as written. relist_same_seller: the same seller listed the vehicle again right after this sold lot, so the recorded sale did not hand it on and the winner holds no period; the lot stays the winner''s sale claim. unsold_lot_unordered: an unsold lot with no clock, or on another lot''s clock, is listed and not used as evidence. Writer: fold_vehicle_ownership_periods. Reader: operators; a flag is a to-do, not a verdict.';
COMMENT ON VIEW public.v_vehicle_owner_periods IS 'Every current (not superseded) owner period of a vehicle, user-keyed and identity-keyed together, with the claimed user resolved (resolved_profile_id; claim_confidence says how sure) and the handle shown as the platform shows it. Order by start_at with start_unknown first, never by guessing a start. Where no sale shows the start, start_stated_from and start_stated_to are the days between which the owner got the car by the words of the listing they sold it with (start_stated_quote): the seller''s claim, not a sale. Read as the sold lots of one platform say, not as title. Granted to service_role only: fold rows are private by default (vehicle_ownerships_fold_rows_read_guard); publishing the stewardship chain is a product decision.';
DO $agenda$
BEGIN
  IF to_regclass('public.stack_substrates') IS NOT NULL THEN
    UPDATE public.stack_substrates SET nearest_table = 'evidence_claims', nearest_checked_on = DATE '2026-12-30',
           nearest_lacks = '758,642 attributed claims with author, quote and speech act, from BaT only. mine_bat_text_claims() writes them in batches by hand; the newest is of 2026-10-24.'
     WHERE substrate = 'claims table' AND nearest_lacks LIKE 'One kind of claim: who had the car%';
    UPDATE public.stack_substrates SET nearest_checked_on = DATE '2026-12-30',
           nearest_lacks = 'Attributed claims from BaT comments, mined in batches by hand up to 2026-10-24. No descriptions and no other house.'
     WHERE substrate = 'text fold' AND nearest_lacks LIKE 'Attributed claims from Bring a Trailer by six wide rules%';
  END IF;
END $agenda$;
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration that added it was rolled back.' WHERE key = 'listing-rules-read-new-lots' AND closed_at IS NULL;
COMMIT;
RESET statement_timeout;
RESET lock_timeout;
