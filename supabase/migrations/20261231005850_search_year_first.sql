-- search_vehicles_fts: a search with a year finds its cars by make and year, not by reading every year of the model.
--
-- WHY. The first search for a car took about 7.6 s, 5.8 to 6.4 s of it in this function (request logs, 2026-12-31). The make and
-- model name index knows no year, so the year was checked on each car's own row: "1985 chevrolet camaro" read 30,367 cars
-- (22,881 blocks from disk, 7.9 s) to keep 225.
--
-- WHAT. When the search starts with a year, mv_vehicle_name_dictionary says which makes can match (any spelling), and
-- idx_vehicles_public_cohort_probe (lower(make), year) INCLUDE (id, make, model) gives those cars. Everything after the
-- candidate pool, so score and order, is unchanged. The former name lookup still runs without a year, when more than 500 makes
-- could match, and when nothing came back. No index, no table, no new grant.
-- Undo: supabase/rollbacks/20261231005850_search_year_first_down.sql. Contract: supabase/sql/test_search_year_first.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $check$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.search_vehicles_fts(text,integer,boolean,integer)'::regprocedure)
     NOT IN ('3eb9ea191eb21d717df73363b1b5e865', '4337fc8dd3d4508725e7194b7551eddf') THEN RAISE EXCEPTION 'search_vehicles_fts is not the version this change was written against; compare the live body first'; END IF;
END $check$;

CREATE OR REPLACE FUNCTION public.search_vehicles_fts(query_text text, limit_count integer DEFAULT 20, p_auto_only boolean DEFAULT true, offset_count integer DEFAULT 0)
 RETURNS TABLE(id uuid, year integer, make text, model text, vin text, status text, sale_price integer, current_value numeric, relevance real)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  c_pool CONSTANT int := 600;
  c_edges CONSTANT int := 400;
  c_text_pool CONSTANT int := 500;
  c_scan CONSTANT int := 1500;
  c_makes CONSTANT int := 500;  -- more makes than this: the words are too short to narrow anything
  raw_query text; tokens text[]; terms text[]; clean_terms text[]; n_terms int;
  pre_year boolean := false; year_val integer;
  q_text text; q_like text; q_norm text; q_after_make text; first_tok text;
  q_full text; q_rest text; q_norms text[];
  tsq_and tsquery; tsq_a tsquery; tsq_or tsquery;
  c_ids uuid[]; c_cd numeric[]; c_cm numeric[];
  k_ids uuid[] := '{}'::uuid[]; k_conf numeric[] := '{}'::numeric[];
  pool uuid[]; need bigint; term_q tsquery[]; makes text[]; named uuid[] := '{}'::uuid[];
BEGIN
  IF offset_count IS NOT NULL AND offset_count < 0 THEN RAISE EXCEPTION 'OFFSET must not be negative' USING ERRCODE = '2201X'; END IF;
  IF limit_count IS NOT NULL AND limit_count < 0 THEN RAISE EXCEPTION 'LIMIT must not be negative' USING ERRCODE = '2201W'; END IF;
  IF limit_count = 0 THEN RETURN; END IF;
  need := coalesce(offset_count, 0) + coalesce(limit_count, c_pool);

  raw_query := btrim(regexp_replace(lower(coalesce(query_text, '')), '\s*&\s*', ' ', 'g'));
  tokens := array_remove(string_to_array(raw_query, ' '), '');
  IF coalesce(cardinality(tokens), 0) = 0 THEN RETURN; END IF;
  IF cardinality(tokens) >= 2 AND tokens[1] ~ '^\d{4}$' AND tokens[1]::integer BETWEEN 1886 AND 2030 THEN
    pre_year := true; year_val := tokens[1]::integer; terms := tokens[2:];
  ELSE
    terms := tokens;
  END IF;
  n_terms := cardinality(terms);
  q_text := array_to_string(terms, ' ');
  q_like := replace(replace(replace(q_text, '\', '\\'), '%', '\%'), '_', '\_');
  q_norm := public.vic_norm(q_text);
  q_full := public.vic_norm(raw_query);
  q_rest := CASE WHEN pre_year THEN q_norm END;
  IF n_terms >= 2 THEN
    first_tok := terms[1];
    q_after_make := public.vic_norm(array_to_string(terms[2:], ' '));
  END IF;
  q_norms := array_remove(ARRAY[q_full, q_rest, q_after_make], NULL);

  SELECT array_agg(t) INTO clean_terms
    FROM (SELECT regexp_replace(t0, '[^a-z0-9]', '', 'g') t FROM unnest(terms) t0) s WHERE t <> '';
  IF clean_terms IS NOT NULL THEN
    tsq_and := to_tsquery('english', array_to_string(clean_terms, ' & '));
    tsq_a   := to_tsquery('english', array_to_string(ARRAY(SELECT c || ':A' FROM unnest(clean_terms) c), ' & '));
    tsq_or  := to_tsquery('english', array_to_string(clean_terms, ' | '));
    IF numnode(tsq_and) = 0 THEN tsq_and := NULL; tsq_a := NULL; tsq_or := NULL; END IF;
  END IF;
  -- One tsquery per query term (NULL for stop words / symbols) for coverage.
  SELECT array_agg(CASE WHEN c <> '' AND numnode(to_tsquery('english', c)) > 0 THEN to_tsquery('english', c) END ORDER BY o)
    INTO term_q
    FROM unnest(terms) WITH ORDINALITY u(t, o), LATERAL (SELECT regexp_replace(t, '[^a-z0-9]', '', 'g') c) z;

  -- Candidate edges (GIN), then (make, year) by primary key.
  IF cardinality(q_norms) > 0 THEN
    SELECT array_agg(s.vehicle_id), array_agg(s.cd), array_agg(s.cm) INTO c_ids, c_cd, c_cm
      FROM (SELECT c.vehicle_id,
                   max(c.confidence) FILTER (WHERE c.alias_norms && array_remove(ARRAY[q_full, q_rest], NULL)) AS cd,
                   max(c.confidence) FILTER (WHERE q_after_make IS NOT NULL AND c.alias_norms @> ARRAY[q_after_make]) AS cm
              FROM public.vehicle_identity_candidates c
             WHERE c.retired_at IS NULL AND c.confidence >= 0.35 AND c.alias_norms && q_norms
             GROUP BY c.vehicle_id
             ORDER BY max(c.confidence) DESC, c.vehicle_id
             LIMIT c_edges * 3) s;
    IF c_ids IS NOT NULL THEN
      SELECT coalesce(array_agg(e.vehicle_id), '{}'::uuid[]), coalesce(array_agg(e.conf), '{}'::numeric[]) INTO k_ids, k_conf
        FROM (SELECT u.vehicle_id, greatest(u.cd, CASE WHEN lower(v2.make) = first_tok THEN u.cm END) AS conf
                FROM unnest(c_ids, c_cd, c_cm) u(vehicle_id, cd, cm)
                JOIN public.vehicles v2 ON v2.id = u.vehicle_id
               WHERE (NOT pre_year OR v2.year = year_val)) e
       WHERE e.conf IS NOT NULL;
      -- Strongest edges only: each pool row costs a heap read in scoring.
      SELECT coalesce(array_agg(z.vid ORDER BY z.conf DESC, z.vid), '{}'::uuid[]), coalesce(array_agg(z.conf ORDER BY z.conf DESC, z.vid), '{}'::numeric[])
        INTO k_ids, k_conf
        FROM (SELECT u.vid, u.conf FROM unnest(k_ids, k_conf) u(vid, conf) ORDER BY u.conf DESC, u.vid LIMIT c_edges) z;
    END IF;
  END IF;

  -- Pool. Sources filter only on what their index covers; visibility filters run in scoring.

  -- With a year, name matches come from the (make, year) index. The name index knows no year: "1985 chevrolet camaro" read
  -- 30,367 cars there to keep 225. The name list says which makes can match (every spelling whose make and model hold the
  -- words); the query's own first words are added for a make newer than the list, which is refreshed daily.
  IF pre_year THEN
    SELECT array_agg(d.make_l) INTO makes FROM (
      SELECT n.make_l FROM public.mv_vehicle_name_dictionary n WHERE n.name_l LIKE '%' || q_like || '%'
      UNION SELECT array_to_string(terms[1:k], ' ') FROM generate_series(1, least(n_terms, 3)) k) d;
    IF cardinality(makes) <= c_makes THEN
      SELECT coalesce(array_agg(y.id), '{}'::uuid[]) INTO named FROM (
        SELECT v.id FROM public.vehicles v
         WHERE v.is_public AND v.deleted_at IS NULL AND lower(v.make) = ANY (makes) AND v.year = year_val
           AND v.model IS NOT NULL AND (lower(v.make) || ' ' || lower(v.model)) LIKE '%' || q_like || '%'
         LIMIT c_scan) y;
    END IF;
  END IF;

  SELECT coalesce(array_agg(DISTINCT p.pid), '{}'::uuid[]) INTO pool FROM (
    (SELECT v.id AS pid FROM public.vehicles v WHERE v.id = ANY (named)
      ORDER BY (v.primary_image_url IS NOT NULL) DESC, COALESCE(v.image_count, 0) DESC, v.created_at DESC, v.id
      LIMIT c_pool)
    UNION ALL
    -- Without a year, or when nothing came back above.
    -- Trigram matches, read in bitmap order up to c_scan rows (a broad term like "mustang" matches
    -- tens of thousands; sorting them all costs seconds on a cold heap), best c_pool kept.
    (SELECT t.id AS pid FROM (
       SELECT v.id, v.primary_image_url, v.image_count, v.created_at FROM public.vehicles v
        WHERE cardinality(named) = 0 AND v.is_public = true
          AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
          AND (lower(v.make) || ' ' || lower(v.model)) ILIKE '%' || q_like || '%'
          AND (NOT pre_year OR v.year = year_val)
        LIMIT c_scan) t
      ORDER BY (t.primary_image_url IS NOT NULL) DESC, COALESCE(t.image_count, 0) DESC, t.created_at DESC, t.id
      LIMIT c_pool)
    UNION ALL
    -- Exact make, in idx_vehicles_public_make_search_rank order (predicate and sort keys match that
    -- partial index, so this is an index range scan that stops at c_pool rows).
    (SELECT v.id FROM public.vehicles v
      WHERE n_terms <= 3 AND v.make = initcap(q_text)
        AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
        AND (NOT pre_year OR v.year = year_val)
      ORDER BY v.make, (v.primary_image_url IS NOT NULL) DESC, COALESCE(v.image_count, 0) DESC,
               COALESCE(v.bat_view_count, v.view_count, 0) DESC, v.sale_price DESC NULLS LAST, v.year DESC, v.id
      LIMIT c_pool)
    UNION ALL
    (SELECT unnest(k_ids))
  ) p;

  -- Text matches (every term somewhere in search_vector) score below make/model/edge matches, so they
  -- are fetched only when those leave the requested page short.
  IF cardinality(pool) < need AND tsq_and IS NOT NULL THEN
    SELECT array_agg(DISTINCT x) INTO pool FROM (
      SELECT unnest(pool) x
      UNION ALL
      (SELECT v.id FROM public.vehicles v
        WHERE v.search_vector @@ tsq_and
          AND v.is_public = true
          AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
          AND (NOT pre_year OR v.year = year_val)
        LIMIT c_text_pool)) z;
  END IF;

  -- Partial (any-term) matches only when nothing matched every term.
  IF cardinality(pool) = 0 AND tsq_or IS NOT NULL AND n_terms BETWEEN 2 AND 4 THEN
    SELECT array_agg(DISTINCT x) INTO pool FROM (
      SELECT unnest(pool) x
      UNION ALL
      (SELECT v.id FROM public.vehicles v
        WHERE v.search_vector @@ tsq_or
          AND v.is_public = true
          AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
          AND (NOT pre_year OR v.year = year_val)
        LIMIT c_text_pool)) z;
  END IF;

  RETURN QUERY
  SELECT s.id, s.year, s.make, s.model, s.vin, s.status,
         (CASE WHEN public.vehicle_sale_price_untrusted(s.id, s.sale_price::numeric) THEN NULL WHEN coalesce(s.sale_price_currency, 'USD') = 'USD' THEN s.sale_price ELSE round(s.sale_price_usd)::integer END)::integer,
         s.current_value, s.relevance
    FROM (
    SELECT s0.*, (0.85 + 0.149 * least(coalesce(s0.score, 0), 7.5) / 7.5)::real AS relevance
    FROM (
      SELECT v.id, v.year, v.make, v.model, v.vin, v.status,
             v.sale_price, v.sale_price_currency, v.sale_price_usd, v.current_value,
             (CASE
                WHEN f.exact_field THEN 5.0
                WHEN coalesce(e.conf, 0) >= 0.8 THEN 4.0 + e.conf
                WHEN f.contains_all THEN 4.6
                WHEN coalesce(e.conf, 0) >= 0.35 THEN 3.0 + e.conf
                WHEN f.fts_a THEN 3.0
                WHEN f.fts_all THEN 2.0
                ELSE 1.5 * f.coverage END
              + 0.4 * f.coverage
              + 0.3 * least(f.trank, 1)
              + 0.20 * (v.primary_image_url IS NOT NULL)::int
              + 0.30 * least(COALESCE(v.image_count, 0), 20) / 20.0
              + 0.40 * exp(-greatest(extract(epoch FROM (now() - COALESCE(v.created_at, now() - interval '10 years'))) / 86400.0, 0) / 45.0)
              + 0.30 * ((v.sale_status = 'available' OR v.auction_status IN ('active', 'live')) IS TRUE
                        AND v.status IS DISTINCT FROM 'merged' AND v.status IS DISTINCT FROM 'duplicate'
                        AND v.status IS DISTINCT FROM 'rejected' AND v.status IS DISTINCT FROM 'archived'
                        AND v.status IS DISTINCT FROM 'inactive')::int
              + 0.10 * ((v.vin IS NOT NULL)::int + (COALESCE(v.sale_price, v.asking_price, v.current_value) IS NOT NULL)::int
                        + (v.mileage IS NOT NULL)::int + (v.canonical_body_style IS NOT NULL)::int) / 4.0
              + 0.10 * least(ln(1 + greatest(COALESCE(v.bat_view_count, v.view_count, 0), 0)) / ln(50001.0), 1)
             )::numeric AS score
        FROM public.vehicles v
        LEFT JOIN unnest(k_ids, k_conf) e(vid, conf) ON e.vid = v.id
        CROSS JOIN LATERAL (SELECT lower(v.make) || ' ' || lower(v.model) AS mm, public.vic_norm(v.model) AS mn) x
        CROSS JOIN LATERAL (SELECT (position(q_text IN x.mm) > 0 OR x.mn = q_norm OR e.conf IS NOT NULL) AS fld) g
        -- search_vector is read only for rows without a make/model/edge match (g.fld): it is long on
        -- auction descriptions, and those rows already rank on their fields.
        CROSS JOIN LATERAL (
          SELECT (lower(v.model) = q_text OR lower(v.make) = q_text OR x.mm = q_text OR x.mn = q_norm
                  OR public.vic_norm(x.mm) = q_norm
                  OR (n_terms >= 2 AND lower(v.make) = first_tok AND x.mn = q_after_make)) AS exact_field,
                 position(q_text IN x.mm) > 0 AS contains_all,
                 CASE WHEN g.fld THEN false ELSE tsq_a IS NOT NULL AND v.search_vector @@ tsq_a END AS fts_a,
                 CASE WHEN g.fld THEN false ELSE tsq_and IS NOT NULL AND v.search_vector @@ tsq_and END AS fts_all,
                 CASE WHEN g.fld THEN 0
                      WHEN tsq_and IS NOT NULL AND v.search_vector @@ tsq_and
                      THEN ts_rank_cd('{0.1, 0.2, 0.4, 1.0}', v.search_vector, tsq_and, 32) ELSE 0 END AS trank,
                 CASE WHEN g.fld THEN 1.0
                      WHEN tsq_and IS NOT NULL AND v.search_vector @@ tsq_and THEN 1.0
                      WHEN n_terms = 1 THEN 0.0
                      ELSE (SELECT count(*) FILTER (WHERE position(u.t IN x.mm) > 0
                                                     OR (u.q IS NOT NULL AND v.search_vector @@ u.q))::numeric / n_terms
                              FROM unnest(terms, term_q) u(t, q)) END AS coverage
        ) f
       WHERE v.id = ANY(pool)
         AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
         AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
         AND (NOT pre_year OR v.year = year_val)
         AND (NOT p_auto_only OR is_auto_vehicle(v.canonical_vehicle_type, v.make))
    ) s0
   ORDER BY s0.score DESC NULLS LAST, s0.id
   LIMIT limit_count OFFSET coalesce(offset_count, 0)
    ) s
   ORDER BY s.score DESC NULLS LAST, s.id;
END;
$function$;
COMMIT;
