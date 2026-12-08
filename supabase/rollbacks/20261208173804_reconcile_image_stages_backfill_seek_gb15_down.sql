-- reconcile_image_stages_backfill_seek UNDO: inverse replace restores the exact previous body (md5 070d74c6fccb695623f57317ced7900d)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.reconcile_image_stages(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.reconcile_image_stages(integer)'::regprocedure;
  IF md5(src) = '070d74c6fccb695623f57317ced7900d' THEN RAISE NOTICE 'reconcile_image_stages_backfill_seek_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '22caed0a82f32d8dd63cee974d2049a9' THEN RAISE EXCEPTION 'reconcile_image_stages_backfill_seek_undo: live body md5 % is not the expected 22caed0a82f32d8dd63cee974d2049a9', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$      -- GB-15 (2026-12-08): the cursor joined from the state table could not seek, so every tick read all ~36k owner
      -- photos from idx_vehicle_images_capture_ledger (keyed on taken_at, not created_at) and sorted them; 20 of 22
      -- timeouts were here. Now: cursor into variables, then per owner a seek on idx_vehicle_images_user_created
      -- (user_id, created_at) that reads about v_scan entries. With no user_ids configured, the old scan runs.
      select st.cursor_created_at, st.cursor_id into v_bf_at, v_bf_id
        from public.image_stage_reconciler_state st where st.lane = 'backfill';
      if v_users is not null then
        select coalesce(array_agg(x.id order by x.created_at, x.id), '{}') into v_cand from (
          select y.id, y.created_at from unnest(v_users) u(uid)
          cross join lateral (
            select c.id, c.created_at from public.vehicle_images c
            where c.user_id = u.uid
              and (v_bf_at is null or (c.created_at >= v_bf_at and (c.created_at, c.id) > (v_bf_at, v_bf_id)))
              and c.created_at <= now() - make_interval(mins => coalesce((v_cfg ->> 'min_age_minutes')::int, 15))
            order by c.created_at asc, c.id asc limit v_scan) y
          order by y.created_at, y.id limit v_scan) x;
      else
        select coalesce(array_agg(x.id), '{}') into v_cand from (
          select c.id from public.vehicle_images c
          where c.user_id is not null
            and (v_bf_at is null or (c.created_at, c.id) > (v_bf_at, v_bf_id))
            and c.created_at <= now() - make_interval(mins => coalesce((v_cfg ->> 'min_age_minutes')::int, 15))
          order by c.created_at asc, c.id asc limit v_scan) x;
      end if;
$gbq$, ''))) / length($gbq$      -- GB-15 (2026-12-08): the cursor joined from the state table could not seek, so every tick read all ~36k owner
      -- photos from idx_vehicle_images_capture_ledger (keyed on taken_at, not created_at) and sorted them; 20 of 22
      -- timeouts were here. Now: cursor into variables, then per owner a seek on idx_vehicle_images_user_created
      -- (user_id, created_at) that reads about v_scan entries. With no user_ids configured, the old scan runs.
      select st.cursor_created_at, st.cursor_id into v_bf_at, v_bf_id
        from public.image_stage_reconciler_state st where st.lane = 'backfill';
      if v_users is not null then
        select coalesce(array_agg(x.id order by x.created_at, x.id), '{}') into v_cand from (
          select y.id, y.created_at from unnest(v_users) u(uid)
          cross join lateral (
            select c.id, c.created_at from public.vehicle_images c
            where c.user_id = u.uid
              and (v_bf_at is null or (c.created_at >= v_bf_at and (c.created_at, c.id) > (v_bf_at, v_bf_id)))
              and c.created_at <= now() - make_interval(mins => coalesce((v_cfg ->> 'min_age_minutes')::int, 15))
            order by c.created_at asc, c.id asc limit v_scan) y
          order by y.created_at, y.id limit v_scan) x;
      else
        select coalesce(array_agg(x.id), '{}') into v_cand from (
          select c.id from public.vehicle_images c
          where c.user_id is not null
            and (v_bf_at is null or (c.created_at, c.id) > (v_bf_at, v_bf_id))
            and c.created_at <= now() - make_interval(mins => coalesce((v_cfg ->> 'min_age_minutes')::int, 15))
          order by c.created_at asc, c.id asc limit v_scan) x;
      end if;
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'reconcile_image_stages_backfill_seek_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$      -- GB-15 (2026-12-08): the cursor joined from the state table could not seek, so every tick read all ~36k owner
      -- photos from idx_vehicle_images_capture_ledger (keyed on taken_at, not created_at) and sorted them; 20 of 22
      -- timeouts were here. Now: cursor into variables, then per owner a seek on idx_vehicle_images_user_created
      -- (user_id, created_at) that reads about v_scan entries. With no user_ids configured, the old scan runs.
      select st.cursor_created_at, st.cursor_id into v_bf_at, v_bf_id
        from public.image_stage_reconciler_state st where st.lane = 'backfill';
      if v_users is not null then
        select coalesce(array_agg(x.id order by x.created_at, x.id), '{}') into v_cand from (
          select y.id, y.created_at from unnest(v_users) u(uid)
          cross join lateral (
            select c.id, c.created_at from public.vehicle_images c
            where c.user_id = u.uid
              and (v_bf_at is null or (c.created_at >= v_bf_at and (c.created_at, c.id) > (v_bf_at, v_bf_id)))
              and c.created_at <= now() - make_interval(mins => coalesce((v_cfg ->> 'min_age_minutes')::int, 15))
            order by c.created_at asc, c.id asc limit v_scan) y
          order by y.created_at, y.id limit v_scan) x;
      else
        select coalesce(array_agg(x.id), '{}') into v_cand from (
          select c.id from public.vehicle_images c
          where c.user_id is not null
            and (v_bf_at is null or (c.created_at, c.id) > (v_bf_at, v_bf_id))
            and c.created_at <= now() - make_interval(mins => coalesce((v_cfg ->> 'min_age_minutes')::int, 15))
          order by c.created_at asc, c.id asc limit v_scan) x;
      end if;
$gbq$, $gbq$      select coalesce(array_agg(x.id), '{}') into v_cand from (
        select c.id from public.vehicle_images c, public.image_stage_reconciler_state st
        where st.lane = 'backfill'
          and c.user_id is not null and (v_users is null or c.user_id = any (v_users))
          and (st.cursor_created_at is null or (c.created_at, c.id) > (st.cursor_created_at, st.cursor_id))
          and c.created_at <= now() - make_interval(mins => coalesce((v_cfg ->> 'min_age_minutes')::int, 15))
        order by c.created_at asc, c.id asc limit v_scan) x;
$gbq$);
  n := (length(d) - length(replace(d, $gbq$v_skip_max int; v_skipped int := 0; v_sk record; v_kv_version int;
  v_bf_at timestamptz; v_bf_id uuid;  -- GB-15: backfill cursor read into variables so the scan can seek$gbq$, ''))) / length($gbq$v_skip_max int; v_skipped int := 0; v_sk record; v_kv_version int;
  v_bf_at timestamptz; v_bf_id uuid;  -- GB-15: backfill cursor read into variables so the scan can seek$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'reconcile_image_stages_backfill_seek_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$v_skip_max int; v_skipped int := 0; v_sk record; v_kv_version int;
  v_bf_at timestamptz; v_bf_id uuid;  -- GB-15: backfill cursor read into variables so the scan can seek$gbq$, $gbq$v_skip_max int; v_skipped int := 0; v_sk record; v_kv_version int;$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '070d74c6fccb695623f57317ced7900d' FROM pg_proc WHERE oid = 'public.reconcile_image_stages(integer)'::regprocedure;
