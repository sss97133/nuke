-- A filed upload may itself point to the unfiled picture as its original.
-- Never create a second edge back to the upload. Protect both directions
-- of the existing exact-copy writer. The other writers have different
-- before-images and their own reversal functions on this same log.
-- Revert code only with the two definitions from 20261113120500. No batch
-- runs here. Existing links, testimony, access and file visibility stay put.
BEGIN;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 650 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');
DO $guard$
DECLARE
  writer regprocedure := 'public.capture_exact_copy_v1(uuid,uuid,uuid[],boolean,integer)'::regprocedure;
  undo regprocedure := 'public.capture_exact_copy_revert_v1(uuid)'::regprocedure;
  saved text := 'c510badc62adc1faad5ad5dba13f3373';
  reverted text := 'ba8a9c372defb216a52f2aa7c2f4ddfe';
  w text := pg_get_functiondef(writer);
  u text := pg_get_functiondef(undo);
BEGIN
  IF (SELECT count(*) FROM pg_proc WHERE oid IN (writer,undo) AND prosecdef AND provolatile='v'
       AND NOT has_function_privilege('authenticated',oid,'execute')
       AND NOT has_function_privilege('anon',oid,'execute')
       AND has_function_privilege('service_role',oid,'execute'))<>2
     OR NOT EXISTS (SELECT FROM pg_attribute WHERE attrelid='public.capture_exact_copy_log'::regclass
          AND attname='writer' AND attnotnull AND NOT attisdropped) THEN
    RAISE EXCEPTION 'Check the private copy writers and shared log';
  END IF;
  IF (SELECT md5(prosrc)=saved FROM pg_proc WHERE oid=writer)
     AND (SELECT md5(prosrc)=reverted FROM pg_proc WHERE oid=undo) THEN RETURN; END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=writer) IS DISTINCT FROM '9ed4967a28266c3146a3ea3150c8c7b0'
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid=undo) IS DISTINCT FROM '5718e6b80f6b8f4417fc777ce43423af' THEN
    RAISE EXCEPTION 'Check the active exact copy and revert logic';
  END IF;

  w := replace(w,'DECLARE v jsonb;', 'DECLARE v jsonb; selected jsonb; original_ambiguities integer;');
  w := replace(w,'  IF EXISTS (SELECT 1 FROM capture_exact_copy_log', $new$
  IF p_dry IS FALSE THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('capture-exact-run:'||p_run,0));
  END IF;
  IF EXISTS (SELECT 1 FROM capture_exact_copy_log$new$);
  w := replace(w,'  WITH c AS (', $new$  FOR pass IN 1..2 LOOP
  WITH c AS ($new$);
  w := replace(w,'vi.id, vi.file_hash, vi.is_duplicate','vi.id, vi.file_hash, vi.file_size, vi.is_duplicate');
  w := replace(w,'AND NOT (coalesce(vi.is_duplicate, false) AND vi.duplicate_of IS NOT NULL)',
    $new$AND vi.is_duplicate IS NOT TRUE AND vi.duplicate_of IS NULL
      AND vi.is_superseded IS NOT TRUE AND vi.superseded_by IS NULL
      AND vi.is_sensitive IS FALSE AND vi.file_hash ~ '^[0-9a-f]{64}$'
      AND vi.file_size>0 AND nullif(btrim(vi.image_url),'') IS NOT NULL
      AND vi.vision_gate_status::text NOT IN ('rejected','rejected_misattributed')$new$);
  -- Only selected pairs need the source hold lookup, not the entire library.
  w := replace(w,'FILTER (WHERE original_id IS NOT NULL AND n_vehicles = 1)',
    $new$FILTER (WHERE CASE WHEN original_id IS NOT NULL AND n_vehicles=1
                           THEN public.vehicle_image_holds_wrong_bytes(id) IS FALSE ELSE false END)$new$);
  w := replace(w,'AND NOT coalesce(f.is_sensitive, false) AND f.vision_gate_status::text IS DISTINCT FROM ''rejected_personal''',
    $new$AND f.vision_gate_status::text='approved' AND f.is_sensitive IS FALSE
          AND f.is_duplicate IS NOT TRUE AND f.duplicate_of IS NULL
          AND f.is_superseded IS NOT TRUE AND f.superseded_by IS NULL
          AND f.file_size=c.file_size AND nullif(btrim(f.image_url),'') IS NOT NULL
          AND public.vehicle_image_holds_wrong_bytes(f.id) IS FALSE$new$);
  w := replace(w,'  IF p_dry THEN', $new$  IF pass=2 THEN
    IF selected IS DISTINCT FROM v->'ok' THEN
      RETURN jsonb_build_object('run_id',p_run,'halted',true,'reason','changed_before_lock');
    END IF;
    n_amb := original_ambiguities;
    EXIT;
  END IF;
  IF p_dry IS NOT FALSE THEN$new$);
  w := replace(w,'  INSERT INTO capture_exact_copy_log', $new$  -- Only selected edges are locked. Lock endpoints once in deterministic
  -- order, then re-evaluate the exact same test on the bounded subset.
  IF n_ok=0 THEN EXIT; END IF;
  original_ambiguities := n_amb;
  selected := v->'ok';
  p_only := ARRAY(SELECT (x->>'image_id')::uuid FROM jsonb_array_elements(selected) x);
  PERFORM FROM public.vehicle_images WHERE id=ANY(p_only ||
    ARRAY(SELECT (x->>'original_id')::uuid FROM jsonb_array_elements(selected) x))
    ORDER BY id FOR UPDATE;
  END LOOP;
  INSERT INTO capture_exact_copy_log$new$);
  w := replace(w,'WHERE l.run_id = p_run AND vi.id = l.image_id',
    'WHERE l.writer=''capture_exact_copy_v1'' AND l.run_id = p_run AND vi.id = l.image_id');
  w := replace(w,'  GET DIAGNOSTICS n_done = ROW_COUNT;', $new$  GET DIAGNOSTICS n_done = ROW_COUNT;
  IF n_done<>n_ok THEN RAISE EXCEPTION 'Exact copy receipt mismatch'; END IF;$new$);

  -- Changed links remain outstanding. An unrelated or superseding operation
  -- cannot be undone by this run. Keep both log and edge on failure.
  u := replace(u, E'DECLARE n int;\nBEGIN', $new$DECLARE n int;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('capture-exact-run:'||p_run,0));
  WITH restored AS ($new$);
  u := replace(u,$old$AND vi.duplicate_of = l.original_id;
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE capture_exact_copy_log SET reverted_at = now() WHERE run_id = p_run AND reverted_at IS NULL;$old$,
    $new$AND vi.duplicate_of = l.original_id
    AND l.writer='capture_exact_copy_v1' AND vi.is_duplicate IS TRUE
    AND vi.user_id=l.user_id AND vi.file_hash=l.file_hash AND vi.vehicle_id IS NULL
    AND vi.is_superseded IS NOT TRUE AND vi.superseded_by IS NULL
    AND NOT EXISTS (SELECT FROM capture_exact_copy_log later
      WHERE later.image_id=l.image_id AND later.run_id<>l.run_id
        AND later.created_at>=l.created_at AND later.reverted_at IS NULL)
    RETURNING vi.id
  )
  UPDATE capture_exact_copy_log l SET reverted_at=now() FROM restored r
    WHERE l.run_id=p_run AND l.image_id=r.id AND l.writer='capture_exact_copy_v1' AND l.reverted_at IS NULL;
  GET DIAGNOSTICS n = ROW_COUNT;$new$);
  EXECUTE w;
  EXECUTE u;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=writer) IS DISTINCT FROM saved
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid=undo) IS DISTINCT FROM reverted THEN
    RAISE EXCEPTION 'Unexpected new bodies % %', (SELECT md5(prosrc) FROM pg_proc WHERE oid=writer),
      (SELECT md5(prosrc) FROM pg_proc WHERE oid=undo);
  END IF;
END $guard$;
COMMIT;
