-- The trim badge read from each sale's own text, not only its model name (20261210094100).
-- 20261210093100 decodes the model *name*; a sale whose name is bare ("Camaro") but whose listing says "Z/28" was shown
-- unbadged (Camaro trim axis 58.4% unbadged by name alone vs 39.4% with the sale text, read-only 2026-12-10).
--   table   vehicle_model_text_decodes: one row per vehicle with a dated sale in a family that has a trim vocabulary;
--           model_text = model + series + trim + listing title (the witness text), decoded by model_text_decode_v1.
--   writer  vehicle_model_text_decode_tick_v1, cron vehicle-model-text-decode every 2 minutes (1,200 vehicles a tick).
--   reader  treemap_family_sales [6]: the name's badge first, else the sale text's; a tribute word in either holds it.
-- Rebuilt on the live treemap_family_sales body of 20261210093300.
-- Revert: cron.unschedule('vehicle-model-text-decode'); re-run the treemap_family_sales block of 20261210093300;
--         DROP FUNCTION vehicle_model_text_decode_tick_v1(integer); DROP TABLE vehicle_model_text_decodes.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.vehicle_model_text_decodes (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  brand text NOT NULL,
  family_key text NOT NULL,
  model_text text NOT NULL,
  trim_code text, trim_label text, trim_match text,
  trim_rule_id uuid REFERENCES public.vehicle_decode_rules(id),
  badge_held_by text,
  slots jsonb NOT NULL DEFAULT '{}'::jsonb,
  rules_version text NOT NULL,
  decoded_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS vehicle_model_text_decodes_family ON public.vehicle_model_text_decodes (brand, family_key);
ALTER TABLE public.vehicle_model_text_decodes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS vehicle_model_text_decodes_public_read ON public.vehicle_model_text_decodes;
CREATE POLICY vehicle_model_text_decodes_public_read ON public.vehicle_model_text_decodes FOR SELECT TO anon, authenticated USING (true);
REVOKE ALL ON public.vehicle_model_text_decodes FROM anon, authenticated;
GRANT SELECT ON public.vehicle_model_text_decodes TO anon, authenticated;
COMMENT ON TABLE public.vehicle_model_text_decodes IS
  'vehicle_model_text_decodes_v1 (20261210094100): one row per vehicle with a dated sale (mv_family_sales, 5 years) in a '
  'family with a trim vocabulary (model_name_decodes.curated): its sale text (model, series, trim, listing title) decoded '
  'by model_text_decode_v1 into slot tokens; trim columns typed, every slot in slots (code, label, match, rule_id). '
  'Derived and replaceable: written only by vehicle_model_text_decode_tick_v1 (cron vehicle-model-text-decode).';

CREATE OR REPLACE FUNCTION public.vehicle_model_text_decode_tick_v1(p_limit integer DEFAULT 1200)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE v_ver text; v_n int := 0; v_t0 timestamptz := clock_timestamp();
        ids uuid[]; b text[]; fk text[]; fam text[]; txt text[];
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 5000 THEN RAISE EXCEPTION 'vehicle_model_text_decode_tick_v1: limit 1..5000'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext('vehicle_model_text_decode_tick_v1')) THEN
    RETURN jsonb_build_object('skipped', 'another tick holds the lock');
  END IF;
  v_ver := public.model_text_rules_version_v1();
  -- families first, then names by hash: driving from the ~7k curated names into mv_family_sales by index re-read each
  -- family's sales once per name (>200 s); this shape reads them once (2.1 s on 2026-12-10)
  WITH fam AS (
    SELECT DISTINCT d.brand, d.family_key FROM public.model_name_decodes d WHERE d.curated),
  cs AS MATERIALIZED (
    SELECT s.vehicle_id, s.brand, s.family_key, s.model, s.sale_date
      FROM public.mv_family_sales s JOIN fam f ON f.brand = s.brand AND f.family_key = s.family_key
     WHERE s.sale_date > current_date - 1826 AND s.sale_date <= current_date),
  todo AS MATERIALIZED (
    SELECT cs.vehicle_id, cs.brand, cs.family_key, nd.family, cs.model
      FROM cs
      JOIN public.model_name_decodes nd
        ON nd.brand = cs.brand AND nd.family_key = cs.family_key AND nd.model_key = lower(btrim(COALESCE(cs.model, ''))) AND nd.curated
      LEFT JOIN public.vehicle_model_text_decodes x ON x.vehicle_id = cs.vehicle_id
     WHERE x.vehicle_id IS NULL OR x.rules_version <> v_ver
     ORDER BY cs.sale_date DESC, cs.vehicle_id
     LIMIT p_limit),
  one AS (
    SELECT DISTINCT ON (t.vehicle_id) t.vehicle_id, t.brand, t.family_key, t.family,
           btrim(concat_ws(' ', COALESCE(NULLIF(btrim(t.model), ''), v.model), NULLIF(btrim(v.series), ''),
                           NULLIF(btrim(v.trim), ''), NULLIF(btrim(COALESCE(v.listing_title, v.title)), ''))) AS txt
      FROM todo t LEFT JOIN public.vehicles v ON v.id = t.vehicle_id
     ORDER BY t.vehicle_id)
  SELECT array_agg(o.vehicle_id ORDER BY o.vehicle_id), array_agg(o.brand ORDER BY o.vehicle_id),
         array_agg(o.family_key ORDER BY o.vehicle_id), array_agg(o.family ORDER BY o.vehicle_id),
         array_agg(o.txt ORDER BY o.vehicle_id)
    INTO ids, b, fk, fam, txt FROM one o WHERE o.txt <> '';
  IF ids IS NULL THEN
    RETURN jsonb_build_object('decoded', 0, 'rules_version', v_ver, 'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
  END IF;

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
  RETURN jsonb_build_object('decoded', v_n, 'rules_version', v_ver, 'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
END $function$;
REVOKE ALL ON FUNCTION public.vehicle_model_text_decode_tick_v1(integer) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.treemap_family_sales(p_brand text, p_family_key text, p_limit integer DEFAULT 12000)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH target_keys AS (
    SELECT p_family_key AS family_key
    UNION
    SELECT DISTINCT m.family_key
    FROM public.mv_family_market m
    WHERE m.brand = p_brand
      AND EXISTS (
        SELECT 1
        FROM public.mv_family_market u
        WHERE u.brand = p_brand
          AND u.family_key = p_family_key
          AND u.family = 'Pickup'
      )
      AND (
        (p_brand = 'Chevrolet' AND m.family IN (
          'Pickup', '3100', '3600', '3800', 'Apache', 'Cameo',
          'C10', 'K10', 'C20', 'K20', 'C30', 'K30',
          'C1500', 'K1500', '454 SS', 'C2500', 'K2500', 'C3500', 'K3500', '3500',
          'S10', 'S-10 Pickup', 'Colorado', 'Avalanche', 'SSR', 'LUV', 'Silverado'
        ))
        OR (p_brand = 'GMC' AND m.family IN (
          'Pickup', 'C1500', 'K1500', 'Sierra', 'Syclone',
          'Sonoma', 'S15 Pickup', 'C2500', 'K2500', 'C3500', 'K3500', 'Canyon', 'Hummer EV Pickup'
        ))
        OR (p_brand = 'Ford' AND m.family IN (
          'Pickup', 'F-1', 'F-100', 'F-150', 'F-250', 'F-350', 'F-450', 'Ranger'
        ))
      )
  ),
  raw_w AS (
    SELECT s.vehicle_id, s.sale_date, s.usd, s.source, s.year, s.model, s.family_key
    FROM public.mv_family_sales s
    JOIN target_keys tk ON tk.family_key = s.family_key
    WHERE s.brand = p_brand
      AND s.sale_date > current_date - 1826
      AND s.sale_date <= current_date
    UNION
    SELECT s.vehicle_id, s.sale_date, s.usd, s.source, s.year, s.model, s.family_key
    FROM public.mv_family_sales s
    WHERE p_brand IN ('Chevrolet', 'GMC')
      AND s.brand = p_brand
      AND s.sale_date > current_date - 1826
      AND s.sale_date <= current_date
      AND (
        (
          p_brand = 'Chevrolet'
          AND EXISTS (
            SELECT 1 FROM public.mv_family_market u
            WHERE u.brand = p_brand AND u.family_key = p_family_key AND u.family = 'Silverado'
          )
          AND s.model ILIKE '%silverado%'
        )
        OR (
          p_brand = 'GMC'
          AND EXISTS (
            SELECT 1 FROM public.mv_family_market u
            WHERE u.brand = p_brand AND u.family_key = p_family_key AND u.family = 'Sierra'
          )
          AND s.model ILIKE '%sierra%'
        )
      )
  ),
  step1 AS (
    SELECT DISTINCT ON (
      s.usd,
      s.source,
      COALESCE(s.year, 0),
      CASE
        WHEN s.source = 'Barrett-Jackson'
          AND v.primary_image_url IS NOT NULL
          AND btrim(v.primary_image_url) <> ''
        THEN 'bj-img:' || lower(regexp_replace(btrim(v.primary_image_url), '\?.*$', ''))
        WHEN s.source IN ('Bring a Trailer', 'Mecum', 'Bonhams')
          OR to_char(s.sale_date, 'MM-DD') <> '01-01'
        THEN 'dt:' || s.sale_date::text
        ELSE 'id:' || s.vehicle_id::text
      END
    )
      s.vehicle_id,
      s.sale_date,
      s.usd,
      s.source,
      s.year,
      -- Enrich model string with series / trim / body_style / listing_title when raw model lacks those tokens
      btrim(
        COALESCE(NULLIF(btrim(s.model), ''), NULLIF(btrim(v.model), ''), '')
        || CASE
             WHEN v.series IS NOT NULL AND btrim(v.series) <> ''
                  AND position(lower(btrim(v.series)) in lower(COALESCE(s.model, ''))) = 0
             THEN ' ' || btrim(v.series)
             ELSE ''
           END
        || CASE
             WHEN v.trim IS NOT NULL AND btrim(v.trim) <> ''
                  AND position(lower(btrim(v.trim)) in lower(COALESCE(s.model, '') || ' ' || COALESCE(v.series, ''))) = 0
             THEN ' ' || btrim(v.trim)
             ELSE ''
           END
        || CASE
             WHEN v.body_style IS NOT NULL AND btrim(v.body_style) <> ''
                  AND lower(btrim(v.body_style)) NOT IN ('truck', 'pickup', 'car', 'cars', 'other', 'subcompact cars', 'compact cars')
                  AND position(lower(btrim(v.body_style)) in lower(COALESCE(s.model, '') || ' ' || COALESCE(v.series, '') || ' ' || COALESCE(v.trim, ''))) = 0
             THEN ' ' || btrim(v.body_style)
             ELSE ''
           END
        || CASE
             WHEN COALESCE(v.listing_title, v.title) IS NOT NULL
                  AND length(COALESCE(s.model, '')) <= 18
             THEN ' · ' || btrim(COALESCE(v.listing_title, v.title))
             ELSE ''
           END
      ) AS model,
      -- model_text_decode_v1 (20261210093300): the badge keyed from the model text of a family with a trim vocabulary;
      -- '' = decoded and unbadged, NULL = not decoded or no vocabulary for the family
      -- 20261210094100: the badge from the name (model_name_decodes) first, else from the sale's own text
      -- (vehicle_model_text_decodes: model, series, trim, listing title); a tribute word in either holds it ('')
      CASE WHEN d.curated THEN
        CASE WHEN d.badge_held_by IS NOT NULL OR vx.badge_held_by IS NOT NULL THEN ''
             ELSE coalesce(d.trim_label, vx.trim_label, '') END
      END AS trim_badge,
      d.sub_model,
      v.vin,
      v.primary_image_url
    FROM raw_w s
    LEFT JOIN public.vehicles v ON v.id = s.vehicle_id
    LEFT JOIN public.vehicle_model_text_decodes vx ON vx.vehicle_id = s.vehicle_id
    LEFT JOIN public.model_name_decodes d
      ON d.brand = p_brand AND d.family_key = s.family_key AND d.model_key = lower(btrim(COALESCE(s.model, '')))
    ORDER BY
      s.usd DESC,
      s.source,
      COALESCE(s.year, 0),
      CASE
        WHEN s.source = 'Barrett-Jackson'
          AND v.primary_image_url IS NOT NULL
          AND btrim(v.primary_image_url) <> ''
        THEN 'bj-img:' || lower(regexp_replace(btrim(v.primary_image_url), '\?.*$', ''))
        WHEN s.source IN ('Bring a Trailer', 'Mecum', 'Bonhams')
          OR to_char(s.sale_date, 'MM-DD') <> '01-01'
        THEN 'dt:' || s.sale_date::text
        ELSE 'id:' || s.vehicle_id::text
      END,
      (v.primary_image_url IS NOT NULL AND btrim(v.primary_image_url) <> '') DESC,
      (v.vin IS NOT NULL AND length(btrim(v.vin)) >= 5) DESC,
      s.sale_date DESC,
      s.vehicle_id
  ),
  deduped AS (
    SELECT DISTINCT ON (
      s.source,
      s.sale_date,
      s.usd,
      COALESCE(s.year, 0),
      CASE
        WHEN s.vin IS NOT NULL AND length(btrim(s.vin)) >= 5
        THEN 'vin:' || upper(btrim(s.vin))
        WHEN s.primary_image_url IS NOT NULL
          AND btrim(s.primary_image_url) <> ''
          AND s.primary_image_url !~* '(placeholder|default|no[-_]?image|blank)'
        THEN 'img:' || lower(regexp_replace(btrim(s.primary_image_url), '\?.*$', ''))
        ELSE 'id:' || s.vehicle_id::text
      END
    )
      s.vehicle_id,
      s.sale_date,
      s.usd,
      s.source,
      s.year,
      s.model,
      s.trim_badge,
      s.sub_model
    FROM step1 s
    ORDER BY
      s.source,
      s.sale_date,
      s.usd,
      COALESCE(s.year, 0),
      CASE
        WHEN s.vin IS NOT NULL AND length(btrim(s.vin)) >= 5
        THEN 'vin:' || upper(btrim(s.vin))
        WHEN s.primary_image_url IS NOT NULL
          AND btrim(s.primary_image_url) <> ''
          AND s.primary_image_url !~* '(placeholder|default|no[-_]?image|blank)'
        THEN 'img:' || lower(regexp_replace(btrim(s.primary_image_url), '\?.*$', ''))
        ELSE 'id:' || s.vehicle_id::text
      END,
      (s.primary_image_url IS NOT NULL AND btrim(s.primary_image_url) <> '') DESC,
      s.vehicle_id
  ),
  page AS (
    SELECT *
    FROM deduped
    ORDER BY sale_date DESC, vehicle_id
    LIMIT LEAST(GREATEST(p_limit, 1), 15000)
  )
  SELECT jsonb_build_object(
    'n', (SELECT count(*) FROM deduped),
    'returned', (SELECT count(*) FROM page),
    'truncated', (SELECT count(*) FROM deduped) > (SELECT count(*) FROM page),
    'window_from', current_date - 1825,
    'rows', COALESCE((
      SELECT jsonb_agg(jsonb_build_array(vehicle_id, sale_date, usd, source, year, model, trim_badge, sub_model) ORDER BY sale_date DESC, vehicle_id)
      FROM page
    ), '[]'::jsonb)
  );
$function$;

SELECT cron.schedule('vehicle-model-text-decode', '*/2 * * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '2s'; SELECT public.vehicle_model_text_decode_tick_v1(1200);$c$);
