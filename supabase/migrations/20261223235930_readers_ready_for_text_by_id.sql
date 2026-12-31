-- get_effective_observations and vehicle_profile_read: on a database built from main, the bodies 20261224010000 expects.
--
-- WHY THIS NUMBER. 20261224010000 checks the md5 of both and has been applied, so it is not edited.
--   get_effective_observations: production had one more edit by hand, in no file: the kinds are cast once to the enum, and
--     the plan is forced. It is recorded here.
--   vehicle_profile_read: 20261223182700 says why file order and production's order differ. For 20261224010000 the function
--     stands at the body it was written from, and 20261224010100 puts the current one back.
-- PRODUCTION: nothing is written. 20261224010000 has run there, and this file leaves both functions.
-- Undo: supabase/sql/revert_20261223235930_readers_ready_for_text_by_id.sql
-- Contract: supabase/sql/test_replay_reader_gaps.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $effective$
DECLARE
  v_fn constant regprocedure := 'public.get_effective_observations(uuid,numeric,text[])'::regprocedure;
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       'b6c6b6668d4ba86db6eeef1949475e79',  -- main before this file: 20261223020000
       'a7060c242afed039173e3f2a27094c96',  -- recorded here
       'c8e39d3ade57e19e40427171e20ec9e9'  -- 20261224010000, and production on 2026-12-24
     ) THEN
    RAISE EXCEPTION 'get_effective_observations is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 <> 'b6c6b6668d4ba86db6eeef1949475e79' THEN RETURN; END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, $was$ STABLE$was$,
        $now$ STABLE
 SET plan_cache_mode TO 'force_generic_plan'$now$),
    (2, $was$AS $function$$was$,
        $now$AS $function$
DECLARE
  v_kinds public.observation_kind[];$now$),
    (3, $was$BEGIN$was$,
        $now$BEGIN
  IF p_kinds IS NOT NULL THEN
    SELECT coalesce(array_agg(k::public.observation_kind), '{}'::public.observation_kind[])
      INTO v_kinds
    FROM unnest(p_kinds) k
    WHERE k = ANY (enum_range(NULL::public.observation_kind)::text[]);
  END IF;
$now$),
    (4, $was$    AND (p_kinds IS NULL OR vo.kind::text = ANY(p_kinds))$was$,
        $now$    AND (p_kinds IS NULL OR vo.kind = ANY(v_kinds))$now$)
  ) AS e(n, was, now) ORDER BY n LOOP
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION 'get_effective_observations: edit % does not match exactly once', r.n;
    END IF;
    v_def := replace(v_def, r.was, r.now);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> 'a7060c242afed039173e3f2a27094c96' THEN
    RAISE EXCEPTION 'get_effective_observations did not become the recorded body';
  END IF;
END
$effective$;

-- vehicle_profile_read. 20261224010000 is still to come exactly when get_effective_observations is at the body set above.
-- The current body is kept as vehicle_profile_read_before_20261224010000; 20261224010100 puts it back and drops the copy.
DO $profile$
DECLARE
  v_fn constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  v_md5 text;
  v_def text;
  r record;
  v_lines text[];
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       '114e1b0e480ad97e80bf5b1da50af7de',  -- main before this file: 20261222213804
       '902c767fe8eb3cb0934420db342931e6',  -- recorded by 20261222232200
       '9529fde40ab7100986fd4d89a3a15c9d',  -- 20261222232229
       '246eaa4ce50e5e61b273f76349cfb2c5',  -- 20261223013755
       '3d3c929966c4452b011436652b1fcfd3',  -- 20261223050539
       '17f67af9856a7d86710d1e85231b466b',  -- 20261223102932
       '2a87bab33cf59fd8eb6d9b9df8c34bae',  -- 20261223120238
       '72525e3ebb74c147b0fb0ceaeaa4da82',  -- 20261223123844
       'de3c97ac1b9da2bc0c0bdaa19a4ec4d6',  -- 20261223230500, which ran next on production
       '5aa147d42e40780a3e4f7d24acaf1e8e',  -- 20261224010000
       '9b83406e88d43fa50c654895fbf5ccfc',  -- 20261223182745
       '45eb9433fd8058ed2dc62e207d9b9331',  -- 20261223191212
       'c626ac1889f833bc145772d4899b8368',  -- 20261223194440
       'c479da7ae37638b119bab2ee86893763',  -- 20261223204918
       'a2f83390622d00127f3094250b10d88c',  -- 20261223231132
       '62c15b6421f53c9be3ed56707c6e5387',  -- 20261223233211
       'adb5e19148cb00ef2d79b1d2f70cd5a5'  -- 20261223233240, and production on 2026-12-24
     ) THEN
    RAISE EXCEPTION 'vehicle_profile_read is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 = 'adb5e19148cb00ef2d79b1d2f70cd5a5'
     AND (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_effective_observations(uuid,numeric,text[])'::regprocedure) <> 'a7060c242afed039173e3f2a27094c96' THEN
    RETURN;  -- 20261224010000 has run: production
  END IF;
  IF v_md5 <> 'adb5e19148cb00ef2d79b1d2f70cd5a5' THEN RETURN; END IF;
  EXECUTE replace(v_def, 'FUNCTION public.vehicle_profile_read(', 'FUNCTION public.vehicle_profile_read_before_20261224010000(');
  REVOKE ALL ON FUNCTION public.vehicle_profile_read_before_20261224010000(uuid) FROM PUBLIC, anon, authenticated, service_role;
  v_lines := string_to_array(v_def, E'\n');
  -- Last edit first, so the line numbers of the others stay true. The md5s above and below pin both bodies.
  FOR r IN SELECT * FROM (VALUES
    (985, 1, $now$          e.metadata->>'snapshot_id' opening_page,$now$),
    (995, 1, $now$            AND (NOT (e.metadata?'last_check_status') OR e.metadata->'last_check_status'='200'::jsonb) revisit_ok,$now$),
    (1039, 11, NULL::text),
    (1113, 3, $now$        SELECT a.*,r.id original,r.observed_at first_at$now$),
    (1123, 10, NULL::text),
    (1186, 331, NULL::text),
    (1527, 3, NULL::text),
    (1541, 5, NULL::text),
    (1551, 1, $now$      -- has no VIN or events. Its listing slug uses the existing lot index.$now$),
    (1557, 10, $now$      SELECT r.id,x.id FROM bat_lookup r JOIN public.vehicle_events x
        ON lower(substring(x.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
         = lower(substring(r.listing_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
      WHERE r.vin IS NULL AND r.listing_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
        AND x.source_url=rtrim(r.listing_url,'/') AND x.source_platform='bat'
        AND x.event_type='auction' AND x.event_status IN ('ended','sold') AND x.ended_at<=statement_timestamp()$now$),
    (1569, 1, $now$      SELECT q.request_id,e.id appearance,e.vehicle_id car,e.source_url url,e.ended_at,$now$),
    (1571, 6, NULL::text),
    (1580, 6, $now$        o.source_identifier,o.content_hash,v.sale_date,v.sale_price$now$),
    (1591, 14, $now$      JOIN public.vehicle_observations o ON o.vehicle_id=e.vehicle_id AND o.observed_at=e.ended_at
        AND o.kind='sale_result' AND o.source_url=e.source_url$now$),
    (1607, 1, NULL::text),
    (1632, 2, $now$        AND e.merged_from_vehicle_id IS NULL AND e.sale_truth_role IS NULL AND e.source_suspect IS NULL$now$),
    (1636, 14, $now$        AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL$now$),
    (1651, 0, $now$        AND coalesce(e.currency_code,'USD')='USD' AND coalesce(a.currency_code,'USD')='USD'$now$),
    (1654, 3, $now$        AND ((a.outcome='sold' AND e.event_status='sold' AND e.sold_at=e.ended_at$now$),
    (1684, 1, NULL::text),
    (1689, 25, $now$                  (s.ended_at IS NULL OR s.event_status IN ('active','live')))))$now$),
    (1716, 6, NULL::text),
    (1723, 1, NULL::text),
    (1726, 13, NULL::text),
    (1740, 2, NULL::text),
    (1746, 5, $now$      SELECT b.*,to_char(b.close_local,'YYYY-MM-DD') AS on_day
      FROM bat_unique b
      WHERE b.msg->>'post'=b.native_post AND b.msg->>'id' ~ '^[1-9][0-9]+$'$now$),
    (1754, 2, $now$        AND b.msg->>'timestamp'=extract(epoch FROM b.ended_at)::bigint::text$now$),
    (1758, 1, $now$             THEN b.received::timestamptz BETWEEN b.ended_at-interval '1 minute' AND statement_timestamp() END$now$),
    (1760, 2, $now$           ||to_char(b.close_local,'MM/DD/YY')||CASE b.outcome WHEN 'sold' THEN ' for USD [$]' ELSE ' at USD [$]' END$now$),
    (1765, 1, $now$      SELECT b.*,jsonb_build_object('value',b.amount,'unit','USD','source',jsonb_build_object($now$),
    (1767, 1, $now$            'observed_at',b.ended_at,'trust',CASE b.outcome WHEN 'sold' THEN 0.9 ELSE 0.7 END) AS claim,$now$),
    (1773, 5, $now$            'tracker_id',b.tracker,'vehicle_id',b.car),$now$),
    (1780, 1, $now$              'on',b.on_day,'at',b.ended_at,'amount',b.amount,'currency','USD'),$now$),
    (1783, 3, $now$            THEN jsonb_build_object('prior_sale',pc.claim) ELSE '{}'::jsonb END AS doc$now$),
    (1787, 18, NULL::text),
    (1814, 1, $now$            AND rtrim(pc.claim#>>'{source,url}','/')<>b.url AND EXISTS (
              SELECT FROM public.vehicle_events prior WHERE prior.vehicle_id=b.car AND prior.event_status='sold'
                AND prior.source_url=pc.claim#>>'{source,url}' AND prior.final_price=(pc.claim->>'value')::numeric
                AND prior.ended_at<b.ended_at AND (prior.ended_at AT TIME ZONE 'UTC')::date=
                 ((pc.claim->>'observed_at')::timestamptz AT TIME ZONE 'UTC')::date
                AND prior.duplicate_of_event_id IS NULL AND prior.merged_from_vehicle_id IS NULL
                AND prior.identity_check IS DISTINCT FROM 'mismatch' AND prior.source_suspect IS NULL
                AND prior.sale_truth_role IS DISTINCT FROM 'duplicate' AND prior.metadata->>'withdrawn_at' IS NULL
                AND prior.price_basis_conflict IS NOT TRUE AND coalesce(prior.currency_code,'USD')='USD'
                AND prior.metadata->'episode_supersessions' IS NULL)))$now$)
  ) AS e(first_line, dropped, now) ORDER BY first_line DESC LOOP
    v_lines := v_lines[:r.first_line - 1] || coalesce(string_to_array(r.now, E'\n'), '{}') || v_lines[r.first_line + r.dropped:];
  END LOOP;
  v_def := array_to_string(v_lines, E'\n');
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '5aa147d42e40780a3e4f7d24acaf1e8e' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not become the recorded body';
  END IF;
END
$profile$;

COMMIT;
