-- Undo of 20261223235930_readers_ready_for_text_by_id.sql.
-- Each body goes back only if it is still the one that file set. Production never took that step, so nothing changes there.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $profile$
DECLARE
  v_kept constant regprocedure := to_regprocedure('public.vehicle_profile_read_before_20261224010000(uuid)');
BEGIN
  IF v_kept IS NULL THEN RETURN; END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_profile_read(uuid)'::regprocedure) <> '5aa147d42e40780a3e4f7d24acaf1e8e' THEN
    RAISE EXCEPTION 'vehicle_profile_read is not the body 20261223235930 set';
  END IF;
  EXECUTE replace(pg_get_functiondef(v_kept), 'FUNCTION public.vehicle_profile_read_before_20261224010000(', 'FUNCTION public.vehicle_profile_read(');
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_profile_read(uuid)'::regprocedure) <> 'adb5e19148cb00ef2d79b1d2f70cd5a5' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not go back to the kept body';
  END IF;
  DROP FUNCTION public.vehicle_profile_read_before_20261224010000(uuid);
END
$profile$;

DO $effective$
DECLARE
  v_fn constant regprocedure := 'public.get_effective_observations(uuid,numeric,text[])'::regprocedure;
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 <> 'a7060c242afed039173e3f2a27094c96' THEN
    RAISE NOTICE 'get_effective_observations is not at the body this file set (md5 %), left as it is', v_md5;
    RETURN;
  END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, $was$ STABLE
 SET plan_cache_mode TO 'force_generic_plan'$was$,
        $now$ STABLE$now$),
    (2, $was$AS $function$
DECLARE
  v_kinds public.observation_kind[];$was$,
        $now$AS $function$$now$),
    (3, $was$BEGIN
  IF p_kinds IS NOT NULL THEN
    SELECT coalesce(array_agg(k::public.observation_kind), '{}'::public.observation_kind[])
      INTO v_kinds
    FROM unnest(p_kinds) k
    WHERE k = ANY (enum_range(NULL::public.observation_kind)::text[]);
  END IF;
$was$,
        $now$BEGIN$now$),
    (4, $was$    AND (p_kinds IS NULL OR vo.kind = ANY(v_kinds))$was$,
        $now$    AND (p_kinds IS NULL OR vo.kind::text = ANY(p_kinds))$now$)
  ) AS e(n, was, now) ORDER BY n LOOP
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION 'get_effective_observations: edit % does not match exactly once', r.n;
    END IF;
    v_def := replace(v_def, r.was, r.now);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> 'b6c6b6668d4ba86db6eeef1949475e79' THEN
    RAISE EXCEPTION 'get_effective_observations did not go back to the recorded body';
  END IF;
END
$effective$;

COMMIT;
