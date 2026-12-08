-- bat_live_pull_run: one slot per run for the most overdue lot ending past the 48 h priority window.
-- GB-15 cron load fix, 2026-12-08 (Skylar: "Do more on the jobs so our whole db isn't fucked up"). Applied to
-- production by hand via apply_migration before merge and listed in supabase/recorded-applied-migrations.tsv, so the
-- deploy does not re-run it. The patch is guarded: it applies only to the exact prior body (md5) and no-ops if already applied.
-- WHY: lots inside the window are re-due every hour and took all 8 slots; 463 lots ending 2-7+ days out went unread
-- for up to 2 days (bat-live-pull-check failing every 15 min since 2026-12-06 22:00Z). Demand past the window is ~0.5
-- lot/min, so 1 slot/min covers it. Batch stays 8. Rollback: supabase/rollbacks/20261208172800_bat_live_pull_aging_slot_gb15_down.sql
-- bat_live_pull_aging_slot forward patch of public.bat_live_pull_run(integer,boolean) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.bat_live_pull_run(integer,boolean)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.bat_live_pull_run(integer,boolean)'::regprocedure;
  IF md5(src) = 'e8b707715afc623b305d622e88ae60ef' THEN RAISE NOTICE 'bat_live_pull_aging_slot: already applied'; RETURN; END IF;
  IF md5(src) <> '423a1cb1a534de8cd23a5696cba660cc' THEN RAISE EXCEPTION 'bat_live_pull_aging_slot: live body md5 % is not the expected 423a1cb1a534de8cd23a5696cba660cc', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$      ), rest AS (
        SELECT m.id FROM monitored_auctions m
        WHERE m.id IN (SELECT id FROM due) AND NOT EXISTS (SELECT 1 FROM fresh f WHERE f.id = m.id)
$gbq$, ''))) / length($gbq$      ), rest AS (
        SELECT m.id FROM monitored_auctions m
        WHERE m.id IN (SELECT id FROM due) AND NOT EXISTS (SELECT 1 FROM fresh f WHERE f.id = m.id)
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'bat_live_pull_aging_slot: anchor found % times', n; END IF;
  d := replace(d, $gbq$      ), rest AS (
        SELECT m.id FROM monitored_auctions m
        WHERE m.id IN (SELECT id FROM due) AND NOT EXISTS (SELECT 1 FROM fresh f WHERE f.id = m.id)
$gbq$, $gbq$      ), aged AS (
        -- GB-15 aging guarantee: one slot per run for the most overdue due lot that ends past the priority window.
        -- Window lots are re-due every hour and used to take every slot, so lots ending > v_window out went unread.
        SELECT m.id FROM monitored_auctions m
        WHERE m.id IN (SELECT id FROM due) AND NOT EXISTS (SELECT 1 FROM fresh f WHERE f.id = m.id)
          AND m.auction_end_time > v_now + v_window
        ORDER BY m.next_poll_at NULLS FIRST, m.auction_end_time
        LIMIT least(1, greatest(v_slots - (SELECT count(*) FROM fresh) - (SELECT count(*) FROM closing), 0))
        FOR UPDATE OF m SKIP LOCKED
      ), rest AS (
        SELECT m.id FROM monitored_auctions m
        WHERE m.id IN (SELECT id FROM due) AND NOT EXISTS (SELECT 1 FROM fresh f WHERE f.id = m.id)
          AND NOT EXISTS (SELECT 1 FROM aged a WHERE a.id = m.id)
$gbq$);
  n := (length(d) - length(replace(d, $gbq$        LIMIT greatest(v_slots - (SELECT count(*) FROM fresh) - (SELECT count(*) FROM closing), 0)
        FOR UPDATE OF m SKIP LOCKED
      )
$gbq$, ''))) / length($gbq$        LIMIT greatest(v_slots - (SELECT count(*) FROM fresh) - (SELECT count(*) FROM closing), 0)
        FOR UPDATE OF m SKIP LOCKED
      )
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'bat_live_pull_aging_slot: anchor found % times', n; END IF;
  d := replace(d, $gbq$        LIMIT greatest(v_slots - (SELECT count(*) FROM fresh) - (SELECT count(*) FROM closing), 0)
        FOR UPDATE OF m SKIP LOCKED
      )
$gbq$, $gbq$        LIMIT greatest(v_slots - (SELECT count(*) FROM fresh) - (SELECT count(*) FROM closing) - (SELECT count(*) FROM aged), 0)
        FOR UPDATE OF m SKIP LOCKED
      )
$gbq$);
  n := (length(d) - length(replace(d, $gbq$WHERE m.id IN (SELECT id FROM closing UNION ALL SELECT id FROM fresh UNION ALL SELECT id FROM rest)$gbq$, ''))) / length($gbq$WHERE m.id IN (SELECT id FROM closing UNION ALL SELECT id FROM fresh UNION ALL SELECT id FROM rest)$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'bat_live_pull_aging_slot: anchor found % times', n; END IF;
  d := replace(d, $gbq$WHERE m.id IN (SELECT id FROM closing UNION ALL SELECT id FROM fresh UNION ALL SELECT id FROM rest)$gbq$, $gbq$WHERE m.id IN (SELECT id FROM closing UNION ALL SELECT id FROM fresh UNION ALL SELECT id FROM aged UNION ALL SELECT id FROM rest)$gbq$);
  EXECUTE d;
END $gb15$;
