-- Rule 3: a reference table that states a fact must say where the fact came from.
-- reference_table_registry lists every reference/rule table with a status:
--   enforced  the citation column is NOT NULL and a validated CHECK (length(btrim(col)) > 0) rejects blank values
--   debt      reference-like, no usable citation column yet; grandfathered here, only this migration may register debt
--   exempt    matches the naming scope but is not a reference table (scratch, operational, derived); needs a reason
-- reference_table_registry_violations() reports registered tables that lost their guarantees and in-scope tables nobody
-- registered; cron reference-table-registry-assay fails hourly while any exist, and test_reference_citations.sql fails CI
-- when a migration creates an in-scope table without registering it.
-- World-fact tables also get cited_on (date) and source_kind (primary | registry | secondary), nullable: only Wikipedia
-- URLs are classified here (secondary); nothing else is guessed.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

CREATE TABLE IF NOT EXISTS public.reference_table_registry (
  table_name text PRIMARY KEY,
  status text NOT NULL CHECK (status IN ('enforced', 'debt', 'exempt')),
  kind text NOT NULL CHECK (kind IN ('world_fact', 'policy', 'mapping', 'derived', 'operational', 'scratch')),
  citation_column text,
  uncited_marker text,
  grandfathered boolean NOT NULL DEFAULT false,
  reason text,
  added_columns text[] NOT NULL DEFAULT '{}',
  set_not_null boolean NOT NULL DEFAULT false,
  registered_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT reference_table_registry_enforced_has_column CHECK (status <> 'enforced' OR citation_column IS NOT NULL),
  CONSTRAINT reference_table_registry_debt_grandfathered CHECK (status <> 'debt' OR grandfathered),
  CONSTRAINT reference_table_registry_reason CHECK (status = 'enforced' OR length(btrim(coalesce(reason, ''))) >= 20),
  CONSTRAINT reference_table_registry_marker_needs_column CHECK (uncited_marker IS NULL OR citation_column IS NOT NULL)
);
COMMENT ON TABLE public.reference_table_registry IS 'Rule 3. Every reference/rule table and whether its citation is guaranteed. See reference_table_registry_violations().';
ALTER TABLE public.reference_table_registry ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.reference_table_registry FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.reference_table_registry TO service_role;

-- The naming scope: new tables whose names match are expected to be registered.
CREATE OR REPLACE FUNCTION public.reference_table_scope_pattern() RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS
$$ SELECT '(_rules?|_reference|_nameplates|_map|_aliases|_taxonomy|_lookup)$' $$;

-- Does the table carry a validated CHECK that rejects blank values of the column?
CREATE OR REPLACE FUNCTION public.reference_citation_check_name(p_table text, p_column text) RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog, public AS $f$
  SELECT k.conname FROM pg_constraint k
   WHERE k.conrelid = to_regclass(format('public.%I', p_table)) AND k.contype = 'c' AND k.convalidated
     AND (pg_get_constraintdef(k.oid) ~ ('length\(btrim\(\(?' || p_column || '\)?(::text)?\)\) *(> *0|>= *[1-9])')
       OR pg_get_constraintdef(k.oid) ~ ('btrim\(\(?' || p_column || '\)?(::text)?\) *<> *''''::text'))
   ORDER BY k.conname LIMIT 1
$f$;

-- Make the citation column NOT NULL and reject blank values (CHECK added NOT VALID, then validated). Small tables only.
CREATE OR REPLACE FUNCTION public.enforce_reference_citation(p_table text, p_column text) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
DECLARE
  v_rel regclass := to_regclass(format('public.%I', p_table));
  v_att record; v_con text; v_big bigint; v_set_nn boolean := false;
BEGIN
  IF v_rel IS NULL THEN RAISE EXCEPTION 'reference table public.% does not exist', p_table USING ERRCODE = 'undefined_table'; END IF;
  EXECUTE format('SELECT count(*) FROM (SELECT 1 FROM %s LIMIT 100001) s', v_rel) INTO v_big;
  IF v_big > 100000 THEN RAISE EXCEPTION 'public.% has more than 100000 rows; it is not a small reference table (validate its citation in batches instead)', p_table; END IF;
  SELECT a.attnotnull, a.atttypid::regtype::text AS ty INTO v_att FROM pg_attribute a
   WHERE a.attrelid = v_rel AND a.attname = p_column AND a.attnum > 0 AND NOT a.attisdropped;
  IF NOT FOUND THEN RAISE EXCEPTION 'public.% has no column %', p_table, p_column USING ERRCODE = 'undefined_column'; END IF;
  IF v_att.ty NOT IN ('text', 'character varying', 'character') THEN
    RAISE EXCEPTION 'citation column %.% is %, not text', p_table, p_column, v_att.ty USING ERRCODE = 'datatype_mismatch';
  END IF;
  IF NOT v_att.attnotnull THEN
    EXECUTE format('ALTER TABLE %s ALTER COLUMN %I SET NOT NULL', v_rel, p_column); v_set_nn := true;
  END IF;
  IF public.reference_citation_check_name(p_table, p_column) IS NULL THEN
    v_con := left(p_table, 50) || '_cited_chk';
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = v_rel AND conname = v_con) THEN
      EXECUTE format('ALTER TABLE %s ADD CONSTRAINT %I CHECK (length(btrim(%I)) > 0) NOT VALID', v_rel, v_con, p_column);
    END IF;
    EXECUTE format('ALTER TABLE %s VALIDATE CONSTRAINT %I', v_rel, v_con);
  END IF;
  RETURN jsonb_build_object('set_not_null', v_set_nn);
END $f$;

-- cited_on (when the citation was read) and source_kind (primary | registry | secondary), nullable. Returns the columns it added.
CREATE OR REPLACE FUNCTION public.add_citation_provenance_columns(p_table text) RETURNS text[]
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
DECLARE v_rel regclass := to_regclass(format('public.%I', p_table)); v_added text[] := '{}';
BEGIN
  IF v_rel IS NULL THEN RAISE EXCEPTION 'reference table public.% does not exist', p_table USING ERRCODE = 'undefined_table'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = v_rel AND attname = 'cited_on' AND NOT attisdropped) THEN
    EXECUTE format('ALTER TABLE %s ADD COLUMN cited_on date', v_rel); v_added := array_append(v_added, 'cited_on');
    EXECUTE format('COMMENT ON COLUMN %s.cited_on IS %L', v_rel, 'Rule 3. The date the citation was read. NULL = not recorded.');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = v_rel AND attname = 'source_kind' AND NOT attisdropped) THEN
    EXECUTE format('ALTER TABLE %s ADD COLUMN source_kind text', v_rel); v_added := array_append(v_added, 'source_kind');
    EXECUTE format('ALTER TABLE %s ADD CONSTRAINT %I CHECK (source_kind IN (''primary'', ''registry'', ''secondary''))', v_rel, left(p_table, 48) || '_srckind_chk');
    EXECUTE format('COMMENT ON COLUMN %s.source_kind IS %L', v_rel, 'Rule 3. primary (the rule-maker or manufacturer), registry (an official register or database), secondary (an encyclopedia, forum, dealer or press page). NULL = not classified.');
  END IF;
  RETURN v_added;
END $f$;

CREATE OR REPLACE FUNCTION public.register_reference_table(p_table text, p_status text, p_kind text,
  p_citation_column text DEFAULT NULL, p_reason text DEFAULT NULL, p_uncited_marker text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
DECLARE v_enf jsonb; v_added text[] := '{}';
BEGIN
  IF to_regclass(format('public.%I', p_table)) IS NULL THEN
    RAISE EXCEPTION 'reference table public.% does not exist', p_table USING ERRCODE = 'undefined_table';
  END IF;
  IF p_status = 'enforced' THEN
    IF p_citation_column IS NULL THEN RAISE EXCEPTION 'an enforced reference table needs its citation column' USING ERRCODE = 'check_violation'; END IF;
    v_enf := public.enforce_reference_citation(p_table, p_citation_column);
    IF p_kind = 'world_fact' THEN v_added := public.add_citation_provenance_columns(p_table); END IF;
  END IF;
  INSERT INTO public.reference_table_registry AS r (table_name, status, kind, citation_column, uncited_marker, grandfathered, reason, added_columns, set_not_null)
  VALUES (p_table, p_status, p_kind, p_citation_column, p_uncited_marker, p_status = 'debt', p_reason, v_added, coalesce((v_enf ->> 'set_not_null')::boolean, false))
  ON CONFLICT (table_name) DO UPDATE SET status = EXCLUDED.status, kind = EXCLUDED.kind, citation_column = EXCLUDED.citation_column,
    uncited_marker = EXCLUDED.uncited_marker, grandfathered = r.grandfathered OR EXCLUDED.grandfathered, reason = EXCLUDED.reason,
    added_columns = (SELECT coalesce(array_agg(DISTINCT c), '{}') FROM unnest(r.added_columns || EXCLUDED.added_columns) c),
    set_not_null = r.set_not_null OR EXCLUDED.set_not_null;
END $f$;
COMMENT ON FUNCTION public.register_reference_table(text, text, text, text, text, text) IS
  'Rule 3. Register a reference table. enforced: makes the citation column NOT NULL + non-blank (world_fact also gets cited_on / source_kind). exempt: needs a reason of 20+ chars. debt: grandfathered, only the migration that introduced the registry may use it.';

CREATE OR REPLACE FUNCTION public.reference_table_registry_violations() RETURNS TABLE(table_name text, problem text)
LANGUAGE sql STABLE SET search_path = pg_catalog, public AS $f$
  SELECT r.table_name, 'registered but the table no longer exists' FROM public.reference_table_registry r
   WHERE to_regclass(format('public.%I', r.table_name)) IS NULL
  UNION ALL
  SELECT r.table_name, 'enforced: citation column ' || r.citation_column || ' is missing' FROM public.reference_table_registry r
   WHERE r.status = 'enforced' AND to_regclass(format('public.%I', r.table_name)) IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', r.table_name)) AND a.attname = r.citation_column AND a.attnum > 0 AND NOT a.attisdropped)
  UNION ALL
  SELECT r.table_name, 'enforced: citation column ' || r.citation_column || ' is nullable' FROM public.reference_table_registry r
    JOIN pg_attribute a ON a.attrelid = to_regclass(format('public.%I', r.table_name)) AND a.attname = r.citation_column AND a.attnum > 0 AND NOT a.attisdropped
   WHERE r.status = 'enforced' AND NOT a.attnotnull
  UNION ALL
  SELECT r.table_name, 'enforced: no validated CHECK (length(btrim(' || r.citation_column || ')) > 0)' FROM public.reference_table_registry r
    JOIN pg_attribute a ON a.attrelid = to_regclass(format('public.%I', r.table_name)) AND a.attname = r.citation_column AND a.attnum > 0 AND NOT a.attisdropped
   WHERE r.status = 'enforced' AND public.reference_citation_check_name(r.table_name, r.citation_column) IS NULL
  UNION ALL
  SELECT r.table_name, 'world_fact: missing ' || c.col || ' column' FROM public.reference_table_registry r
    CROSS JOIN (VALUES ('cited_on', 'date'), ('source_kind', 'text')) AS c(col, ty)
   WHERE r.status = 'enforced' AND r.kind = 'world_fact' AND to_regclass(format('public.%I', r.table_name)) IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', r.table_name)) AND a.attname = c.col AND a.atttypid = c.ty::regtype AND NOT a.attisdropped)
  UNION ALL
  SELECT t.relname::text, 'matches the reference-table naming scope but is not in reference_table_registry (register_reference_table)'
    FROM pg_class t WHERE t.relnamespace = 'public'::regnamespace AND t.relkind IN ('r', 'p')
     AND t.relname ~ public.reference_table_scope_pattern()
     AND NOT EXISTS (SELECT 1 FROM public.reference_table_registry r WHERE r.table_name = t.relname)
$f$;

CREATE OR REPLACE FUNCTION public.assay_reference_table_registry() RETURNS text
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
DECLARE v text;
BEGIN
  SELECT string_agg(table_name || ': ' || problem, '; ' ORDER BY table_name) INTO v FROM public.reference_table_registry_violations();
  IF v IS NOT NULL THEN RAISE EXCEPTION 'reference_table_registry: %', v; END IF;
  RETURN 'ok: every reference table is registered and every enforced citation is guaranteed';
END $f$;

-- The inventory, live: per registered table, its citation column, whether blank values are blocked, and how many rows are uncited.
CREATE OR REPLACE FUNCTION public.reference_table_citation_audit()
RETURNS TABLE(table_name text, status text, kind text, citation_column text, column_nullable boolean, blank_blocked boolean, row_count bigint, null_rows bigint, blank_rows bigint, marker_rows bigint)
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, public AS $f$
DECLARE r record; v_rel regclass; v_nullable boolean;
BEGIN
  FOR r IN SELECT * FROM public.reference_table_registry ORDER BY status, table_name LOOP
    v_rel := to_regclass(format('public.%I', r.table_name));
    table_name := r.table_name; status := r.status; kind := r.kind; citation_column := r.citation_column;
    column_nullable := NULL; blank_blocked := NULL; row_count := NULL; null_rows := NULL; blank_rows := NULL; marker_rows := NULL;
    IF v_rel IS NOT NULL THEN
      IF r.citation_column IS NOT NULL THEN
        SELECT NOT a.attnotnull INTO v_nullable FROM pg_attribute a WHERE a.attrelid = v_rel AND a.attname = r.citation_column AND NOT a.attisdropped;
        column_nullable := v_nullable;
        blank_blocked := public.reference_citation_check_name(r.table_name, r.citation_column) IS NOT NULL;
        EXECUTE format('SELECT count(*), count(*) FILTER (WHERE %1$I IS NULL), count(*) FILTER (WHERE btrim(%1$I) = ''''), count(*) FILTER (WHERE %1$I = %2$L) FROM %3$s',
                       r.citation_column, coalesce(r.uncited_marker, ''), v_rel) INTO row_count, null_rows, blank_rows, marker_rows;
      ELSE
        SELECT greatest(c.reltuples, 0)::bigint INTO row_count FROM pg_class c WHERE c.oid = v_rel;
      END IF;
    END IF;
    RETURN NEXT;
  END LOOP;
END $f$;

REVOKE ALL ON FUNCTION public.reference_citation_check_name(text, text), public.enforce_reference_citation(text, text),
  public.add_citation_provenance_columns(text), public.register_reference_table(text, text, text, text, text, text),
  public.reference_table_registry_violations(), public.assay_reference_table_registry(), public.reference_table_citation_audit()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reference_table_registry_violations(), public.reference_table_citation_audit() TO service_role;

-- The registry, seeded from the live inventory (guarded: a table that does not exist is skipped).
-- enforced: world facts (a source outside Nuke), then policy / rationale columns, then derived
SELECT public.register_reference_table('identifier_rules', 'enforced', 'world_fact', 'citation', NULL) WHERE to_regclass('public.identifier_rules') IS NOT NULL;
SELECT public.register_reference_table('vin_series_nameplates', 'enforced', 'world_fact', 'citation', NULL) WHERE to_regclass('public.vin_series_nameplates') IS NOT NULL;
SELECT public.register_reference_table('nameplate_vehicle_types', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.nameplate_vehicle_types') IS NOT NULL;
SELECT public.register_reference_table('canonical_make_era_rules', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.canonical_make_era_rules') IS NOT NULL;
SELECT public.register_reference_table('canonical_make_model_rules', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.canonical_make_model_rules') IS NOT NULL;
SELECT public.register_reference_table('category_make_rules', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.category_make_rules') IS NOT NULL;
SELECT public.register_reference_table('make_token_split_rules', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.make_token_split_rules') IS NOT NULL;
SELECT public.register_reference_table('auction_source_post_auction_rules', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.auction_source_post_auction_rules') IS NOT NULL;
SELECT public.register_reference_table('source_model_buckets', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.source_model_buckets') IS NOT NULL;
SELECT public.register_reference_table('make_alias_ref', 'enforced', 'world_fact', 'citation_url', NULL) WHERE to_regclass('public.make_alias_ref') IS NOT NULL;
SELECT public.register_reference_table('fx_rate_provider_preference', 'enforced', 'world_fact', 'citation_url', NULL) WHERE to_regclass('public.fx_rate_provider_preference') IS NOT NULL;
SELECT public.register_reference_table('receipt_vendor_specialties', 'enforced', 'world_fact', 'citation_url', NULL) WHERE to_regclass('public.receipt_vendor_specialties') IS NOT NULL;
SELECT public.register_reference_table('photo_link_rule_citation', 'enforced', 'world_fact', 'citation_url', NULL) WHERE to_regclass('public.photo_link_rule_citation') IS NOT NULL;
SELECT public.register_reference_table('evidence_grade_rubrics', 'enforced', 'world_fact', 'citation', NULL) WHERE to_regclass('public.evidence_grade_rubrics') IS NOT NULL;
SELECT public.register_reference_table('platform_fee_schedule', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.platform_fee_schedule') IS NOT NULL;
SELECT public.register_reference_table('platform_lot_category_class', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.platform_lot_category_class') IS NOT NULL;
SELECT public.register_reference_table('event_currency_rules', 'enforced', 'world_fact', 'source_url', NULL) WHERE to_regclass('public.event_currency_rules') IS NOT NULL;
SELECT public.register_reference_table('vehicle_decode_rules', 'enforced', 'world_fact', 'citation_class', NULL) WHERE to_regclass('public.vehicle_decode_rules') IS NOT NULL;
SELECT public.register_reference_table('location_zone_enum', 'enforced', 'world_fact', 'citation', NULL) WHERE to_regclass('public.location_zone_enum') IS NOT NULL;
SELECT public.register_reference_table('signal_type_enum', 'enforced', 'world_fact', 'citation', NULL) WHERE to_regclass('public.signal_type_enum') IS NOT NULL;
SELECT public.register_reference_table('device_category_seed', 'enforced', 'world_fact', 'citation', NULL) WHERE to_regclass('public.device_category_seed') IS NOT NULL;
SELECT public.register_reference_table('body_subtype_title_rules', 'enforced', 'policy', 'cited_rule', NULL) WHERE to_regclass('public.body_subtype_title_rules') IS NOT NULL;
SELECT public.register_reference_table('body_subtype_nameplate_exclusions', 'enforced', 'policy', 'cited_rule', NULL) WHERE to_regclass('public.body_subtype_nameplate_exclusions') IS NOT NULL;
SELECT public.register_reference_table('body_subtype_vehicle_type', 'enforced', 'policy', 'cited_rule', NULL) WHERE to_regclass('public.body_subtype_vehicle_type') IS NOT NULL;
SELECT public.register_reference_table('vehicle_type_category_compat', 'enforced', 'policy', 'cited_rule', NULL) WHERE to_regclass('public.vehicle_type_category_compat') IS NOT NULL;
SELECT public.register_reference_table('vehicle_type_refinements', 'enforced', 'policy', 'cited_rule', NULL) WHERE to_regclass('public.vehicle_type_refinements') IS NOT NULL;
SELECT public.register_reference_table('evidence_source_feature_map', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.evidence_source_feature_map') IS NOT NULL;
SELECT public.register_reference_table('evidence_trust_registry', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.evidence_trust_registry') IS NOT NULL;
SELECT public.register_reference_table('field_evidence_source_type_map', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.field_evidence_source_type_map') IS NOT NULL;
SELECT public.register_reference_table('vehicle_evidence_source_types', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.vehicle_evidence_source_types') IS NOT NULL;
SELECT public.register_reference_table('labor_stage_rules', 'enforced', 'policy', 'citation', NULL) WHERE to_regclass('public.labor_stage_rules') IS NOT NULL;
SELECT public.register_reference_table('receipt_line_rules', 'enforced', 'policy', 'source', NULL) WHERE to_regclass('public.receipt_line_rules') IS NOT NULL;
SELECT public.register_reference_table('listing_kind_rules', 'enforced', 'policy', 'rationale', NULL) WHERE to_regclass('public.listing_kind_rules') IS NOT NULL;
SELECT public.register_reference_table('writer_source_trust', 'enforced', 'policy', 'citation', NULL) WHERE to_regclass('public.writer_source_trust') IS NOT NULL;
SELECT public.register_reference_table('valuation_model_family_groups', 'enforced', 'policy', 'citation', NULL) WHERE to_regclass('public.valuation_model_family_groups') IS NOT NULL;
SELECT public.register_reference_table('source_outcome_flow_rules', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.source_outcome_flow_rules') IS NOT NULL;
SELECT public.register_reference_table('job_health_alarm_rules', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.job_health_alarm_rules') IS NOT NULL;
SELECT public.register_reference_table('job_run_streak_rules', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.job_run_streak_rules') IS NOT NULL;
SELECT public.register_reference_table('synthetic_spec_gate_rules', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.synthetic_spec_gate_rules') IS NOT NULL;
SELECT public.register_reference_table('auction_source_price_rules', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.auction_source_price_rules') IS NOT NULL;
SELECT public.register_reference_table('wiring_policy_rules', 'enforced', 'policy', 'source', NULL) WHERE to_regclass('public.wiring_policy_rules') IS NOT NULL;
SELECT public.register_reference_table('dependency_rules', 'enforced', 'policy', 'source', NULL) WHERE to_regclass('public.dependency_rules') IS NOT NULL;
SELECT public.register_reference_table('schema_proposal_quote_rules', 'enforced', 'policy', 'basis', NULL) WHERE to_regclass('public.schema_proposal_quote_rules') IS NOT NULL;
SELECT public.register_reference_table('image_privacy_rules', 'enforced', 'policy', 'reason', NULL) WHERE to_regclass('public.image_privacy_rules') IS NOT NULL;
SELECT public.register_reference_table('model_fold_stage_rules', 'enforced', 'policy', 'reasoning', NULL) WHERE to_regclass('public.model_fold_stage_rules') IS NOT NULL;
SELECT public.register_reference_table('contact_redaction_rules', 'enforced', 'policy', 'reason', NULL) WHERE to_regclass('public.contact_redaction_rules') IS NOT NULL;
SELECT public.register_reference_table('vehicle_facet_item_rules', 'enforced', 'policy', 'note', NULL) WHERE to_regclass('public.vehicle_facet_item_rules') IS NOT NULL;
SELECT public.register_reference_table('claim_mention_polarity_rules', 'enforced', 'policy', 'note', NULL) WHERE to_regclass('public.claim_mention_polarity_rules') IS NOT NULL;
SELECT public.register_reference_table('code_reading_polarity_rules', 'enforced', 'policy', 'note', NULL) WHERE to_regclass('public.code_reading_polarity_rules') IS NOT NULL;
SELECT public.register_reference_table('evidence_origin_kind_rules', 'enforced', 'policy', 'note', NULL) WHERE to_regclass('public.evidence_origin_kind_rules') IS NOT NULL;
SELECT public.register_reference_table('paper_kind_rules', 'enforced', 'policy', 'note', NULL) WHERE to_regclass('public.paper_kind_rules') IS NOT NULL;
SELECT public.register_reference_table('photo_adjacency_rules', 'enforced', 'policy', 'note', NULL) WHERE to_regclass('public.photo_adjacency_rules') IS NOT NULL;
SELECT public.register_reference_table('sale_read_sale_key_rules', 'enforced', 'policy', 'note', NULL) WHERE to_regclass('public.sale_read_sale_key_rules') IS NOT NULL;
SELECT public.register_reference_table('supply_kind_capability_map', 'enforced', 'policy', 'note', NULL) WHERE to_regclass('public.supply_kind_capability_map') IS NOT NULL;
SELECT public.register_reference_table('engine_spec_reference', 'enforced', 'derived', 'source_ref', NULL) WHERE to_regclass('public.engine_spec_reference') IS NOT NULL;
-- exempt: matches the naming scope but is not a reference table
SELECT public.register_reference_table('_identity_backfill_make_map', 'exempt', 'scratch', NULL, 'leftover identity-backfill working table (1,159 rows); drop candidate, not dropped here') WHERE to_regclass('public._identity_backfill_make_map') IS NOT NULL;
SELECT public.register_reference_table('_identity_backfill_model_map', 'exempt', 'scratch', NULL, 'leftover identity-backfill working table (empty); drop candidate, not dropped here') WHERE to_regclass('public._identity_backfill_model_map') IS NOT NULL;
SELECT public.register_reference_table('agg_houseroute_v13_20261024_map', 'exempt', 'scratch', NULL, 'one-off aggregator house-routing run artifact from 2026-10-24; drop candidate, not dropped here') WHERE to_regclass('public.agg_houseroute_v13_20261024_map') IS NOT NULL;
SELECT public.register_reference_table('album_sync_map', 'exempt', 'operational', NULL, 'Apple album to sync-direction settings; configuration, makes no claim about the world') WHERE to_regclass('public.album_sync_map') IS NOT NULL;
SELECT public.register_reference_table('city_geocode_lookup', 'exempt', 'operational', NULL, 'geocode cache keyed by city/state (13,412 rows, source column nullable); a cache of a geocoder, not a reference') WHERE to_regclass('public.city_geocode_lookup') IS NOT NULL;
SELECT public.register_reference_table('model_segment_map', 'exempt', 'derived', NULL, 'computed per run (run_id, method, evidence jsonb vote counts); its evidence is the vote tally itself') WHERE to_regclass('public.model_segment_map') IS NOT NULL;
-- debt: reference-like, no usable citation column yet (grandfathered; only this migration may register debt)
SELECT public.register_reference_table('ai_part_recognition_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.ai_part_recognition_rules') IS NOT NULL;
SELECT public.register_reference_table('aml_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.aml_rules') IS NOT NULL;
SELECT public.register_reference_table('angle_aliases', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.angle_aliases') IS NOT NULL;
SELECT public.register_reference_table('angle_taxonomy', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.angle_taxonomy') IS NOT NULL;
SELECT public.register_reference_table('auction_source_outcome_map', 'debt', 'mapping', NULL, 'source is the key (the auction source name), not a citation; note is nullable; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.auction_source_outcome_map') IS NOT NULL;
SELECT public.register_reference_table('brand_aliases', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.brand_aliases') IS NOT NULL;
SELECT public.register_reference_table('business_type_taxonomy', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.business_type_taxonomy') IS NOT NULL;
SELECT public.register_reference_table('capability_evidence_map', 'debt', 'mapping', NULL, 'note is nullable; source_key is an identifier; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.capability_evidence_map') IS NOT NULL;
SELECT public.register_reference_table('code_validation_rules', 'debt', 'world_fact', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.code_validation_rules') IS NOT NULL;
SELECT public.register_reference_table('comment_question_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.comment_question_rules') IS NOT NULL;
SELECT public.register_reference_table('component_assembly_map', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.component_assembly_map') IS NOT NULL;
SELECT public.register_reference_table('condition_aliases', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.condition_aliases') IS NOT NULL;
SELECT public.register_reference_table('condition_taxonomy', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.condition_taxonomy') IS NOT NULL;
SELECT public.register_reference_table('data_parsing_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.data_parsing_rules') IS NOT NULL;
SELECT public.register_reference_table('data_validation_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.data_validation_rules') IS NOT NULL;
SELECT public.register_reference_table('establishment_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.establishment_rules') IS NOT NULL;
SELECT public.register_reference_table('field_decay_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.field_decay_rules') IS NOT NULL;
SELECT public.register_reference_table('harness_model_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.harness_model_rules') IS NOT NULL;
SELECT public.register_reference_table('image_near_duplicate_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.image_near_duplicate_rules') IS NOT NULL;
SELECT public.register_reference_table('listing_observation_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.listing_observation_rules') IS NOT NULL;
SELECT public.register_reference_table('listing_service_capability_map', 'debt', 'mapping', NULL, 'reviewed_note is a category label (glass, paint, ...), not a citation; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.listing_service_capability_map') IS NOT NULL;
SELECT public.register_reference_table('model_drivetrain_rules', 'debt', 'world_fact', NULL, 'notes is nullable and free text; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.model_drivetrain_rules') IS NOT NULL;
SELECT public.register_reference_table('model_year_rules', 'debt', 'world_fact', NULL, 'notes is nullable and free text; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.model_year_rules') IS NOT NULL;
SELECT public.register_reference_table('normalization_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.normalization_rules') IS NOT NULL;
SELECT public.register_reference_table('ops_session_guard_rule', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.ops_session_guard_rule') IS NOT NULL;
SELECT public.register_reference_table('pricing_channel_map', 'debt', 'mapping', NULL, 'source is the key (the platform name), not a citation; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.pricing_channel_map') IS NOT NULL;
SELECT public.register_reference_table('profile_quality_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.profile_quality_rules') IS NOT NULL;
SELECT public.register_reference_table('question_taxonomy', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.question_taxonomy') IS NOT NULL;
SELECT public.register_reference_table('reaction_state_rule', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.reaction_state_rule') IS NOT NULL;
SELECT public.register_reference_table('receipt_document_kind_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.receipt_document_kind_rules') IS NOT NULL;
SELECT public.register_reference_table('receipt_relation_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.receipt_relation_rules') IS NOT NULL;
SELECT public.register_reference_table('receipt_source_custody_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.receipt_source_custody_rules') IS NOT NULL;
SELECT public.register_reference_table('sale_read_remark_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.sale_read_remark_rules') IS NOT NULL;
SELECT public.register_reference_table('sale_read_verdict_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.sale_read_verdict_rules') IS NOT NULL;
SELECT public.register_reference_table('session_type_taxonomy', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.session_type_taxonomy') IS NOT NULL;
SELECT public.register_reference_table('spec_project_column_map', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.spec_project_column_map') IS NOT NULL;
SELECT public.register_reference_table('specialization_taxonomy', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.specialization_taxonomy') IS NOT NULL;
SELECT public.register_reference_table('stage_transition_labor_map', 'debt', 'mapping', 'hours_basis', '28 of 28 rows declare hours_basis = uncited_seed; the honest marker is enforced by trigger labor_hours_basis_cited and real citations live in labor_hours_citations; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced', 'uncited_seed') WHERE to_regclass('public.stage_transition_labor_map') IS NOT NULL;
SELECT public.register_reference_table('subject_taxonomy', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.subject_taxonomy') IS NOT NULL;
SELECT public.register_reference_table('supply_vendor_aliases', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.supply_vendor_aliases') IS NOT NULL;
SELECT public.register_reference_table('thread_relay_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.thread_relay_rules') IS NOT NULL;
SELECT public.register_reference_table('tool_requirement_key_map', 'debt', 'mapping', NULL, 'note is nullable; source_key is an identifier; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.tool_requirement_key_map') IS NOT NULL;
SELECT public.register_reference_table('vehicle_make_aliases', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.vehicle_make_aliases') IS NOT NULL;
SELECT public.register_reference_table('vehicle_model_aliases', 'debt', 'mapping', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.vehicle_model_aliases') IS NOT NULL;
SELECT public.register_reference_table('vehicle_resolver_aliases', 'debt', 'mapping', NULL, 'source is who added the alias (e.g. session), nullable, not a citation; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.vehicle_resolver_aliases') IS NOT NULL;
SELECT public.register_reference_table('vendor_label_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.vendor_label_rules') IS NOT NULL;
SELECT public.register_reference_table('vendor_organization_proposal_rules', 'debt', 'policy', NULL, 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced') WHERE to_regclass('public.vendor_organization_proposal_rules') IS NOT NULL;

-- source_kind: a Wikipedia URL is secondary by definition. Nothing else is classified.
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT table_name, citation_column FROM public.reference_table_registry
            WHERE status = 'enforced' AND kind = 'world_fact' AND citation_column ~ 'url$' LOOP
    EXECUTE format('UPDATE public.%I SET source_kind = ''secondary'' WHERE source_kind IS NULL AND %I ~* ''^https?://([a-z0-9-]+\.)*wikipedia\.org/''', r.table_name, r.citation_column);
  END LOOP;
END $$;

DO $$ BEGIN
  IF to_regnamespace('cron') IS NULL THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'reference-table-registry-assay') THEN
    PERFORM cron.schedule('reference-table-registry-assay', '47 * * * *', $cmd$SELECT public.assay_reference_table_registry();$cmd$);
  END IF;
END $$;

COMMIT;
