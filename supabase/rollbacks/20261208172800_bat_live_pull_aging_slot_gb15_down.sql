-- bat_live_pull_aging_slot UNDO: inverse replace restores the exact previous body (md5 423a1cb1a534de8cd23a5696cba660cc)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.bat_live_pull_run(integer,boolean)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.bat_live_pull_run(integer,boolean)'::regprocedure;
  IF md5(src) = '423a1cb1a534de8cd23a5696cba660cc' THEN RAISE NOTICE 'bat_live_pull_aging_slot_undo: already applied'; RETURN; END IF;
  IF md5(src) <> 'e8b707715afc623b305d622e88ae60ef' THEN RAISE EXCEPTION 'bat_live_pull_aging_slot_undo: live body md5 % is not the expected e8b707715afc623b305d622e88ae60ef', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$WHERE m.id IN (SELECT id FROM closing UNION ALL SELECT id FROM fresh UNION ALL SELECT id FROM aged UNION ALL SELECT id FROM rest)$gbq$, ''))) / length($gbq$WHERE m.id IN (SELECT id FROM closing UNION ALL SELECT id FROM fresh UNION ALL SELECT id FROM aged UNION ALL SELECT id FROM rest)$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'bat_live_pull_aging_slot_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$WHERE m.id IN (SELECT id FROM closing UNION ALL SELECT id FROM fresh UNION ALL SELECT id FROM aged UNION ALL SELECT id FROM rest)$gbq$, $gbq$WHERE m.id IN (SELECT id FROM closing UNION ALL SELECT id FROM fresh UNION ALL SELECT id FROM rest)$gbq$);
  n := (length(d) - length(replace(d, $gbq$        LIMIT greatest(v_slots - (SELECT count(*) FROM fresh) - (SELECT count(*) FROM closing) - (SELECT count(*) FROM aged), 0)
        FOR UPDATE OF m SKIP LOCKED
      )
$gbq$, ''))) / length($gbq$        LIMIT greatest(v_slots - (SELECT count(*) FROM fresh) - (SELECT count(*) FROM closing) - (SELECT count(*) FROM aged), 0)
        FOR UPDATE OF m SKIP LOCKED
      )
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'bat_live_pull_aging_slot_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$        LIMIT greatest(v_slots - (SELECT count(*) FROM fresh) - (SELECT count(*) FROM closing) - (SELECT count(*) FROM aged), 0)
        FOR UPDATE OF m SKIP LOCKED
      )
$gbq$, $gbq$        LIMIT greatest(v_slots - (SELECT count(*) FROM fresh) - (SELECT count(*) FROM closing), 0)
        FOR UPDATE OF m SKIP LOCKED
      )
$gbq$);
  n := (length(d) - length(replace(d, $gbq$      ), aged AS (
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
$gbq$, ''))) / length($gbq$      ), aged AS (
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
  IF n <> 1 THEN RAISE EXCEPTION 'bat_live_pull_aging_slot_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$      ), aged AS (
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
$gbq$, $gbq$      ), rest AS (
        SELECT m.id FROM monitored_auctions m
        WHERE m.id IN (SELECT id FROM due) AND NOT EXISTS (SELECT 1 FROM fresh f WHERE f.id = m.id)
$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '423a1cb1a534de8cd23a5696cba660cc' FROM pg_proc WHERE oid = 'public.bat_live_pull_run(integer,boolean)'::regprocedure;
