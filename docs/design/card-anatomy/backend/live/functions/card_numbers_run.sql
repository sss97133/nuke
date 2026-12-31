-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_numbers_run(p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  st public.card_number_state;
  got integer;
  last_at timestamptz;
  last_id uuid;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_numbers_run')) THEN RETURN 0; END IF;
  SELECT * INTO st FROM public.card_number_state WHERE id FOR UPDATE;

  CREATE TEMP TABLE IF NOT EXISTS _card_batch (id uuid, created_at timestamptz, make_key text, model_key text) ON COMMIT DROP;
  TRUNCATE _card_batch;
  INSERT INTO _card_batch
  SELECT v.id, v.created_at,
         CASE WHEN v.deleted_at IS NULL THEN lower(nullif(btrim(v.make), '')) END,
         CASE WHEN v.deleted_at IS NULL THEN lower(nullif(btrim(v.model), '')) END
    FROM public.vehicles v
   WHERE v.created_at >= st.watermark_at
     AND NOT (v.created_at = st.watermark_at AND v.id <= st.watermark_id)
   ORDER BY v.created_at, v.id
   LIMIT greatest(1, least(p_batch, 20000));
  GET DIAGNOSTICS got = ROW_COUNT;

  IF got = 0 THEN
    UPDATE public.card_number_state
       SET caught_up_at = coalesce(caught_up_at, now()), last_run_at = now() WHERE id;
    RETURN 0;
  END IF;

  WITH b AS (
    SELECT b.id, b.make_key, b.model_key,
           coalesce(f.total, 0) + row_number() OVER (PARTITION BY b.make_key, b.model_key ORDER BY b.created_at, b.id) AS n
      FROM _card_batch b
      LEFT JOIN public.card_number_families f ON f.make_key = b.make_key AND f.model_key = b.model_key
     WHERE b.make_key IS NOT NULL AND b.model_key IS NOT NULL
  ), ins AS (
    INSERT INTO public.vehicle_card_numbers (vehicle_id, make_key, model_key, n)
    SELECT id, make_key, model_key, n FROM b ORDER BY id
    ON CONFLICT (vehicle_id) DO NOTHING
    RETURNING make_key, model_key, n
  )
  INSERT INTO public.card_number_families AS f (make_key, model_key, total)
  SELECT make_key, model_key, max(n) FROM ins GROUP BY 1, 2
  ON CONFLICT (make_key, model_key) DO UPDATE SET total = greatest(f.total, excluded.total), updated_at = now();

  SELECT created_at, id INTO last_at, last_id FROM _card_batch ORDER BY created_at DESC, id DESC LIMIT 1;
  UPDATE public.card_number_state
     SET watermark_at = last_at, watermark_id = last_id, numbered = numbered + got, last_run_at = now(),
         caught_up_at = CASE WHEN got < p_batch THEN coalesce(caught_up_at, now()) ELSE caught_up_at END
   WHERE id;
  RETURN got;
END;
$function$
