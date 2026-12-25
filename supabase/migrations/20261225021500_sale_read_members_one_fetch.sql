-- sale_read_fold_members asks for its vehicle pages together instead of one after another.
--
-- vehicle_sale_read calls it twice, and nearly all of a cold read went into one primary-key read of public.vehicles
-- per member of the car's family: one index page and one table page each, each waited for before the next was asked.
--   Members whose vehicle columns are read (the gearbox inside the trait span; the survivor order of rows that share
--   venue, date and amount) now come from one bitmap scan, which asks for their table pages together.
--   Every other member only has to be public and present. idx_vehicles_id_public_active_price_cov answers that without
--   touching the table. A large family still asks the make and year index first, at member_gate_index_min_n as before.
--
-- Same rows, same columns, with one difference in this helper's own output: transmission is NULL for a member outside
-- the trait span, and for every member when p_span_only is true, unless the row shares its venue, date and amount with
-- another. Both callers ignore it there: sale_read_subject reads only model, and sale_read_members_base reads the
-- gearbox only inside the span. vehicle_sale_read and vehicle_sale_read_members answer the same.
--
-- Definition only: no table, row, grant or setting changes. It starts from production's definition (ba7b7605) or, on a
-- database built from this directory, from 20261223120000's (0158ac68). Any other definition stops the file.
-- Contract: supabase/sql/test_vehicle_sale_read.sql. Undo: supabase/sql/revert_20261225021500_sale_read_members_one_fetch.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
-- pg_get_functiondef qualifies a type name only when the search path does not reach it; the md5s depend on this path.
SET LOCAL search_path = "$user", public, extensions;

CREATE OR REPLACE FUNCTION pg_temp.swap_definition(p_fn text, p_from text, p_to text, p_definition text) RETURNS void
LANGUAGE plpgsql AS $swap$
DECLARE
  v_now text := md5(pg_get_functiondef(to_regprocedure(p_fn)));
BEGIN
  IF v_now = p_to THEN RETURN; END IF;  -- already there: write nothing
  IF NOT coalesce(v_now = ANY (string_to_array(p_from, ' ')), false) THEN
    RAISE EXCEPTION '% changed since this file was written (md5 %)', p_fn, coalesce(v_now, 'missing');
  END IF;
  EXECUTE p_definition;
  IF md5(pg_get_functiondef(to_regprocedure(p_fn))) IS DISTINCT FROM p_to THEN
    RAISE EXCEPTION '% did not become the reviewed definition', p_fn;
  END IF;
END $swap$;

SELECT pg_temp.swap_definition('public.sale_read_fold_members(uuid,text,text,date,date,integer,integer,boolean)', 'ba7b760523835380fe68dc84568f7fab 0158ac688bd913ee3cc2053ee2aaf963', '0fc1fe585e8aef769934954484780ef0', $def$
CREATE OR REPLACE FUNCTION public.sale_read_fold_members(p_vehicle_id uuid, p_brand text, p_family_key text, p_from date, p_to date, p_subject_year integer, p_trait_span integer, p_span_only boolean)
 RETURNS TABLE(vehicle_id uuid, model_year integer, model text, sold_on date, price numeric, venue text, in_span boolean, transmission text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET enable_nestloop TO 'off'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH prm AS MATERIALIZED (
    SELECT coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'price_floor_usd'), 1) AS floor_usd,
           coalesce((SELECT value_num FROM public.sale_read_params WHERE param_key = 'member_gate_index_min_n'), 3000) AS ix_min,
           string_to_array(coalesce((SELECT value_text FROM public.sale_read_params WHERE param_key = 'sale_twin_survivor_order'),
                                    'real_vin,primary_image,updated_at,created_at'), ',') AS survivor
  ), raw AS MATERIALIZED (
    SELECT m.vehicle_id, m.year, m.model, m.sale_date, m.usd, m.source,
           coalesce(abs(m.year - p_subject_year) <= p_trait_span, false) AS in_span,
           (m.vehicle_id = p_vehicle_id) AS is_subject
    FROM public.mv_family_sales m, prm
    WHERE m.brand = p_brand AND m.family_key = p_family_key
      AND ((m.usd >= prm.floor_usd AND m.sale_date >= p_from AND m.sale_date <= p_to) OR m.vehicle_id = p_vehicle_id)
  ), marked AS (
    SELECT r.*,
           count(*) OVER w > 1 AS twin_cand,
           bool_or(r.in_span OR r.is_subject) OVER w AS near_span
    FROM raw r
    WINDOW w AS (PARTITION BY r.source, r.sale_date, r.usd)
  ), mem AS MATERIALIZED (
    -- the survivor of a sale is chosen over every row of that sale, whatever its model year: with p_span_only the
    -- rows outside the trait span are kept while they share venue, date and amount with a row inside it, and the
    -- span is applied to the survivors at the end. The variant floor and the ladder so read one population.
    SELECT m.vehicle_id, m.year, m.model, m.sale_date, m.usd, m.source, m.in_span, m.is_subject, m.twin_cand
    FROM marked m
    WHERE NOT coalesce(p_span_only, false) OR m.near_span
  ), span AS MATERIALIZED (
    SELECT count(*) AS n, min(mem.year) AS y_lo, max(mem.year) AS y_hi FROM mem WHERE NOT mem.is_subject
  ), ix AS MATERIALIZED (
    SELECT v.id
    FROM public.vehicles v
    WHERE (SELECT span.n FROM span) >= (SELECT prm.ix_min FROM prm)
      AND lower(v.make) = lower(p_brand)
      AND v.year BETWEEN (SELECT span.y_lo FROM span) AND (SELECT span.y_hi FROM span)
      AND v.is_public AND v.deleted_at IS NULL
  ), wide AS MATERIALIZED (
    -- the vehicle's own columns, only for the members something reads them for: the gearbox inside the trait span, and
    -- the survivor order of rows that share venue, date and amount. The two lists are joined by OR on purpose: that can
    -- only run as a bitmap scan, which asks the disk for the pages together instead of one after another.
    SELECT v.id, v.transmission, v.listing_url, v.discovery_url, v.vin, v.primary_image_url, v.updated_at, v.created_at
    FROM public.vehicles v
    WHERE (v.id = ANY (ARRAY(SELECT m.vehicle_id FROM mem m WHERE m.twin_cand))
           OR v.id = ANY (ARRAY(SELECT m.vehicle_id FROM mem m
                                 WHERE m.in_span AND NOT m.twin_cand AND NOT coalesce(p_span_only, false))))
      AND v.is_public = true AND v.deleted_at IS NULL
  ), gate AS MATERIALIZED (
    -- every other member only has to be public and present: a large family asks the make and year index above, and
    -- whoever it does not vouch for is asked by id, from the index alone
    SELECT v.id
    FROM public.vehicles v
    WHERE v.id = ANY (ARRAY(SELECT m.vehicle_id FROM mem m
                             WHERE NOT (m.twin_cand OR (m.in_span AND NOT coalesce(p_span_only, false)))
                               AND NOT EXISTS (SELECT 1 FROM ix WHERE ix.id = m.vehicle_id)))
      AND v.is_public = true AND v.deleted_at IS NULL
  ), gated AS MATERIALIZED (
    SELECT m.*, w.transmission,
           CASE WHEN m.twin_cand THEN public.sale_read_sale_key(coalesce(w.listing_url, w.discovery_url)) END AS sale_key,
           (w.vin IS NOT NULL AND btrim(w.vin) <> '' AND w.vin NOT LIKE 'VIVA-%') AS real_vin,
           (w.primary_image_url IS NOT NULL) AS has_image, w.updated_at, w.created_at
    FROM mem m
    LEFT JOIN wide w ON w.id = m.vehicle_id
    LEFT JOIN gate ON gate.id = m.vehicle_id
    LEFT JOIN ix ON ix.id = m.vehicle_id
    WHERE w.id IS NOT NULL OR gate.id IS NOT NULL OR ix.id IS NOT NULL
  ), ranked AS (
    SELECT g.*,
           CASE WHEN g.twin_cand AND g.sale_key IS NOT NULL THEN
             row_number() OVER (
               PARTITION BY g.source, g.sale_date, g.usd, g.sale_key
               ORDER BY g.is_subject DESC,
                        ARRAY(SELECT coalesce(CASE c.k
                                       WHEN 'real_vin' THEN g.real_vin::integer::numeric
                                       WHEN 'primary_image' THEN g.has_image::integer::numeric
                                       WHEN 'updated_at' THEN extract(epoch FROM g.updated_at)
                                       WHEN 'created_at' THEN extract(epoch FROM g.created_at)
                                       WHEN 'oldest' THEN -extract(epoch FROM g.created_at) END, 0)
                              FROM unnest(prm.survivor) WITH ORDINALITY AS c(k, o) ORDER BY c.o) DESC,
                        g.vehicle_id)
           ELSE 1 END AS twin_rank
    FROM gated g CROSS JOIN prm
  )
  SELECT k.vehicle_id, k.year, k.model, k.sale_date, k.usd::numeric, k.source, k.in_span, k.transmission
  FROM ranked k
  WHERE k.twin_rank = 1 AND NOT k.is_subject
    AND (k.in_span OR NOT coalesce(p_span_only, false));
END;
$function$
$def$);

COMMIT;
