-- bat_board_upsert_skip_locked_v1: bat_live_pull_run's 5th-minute board upsert no longer waits on monitored_auctions row
-- locks, so job 510 (bat-live-pull) cannot deadlock against the BaT stream writer (ingest_bat_live_events).
--
-- WHY (read-only, cron.job_run_details jobid 510, 2026-11-24 00:00Z to 2026-12-01 11:40Z):
--   * 9,789 runs, 144 failed. Statement timeouts (126) stopped after 2026-11-25 (20261125174500 relive fence,
--     20261126113500 pause threshold). Deadlocks did not: 17 in 7 days (5 on 11-25, 3 on 11-27, 6 on 11-28, 1 on 11-29,
--     2 on 11-30), every one in a run starting at a minute divisible by 5, every one "while locking tuple ... in relation
--     monitored_auctions" at the step 3b statement INSERT INTO monitored_auctions ... ON CONFLICT DO UPDATE.
--   * 20261016000100 moved the retire/recover writes to ORDER BY id FOR UPDATE SKIP LOCKED and ordered the upsert BY slug.
--     ON CONFLICT DO UPDATE cannot skip a locked row: it locks and waits for every conflicting row, including rows its
--     WHERE (the no-op guard) then leaves alone, in slug order. ingest_bat_live_events (PostgREST, 137,530 calls, mean
--     92 ms) locks its rows ORDER BY id FOR UPDATE and waits. Two waiting lockers in two orders: a deadlock, and the
--     whole pull run (dispatch and accounting included) rolls back.
-- WHAT, in place (sha256 of the live body read 2026-12-01 11:40Z, three anchors, once each; re-running is a no-op):
--   1. The step 3b candidate query is unchanged; its rows are read once into v_board.
--   2. The existing rows that the upsert would change (the same IS DISTINCT FROM guard) are locked ORDER BY id
--      FOR UPDATE SKIP LOCKED into v_board_locked.
--   3. The upsert runs over v_board, ORDER BY slug, with the same ON CONFLICT ... DO UPDATE SET ... WHERE, and only for
--      new slugs and the rows locked in 2. A no-op row is not locked at all; a row another transaction holds is skipped
--      and synced by the next 5th-minute pass (as retire/recover already do every minute).
--   bat_live_pull_run now takes no waiting row lock on monitored_auctions, so it cannot be in a deadlock cycle there.
--   Nothing else changes: same candidates, same columns and values, same schedule (cron 510 '* * * * *', untouched),
--   same live-auction and new-listing cadence.
-- ROLLBACK: supabase/rollbacks/20261201120000_bat_live_pull_board_upsert_skip_locked_rollback.sql (verbatim prior body).
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $patch$
DECLARE
  sig  text := 'public.bat_live_pull_run(integer,boolean)';
  body text;
  n    integer;
  a1   text := $a$  r          record;
BEGIN
$a$;
  r1   text := $r$  r          record;
  v_board    jsonb;   -- bat_board_upsert_skip_locked_v1: the 3b board candidates, read once
  v_board_locked uuid[];
BEGIN
$r$;
  a2   text := $a$    INSERT INTO monitored_auctions AS m
      (source_id, external_auction_id, external_auction_url, vehicle_id, auction_end_time, is_live, current_bid_cents, priority)
    SELECT v_src, l.slug, 'https://bringatrailer.com/listing/' || l.slug, l.id, l.ends, true,
           (l.high_bid * 100)::bigint, CASE WHEN l.ends <= v_now + v_window THEN 1 ELSE 2 END
    FROM (
$a$;
  r2   text := $r$    -- bat_board_upsert_skip_locked_v1: ON CONFLICT DO UPDATE locks every conflicting row (a no-op row too) and waits
    -- for it, in slug order, while ingest_bat_live_events locks the same rows in id order. The candidates are read once,
    -- the rows that would change are locked ORDER BY id FOR UPDATE SKIP LOCKED, and the upsert touches only those rows
    -- and new slugs. A row another transaction holds is skipped and synced by the next 5th-minute pass.
    v_board := coalesce((SELECT jsonb_agg(jsonb_build_object('id', l.id, 'high_bid', l.high_bid, 'ends', l.ends, 'slug', l.slug))
    FROM (
$r$;
  a3   text := $a$    ) l
    ORDER BY l.slug   -- stable lock order for the upsert
    ON CONFLICT (source_id, external_auction_id) DO UPDATE
$a$;
  r3   text := $r$    ) l), '[]'::jsonb);
    v_board_locked := ARRAY(
      SELECT m2.id FROM monitored_auctions m2
      JOIN jsonb_to_recordset(v_board) AS b(id uuid, high_bid integer, ends timestamptz, slug text)
        ON m2.source_id = v_src AND m2.external_auction_id = b.slug
      WHERE (m2.is_live, m2.vehicle_id, m2.auction_end_time, m2.priority)
            IS DISTINCT FROM (true, b.id, greatest(m2.auction_end_time, b.ends), CASE WHEN b.ends <= v_now + v_window THEN 1 ELSE 2 END)
      ORDER BY m2.id
      FOR UPDATE OF m2 SKIP LOCKED);
    INSERT INTO monitored_auctions AS m
      (source_id, external_auction_id, external_auction_url, vehicle_id, auction_end_time, is_live, current_bid_cents, priority)
    SELECT v_src, l.slug, 'https://bringatrailer.com/listing/' || l.slug, l.id, l.ends, true,
           (l.high_bid * 100)::bigint, CASE WHEN l.ends <= v_now + v_window THEN 1 ELSE 2 END
    FROM jsonb_to_recordset(v_board) AS l(id uuid, high_bid integer, ends timestamptz, slug text)
    -- an existing row is written only when this run holds its lock: a no-op row or one another transaction holds is left
    WHERE NOT EXISTS (SELECT 1 FROM monitored_auctions held
                      WHERE held.source_id = v_src AND held.external_auction_id = l.slug
                        AND held.id <> ALL (v_board_locked))
    ORDER BY l.slug
    ON CONFLICT (source_id, external_auction_id) DO UPDATE
$r$;
BEGIN
  body := pg_get_functiondef(sig::regprocedure);
  IF position('bat_board_upsert_skip_locked_v1' IN body) > 0 THEN RETURN; END IF;
  IF encode(sha256(convert_to(body, 'UTF8')), 'base64') <> 'nZhYqg0lIKt550aicoTm2J50jij+IMs4fnFZTaPoJZs=' THEN
    RAISE EXCEPTION 'bat_board_upsert_skip_locked: bat_live_pull_run differs from the body read on 2026-12-01 11:40Z; rebase on the live body';
  END IF;
  n := (length(body) - length(replace(body, a1, ''))) / length(a1);
  IF n <> 1 THEN RAISE EXCEPTION 'bat_board_upsert_skip_locked anchor 1 drifted: % matches', n; END IF;
  n := (length(body) - length(replace(body, a2, ''))) / length(a2);
  IF n <> 1 THEN RAISE EXCEPTION 'bat_board_upsert_skip_locked anchor 2 drifted: % matches', n; END IF;
  n := (length(body) - length(replace(body, a3, ''))) / length(a3);
  IF n <> 1 THEN RAISE EXCEPTION 'bat_board_upsert_skip_locked anchor 3 drifted: % matches', n; END IF;
  EXECUTE replace(replace(replace(body, a1, r1), a2, r2), a3, r3);
END
$patch$;

COMMIT;
