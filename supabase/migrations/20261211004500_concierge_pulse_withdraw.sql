-- concierge_pulse: a source can withdraw a pulse it no longer publishes, without deleting it.
--
-- A source that lands whole files (the St Barth utility-outage feed rewrites outages.csv every 2 h and drops rows its
-- parser later rejects) needs its absences mirrored. withdrawn_at marks a pulse its source no longer carries; the row
-- stays. concierge_withdraw_pulse(prefix, keep) withdraws the live pulses under one event_key prefix that are not in
-- keep, refusing to withdraw more than half of them in one call (an empty or truncated file is a failed fetch, not a
-- mass cancellation). concierge_land_pulse clears withdrawn_at when a withdrawn key is landed again.
-- Readers of concierge_pulse filter withdrawn_at IS NULL.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

BEGIN;

ALTER TABLE public.concierge_pulse ADD COLUMN withdrawn_at timestamptz;
COMMENT ON COLUMN public.concierge_pulse.withdrawn_at IS 'When its source stopped carrying this pulse (concierge_withdraw_pulse); null while published. Readers filter withdrawn_at IS NULL.';

CREATE OR REPLACE FUNCTION public.concierge_land_pulse(p_rows jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_inserted int := 0;
  v_changed  int := 0;
  v_seen     int := COALESCE(jsonb_array_length(p_rows), 0);
BEGIN
  CREATE TEMP TABLE _p ON COMMIT DROP AS
  SELECT r->>'event_key' AS event_key, NULLIF(r->>'org_id','')::uuid AS org_id,
         r->>'headline' AS headline, NULLIF(r->>'note','') AS note,
         (r->>'starts_at')::timestamptz AS starts_at, (r->>'ends_at')::timestamptz AS ends_at,
         r->>'source' AS source, r->>'trust' AS trust,
         COALESCE(r->>'created_by', 'events_lander') AS created_by,
         COALESCE(ARRAY(SELECT jsonb_array_elements_text(r->'fits')), '{}'::text[]) AS fits
  FROM jsonb_array_elements(COALESCE(p_rows, '[]'::jsonb)) r;

  IF EXISTS (SELECT 1 FROM _p WHERE event_key IS NULL OR source !~ '^https?://') THEN
    RAISE EXCEPTION 'concierge_land_pulse: every row needs an event_key and a published source URL';
  END IF;

  WITH up AS (
    INSERT INTO concierge_pulse AS c (event_key, org_id, headline, note, starts_at, ends_at,
                                      source, trust, created_by, fits)
    SELECT event_key, org_id, headline, note, starts_at, ends_at, source, trust, created_by, fits FROM _p
    ON CONFLICT (event_key) WHERE event_key IS NOT NULL DO UPDATE
      SET org_id = EXCLUDED.org_id, headline = EXCLUDED.headline, note = EXCLUDED.note,
          starts_at = EXCLUDED.starts_at, ends_at = EXCLUDED.ends_at, source = EXCLUDED.source,
          trust = EXCLUDED.trust, fits = EXCLUDED.fits, withdrawn_at = NULL
      WHERE (c.org_id, c.headline, c.note, c.starts_at, c.ends_at, c.source, c.trust, c.fits, c.withdrawn_at)
        IS DISTINCT FROM
            (EXCLUDED.org_id, EXCLUDED.headline, EXCLUDED.note, EXCLUDED.starts_at, EXCLUDED.ends_at,
             EXCLUDED.source, EXCLUDED.trust, EXCLUDED.fits, NULL::timestamptz)
    RETURNING (xmax = 0) AS fresh
  )
  SELECT count(*) FILTER (WHERE fresh), count(*) FILTER (WHERE NOT fresh)
  INTO v_inserted, v_changed FROM up;

  RETURN jsonb_build_object('seen', v_seen, 'inserted', v_inserted, 'changed', v_changed,
                            'unchanged', v_seen - v_inserted - v_changed);
END;
$function$;
REVOKE ALL ON FUNCTION public.concierge_land_pulse(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.concierge_land_pulse(jsonb) TO service_role;
COMMENT ON FUNCTION public.concierge_land_pulse(jsonb) IS 'Sanctioned writer for concierge_pulse: upsert on event_key, unchanged rows left alone; a withdrawn key landed again is published again (withdrawn_at cleared). service_role only.';

CREATE FUNCTION public.concierge_withdraw_pulse(p_prefix text, p_keep text[])
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE v_live int; v_drop int; v_done int;
BEGIN
  IF p_prefix IS NULL OR length(p_prefix) < 4 OR p_prefix !~ ':$' THEN
    RAISE EXCEPTION 'concierge_withdraw_pulse: prefix must name one source, ending in a colon (e.g. sbh-util:)' USING ERRCODE = '22023';
  END IF;
  SELECT count(*), count(*) FILTER (WHERE NOT (event_key = ANY (coalesce(p_keep, '{}'))))
  INTO v_live, v_drop
  FROM concierge_pulse WHERE event_key LIKE p_prefix || '%' AND withdrawn_at IS NULL;
  IF v_drop > 0 AND v_drop * 2 > v_live THEN
    RAISE EXCEPTION 'concierge_withdraw_pulse: refusing to withdraw % of % published % pulses. Suspect a failed file, not mass cancellation.',
      v_drop, v_live, p_prefix USING ERRCODE = 'P0001';
  END IF;
  UPDATE concierge_pulse SET withdrawn_at = now()
  WHERE event_key LIKE p_prefix || '%' AND withdrawn_at IS NULL AND NOT (event_key = ANY (coalesce(p_keep, '{}')));
  GET DIAGNOSTICS v_done = ROW_COUNT;
  RETURN jsonb_build_object('published', v_live, 'withdrawn', v_done);
END;
$function$;
REVOKE ALL ON FUNCTION public.concierge_withdraw_pulse(text, text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.concierge_withdraw_pulse(text, text[]) TO service_role;
COMMENT ON FUNCTION public.concierge_withdraw_pulse(text, text[]) IS 'Sanctioned writer: withdraw (withdrawn_at) the published pulses under one event_key prefix that are not in p_keep, i.e. the keys a whole-file source no longer carries. Refuses to withdraw more than half at once. service_role only.';

COMMIT;

NOTIFY pgrst, 'reload schema';
