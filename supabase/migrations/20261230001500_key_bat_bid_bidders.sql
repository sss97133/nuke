-- Every BaT bid names its bidder by key, whichever writer lands it.
--
-- Defect, measured 2026-12-29: 7.6% of public.bat_bids rows (4,872 of 64,234 sampled, so about 404,000 of 5.33M) name a
-- bidder who has an external_identities row and still hold external_identity_id NULL. No named bidder in the sample
-- lacked an identity. The other unkeyed rows (8.7%) are 'bid_snapshot' poll placeholders, which name nobody.
-- Cause: extract-bat-core resolves the author keys for auction_comments, then builds its bat_bids rows from the list
-- without them. One bulk run on 2026-09-28 landed about 230,000 bids that way. Nothing keys a bid after it lands.
-- Effect: stack_coverage() reads the column as partial (fill 0.83 against a bar of 0.9). That holds back S03, S09 and
-- S21, and through S21 the stacks S56 and S58. The planner's statistics hid it until they were refreshed 2026-11-25.
-- Fix:
--   1. trg_key_bat_bid_bidder (BEFORE INSERT) sets a missing key from the identity that already exists, by the rule
--      auction_comments uses for its authors, so a comment and the bid it made carry the same key.
--   2. key_bat_bid_bidders_tick walks the table in time-boxed steps and keys what landed before its identity did. After
--      a full pass it refreshes the column's statistics (the coverage gauge reads them) and rests for 7 days.
-- An identity-arrival trigger, as auction_events has, is left out: no bat_bids index leads with bat_username, so each new
-- identity would scan the whole 2 GB table.
-- Rows changed: bat_bids.external_identity_id, NULL to a key only. No key is ever replaced or cleared.
-- Revert: supabase/rollbacks/20261230001500_key_bat_bid_bidders_down.sql (keys already set are correct and stay).
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.bat_handle_names_a_bidder(p_handle text)
 RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT btrim(p_handle) <> '' AND p_handle NOT IN ('Unknown', 'bid_snapshot') AND lower(p_handle) <> 'anonymous'
$function$;
COMMENT ON FUNCTION public.bat_handle_names_a_bidder(text) IS
'Whether a bat_bids.bat_username names one bidder. False for blank, Unknown and anonymous (the auction_comments author rule, trg_key_auction_comment_author) and for bid_snapshot, the placeholder a high-bid poll writes when it cannot see who bid.';

CREATE OR REPLACE FUNCTION public.key_bat_bid_bidder_on_insert()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  -- Unique (platform, handle): at most one row, exact case. No row leaves the key NULL for the sweep to retry.
  NEW.external_identity_id := (
    SELECT e.id FROM public.external_identities e
     WHERE e.platform = 'bat' AND e.handle = NEW.bat_username);
  RETURN NEW;
END
$function$;
COMMENT ON FUNCTION public.key_bat_bid_bidder_on_insert() IS
'Trigger body: keys a bid to its bidder''s external_identities row (platform bat, exact handle) when the writer passed no key.';

DROP TRIGGER IF EXISTS trg_key_bat_bid_bidder ON public.bat_bids;
CREATE TRIGGER trg_key_bat_bid_bidder
  BEFORE INSERT ON public.bat_bids
  FOR EACH ROW
  WHEN (NEW.external_identity_id IS NULL AND public.bat_handle_names_a_bidder(NEW.bat_username))
  EXECUTE FUNCTION public.key_bat_bid_bidder_on_insert();
COMMENT ON TRIGGER trg_key_bat_bid_bidder ON public.bat_bids IS
'Every writer''s bids arrive keyed (2026-12-30). An upsert that passes a NULL key over a keyed row keeps the key, because the proposed row is keyed before the conflict is resolved.';

CREATE OR REPLACE FUNCTION public.key_bat_bid_bidders_tick(
  p_blocks integer DEFAULT 250, p_budget_ms integer DEFAULT 20000, p_rest interval DEFAULT interval '7 days')
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '5s'
AS $function$
DECLARE
  c_sweep constant text := 'key-bat-bid-bidders';
  c_max_block constant bigint := 4294967295;  -- the largest block a tid can name
  v_started constant timestamptz := clock_timestamp();
  v_timeout_ms constant bigint := (SELECT setting::bigint FROM pg_catalog.pg_settings WHERE name = 'statement_timeout');
  v_prior jsonb;
  v_first bigint;
  v_from bigint;
  v_next bigint;
  v_table_blocks bigint;
  v_step_started timestamptz;
  v_step interval := interval '0';
  v_rows bigint;
  v_keyed bigint := 0;
  v_done boolean := false;
  v_res jsonb;
BEGIN
  IF p_blocks IS NULL OR p_blocks NOT BETWEEN 1 AND 5000 THEN
    RAISE EXCEPTION 'key_bat_bid_bidders_tick: p_blocks must be 1..5000, got %', p_blocks;
  END IF;
  IF p_budget_ms IS NULL OR p_budget_ms NOT BETWEEN 1 AND 40000 THEN
    RAISE EXCEPTION 'key_bat_bid_bidders_tick: p_budget_ms must be 1..40000, got %', p_budget_ms;
  END IF;
  IF p_rest IS NULL OR p_rest < interval '0' THEN
    RAISE EXCEPTION 'key_bat_bid_bidders_tick: p_rest must be zero or more, got %', p_rest;
  END IF;
  IF v_timeout_ms < 1 OR v_timeout_ms > 60000 THEN
    RAISE EXCEPTION 'key_bat_bid_bidders_tick: caller must set statement_timeout between 1 ms and 60 s (now % ms)', v_timeout_ms;
  END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext(c_sweep)) THEN RETURN jsonb_build_object('skipped', 'locked'); END IF;

  INSERT INTO public.standing_sweep_cursors (sweep) VALUES (c_sweep) ON CONFLICT DO NOTHING;
  SELECT c.next_block, coalesce(c.last_result, '{}'::jsonb) INTO v_first, v_prior
    FROM public.standing_sweep_cursors c WHERE c.sweep = c_sweep FOR UPDATE;

  -- New bids arrive keyed, so a finished walk has little left to find until identities have had time to arrive.
  IF v_first = 0 AND (v_prior ->> 'pass_finished_at')::timestamptz > now() - p_rest THEN
    RETURN jsonb_build_object('resting', true, 'pass_finished_at', v_prior ->> 'pass_finished_at');
  END IF;

  PERFORM set_config('app.writer', c_sweep, true);
  v_from := v_first;
  LOOP
    v_table_blocks := pg_catalog.pg_relation_size('public.bat_bids') / current_setting('block_size')::bigint;
    IF v_from >= v_table_blocks OR v_from >= c_max_block THEN v_done := true; EXIT; END IF;
    v_step_started := clock_timestamp();
    -- Stop before a step that would overrun, judging it by the last one. The first step always runs.
    EXIT WHEN v_from > v_first AND v_step_started - v_started + v_step > p_budget_ms * interval '1 millisecond';
    v_next := least(v_from + p_blocks, c_max_block);

    EXECUTE $q$
      WITH cand AS MATERIALIZED (
        SELECT b.id, b.bat_username,
               (SELECT e.id FROM public.external_identities e
                 WHERE e.platform = 'bat' AND e.handle = b.bat_username) AS identity_id
          FROM public.bat_bids b
         WHERE b.ctid >= $1 AND b.ctid < $2
           AND b.external_identity_id IS NULL
           AND public.bat_handle_names_a_bidder(b.bat_username)
      )
      UPDATE public.bat_bids b
         SET external_identity_id = c.identity_id
        FROM cand c
       WHERE b.ctid >= $1 AND b.ctid < $2
         AND b.id = c.id
         AND c.identity_id IS NOT NULL
         AND b.external_identity_id IS NULL
         AND b.bat_username = c.bat_username
    $q$ USING format('(%s,0)', v_from)::tid, format('(%s,0)', v_next)::tid;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    v_keyed := v_keyed + v_rows;
    v_from := v_next;
    v_step := clock_timestamp() - v_step_started;
  END LOOP;

  -- bat_bids has no write-receipt trigger; record this writer's work the way record_write_receipt does.
  IF v_keyed > 0 THEN
    INSERT INTO public.write_receipts (tbl, op, rows, writer, db_role, app_name, txid)
    VALUES ('bat_bids', 'UPDATE', v_keyed, c_sweep, current_user, current_setting('application_name', true), txid_current());
  END IF;

  -- stack_coverage() reads the fill from the planner's statistics, so a finished pass refreshes this one column's.
  IF v_done THEN EXECUTE 'ANALYZE public.bat_bids (external_identity_id)'; END IF;

  v_res := jsonb_build_object(
    'keyed', v_keyed,
    'pass_keyed', v_keyed + CASE WHEN v_first = 0 THEN 0 ELSE coalesce((v_prior ->> 'pass_keyed')::bigint, 0) END,
    'from_block', v_first,
    'next_block', CASE WHEN v_done THEN 0 ELSE v_from END,
    'table_blocks', v_table_blocks,
    'done', v_done,
    'ms', round(extract(epoch FROM clock_timestamp() - v_started) * 1000),
    'pass_finished_at', CASE WHEN v_done THEN to_jsonb(now()) ELSE v_prior -> 'pass_finished_at' END);
  UPDATE public.standing_sweep_cursors
     SET next_block = (v_res ->> 'next_block')::bigint,
         passes = passes + v_done::integer,
         last_result = v_res,
         updated_at = now()
   WHERE sweep = c_sweep;
  RETURN v_res;
END
$function$;
COMMENT ON FUNCTION public.key_bat_bid_bidders_tick(integer, integer, interval) IS
'Standing sweep over bat_bids: sets external_identity_id where it is NULL and the bat identity (exact handle) exists. Never replaces a key. Walks p_blocks heap pages a step until p_budget_ms is spent, resumes at standing_sweep_cursors, and after a full pass analyzes the column and rests for p_rest. Cron key-bat-bid-bidders (2026-12-30).';

REVOKE ALL ON FUNCTION public.key_bat_bid_bidders_tick(integer, integer, interval) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.key_bat_bid_bidder_on_insert() FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON COLUMN public.bat_bids.external_identity_id IS
'The bidder: external_identities.id for (platform bat, handle = bat_username), exact case. NULL = the handle names nobody (bid_snapshot, Unknown, blank, anonymous) or its identity has not arrived yet. Set at insert by trg_key_bat_bid_bidder; later arrivals by cron key-bat-bid-bidders.';

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
VALUES ('bat_bids', 'external_identity_id', 'key_bat_bid_bidders_tick',
  'Bidder key: external_identities.id for (platform bat, handle = bat_username), exact match, no case folding. NULL = the handle names nobody (bid_snapshot, Unknown, blank, anonymous) or its identity has not arrived yet.',
  false,
  'At insert: the writer passes it or trigger trg_key_bat_bid_bidder sets it. Existing rows: key_bat_bid_bidders_tick (cron key-bat-bid-bidders), NULL keys only.')
ON CONFLICT (table_name, column_name) DO UPDATE
  SET owned_by = EXCLUDED.owned_by, description = EXCLUDED.description,
      do_not_write_directly = EXCLUDED.do_not_write_directly, write_via = EXCLUDED.write_via, updated_at = now();

-- The sweep waits while lots are closing, like every other backfill.
UPDATE public.platform_config
   SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["key-bat-bid-bidders"]'::jsonb)
 WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array'
   AND NOT (config_value -> 'jobs') ? 'key-bat-bid-bidders';

SELECT cron.schedule('key-bat-bid-bidders', '*/2 * * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.key_bat_bid_bidders_tick() WHERE NOT public.auction_close_yield('key-bat-bid-bidders');$cmd$);
SELECT public.job_registry_register('key-bat-bid-bidders', 'data-backfill',
  'Keys bat_bids to the bidder''s external_identities row where the bid landed before its identity did; one pass, then a rest of 7 days.',
  50000, 30, 0.2, interval '1 hour', 0.10,
  'measured 2026-12-29: 500 cold pages holding 2,077 unkeyed bids take 2.8 s to look up; a step stops at 20 s, 262,000 pages a pass',
  'data-backfill thread', false, 3, 'supabase/migrations/20261230001500_key_bat_bid_bidders.sql');

COMMIT;
