-- data-backfill 2026-12-20: decode model text for every vehicle, not only vehicles sold in the last five years.
-- Defect (rows): of 53,853 live Corvette vehicles, 11,083 had a vehicle_model_text_decodes row. The other 42,770
-- (79%) carry body, trim, engine and gearbox words inside vehicles.model ('Corvette Coupe L79 327/350 4-Speed') with
-- nothing keyed. The names themselves are already curated in model_name_decodes (1,695 Corvette names).
-- Cause: vehicle_model_text_decode_tick_v1 draws its work from mv_family_sales (sales within 1,826 days), a market
-- reader's population. Unsold lots, live listings, private and older sales never enter. Its cron runs 4x a day.
-- Fix: a second, standing writer over the whole vehicles table by id, same decoder (model_text_decode_v1), same rules
-- version, same row shape; family from mv_model_family_names (every name, not only sold ones). v1 stays as is.
-- Revert: unschedule vehicle-model-text-decode-fleet; drop the function. Rows written are re-derivable folds.
SET lock_timeout = '3s';
SET statement_timeout = '110s';

CREATE OR REPLACE FUNCTION public.vehicle_model_text_decode_fleet_tick_v1(p_scan integer DEFAULT 4000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE c_sweep constant text := 'vehicle-model-text-decode-fleet';
        v_ver text; v_after uuid; v_last uuid; v_scanned int; v_n int := 0; v_t0 timestamptz := clock_timestamp();
        ids uuid[]; b text[]; fk text[]; fam text[]; txt text[];
BEGIN
  IF p_scan IS NULL OR p_scan NOT BETWEEN 1 AND 20000 THEN RAISE EXCEPTION 'scan 1..20000'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext(c_sweep)) THEN RETURN jsonb_build_object('skipped','locked'); END IF;
  INSERT INTO public.standing_sweep_cursors(sweep) VALUES (c_sweep) ON CONFLICT DO NOTHING;
  SELECT nullif(last_result->>'after','')::uuid INTO v_after FROM public.standing_sweep_cursors WHERE sweep=c_sweep FOR UPDATE;
  v_ver := public.model_text_rules_version_v1();

  CREATE TEMP TABLE IF NOT EXISTS _mtd_scan (id uuid, make text, model text, series text, trim text, title text) ON COMMIT DROP;
  TRUNCATE _mtd_scan;
  INSERT INTO _mtd_scan
  SELECT v.id, v.make, v.model, v.series, v.trim, COALESCE(v.listing_title, v.title)
    FROM public.vehicles v
   WHERE (v_after IS NULL OR v.id > v_after) AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
   ORDER BY v.id LIMIT p_scan;
  GET DIAGNOSTICS v_scanned = ROW_COUNT;
  SELECT id INTO v_last FROM _mtd_scan ORDER BY id DESC LIMIT 1;

  WITH todo AS (
    SELECT DISTINCT ON (s.id) s.id, nd.brand, nd.family_key, nd.family,
           btrim(concat_ws(' ', NULLIF(btrim(s.model), ''), NULLIF(btrim(s.series), ''), NULLIF(btrim(s.trim), ''),
                           NULLIF(btrim(s.title), ''))) AS txt
      FROM _mtd_scan s
      JOIN public.mv_model_family_names f ON f.make_l = lower(btrim(s.make)) AND f.model_l = lower(btrim(s.model))
      JOIN public.model_name_decodes nd
        ON nd.family_key = f.family_id::text AND nd.model_key = lower(btrim(s.model)) AND nd.curated
      LEFT JOIN public.vehicle_model_text_decodes x ON x.vehicle_id = s.id
     WHERE (x.vehicle_id IS NULL OR x.rules_version <> v_ver)
     ORDER BY s.id)
  SELECT array_agg(t.id ORDER BY t.id), array_agg(t.brand ORDER BY t.id), array_agg(t.family_key ORDER BY t.id),
         array_agg(t.family ORDER BY t.id), array_agg(t.txt ORDER BY t.id)
    INTO ids, b, fk, fam, txt FROM todo t WHERE t.txt <> '';

  IF ids IS NOT NULL THEN
    INSERT INTO public.vehicle_model_text_decodes AS t (vehicle_id, brand, family_key, model_text, trim_code, trim_label, trim_match,
      trim_rule_id, badge_held_by, slots, rules_version, decoded_at)
    SELECT ids[x.ord], b[x.ord], fk[x.ord], txt[x.ord],
           CASE WHEN x.badge_held_by IS NULL THEN x.slots #>> '{trim,code}' END,
           CASE WHEN x.badge_held_by IS NULL THEN x.slots #>> '{trim,label}' END,
           x.slots #>> '{trim,match}',
           CASE WHEN x.badge_held_by IS NULL THEN (x.slots #>> '{trim,rule_id}')::uuid END,
           x.badge_held_by, COALESCE(x.slots, '{}'::jsonb), v_ver, now()
      FROM public.model_text_decode_v1(b, fam, txt) x
    ON CONFLICT (vehicle_id) DO UPDATE SET
      brand = EXCLUDED.brand, family_key = EXCLUDED.family_key, model_text = EXCLUDED.model_text,
      trim_code = EXCLUDED.trim_code, trim_label = EXCLUDED.trim_label, trim_match = EXCLUDED.trim_match,
      trim_rule_id = EXCLUDED.trim_rule_id, badge_held_by = EXCLUDED.badge_held_by, slots = EXCLUDED.slots,
      rules_version = EXCLUDED.rules_version, decoded_at = EXCLUDED.decoded_at;
    GET DIAGNOSTICS v_n = ROW_COUNT;
  END IF;

  UPDATE public.standing_sweep_cursors
     SET last_result = jsonb_build_object('after', CASE WHEN v_scanned < p_scan THEN '' ELSE v_last::text END,
                                          'scanned', v_scanned, 'decoded', v_n, 'rules_version', v_ver,
                                          'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000)),
         passes = passes + CASE WHEN v_scanned < p_scan THEN 1 ELSE 0 END,
         updated_at = now()
   WHERE sweep = c_sweep;
  RETURN jsonb_build_object('scanned', v_scanned, 'decoded', v_n, 'after', v_last,
                            'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
END $function$;
COMMENT ON FUNCTION public.vehicle_model_text_decode_fleet_tick_v1(integer) IS
'Standing writer of vehicle_model_text_decodes over every live vehicle (keyset by id, cursor in standing_sweep_cursors, wraps). Family from mv_model_family_names, decode only for curated model_name_decodes names, same decoder and rules version as vehicle_model_text_decode_tick_v1 (which covers recent sales first). Added 2026-12-20 (data-backfill).';

SELECT cron.schedule('vehicle-model-text-decode-fleet', '* * * * *',
  $$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '2s'; SELECT public.vehicle_model_text_decode_fleet_tick_v1(10000);$$);
SELECT public.job_registry_register('vehicle-model-text-decode-fleet', 'data-backfill',
  'Decodes vehicles.model text (body, trim, engine, gearbox, edition tokens) into vehicle_model_text_decodes for every live vehicle; standing sweep by id.',
  50000, 60, 0.2, interval '1 hour', 0.05, 'measured 2026-12-20: 4k-row scan 4.9 s, 725 decoded', 'data-backfill thread', false, 3,
  'supabase/migrations/20261220152000_model_text_decode_whole_fleet.sql');

REVOKE ALL ON FUNCTION public.vehicle_model_text_decode_fleet_tick_v1(integer) FROM PUBLIC, anon, authenticated, service_role;
