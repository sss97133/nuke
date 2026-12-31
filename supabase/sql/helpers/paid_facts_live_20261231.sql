-- Live texts of 2026-12-31 (pg_get_functiondef, pg_policies, pg_get_viewdef) for test_what_was_paid_stays_with_the_car.sql: the corrector of a purchase price, the trigger
-- that logs a car's prices, the trigger on timeline rows, an account's garage, a shop's priorities, the four sums over all public cars, a segment's figures, the curve of what went into a car, the tie tests, the read rules of the
-- valuations, the price history and the working tables, and the watch's tables. Schema only; no production row is copied. The tables hold the columns these functions name,
-- with their live types. Two functions stand here in part, word for word, because the rest reads twenty other relations and is not touched: get_vehicle_profile_data with its
-- header, its answer to an error and the block that reads vehicle_valuations; get_user_reconciliation with its header, its reading of vehicle_valuations and its line on cars.
-- Stubs, not under test: vehicle_user_has_access (the car's own people and one administrator), vehicle_valuations_cache (its live column names over fixed figures),
-- build_cost_comparison (a table where a view stands), work_order_receipt_unified (the same), vehicle_image_gallery_eligible and lot_presence_read (no photo, no lot).
-- Load into an empty disposable PG17 database.
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT auth.jwt() ->> 'role' $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (auth.jwt() ->> 'sub')::uuid $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, owner_id uuid,
  uploaded_by uuid, created_by_user_id uuid, make text, model text, year integer, msrp numeric(10,2), purchase_price numeric(10,2), purchase_date date, purchase_location text, current_value numeric(10,2),
  asking_price numeric, sale_price integer, provenance_metadata jsonb, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(), status text DEFAULT 'active', is_for_sale boolean DEFAULT false,
  sale_status text DEFAULT 'available', sale_date date, auction_outcome text, high_bid integer, winning_bid integer, canonical_sold_price numeric, value_score numeric DEFAULT 0, value_breakdown jsonb DEFAULT '{}',
  "trim" text, primary_image_url text, profile_origin text, image_count integer NOT NULL DEFAULT 0, nuke_estimate numeric(12,2), nuke_estimate_confidence integer, deal_score numeric(5,2), location text);
CREATE TABLE public.vehicle_valuations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), estimated_value numeric NOT NULL, documented_components numeric,
  confidence_score integer, components jsonb, environmental_context jsonb, value_justification text, methodology text, valuation_date timestamptz DEFAULT now(), created_at timestamptz DEFAULT now(),
  evidence_score integer NOT NULL DEFAULT 0, required_evidence jsonb NOT NULL DEFAULT '[]', source_run_id uuid);
CREATE TABLE public.vehicle_price_history (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id) ON DELETE CASCADE,
  price_type text NOT NULL CHECK (price_type = ANY (ARRAY['msrp', 'purchase', 'current', 'asking', 'sale'])), value numeric NOT NULL, source text NOT NULL DEFAULT 'vehicles', as_of timestamptz NOT NULL DEFAULT now(),
  confidence integer NOT NULL DEFAULT 80, created_at timestamptz NOT NULL DEFAULT now(), is_estimate boolean DEFAULT false, is_approximate boolean DEFAULT false, logged_by uuid, proof_type text, proof_url text,
  seller_name text, buyer_name text, notes text, is_outlier boolean NOT NULL DEFAULT false, outlier_reason text);
CREATE TABLE public.nuke_estimates (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL UNIQUE REFERENCES public.vehicles (id), estimated_value numeric(12,2) NOT NULL, value_low numeric(12,2) NOT NULL,
  value_high numeric(12,2) NOT NULL, confidence_score integer NOT NULL, price_tier text NOT NULL, confidence_interval_pct numeric(5,2), signal_weights jsonb NOT NULL, deal_score numeric(5,2), deal_score_label text,
  heat_score numeric(5,2), heat_score_label text, model_version text NOT NULL, input_count integer, calculated_at timestamptz NOT NULL DEFAULT now(), is_stale boolean, comp_method text, is_circular boolean);
CREATE TYPE public.receipt_doc_kind AS ENUM ('parts_service', 'vehicle_transaction', 'government_fee', 'fuel', 'insurance_document', 'tax_form', 'financial_statement', 'letter_notice', 'personal_purchase', 'unknown',
  'vehicle_sale', 'shipping', 'general_merchandise', 'quote');
CREATE TABLE public.receipts (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), vendor_name text, transaction_date date, total_amount numeric(10,2), purchase_date date, receipt_date date,
  total numeric, superseded_at timestamptz, document_kind public.receipt_doc_kind);
CREATE TABLE public.market_segments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text, name text, year_min integer, year_max integer, makes text[], model_keywords text[]);
CREATE TABLE public.portfolio_stats_cache (id text PRIMARY KEY, total_vehicles integer, total_value numeric, for_sale_count integer, active_auctions integer, sales_count_today integer, sales_volume_today numeric,
  vehicles_added_today integer, value_realized_total numeric, updated_at timestamptz, market_interest_value numeric, rnm_vehicle_count integer);
INSERT INTO public.portfolio_stats_cache (id) VALUES ('global');
CREATE TABLE public.vehicle_stats_cache (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), total_images integer, total_ai_tags integer, total_labor_hours numeric, total_receipts_value numeric,
  last_activity_date date, confidence_score integer, systems_worked text[], updated_at timestamptz);
CREATE TABLE public.vehicle_validation_issues (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), rule_id uuid, field_name text, current_value text, error_level text,
  error_message text, status text, created_at timestamptz DEFAULT now());
CREATE TABLE public.price_change_alerts (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), old_value numeric, new_value numeric, percent_change numeric,
  changed_at timestamptz, changed_by uuid, requires_review boolean, reviewed_by uuid, review_notes text, created_at timestamptz DEFAULT now());
CREATE TABLE public.field_evidence (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), field_name text NOT NULL, proposed_value text NOT NULL,
  source_type text NOT NULL, status text DEFAULT 'pending', created_at timestamptz DEFAULT now());
CREATE TABLE public.superseded_rows (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_table text NOT NULL, row_id uuid NOT NULL, row_data jsonb NOT NULL,
  superseded_at timestamptz NOT NULL DEFAULT now(), asserted_by text NOT NULL, source jsonb NOT NULL, reason text NOT NULL, restored_at timestamptz);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), is_superseded boolean DEFAULT false);
CREATE TABLE public.private_row_probes (
  rank integer NOT NULL, relation text NOT NULL, row_key text NOT NULL DEFAULT 'id', subject_kind text NOT NULL CHECK (subject_kind IN ('image', 'vehicle', 'user', 'flag', 'visibility', 'withheld_column', 'private_column')),
  subject_column text NOT NULL, owner_lane text NOT NULL, note text NOT NULL CHECK (length(btrim(note)) >= 12),
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}' CHECK (audiences <@ '{anon,authenticated}'::text[] AND cardinality(audiences) > 0),
  sample_size integer NOT NULL DEFAULT 50 CHECK (sample_size BETWEEN 1 AND 500), active boolean NOT NULL DEFAULT true, added_at timestamptz NOT NULL DEFAULT now(),
  reader text NOT NULL DEFAULT '', reader_args text, reader_ids text, sample_filter text CHECK (position(';' IN sample_filter) = 0), reader_tail text,
  CHECK (reader ~ '^([a-z_][a-z0-9_]*)?$' AND (reader_ids IS NULL OR (reader <> '' AND reader_ids::jsonpath IS NOT NULL))), PRIMARY KEY (relation, subject_kind, subject_column, reader));
CREATE TABLE public.private_row_policy_copies (reader text NOT NULL, relation text NOT NULL, policy_filter text NOT NULL, recorded_hash text NOT NULL CHECK (recorded_hash ~ '^[0-9a-f]{32}$'),
  owner_lane text NOT NULL, note text NOT NULL CHECK (note <> ''), first_recorded_at timestamptz NOT NULL DEFAULT now(), recorded_at timestamptz NOT NULL DEFAULT now(), active boolean NOT NULL DEFAULT true,
  PRIMARY KEY (reader, relation, policy_filter));
CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0), said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30));
CREATE TABLE public.done_check_runs (key text NOT NULL REFERENCES public.done_checks (key), run_day date NOT NULL, left_n bigint, of_n bigint);

CREATE TABLE public.timeline_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), title text NOT NULL, metadata jsonb DEFAULT '{}', created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, image_url text NOT NULL, created_at timestamptz DEFAULT now(), taken_at timestamptz,
  latitude numeric(10,8), longitude numeric(11,8), suggested_vehicle_id uuid REFERENCES public.vehicles (id), auto_suggested_vehicle_id uuid REFERENCES public.vehicles (id), is_superseded boolean DEFAULT false);
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS 'SELECT false';
CREATE TABLE public.vehicle_user_permissions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), user_id uuid NOT NULL, role text NOT NULL DEFAULT 'contributor',
  is_active boolean DEFAULT true, granted_by uuid, granted_at timestamptz DEFAULT now(), revoked_at timestamptz);
CREATE TABLE public.ownership_verifications (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vehicle_id uuid REFERENCES public.vehicles (id), status text NOT NULL DEFAULT 'pending');
CREATE TABLE public.vehicle_ownerships (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), owner_profile_id uuid, is_current boolean NOT NULL DEFAULT true);
CREATE TABLE public.discovered_vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), is_active boolean DEFAULT true,
  relationship_type text DEFAULT 'interested');
CREATE TABLE public.work_sessions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vehicle_id uuid REFERENCES public.vehicles (id), session_date date NOT NULL);
CREATE TABLE public.vehicle_contributors (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), user_id uuid NOT NULL, role text NOT NULL, status text DEFAULT 'active');
CREATE TABLE public.vehicle_class_price (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), status text NOT NULL, value numeric);
CREATE TABLE public.vehicle_activity (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), last_activity_at timestamptz);
CREATE TABLE public.business_ownership (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), business_id uuid NOT NULL, owner_id uuid NOT NULL, status text DEFAULT 'active');
CREATE TABLE public.organization_contributors (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, user_id uuid, role text NOT NULL, status text DEFAULT 'active');
CREATE TABLE public.organization_vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), relationship_type text NOT NULL,
  status text DEFAULT 'active', start_date date, created_at timestamptz DEFAULT now(), listing_status text DEFAULT 'for_sale', asking_price numeric, cost_basis numeric);
CREATE TABLE public.shop_priority_settings (user_id uuid PRIMARY KEY, assumptions jsonb NOT NULL DEFAULT '{}');
CREATE TABLE public.work_orders (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid, vehicle_id uuid REFERENCES public.vehicles (id), status text DEFAULT 'pending', updated_at timestamptz DEFAULT now(), org_id uuid);
CREATE TABLE public.work_order_resource_requirements (id uuid PRIMARY KEY, work_order_id uuid NOT NULL REFERENCES public.work_orders (id));
CREATE TABLE public.work_order_resource_fulfillments (id uuid PRIMARY KEY, requirement_id uuid NOT NULL REFERENCES public.work_order_resource_requirements (id));
CREATE TABLE public.work_order_receipt_unified (work_order_id uuid REFERENCES public.work_orders (id), balance_due numeric);
CREATE TABLE public.build_cost_comparison (vehicle_id uuid REFERENCES public.vehicles (id), estimated_cost numeric, quoted_cost numeric, best_actual numeric, cost_status text);
CREATE VIEW public.build_cost_summary AS
 SELECT vehicle_id,
    count(*) AS total_items,
    count(*) FILTER (WHERE (cost_status = 'confirmed'::text)) AS confirmed_count,
    count(*) FILTER (WHERE (cost_status = 'invoice_matched'::text)) AS invoice_matched_count,
    count(*) FILTER (WHERE (cost_status = 'quoted'::text)) AS quoted_count,
    count(*) FILTER (WHERE (cost_status = 'estimated'::text)) AS estimated_count,
    count(*) FILTER (WHERE (cost_status = 'unpriced'::text)) AS unpriced_count,
    COALESCE(sum(estimated_cost), (0)::numeric) AS total_estimated,
    COALESCE(sum(quoted_cost), (0)::numeric) AS total_quoted,
    COALESCE(sum(best_actual), (0)::numeric) AS total_actual,
        CASE
            WHEN ((sum(estimated_cost) > (0)::numeric) AND (sum(best_actual) > (0)::numeric)) THEN round(((100.0 * (sum(estimated_cost) - sum(best_actual))) / sum(estimated_cost)), 1)
            ELSE NULL::numeric
        END AS overall_savings_pct,
    round(((100.0 * (count(*) FILTER (WHERE (cost_status = ANY (ARRAY['confirmed'::text, 'invoice_matched'::text]))))::numeric) / (NULLIF(count(*), 0))::numeric), 1) AS cost_coverage_pct
   FROM build_cost_comparison
  GROUP BY vehicle_id;

CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT p_user_id = 'ad000000-0000-0000-0000-000000000001' OR EXISTS (SELECT 1 FROM vehicles v WHERE v.id = p_vehicle_id AND p_user_id IN (v.user_id, v.owner_id, v.uploaded_by)) $$;

CREATE MATERIALIZED VIEW public.vehicle_valuations_cache AS SELECT v.id AS vehicle_id, v.make, v.model, v.year, coalesce(v.purchase_price, 0)::numeric + 700 AS estimated_value, 50::numeric AS confidence_score,
  500::numeric AS parts_value, 200::numeric AS labor_value, v.purchase_price::numeric AS base_value, ARRAY['purchase'] AS data_sources, now() AS cached_at FROM public.vehicles v;

CREATE OR REPLACE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamp with time zone, p_merged_into_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL)
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  -- vehicle_viewer_tie_plpgsql_v1: the reviewed SQL body, unchanged.
  RETURN (
  SELECT CASE
           WHEN (SELECT auth.role()) = 'service_role' THEN true
           WHEN (SELECT auth.uid()) IS NULL THEN false
           ELSE coalesce((SELECT (SELECT auth.uid()) IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                            FROM public.vehicles v WHERE v.id = p_vehicle_id), false)
                OR coalesce(public.vehicle_user_has_access(p_vehicle_id, (SELECT auth.uid())), false)
         END
);
END
$function$;

CREATE OR REPLACE FUNCTION public.log_vehicle_price_history()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  effective_actor uuid := coalesce(auth.uid(), new.user_id, new.owner_id, new.uploaded_by);
  prev_value numeric;
  is_out boolean;
  reason text;
  ratio_threshold numeric := 20; -- 20x jump/drop = likely bad injection
begin
  -- MSRP
  if new.msrp is distinct from old.msrp and new.msrp is not null then
    prev_value := null; is_out := false; reason := null;
    select vph.value into prev_value
      from public.vehicle_price_history vph
      where vph.vehicle_id = new.id and vph.price_type = 'msrp'
      order by vph.as_of desc
      limit 1;
    if prev_value is not null and prev_value > 0 then
      if (new.msrp::numeric > prev_value * ratio_threshold) or (new.msrp::numeric < prev_value / ratio_threshold) then
        is_out := true;
        reason := 'ratio_vs_previous';
      end if;
    end if;
    insert into public.vehicle_price_history (vehicle_id, price_type, value, source, as_of, logged_by, is_outlier, outlier_reason)
    values (new.id, 'msrp', new.msrp, 'db_trigger', coalesce(new.updated_at, now()), effective_actor, is_out, reason);
  end if;

  -- Purchase
  if new.purchase_price is distinct from old.purchase_price and new.purchase_price is not null then
    prev_value := null; is_out := false; reason := null;
    select vph.value into prev_value
      from public.vehicle_price_history vph
      where vph.vehicle_id = new.id and vph.price_type = 'purchase'
      order by vph.as_of desc
      limit 1;
    if prev_value is not null and prev_value > 0 then
      if (new.purchase_price::numeric > prev_value * ratio_threshold) or (new.purchase_price::numeric < prev_value / ratio_threshold) then
        is_out := true;
        reason := 'ratio_vs_previous';
      end if;
    end if;
    insert into public.vehicle_price_history (vehicle_id, price_type, value, source, as_of, logged_by, is_outlier, outlier_reason)
    values (new.id, 'purchase', new.purchase_price, 'db_trigger', coalesce(new.updated_at, now()), effective_actor, is_out, reason);
  end if;

  -- Current (internal signal)
  if new.current_value is distinct from old.current_value and new.current_value is not null then
    prev_value := null; is_out := false; reason := null;
    select vph.value into prev_value
      from public.vehicle_price_history vph
      where vph.vehicle_id = new.id and vph.price_type = 'current'
      order by vph.as_of desc
      limit 1;
    if prev_value is not null and prev_value > 0 then
      if (new.current_value::numeric > prev_value * ratio_threshold) or (new.current_value::numeric < prev_value / ratio_threshold) then
        is_out := true;
        reason := 'ratio_vs_previous';
      end if;
    end if;
    insert into public.vehicle_price_history (vehicle_id, price_type, value, source, as_of, logged_by, is_outlier, outlier_reason)
    values (new.id, 'current', new.current_value, 'db_trigger', coalesce(new.updated_at, now()), effective_actor, is_out, reason);
  end if;

  -- Asking
  if new.asking_price is distinct from old.asking_price and new.asking_price is not null then
    prev_value := null; is_out := false; reason := null;
    select vph.value into prev_value
      from public.vehicle_price_history vph
      where vph.vehicle_id = new.id and vph.price_type = 'asking'
      order by vph.as_of desc
      limit 1;
    if prev_value is not null and prev_value > 0 then
      if (new.asking_price::numeric > prev_value * ratio_threshold) or (new.asking_price::numeric < prev_value / ratio_threshold) then
        is_out := true;
        reason := 'ratio_vs_previous';
      end if;
    end if;
    insert into public.vehicle_price_history (vehicle_id, price_type, value, source, as_of, logged_by, is_outlier, outlier_reason)
    values (new.id, 'asking', new.asking_price, 'db_trigger', coalesce(new.updated_at, now()), effective_actor, is_out, reason);
  end if;

  -- Sale
  if new.sale_price is distinct from old.sale_price and new.sale_price is not null then
    prev_value := null; is_out := false; reason := null;
    select vph.value into prev_value
      from public.vehicle_price_history vph
      where vph.vehicle_id = new.id and vph.price_type = 'sale'
      order by vph.as_of desc
      limit 1;
    if prev_value is not null and prev_value > 0 then
      if (new.sale_price::numeric > prev_value * ratio_threshold) or (new.sale_price::numeric < prev_value / ratio_threshold) then
        is_out := true;
        reason := 'ratio_vs_previous';
      end if;
    end if;
    insert into public.vehicle_price_history (vehicle_id, price_type, value, source, as_of, logged_by, is_outlier, outlier_reason)
    values (new.id, 'sale', new.sale_price, 'db_trigger', coalesce(new.sale_date::timestamp at time zone 'UTC', new.updated_at, now()), effective_actor, is_out, reason);
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.private_row_policy_hash(p_relation text, p_policy_filter text)
 RETURNS TABLE(policy_hash text, policies integer)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  IF p_relation !~ '^[a-z_][a-z0-9_]*$' OR position(';' IN p_policy_filter) > 0 THEN
    RAISE EXCEPTION 'private_row_policy_hash: bad relation or filter';
  END IF;
  RETURN QUERY EXECUTE format(
    'SELECT md5(string_agg(p.policyname || '':'' || p.permissive || '':'' || p.cmd || '':'' || p.roles::text || '':'' || coalesce(p.qual, ''''),
                           ''|'' ORDER BY p.policyname)), count(*)::int
       FROM pg_catalog.pg_policies p WHERE p.schemaname = ''public'' AND p.tablename = %L AND (%s)', p_relation, p_policy_filter);
END $function$;

CREATE OR REPLACE FUNCTION public.get_vehicle_summary(p_vehicle_id uuid)
 RETURNS TABLE(vehicle_id uuid, estimated_value numeric, confidence_score numeric, total_investment numeric, total_images integer, total_labor_hours numeric, systems_worked text[], last_activity date)
 LANGUAGE plpgsql
AS $function$
BEGIN
  RETURN QUERY
  SELECT
    p_vehicle_id,
    COALESCE(vc.estimated_value, 0) as estimated_value,
    COALESCE(vc.confidence_score, 0) as confidence_score,
    COALESCE(vc.parts_value, 0) + COALESCE(vc.labor_value, 0) as total_investment,
    COALESCE(vs.total_images, 0) as total_images,
    COALESCE(vs.total_labor_hours, 0) as total_labor_hours,
    COALESCE(vs.systems_worked, '{}') as systems_worked,
    vs.last_activity_date
  FROM vehicle_valuations_cache vc
  FULL OUTER JOIN vehicle_stats_cache vs ON vc.vehicle_id = vs.vehicle_id
  WHERE COALESCE(vc.vehicle_id, vs.vehicle_id) = p_vehicle_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.correct_vehicle_purchase_provenance(p_rows jsonb, p_asserted_by text DEFAULT 'agent'::text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_allowed CONSTANT text[] := ARRAY['purchase_price','purchase_date','purchase_location'];
  v_row      jsonb;
  v_source   jsonb;
  v_id       uuid;
  v_veh      vehicles%ROWTYPE;
  v_field    text;
  v_spec     jsonb;
  v_orig     text;
  v_new      text;
  v_same     boolean;
  v_set      jsonb;
  v_audit    jsonb;
  v_vehicles int := 0;
  v_fields   int := 0;
  v_noop     int := 0;
  v_skipped  int := 0;
  v_stale    jsonb := '[]'::jsonb;
  v_missing  jsonb := '[]'::jsonb;
BEGIN
  IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN
    RAISE EXCEPTION 'correct_vehicle_purchase_provenance: p_rows must be a JSON array';
  END IF;

  FOR v_row IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
    v_id := (v_row ->> 'vehicle_id')::uuid;
    v_source := v_row -> 'source';
    IF v_source ->> 'type' = 'owner_observation' THEN
      IF (v_source ->> 'observation_id') IS NULL OR NOT EXISTS (
           SELECT 1 FROM vehicle_observations o
           WHERE o.id = (v_source ->> 'observation_id')::uuid
             AND o.vehicle_id = v_id
             AND coalesce(o.is_superseded, false) = false) THEN
        RAISE EXCEPTION 'correct_vehicle_purchase_provenance: owner_observation % is not a live observation of vehicle %',
          v_source ->> 'observation_id', v_id;
      END IF;
      v_source := v_source || jsonb_build_object('ref', 'vehicle_observations/' || (v_source ->> 'observation_id'));
    END IF;
    IF v_source IS NULL OR v_source = '{}'::jsonb OR (v_source ->> 'ref') IS NULL THEN
      RAISE EXCEPTION 'correct_vehicle_purchase_provenance: vehicle % has no source document with a ref -- corrections must be cited, never guessed', v_id;
    END IF;
    IF v_row -> 'corrections' IS NULL OR jsonb_typeof(v_row -> 'corrections') <> 'object' THEN
      RAISE EXCEPTION 'correct_vehicle_purchase_provenance: vehicle % has no corrections object', v_id;
    END IF;

    SELECT * INTO v_veh FROM vehicles WHERE id = v_id FOR UPDATE;
    IF NOT FOUND THEN
      v_missing := v_missing || jsonb_build_array(v_id);
      CONTINUE;
    END IF;

    v_set := '{}'::jsonb;
    v_audit := '[]'::jsonb;

    FOR v_field, v_spec IN SELECT key, value FROM jsonb_each(v_row -> 'corrections') LOOP
      IF v_spec IS NULL OR jsonb_typeof(v_spec) = 'null' THEN
        v_skipped := v_skipped + 1;   -- JSON null = no proposal; clearing is {"value": null}
        CONTINUE;
      END IF;
      IF jsonb_typeof(v_spec) <> 'object' THEN
        RAISE EXCEPTION 'correct_vehicle_purchase_provenance: vehicle % field % spec must be an object {value, expected?}, got %', v_id, v_field, jsonb_typeof(v_spec);
      END IF;
      IF NOT (v_field = ANY (c_allowed)) THEN
        RAISE EXCEPTION 'correct_vehicle_purchase_provenance: unsupported field % (supported: %)', v_field, array_to_string(c_allowed, ', ');
      END IF;

      v_orig := CASE v_field
        WHEN 'purchase_price'    THEN v_veh.purchase_price::text
        WHEN 'purchase_date'     THEN v_veh.purchase_date::text
        WHEN 'purchase_location' THEN v_veh.purchase_location
      END;
      v_new := v_spec ->> 'value';

      v_same := CASE v_field
        WHEN 'purchase_price' THEN v_orig::numeric IS NOT DISTINCT FROM v_new::numeric
        WHEN 'purchase_date'  THEN v_orig::date    IS NOT DISTINCT FROM v_new::date
        ELSE v_orig IS NOT DISTINCT FROM v_new END;
      IF v_same THEN
        v_noop := v_noop + 1;
        CONTINUE;
      END IF;

      IF v_spec ? 'expected' THEN
        IF NOT (CASE v_field
          WHEN 'purchase_price' THEN v_orig::numeric IS NOT DISTINCT FROM (v_spec ->> 'expected')::numeric
          WHEN 'purchase_date'  THEN v_orig::date    IS NOT DISTINCT FROM (v_spec ->> 'expected')::date
          ELSE v_orig IS NOT DISTINCT FROM (v_spec ->> 'expected') END) THEN
          v_stale := v_stale || jsonb_build_array(jsonb_build_object(
            'vehicle_id', v_id, 'field', v_field, 'live', v_orig, 'expected', v_spec ->> 'expected', 'proposed', v_new));
          CONTINUE;
        END IF;
      END IF;

      v_set := v_set || jsonb_build_object(v_field, v_new);
      v_audit := v_audit || jsonb_build_array(jsonb_build_object(
        'field', v_field,
        'original', v_orig,
        'corrected', v_new,
        'source', v_source,
        'reason', COALESCE(v_row ->> 'reason', p_reason),
        'asserted_by', p_asserted_by,
        'asserted_at', now()));
    END LOOP;

    IF v_set = '{}'::jsonb THEN
      CONTINUE;
    END IF;

    UPDATE vehicles SET
      purchase_price    = CASE WHEN v_set ? 'purchase_price'    THEN (v_set ->> 'purchase_price')::numeric ELSE purchase_price END,
      purchase_date     = CASE WHEN v_set ? 'purchase_date'     THEN (v_set ->> 'purchase_date')::date     ELSE purchase_date END,
      purchase_location = CASE WHEN v_set ? 'purchase_location' THEN  v_set ->> 'purchase_location'        ELSE purchase_location END,
      provenance_metadata = COALESCE(provenance_metadata, '{}'::jsonb) || jsonb_build_object(
        'purchase_provenance_corrections',
          COALESCE(provenance_metadata -> 'purchase_provenance_corrections', '[]'::jsonb) || v_audit)
    WHERE id = v_id;

    v_vehicles := v_vehicles + 1;
    v_fields := v_fields + jsonb_array_length(v_audit);
  END LOOP;

  RETURN jsonb_build_object(
    'ok', true,
    'vehicles_corrected', v_vehicles,
    'fields_corrected', v_fields,
    'fields_noop', v_noop,
    'fields_skipped_null_spec', v_skipped,
    'stale', v_stale,
    'missing', v_missing,
    'asserted_by', p_asserted_by);
END;
$function$;

CREATE FUNCTION public.lot_presence_read(p_as_of timestamptz) RETURNS TABLE(vehicle_id uuid, year integer, make text, model text, vin text, status text, confidence text, lot_photos integer, lot_photos_unassigned integer, lot_days integer,
  first_seen_at_lot timestamptz, last_seen_at_lot timestamptz, last_seen_elsewhere timestamptz, merged_record_ids uuid[], lot_center jsonb, possession text, evidence_image_ids uuid[])
  LANGUAGE sql STABLE AS 'SELECT NULL::uuid, NULL::int, NULL, NULL, NULL, NULL, NULL, 0, 0, 0, now(), now(), now(), NULL::uuid[], NULL::jsonb, NULL, NULL::uuid[] WHERE false';

CREATE OR REPLACE FUNCTION public.shop_priority_default_assumptions()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT '{
    "cost_of_money_apr":     {"value": 0.10, "source": "assumed", "note": "Annual cost of borrowed money until the real loan rate is entered"},
    "labor_rate_per_hour":   {"value": 125,  "source": "assumed", "note": "Shop labor rate until the real rate is entered"},
    "place_cell_degrees":    {"value": 0.003, "source": "assumed", "note": "GPS grid cell (~300 m) used to cluster photos into places"},
    "departed_after_days":   {"value": 7,    "source": "assumed", "note": "Not photographed at the lot for this many days counts as departed"},
    "auto_match_min_confidence": {"value": 0.7, "source": "assumed", "note": "Unassigned photos join a vehicle at or above this match confidence"}
  }'::jsonb
$function$;

CREATE OR REPLACE FUNCTION public.work_order_org_member(p_user uuid, p_organization_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  RETURN p_user IS NOT NULL AND p_organization_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM public.business_ownership bo WHERE bo.business_id = p_organization_id AND bo.owner_id = p_user AND bo.status = 'active')
    OR EXISTS (SELECT 1 FROM public.organization_contributors oc WHERE oc.organization_id = p_organization_id AND oc.user_id = p_user
      AND oc.status = 'active'));
END $function$;

CREATE OR REPLACE FUNCTION public.get_user_garage(p_user_id uuid)
 RETURNS TABLE(vehicle_id uuid, year integer, make text, model text, trim_name text, image_url text, current_value numeric, purchase_price numeric, image_count bigint, relationship text, last_activity_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
-- The owner, or the service role (no user id; the books and attribution scripts), sees everything.
  WITH viewer AS (SELECT coalesce(auth.uid() = p_user_id, false) OR coalesce(auth.role() = 'service_role', false) AS is_own),
  -- The vehicles this account filed a photo on in the last 60 days, from idx_vehicle_images_user_sync alone: most of an account's
  -- photos are not filed on a vehicle, and reading each one's row to learn that was most of this function's reads.
  recent AS MATERIALIZED (
    SELECT vi.vehicle_id, max(vi.created_at) newest FROM vehicle_images vi
      WHERE vi.user_id=p_user_id AND vi.vehicle_id IS NOT NULL AND vi.created_at >= now() - interval '60 days'
        AND (SELECT is_own FROM viewer)
      GROUP BY vi.vehicle_id
  ),
  -- prec = precedence when one vehicle is reached by several routes (lower wins).
  --   1 owner | 2 previously_owned | 3 consigned (significant non-owner role) | 4 documenting (own photos / work in last 60d)
  --   5 contributor | 6 profile_record
  src AS (
    -- owner / co_owner permissions and approved title verifications: 'owner' (owner's own view and the public projection alike)
    SELECT vehicle_id, 1 prec, NULL::timestamptz act FROM vehicle_user_permissions
      WHERE user_id=p_user_id AND revoked_at IS NULL AND coalesce(is_active,true) AND role IN ('owner','co_owner')
    UNION ALL SELECT vehicle_id, 1, NULL FROM ownership_verifications WHERE user_id=p_user_id AND status='approved'
    -- Owner-only routes (every relationship the record holds).
    UNION ALL SELECT vehicle_id, 1, NULL FROM vehicle_ownerships WHERE owner_profile_id=p_user_id AND is_current=true AND (SELECT is_own FROM viewer)
    -- significant non-owner roles carried as their own role
    UNION ALL SELECT vehicle_id, 2, NULL FROM vehicle_user_permissions
      WHERE user_id=p_user_id AND revoked_at IS NULL AND coalesce(is_active,true) AND role='previously_owned' AND (SELECT is_own FROM viewer)
    UNION ALL SELECT vehicle_id, 2, NULL FROM discovered_vehicles WHERE user_id=p_user_id AND is_active=true AND relationship_type='previously_owned' AND (SELECT is_own FROM viewer)
    UNION ALL SELECT vehicle_id, 3, NULL FROM vehicle_user_permissions
      WHERE user_id=p_user_id AND revoked_at IS NULL AND coalesce(is_active,true) AND role='consigned' AND (SELECT is_own FROM viewer)
    -- documenting: own photo uploads or work sessions in the last 60 days, ranked by recency
    UNION ALL SELECT r.vehicle_id, 4, p.created_at FROM recent r CROSS JOIN LATERAL (
      SELECT vi.created_at FROM vehicle_images vi
        WHERE vi.vehicle_id=r.vehicle_id AND vi.user_id=p_user_id AND vi.created_at >= now() - interval '60 days'
          AND vi.created_at <= r.newest -- start at this account's own newest photo, past newer ones from other accounts
          AND coalesce(vi.is_superseded,false)=false
        ORDER BY vi.created_at DESC LIMIT 1) p
    UNION ALL SELECT ws.vehicle_id, 4, max(ws.session_date)::timestamptz FROM work_sessions ws
      WHERE ws.user_id=p_user_id AND ws.vehicle_id IS NOT NULL AND ws.session_date >= current_date - 60 AND (SELECT is_own FROM viewer)
      GROUP BY ws.vehicle_id
    -- an ended contributor row (status other than active: disclaim_vehicle_tie, earlier deactivations) is not a tie
    UNION ALL SELECT vehicle_id, 5, NULL FROM vehicle_contributors WHERE user_id=p_user_id AND coalesce(status, 'active') = 'active'
      AND (SELECT is_own FROM viewer)
    -- Creating a profile relates it to this account; it does not establish ownership.
    UNION ALL SELECT v.id, 6, NULL FROM vehicles v
      WHERE v.user_id=p_user_id AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND (SELECT is_own FROM viewer)
  ),
  -- follow merged_into_vehicle_id (two hops) to the canonical vehicle
  canon AS (
    SELECT coalesce(m2.id, m1.id, sv.id) AS vid, s.prec, s.act
    FROM src s
    JOIN vehicles sv ON sv.id = s.vehicle_id
    LEFT JOIN vehicles m1 ON m1.id = sv.merged_into_vehicle_id
    LEFT JOIN vehicles m2 ON m2.id = m1.merged_into_vehicle_id
  ),
  dedup AS (SELECT vid AS vehicle_id, MIN(prec) pr, max(act) act FROM canon GROUP BY vid)
  SELECT v.id, v.year, v.make, v.model, v.trim,
         COALESCE(v.primary_image_url,
                  (SELECT vi2.image_url FROM vehicle_images vi2
                     WHERE vi2.vehicle_id = v.id AND vi2.image_url IS NOT NULL
                       -- the definer skips RLS and the vision gate; a stranger gets only an admitted frame
                       AND ((SELECT is_own FROM viewer) OR public.vehicle_image_gallery_eligible(vi2))
                     ORDER BY vi2.created_at LIMIT 1)),
         -- the stored class price (vehicle_class_price, written by refresh_vehicle_class_price); never nuke_estimates
         CASE WHEN (SELECT is_own FROM viewer) AND (d.pr <> 6 OR o.reported) THEN
           (SELECT cp.value FROM vehicle_class_price cp
              WHERE cp.vehicle_id = v.id AND cp.status = 'priced') END,
         CASE WHEN (SELECT is_own FROM viewer) AND (d.pr <> 6 OR o.reported) THEN v.purchase_price END,
         COALESCE(v.image_count, 0)::bigint,
         CASE WHEN o.reported THEN 'owner_reported' ELSE
           CASE d.pr WHEN 1 THEN 'owner' WHEN 2 THEN 'previously_owned' WHEN 3 THEN 'consigned' WHEN 4 THEN 'documenting' WHEN 5 THEN 'contributor' ELSE 'profile_record' END END,
         -- genuine activity only (EXIF photos by owner/contributors, real work sessions, genuine timeline events); see vehicle_activity
         va.last_activity_at
  FROM dedup d JOIN vehicles v ON v.id=d.vehicle_id
  -- the account typed the car in as its own (start_my_vehicle) and no recorded role outranks that: its word, never 'owner'
  CROSS JOIN LATERAL (SELECT d.pr > 3 AND v.user_id = p_user_id AND v.profile_origin = 'owner_typed' AS reported) o
  LEFT JOIN vehicle_activity va ON va.vehicle_id = v.id
  WHERE v.merged_into_vehicle_id IS NULL AND v.deleted_at IS NULL
    AND ((SELECT is_own FROM viewer) OR v.is_public = true)
  -- display order: consigned (active deal) ranks above documenting (photos only) and previously_owned (historical)
  -- owner > consigned > documenting > previously_owned > contributor > profile_record
  ORDER BY CASE d.pr WHEN 1 THEN 1 WHEN 3 THEN 2 WHEN 4 THEN 3 WHEN 2 THEN 4 WHEN 5 THEN 5 ELSE 6 END,
           va.last_activity_at DESC NULLS LAST, v.year;
END;
$function$;

CREATE OR REPLACE FUNCTION public.shop_priorities_read(p_as_of timestamp with time zone DEFAULT now(), p_org uuid DEFAULT NULL::uuid)
 RETURNS TABLE(vehicle_id uuid, year integer, make text, model text, score integer, reasons text[], details jsonb, last_seen timestamp with time zone, rank integer, assumptions jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
#variable_conflict use_column
DECLARE
  v_user uuid := auth.uid();
  a jsonb;
  apr numeric;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'sign in to read priorities' USING ERRCODE = '42501';
  END IF;
  IF p_org IS NOT NULL AND NOT public.work_order_org_member(v_user, p_org) THEN
    RAISE EXCEPTION 'only owners and members of this organization can read its priorities' USING ERRCODE = '42501';
  END IF;
  SELECT public.shop_priority_default_assumptions() || coalesce(
    (SELECT s.assumptions FROM public.shop_priority_settings s WHERE s.user_id = v_user), '{}'::jsonb) INTO a;
  apr := (a->'cost_of_money_apr'->>'value')::numeric;

  RETURN QUERY
  WITH pres AS MATERIALIZED (SELECT * FROM public.lot_presence_read(p_as_of)),
  -- Unidentified lot photos on the days a vehicle was there (photos no signal ties to any vehicle).
  lot_days AS MATERIALIZED (
    SELECT DISTINCT p.vehicle_id, vi.taken_at::date AS day
    FROM pres p JOIN public.vehicle_images vi ON vi.user_id = v_user AND vi.vehicle_id = p.vehicle_id
    WHERE vi.taken_at > p_as_of - interval '14 days' AND vi.taken_at <= p_as_of
  ),
  linked AS MATERIALIZED (
    SELECT DISTINCT ov.vehicle_id FROM public.organization_vehicles ov
    WHERE p_org IS NOT NULL AND ov.organization_id = p_org AND ov.status IN ('active', 'pending')
      AND coalesce(ov.listing_status, '') <> 'sold'
  ),
  wo AS MATERIALIZED (
    SELECT w.* FROM public.work_orders w
    WHERE w.vehicle_id IS NOT NULL AND (
      w.vehicle_id IN (SELECT vehicle_id FROM pres)
      OR (p_org IS NOT NULL AND (w.organization_id = p_org OR w.org_id = p_org))
      OR (w.organization_id IS NULL AND w.org_id IS NULL AND w.vehicle_id IN (SELECT vehicle_id FROM linked)))
  ),
  idle AS (
    SELECT wo.vehicle_id, max(p_as_of - wo.updated_at) AS idle_for FROM wo
    WHERE wo.status = 'in_progress' AND wo.updated_at <= p_as_of - interval '3 days' GROUP BY wo.vehicle_id
  ),
  pending AS (SELECT wo.vehicle_id, count(*) AS n FROM wo WHERE wo.status IN ('pending', 'quoted') GROUP BY wo.vehicle_id),
  unfulfilled AS (
    SELECT wo.vehicle_id, count(*) AS n
    FROM wo JOIN public.work_order_resource_requirements r ON r.work_order_id = wo.id
    WHERE wo.status NOT IN ('completed', 'cancelled', 'canceled', 'closed', 'paid')
      AND NOT EXISTS (SELECT 1 FROM public.work_order_resource_fulfillments f WHERE f.requirement_id = r.id)
    GROUP BY wo.vehicle_id
  ),
  balance AS (
    SELECT wo.vehicle_id, sum(u.balance_due) AS due
    FROM wo JOIN public.work_order_receipt_unified u ON u.work_order_id = wo.id
    WHERE u.balance_due > 0 GROUP BY wo.vehicle_id
  ),
  unassigned AS (
    SELECT ld.vehicle_id, count(DISTINCT vi.id) AS n
    FROM lot_days ld
    JOIN public.vehicle_images vi ON vi.user_id = v_user AND vi.vehicle_id IS NULL
      AND vi.auto_suggested_vehicle_id IS NULL AND vi.suggested_vehicle_id IS NULL
      AND vi.taken_at >= ld.day AND vi.taken_at < ld.day + 1
      AND vi.latitude IS NOT NULL
    CROSS JOIN LATERAL (SELECT (lot_center->>'lat')::float8 AS lat, (lot_center->>'lng')::float8 AS lng FROM pres LIMIT 1) c
    WHERE abs(vi.latitude::float8 - c.lat) <= 2 * (a->'place_cell_degrees'->>'value')::float8
      AND abs(vi.longitude::float8 - c.lng) <= 2 * (a->'place_cell_degrees'->>'value')::float8
    GROUP BY ld.vehicle_id
  ),
  held AS (
    SELECT DISTINCT ON (ov.vehicle_id) ov.vehicle_id,
      coalesce(ov.cost_basis, v.purchase_price) AS basis,
      CASE WHEN ov.cost_basis IS NOT NULL THEN 'organization_vehicles.cost_basis'
           WHEN v.purchase_price IS NOT NULL THEN 'vehicles.purchase_price' END AS basis_source,
      coalesce(v.purchase_date, ov.start_date) AS acquired_on,
      ov.created_at AS on_record_since,
      v.nuke_estimate AS est, v.nuke_estimate_confidence AS est_conf,
      nullif(ov.asking_price, 0) AS ask, v.is_for_sale, coalesce(v.image_count, 0) AS photos
    FROM public.organization_vehicles ov JOIN public.vehicles v ON v.id = ov.vehicle_id
    WHERE p_org IS NOT NULL AND ov.organization_id = p_org AND ov.relationship_type = 'owner' AND ov.status = 'active'
      AND coalesce(ov.listing_status, '') <> 'sold' AND coalesce(v.sale_status, '') <> 'sold'
      AND v.sale_date IS NULL AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    ORDER BY ov.vehicle_id, coalesce(ov.cost_basis, v.purchase_price) NULLS LAST, ov.created_at
  ),
  held_calc AS MATERIALIZED (
    SELECT h.*,
      (p_as_of::date - h.acquired_on) AS days_held,
      (p_as_of::date - h.on_record_since::date) AS days_on_record,
      h.basis * apr / 365.0 AS daily_cost,
      h.basis * apr / 365.0 * (p_as_of::date - h.acquired_on) AS carrying,
      NOT EXISTS (SELECT 1 FROM wo WHERE wo.vehicle_id = h.vehicle_id
                  AND wo.status NOT IN ('completed', 'cancelled', 'canceled', 'closed', 'paid')) AS no_open_order,
      NOT EXISTS (SELECT 1 FROM pres p WHERE p.vehicle_id = h.vehicle_id
                  AND p.last_seen_at_lot > p_as_of - interval '14 days') AS idle
    FROM held h
  ),
  ids AS (
    SELECT p.vehicle_id FROM pres p WHERE p.last_seen_at_lot > p_as_of - interval '14 days'
    UNION SELECT i.vehicle_id FROM idle i UNION SELECT p.vehicle_id FROM pending p
    UNION SELECT u.vehicle_id FROM unfulfilled u UNION SELECT b.vehicle_id FROM balance b
    UNION SELECT h.vehicle_id FROM held_calc h
  ),
  scored AS (
    SELECT ids.vehicle_id,
      CASE WHEN ps.last_seen_at_lot > p_as_of - interval '3 days' THEN 3
           WHEN ps.last_seen_at_lot > p_as_of - interval '14 days' THEN 1 ELSE 0 END
        + CASE WHEN i.vehicle_id IS NOT NULL THEN 3 ELSE 0 END
        + CASE WHEN p.vehicle_id IS NOT NULL THEN 2 ELSE 0 END
        + least(coalesce(uf.n, 0) * 2, 4)
        + CASE WHEN b.vehicle_id IS NOT NULL THEN 2 ELSE 0 END
        + (coalesce(ua.n, 0) / 25)::int
        + CASE WHEN h.idle AND coalesce(h.days_held, h.days_on_record) >= 90 THEN 2
               WHEN h.idle AND coalesce(h.days_held, h.days_on_record) >= 30 THEN 1 ELSE 0 END
        + CASE WHEN h.idle AND h.carrying IS NOT NULL AND h.est IS NOT NULL AND h.est - h.basis - h.carrying < 0 THEN 2 ELSE 0 END
        + CASE WHEN h.vehicle_id IS NOT NULL AND h.ask IS NULL AND h.is_for_sale IS NOT TRUE AND h.photos >= 10 THEN 1 ELSE 0 END
        + CASE WHEN h.idle AND h.no_open_order THEN 1 ELSE 0 END AS score,
      array_remove(ARRAY[
        CASE WHEN ps.last_seen_at_lot > p_as_of - interval '3 days' THEN 'photographed_recent:' || ps.lot_photos
             WHEN ps.last_seen_at_lot > p_as_of - interval '14 days' THEN 'photographed_this_fortnight:' || ps.lot_photos END,
        CASE WHEN i.vehicle_id IS NOT NULL THEN 'in_progress_idle_days:' || extract(day FROM i.idle_for)::int END,
        CASE WHEN p.vehicle_id IS NOT NULL THEN 'pending_or_quoted:' || p.n END,
        CASE WHEN uf.n > 0 THEN 'unfulfilled_requirements:' || uf.n END,
        CASE WHEN b.vehicle_id IS NOT NULL THEN 'open_balance:' || round(b.due, 2) END,
        CASE WHEN ua.n >= 25 THEN 'unassigned_photos:' || ua.n END,
        CASE WHEN h.days_held IS NOT NULL THEN 'held_days:' || h.days_held
             WHEN h.vehicle_id IS NOT NULL THEN 'on_record_days:' || h.days_on_record END,
        CASE WHEN h.carrying IS NOT NULL THEN 'carrying_cost_assumed_rate:' || round(h.carrying) END,
        CASE WHEN h.vehicle_id IS NOT NULL AND h.ask IS NULL AND h.is_for_sale IS NOT TRUE AND h.photos >= 10 THEN 'not_listed_photos_ready:' || h.photos END,
        CASE WHEN h.idle AND h.no_open_order THEN 'needs_service_order' END
      ], NULL) AS reasons,
      jsonb_strip_nulls(jsonb_build_object(
        'presence', CASE WHEN ps.vehicle_id IS NOT NULL THEN jsonb_build_object(
          'status', ps.status, 'confidence', ps.confidence, 'lot_photos', ps.lot_photos,
          'first_seen_at_lot', ps.first_seen_at_lot, 'last_seen_at_lot', ps.last_seen_at_lot,
          'evidence', jsonb_build_object('lot_days', ps.lot_days, 'lot_photos_unassigned', ps.lot_photos_unassigned,
            'merged_record_ids', to_jsonb(ps.merged_record_ids), 'lot_center', ps.lot_center, 'vin', ps.vin, 'possession', ps.possession, 'evidence_image_ids', to_jsonb(ps.evidence_image_ids))) END,
        'held', CASE WHEN h.vehicle_id IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object(
          -- Ownership on a shared lot stays low-confidence until evidence converges (an org link alone).
          'ownership_confidence', 'low',
          'ownership_evidence', jsonb_build_array('organization_vehicles.relationship_type=owner'),
          'cost_basis', h.basis, 'cost_basis_source', h.basis_source,
          'acquired_on', h.acquired_on, 'on_record_since', h.on_record_since::date,
          'days_held', h.days_held, 'days_on_record', h.days_on_record,
          'daily_cost_of_money', round(h.daily_cost, 2), 'carrying_cost', round(h.carrying, 2),
          'carrying_cost_basis', CASE WHEN h.carrying IS NOT NULL THEN 'assumed cost_of_money_apr' END,
          'estimated_value', h.est, 'estimated_value_source', CASE WHEN h.est IS NOT NULL THEN 'vehicles.nuke_estimate' END,
          'estimated_value_confidence', h.est_conf,
          'projected_margin', round(h.est - h.basis - h.carrying, 2),
          'projected_roi', round((h.est - h.basis - h.carrying) / nullif(h.basis, 0), 4),
          'roi_decay_per_day', round(h.daily_cost / nullif(h.basis, 0), 6),
          'photos', h.photos, 'asking_price', h.ask, 'listed', (h.ask IS NOT NULL OR h.is_for_sale IS TRUE))) END,
        'missing', CASE WHEN h.vehicle_id IS NOT NULL THEN to_jsonb(array_remove(ARRAY[
          CASE WHEN h.basis IS NULL THEN 'purchase_price' END,
          CASE WHEN h.acquired_on IS NULL THEN 'acquisition_date' END,
          'financing_terms',
          CASE WHEN h.est IS NULL THEN 'estimated_value' END,
          CASE WHEN h.ask IS NULL THEN 'asking_price' END], NULL)) END,
        'suggested_service_orders', CASE WHEN h.idle AND h.no_open_order THEN to_jsonb(array_remove(ARRAY[
          jsonb_build_object('suggested', true, 'role', 'tech', 'title', 'Inspection and running check before listing'),
          CASE WHEN h.photos < 10 THEN jsonb_build_object('suggested', true, 'role', 'owner', 'title', 'Shoot a listing photo set') END,
          CASE WHEN h.ask IS NULL THEN jsonb_build_object('suggested', true, 'role', 'owner', 'title', 'Set an asking price and list') END
        ], NULL)) END
      )) AS details,
      ps.last_seen_at_lot AS last_seen
    FROM ids
    LEFT JOIN pres ps ON ps.vehicle_id = ids.vehicle_id
    LEFT JOIN idle i ON i.vehicle_id = ids.vehicle_id
    LEFT JOIN pending p ON p.vehicle_id = ids.vehicle_id
    LEFT JOIN unfulfilled uf ON uf.vehicle_id = ids.vehicle_id
    LEFT JOIN balance b ON b.vehicle_id = ids.vehicle_id
    LEFT JOIN unassigned ua ON ua.vehicle_id = ids.vehicle_id
    LEFT JOIN held_calc h ON h.vehicle_id = ids.vehicle_id
  )
  SELECT s.vehicle_id, v.year, v.make, v.model, s.score::int, s.reasons, s.details, s.last_seen,
         (row_number() OVER (ORDER BY s.score DESC, s.last_seen DESC NULLS LAST, s.vehicle_id))::int, a
  FROM scored s JOIN public.vehicles v ON v.id = s.vehicle_id
  WHERE s.score > 0 AND v.deleted_at IS NULL
  ORDER BY 9;
END
$function$;

CREATE OR REPLACE FUNCTION public.get_daily_value_trends(days_back integer DEFAULT 30)
 RETURNS TABLE(date date, cumulative_mark_value numeric, cumulative_ask_value numeric, cumulative_realized_value numeric, cumulative_cost_value numeric, cumulative_total_value numeric, daily_mark_value numeric, daily_ask_value numeric, daily_realized_value numeric, daily_cost_value numeric, daily_total_value numeric, vehicle_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  RETURN QUERY
  WITH date_series AS (
    SELECT generate_series(
      CURRENT_DATE - (days_back || ' days')::interval,
      CURRENT_DATE,
      '1 day'::interval
    )::date AS date
  ),
  daily_aggregates AS (
    SELECT
      created_at::date AS day,
      SUM(COALESCE(current_value, 0)) FILTER (WHERE current_value > 0) AS mark_value,
      SUM(COALESCE(asking_price, 0)) FILTER (WHERE is_for_sale = true AND asking_price > 0) AS ask_value,
      SUM(COALESCE(sale_price, 0)) FILTER (WHERE sale_price > 0) AS realized_value,
      SUM(COALESCE(purchase_price, 0)) FILTER (WHERE purchase_price > 0) AS cost_value,
      SUM(
        COALESCE(
          NULLIF(sale_price, 0),
          NULLIF(asking_price, 0),
          NULLIF(current_value, 0),
          NULLIF(purchase_price, 0),
          0
        )
      ) AS total_value,
      COUNT(*) AS cnt
    FROM vehicles
    WHERE is_public = true
      AND status != 'pending'
      AND created_at::date >= CURRENT_DATE - (days_back || ' days')::interval
    GROUP BY created_at::date
  )
  SELECT
    ds.date,
    -- Cumulative values (running sum)
    SUM(COALESCE(da.mark_value, 0)) OVER (ORDER BY ds.date)::numeric AS cumulative_mark_value,
    SUM(COALESCE(da.ask_value, 0)) OVER (ORDER BY ds.date)::numeric AS cumulative_ask_value,
    SUM(COALESCE(da.realized_value, 0)) OVER (ORDER BY ds.date)::numeric AS cumulative_realized_value,
    SUM(COALESCE(da.cost_value, 0)) OVER (ORDER BY ds.date)::numeric AS cumulative_cost_value,
    SUM(COALESCE(da.total_value, 0)) OVER (ORDER BY ds.date)::numeric AS cumulative_total_value,
    -- Daily values
    COALESCE(da.mark_value, 0)::numeric AS daily_mark_value,
    COALESCE(da.ask_value, 0)::numeric AS daily_ask_value,
    COALESCE(da.realized_value, 0)::numeric AS daily_realized_value,
    COALESCE(da.cost_value, 0)::numeric AS daily_cost_value,
    COALESCE(da.total_value, 0)::numeric AS daily_total_value,
    COALESCE(da.cnt, 0) AS vehicle_count
  FROM date_series ds
  LEFT JOIN daily_aggregates da ON ds.date = da.day
  ORDER BY ds.date;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_daily_import_trends(days_back integer DEFAULT 30)
 RETURNS TABLE(date date, import_count bigint, import_value numeric, avg_import_value numeric, cumulative_import_count bigint, cumulative_import_value numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  RETURN QUERY
  WITH date_series AS (
    SELECT generate_series(
      CURRENT_DATE - (days_back || ' days')::interval,
      CURRENT_DATE,
      '1 day'::interval
    )::date AS date
  ),
  daily_imports AS (
    SELECT
      created_at::date AS day,
      COUNT(*) AS cnt,
      SUM(
        COALESCE(
          NULLIF(sale_price, 0),
          NULLIF(asking_price, 0),
          NULLIF(current_value, 0),
          NULLIF(purchase_price, 0),
          0
        )
      ) AS value,
      AVG(
        COALESCE(
          NULLIF(sale_price, 0),
          NULLIF(asking_price, 0),
          NULLIF(current_value, 0),
          NULLIF(purchase_price, 0),
          0
        )
      ) FILTER (WHERE COALESCE(sale_price, asking_price, current_value, purchase_price) > 0) AS avg_value
    FROM vehicles
    WHERE is_public = true
      AND status != 'pending'
      AND created_at::date >= CURRENT_DATE - (days_back || ' days')::interval
    GROUP BY created_at::date
  )
  SELECT
    ds.date,
    COALESCE(da.cnt, 0) AS import_count,
    COALESCE(da.value, 0)::numeric AS import_value,
    COALESCE(da.avg_value, 0)::numeric AS avg_import_value,
    SUM(COALESCE(da.cnt, 0)) OVER (ORDER BY ds.date)::bigint AS cumulative_import_count,
    SUM(COALESCE(da.value, 0)) OVER (ORDER BY ds.date)::numeric AS cumulative_import_value
  FROM date_series ds
  LEFT JOIN daily_imports da ON ds.date = da.day
  ORDER BY ds.date;
END;
$function$;

CREATE OR REPLACE FUNCTION public.calculate_portfolio_value_server()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  result jsonb;
BEGIN
  WITH vehicle_values AS (
    SELECT
      id,
      -- For "reserve_not_met" auctions, only use non-sale prices (current_value, purchase_price)
      -- Don't count their high_bid as portfolio value since the sale didn't happen
      CASE
        WHEN auction_outcome = 'reserve_not_met' OR auction_outcome = 'reserve_not_met' THEN
          COALESCE(
            NULLIF(current_value, 0),
            NULLIF(purchase_price, 0),
            0
          )
        ELSE
          COALESCE(
            NULLIF(sale_price, 0),
            NULLIF(winning_bid, 0),
            NULLIF(high_bid, 0),
            NULLIF(asking_price, 0),
            NULLIF(current_value, 0),
            NULLIF(purchase_price, 0),
            NULLIF(msrp, 0),
            0
          )
      END as best_price,
      is_for_sale,
      asking_price,
      sale_status,
      sale_date,
      created_at,
      current_value,
      purchase_price,
      sale_price,
      auction_outcome
    FROM vehicles
    WHERE is_public = true
      AND status != 'pending'
      -- Exclude vehicles with suspiciously low "sale" prices (likely bad data)
      AND NOT (
        auction_outcome = 'sold'
        AND COALESCE(sale_price, winning_bid, high_bid, 0) > 0
        AND COALESCE(sale_price, winning_bid, high_bid) < 500
      )
  ),
  stats AS (
    SELECT
      COUNT(*) as total_vehicles,
      COUNT(*) FILTER (WHERE best_price > 0) as vehicles_with_value,
      SUM(best_price) FILTER (WHERE best_price > 0) as total_value,
      AVG(best_price) FILTER (WHERE best_price > 0) as avg_value,
      -- FIX: Count for sale as is_for_sale=true OR (asking_price > 0 AND not sold)
      COUNT(*) FILTER (WHERE
        is_for_sale = true
        OR (asking_price > 0 AND COALESCE(auction_outcome, '') != 'sold' AND COALESCE(sale_status, '') != 'sold')
      ) as for_sale_count,
      -- FIX: Count active auctions using sale_status='auction_live'
      COUNT(*) FILTER (WHERE sale_status = 'auction_live') as active_auctions,
      SUM(current_value) FILTER (WHERE current_value > 0) as value_mark_total,
      SUM(purchase_price) FILTER (WHERE purchase_price > 0) as value_cost_total,
      SUM(asking_price) FILTER (WHERE is_for_sale = true AND asking_price > 0) as value_ask_total,
      SUM(sale_price) FILTER (WHERE sale_price > 0) as value_realized_total,
      -- Today's metrics
      COUNT(*) FILTER (WHERE created_at >= CURRENT_DATE) as vehicles_added_today,
      SUM(best_price) FILTER (WHERE created_at >= CURRENT_DATE AND best_price > 0) as value_imported_today,
      -- 24h metrics
      COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours') as vehicles_added_24h,
      SUM(best_price) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours' AND best_price > 0) as value_imported_24h,
      -- 7d metrics
      COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '7 days') as vehicles_added_7d,
      SUM(best_price) FILTER (WHERE created_at >= NOW() - INTERVAL '7 days' AND best_price > 0) as value_imported_7d
    FROM vehicle_values
  ),
  sales_today AS (
    SELECT
      COUNT(*) as sales_count,
      COALESCE(SUM(sale_price), 0) as sales_volume
    FROM vehicles
    WHERE is_public = true
      AND status != 'pending'
      AND sale_date >= CURRENT_DATE
      AND sale_price > 0
      -- Exclude bad data: "sold" with prices under $500 are likely reserve-not-met
      AND sale_price >= 500
      -- Only count actual sales, not reserve_not_met
      AND (auction_outcome IS NULL OR auction_outcome NOT IN ('reserve_not_met', 'reserve_not_met'))
  )
  SELECT jsonb_build_object(
    'total_vehicles', s.total_vehicles,
    'vehicles_with_value', s.vehicles_with_value,
    'total_value', COALESCE(s.total_value, 0),
    'avg_value', COALESCE(ROUND(s.avg_value::numeric, 2), 0),
    'for_sale_count', s.for_sale_count,
    'active_auctions', s.active_auctions,
    'sales_count_today', st.sales_count,
    'sales_volume_today', st.sales_volume,
    'vehicles_added_today', s.vehicles_added_today,
    'value_imported_today', COALESCE(s.value_imported_today, 0),
    'vehicles_added_24h', s.vehicles_added_24h,
    'value_imported_24h', COALESCE(s.value_imported_24h, 0),
    'vehicles_added_7d', s.vehicles_added_7d,
    'value_imported_7d', COALESCE(s.value_imported_7d, 0),
    'value_mark_total', COALESCE(s.value_mark_total, 0),
    'value_cost_total', COALESCE(s.value_cost_total, 0),
    'value_ask_total', COALESCE(s.value_ask_total, 0),
    'value_realized_total', COALESCE(s.value_realized_total, 0),
    'calculated_at', NOW()
  ) INTO result
  FROM stats s
  CROSS JOIN sales_today st;

  RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.jsonb_mask_keys(j jsonb, p_keys text[])
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  SELECT CASE jsonb_typeof(j)
    WHEN 'object' THEN coalesce((
      SELECT jsonb_object_agg(e.k, CASE WHEN e.k = ANY (p_keys) THEN 'null'::jsonb ELSE public.jsonb_mask_keys(e.v, p_keys) END)
      FROM jsonb_each(j) AS e(k, v)), '{}'::jsonb)
    WHEN 'array' THEN coalesce((
      SELECT jsonb_agg(public.jsonb_mask_keys(a.e, p_keys) ORDER BY a.o)
      FROM jsonb_array_elements(j) WITH ORDINALITY AS a(e, o)), '[]'::jsonb)
    ELSE j END;
$function$;

CREATE OR REPLACE FUNCTION public.receipt_doc_kind_quoted(k receipt_doc_kind)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  -- an estimate, quote or agreement: quoted money, never spent money (it stays linked to its car; it is not excluded)
  select coalesce(k::text = 'quote', false)
$function$;

CREATE OR REPLACE FUNCTION public.get_vehicle_investment_timeline(p_vehicle uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_owner boolean;
  v_visible boolean;
  v_doc jsonb;
  v_purchase_price numeric;
  v_purchase_date date;
  v_min_receipt_date date;
  v_baseline_date date;
  v_baseline_anchored boolean := false;
  v_points jsonb := '[]'::jsonb;
  v_baseline jsonb := NULL;
  v_n_undated int;
  v_undated_total numeric;
  v_final numeric := 0;
  v_has_baseline boolean := false;
BEGIN
  -- Money is the owner's (owner rule, 2026-09-28): the signed-in owner, uploader or a contributor with
  -- access sees it; every other caller gets the same curve with its amounts masked. A private vehicle
  -- reads as NULL for anyone its policies exclude.
  SELECT (auth.uid() IS NOT NULL AND (auth.uid() IN (owner_id, user_id, created_by_user_id, uploaded_by)
            OR public.vehicle_user_has_access(id, auth.uid()))),
         coalesce(is_public, false), purchase_price, purchase_date
  INTO v_owner, v_visible, v_purchase_price, v_purchase_date
  FROM vehicles WHERE id = p_vehicle;
  v_owner := COALESCE(v_owner, false);
  IF NOT (coalesce(v_visible, false) OR v_owner) THEN
    RETURN NULL;
  END IF;

  SELECT min(coalesce(receipt_date, transaction_date, purchase_date))
  INTO v_min_receipt_date
  FROM receipts
  WHERE vehicle_id = p_vehicle AND superseded_at IS NULL AND NOT public.receipt_doc_kind_quoted(document_kind)
    AND coalesce(receipt_date, transaction_date, purchase_date) IS NOT NULL;

  SELECT count(*), coalesce(sum(coalesce(total_amount, total)), 0)
  INTO v_n_undated, v_undated_total
  FROM receipts
  WHERE vehicle_id = p_vehicle AND superseded_at IS NULL AND NOT public.receipt_doc_kind_quoted(document_kind)
    AND coalesce(receipt_date, transaction_date, purchase_date) IS NULL;

  IF v_purchase_price IS NOT NULL AND v_purchase_price > 0 THEN
    IF v_purchase_date IS NOT NULL THEN
      v_baseline_date := v_purchase_date; v_baseline_anchored := false;
    ELSIF v_min_receipt_date IS NOT NULL THEN
      v_baseline_date := v_min_receipt_date; v_baseline_anchored := true;
    END IF;
    IF v_baseline_date IS NOT NULL THEN
      v_has_baseline := true; v_final := v_purchase_price;
    END IF;
  END IF;

  WITH evt AS (
    SELECT v_baseline_date AS d, NULL::uuid AS rid, true AS is_baseline,
           v_purchase_price AS amt, NULL::text AS vn, v_baseline_anchored AS anchored
    WHERE v_has_baseline
    UNION ALL
    SELECT coalesce(r.receipt_date, r.transaction_date, r.purchase_date) AS d,
           r.id AS rid, false AS is_baseline,
           coalesce(r.total_amount, r.total) AS amt, r.vendor_name AS vn, false AS anchored
    FROM receipts r
    WHERE r.vehicle_id = p_vehicle AND r.superseded_at IS NULL AND NOT public.receipt_doc_kind_quoted(r.document_kind)
      AND coalesce(r.receipt_date, r.transaction_date, r.purchase_date) IS NOT NULL
  ),
  calc AS (
    SELECT evt.*, row_number() OVER w AS ord, sum(amt) OVER w AS running
    FROM evt
    WINDOW w AS (ORDER BY d, is_baseline DESC, rid NULLS FIRST ROWS UNBOUNDED PRECEDING)
  )
  SELECT
    coalesce(jsonb_agg(
      CASE WHEN is_baseline THEN
        jsonb_build_object('date', d, 'delta', round(amt, 2), 'cumulative', round(running, 2),
          'kind', 'purchase', 'proven', true, 'anchored_date', anchored,
          'source', CASE WHEN v_owner THEN
                      CASE WHEN anchored THEN 'vehicles.purchase_price (date anchored to first receipt)'
                           ELSE 'vehicles.purchase_price' END ELSE NULL END)
      ELSE
        jsonb_build_object('date', d, 'delta', round(amt, 2), 'cumulative', round(running, 2),
          'kind', 'parts', 'proven', true,
          'source', CASE WHEN v_owner THEN coalesce(nullif(vn, ''), 'receipts') ELSE NULL END)
      END
      ORDER BY ord), '[]'::jsonb),
    v_final + coalesce(sum(amt) FILTER (WHERE NOT is_baseline), 0)
  INTO v_points, v_final
  FROM calc;

  IF v_has_baseline THEN
    v_baseline := jsonb_build_object('date', v_baseline_date,
      'delta', round(v_purchase_price, 2), 'cumulative', round(v_purchase_price, 2),
      'kind', 'purchase', 'proven', true, 'anchored_date', v_baseline_anchored,
      'source', CASE WHEN v_owner THEN
                  CASE WHEN v_baseline_anchored THEN 'vehicles.purchase_price (date anchored to first receipt)'
                       ELSE 'vehicles.purchase_price' END ELSE NULL END);
  END IF;

  v_doc := jsonb_build_object('vehicle_id', p_vehicle, 'is_owner_view', v_owner,
    'n_points', jsonb_array_length(v_points),
    'baseline', coalesce(v_baseline, jsonb_build_object('present', false,
                  'note', 'No purchase_price or no dated receipt to anchor a baseline.')),
    'points', v_points,
    'undated', jsonb_build_object('n_undated', v_n_undated, 'undated_total', round(v_undated_total, 2)),
    'final_cumulative_dated', round(v_final, 2),
    'total_with_undated', round(v_final + v_undated_total, 2));
  IF NOT v_owner THEN
    v_doc := public.jsonb_mask_keys(v_doc, ARRAY['delta', 'cumulative', 'undated_total', 'final_cumulative_dated', 'total_with_undated']);
  END IF;
  RETURN v_doc || jsonb_build_object('money_masked', NOT v_owner);
END;
$function$;

CREATE OR REPLACE FUNCTION public.refresh_portfolio_stats_cache()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  SET LOCAL statement_timeout = '600000'; -- 10 min, overrides the 2min default

  UPDATE portfolio_stats_cache SET
    total_vehicles        = agg.total_vehicles,
    total_value           = agg.total_value,
    market_interest_value = agg.market_interest_value,
    rnm_vehicle_count     = agg.rnm_vehicle_count,
    for_sale_count        = agg.for_sale_count,
    active_auctions       = agg.active_auctions,
    sales_count_today     = agg.sales_count_today,
    sales_volume_today    = agg.sales_volume_today,
    vehicles_added_today  = agg.vehicles_added_today,
    value_realized_total  = agg.value_realized_total,
    updated_at            = NOW()
  FROM (
    SELECT
      COUNT(*)                                                              AS total_vehicles,
      COALESCE(SUM(
        CASE
          WHEN auction_outcome = 'reserve_not_met'
            THEN COALESCE(NULLIF(current_value,0), NULLIF(purchase_price,0), 0)
          WHEN sale_status = 'auction_live'
            THEN COALESCE(NULLIF(high_bid,0), NULLIF(asking_price,0), 0)
          ELSE COALESCE(
            NULLIF(sale_price,0), NULLIF(winning_bid,0), NULLIF(high_bid,0),
            NULLIF(asking_price,0), NULLIF(current_value,0), NULLIF(purchase_price,0), 0)
        END
      ) FILTER (
        WHERE NOT (auction_outcome = 'sold'
                   AND COALESCE(sale_price, winning_bid, high_bid, 0) < 500)
      ), 0)                                                                 AS total_value,
      COALESCE(SUM(high_bid) FILTER (
        WHERE auction_outcome = 'reserve_not_met' AND high_bid > 0
      ), 0)                                                                 AS market_interest_value,
      COUNT(*) FILTER (
        WHERE auction_outcome = 'reserve_not_met' AND high_bid > 0
      )                                                                     AS rnm_vehicle_count,
      COUNT(*) FILTER (
        WHERE is_for_sale = true
           OR (asking_price > 0 AND COALESCE(auction_outcome,'') != 'sold')
      )                                                                     AS for_sale_count,
      COUNT(*) FILTER (
        WHERE sale_status = 'auction_live'
      )                                                                     AS active_auctions,
      COUNT(*) FILTER (
        WHERE sale_date >= CURRENT_DATE AND sale_price >= 500
      )                                                                     AS sales_count_today,
      COALESCE(SUM(sale_price) FILTER (
        WHERE sale_date >= CURRENT_DATE AND sale_price >= 500
      ), 0)                                                                 AS sales_volume_today,
      COUNT(*) FILTER (
        WHERE created_at >= CURRENT_DATE
      )                                                                     AS vehicles_added_today,
      COALESCE(SUM(sale_price) FILTER (
        WHERE sale_price > 0
      ), 0)                                                                 AS value_realized_total
    FROM vehicles
    WHERE is_public = true AND status != 'pending'
  ) agg
  WHERE id = 'global';
END;
$function$;

CREATE OR REPLACE FUNCTION public.market_segment_stats(p_segment_id uuid)
 RETURNS TABLE(vehicle_count bigint, market_cap_usd numeric, change_7d_pct numeric, change_30d_pct numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_has_vph BOOLEAN;
BEGIN
  -- Check if vehicle_price_history table exists
  SELECT (to_regclass('public.vehicle_price_history') IS NOT NULL) INTO v_has_vph;

  RETURN QUERY
  WITH seg AS (
    SELECT * FROM market_segments WHERE id = p_segment_id
  ),
  veh AS (
    SELECT 
      v.id, 
      COALESCE(v.current_value::numeric, 0) AS current_value,
      v.year,
      v.make,
      v.model,
      v.location,
      v.is_public
    FROM vehicles v
    CROSS JOIN seg s
    WHERE COALESCE(v.is_public, true) = true
      AND v.current_value IS NOT NULL
      AND v.current_value > 0
      AND (s.year_min IS NULL OR v.year >= s.year_min)
      AND (s.year_max IS NULL OR v.year <= s.year_max)
      AND (s.makes IS NULL OR v.make = ANY(s.makes))
      AND (
        s.model_keywords IS NULL OR EXISTS (
          SELECT 1
          FROM unnest(s.model_keywords) kw
          WHERE v.model ILIKE ('%' || kw || '%')
             OR COALESCE(v.trim, '') ILIKE ('%' || kw || '%')
        )
      )
  ),
  base_stats AS (
    SELECT
      COUNT(*)::bigint AS vehicle_count,
      COALESCE(SUM(current_value), 0)::numeric(15,2) AS market_cap_usd
    FROM veh
  ),
  -- Calculate 7-day price changes using REAL price history
  price_changes_7d AS (
    SELECT
      AVG(v.current_value)::numeric AS avg_current,
      AVG(COALESCE(ph_old.value, v.current_value))::numeric AS avg_7d_ago
    FROM veh v
    LEFT JOIN LATERAL (
      SELECT ph.value
      FROM public.vehicle_price_history ph
      WHERE ph.vehicle_id = v.id
        AND ph.as_of <= NOW() - INTERVAL '7 days'
        AND ph.as_of >= NOW() - INTERVAL '14 days'  -- Look in a window
      ORDER BY ph.as_of DESC
      LIMIT 1
    ) ph_old ON (v_has_vph)
  ),
  -- Calculate 30-day price changes using REAL price history  
  price_changes_30d AS (
    SELECT
      AVG(v.current_value)::numeric AS avg_current,
      AVG(COALESCE(ph_old.value, v.current_value))::numeric AS avg_30d_ago
    FROM veh v
    LEFT JOIN LATERAL (
      SELECT ph.value
      FROM public.vehicle_price_history ph
      WHERE ph.vehicle_id = v.id
        AND ph.as_of <= NOW() - INTERVAL '30 days'
        AND ph.as_of >= NOW() - INTERVAL '45 days'  -- Look in a window
      ORDER BY ph.as_of DESC
      LIMIT 1
    ) ph_old ON (v_has_vph)
  )
  SELECT
    bs.vehicle_count,
    bs.market_cap_usd,
    -- Real 7-day change calculation
    CASE 
      WHEN pc7.avg_7d_ago IS NULL OR pc7.avg_7d_ago <= 0 THEN NULL
      ELSE ROUND(((pc7.avg_current - pc7.avg_7d_ago) / pc7.avg_7d_ago * 100)::numeric, 2)
    END AS change_7d_pct,
    -- Real 30-day change calculation
    CASE 
      WHEN pc30.avg_30d_ago IS NULL OR pc30.avg_30d_ago <= 0 THEN NULL
      ELSE ROUND(((pc30.avg_current - pc30.avg_30d_ago) / pc30.avg_30d_ago * 100)::numeric, 2)
    END AS change_30d_pct
  FROM base_stats bs
  LEFT JOIN price_changes_7d pc7 ON true
  LEFT JOIN price_changes_30d pc30 ON true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.recalculate_vehicle_value_from_evidence()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
  parts_value INTEGER;
  labor_value INTEGER;
  photo_count INTEGER;
  v_purchase_price NUMERIC;
BEGIN
  -- Get vehicle purchase price
  SELECT COALESCE(v.purchase_price, 0) INTO v_purchase_price
  FROM vehicles v
  WHERE v.id = NEW.vehicle_id;

  -- Count photos
  SELECT COUNT(*) INTO photo_count
  FROM vehicle_images
  WHERE vehicle_id = NEW.vehicle_id;

  -- Calculate value from AI-detected parts in timeline
  SELECT 
    COALESCE(SUM(jsonb_array_length(COALESCE(metadata->'ai_detected_parts', '[]'::jsonb))) * 50, 0),
    COALESCE(COUNT(*) * 150, 0)
  INTO parts_value, labor_value
  FROM timeline_events
  WHERE vehicle_id = NEW.vehicle_id
    AND metadata ? 'ai_detected_parts';

  -- Update vehicle value
  UPDATE vehicles
  SET 
    current_value = v_purchase_price + parts_value + labor_value,
    value_breakdown = jsonb_build_object(
      'purchase_price', v_purchase_price,
      'parts_value', parts_value,
      'labor_value', labor_value,
      'photo_count', photo_count,
      'calculation_method', 'Photo evidence + AI parts detection',
      'last_updated', NOW()
    ),
    value_score = LEAST(100, 20 + (photo_count / 10) + CASE WHEN parts_value > 0 THEN 30 ELSE 0 END),
    updated_at = NOW()
  WHERE id = NEW.vehicle_id;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_user_reconciliation(p_user_id uuid DEFAULT NULL::uuid, p_section text DEFAULT NULL::text)
 RETURNS TABLE(section text, item text, label text, severity text, n bigint, of_n bigint, source text, as_of timestamp with time zone, note text, examples jsonb, ord integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
#variable_conflict use_column
DECLARE
  v_uid uuid := coalesce(p_user_id, auth.uid());
BEGIN
  IF v_uid IS NULL
     OR NOT (auth.uid() IS NOT DISTINCT FROM v_uid OR coalesce(auth.role(), '') = 'service_role') THEN
    RETURN;
  END IF;

  IF p_section IS NULL OR p_section = 'vehicles' THEN
  RETURN QUERY
  WITH v AS (
    SELECT ve.id, ve.canonical_sold_price FROM vehicles ve JOIN discovered_vehicles d ON d.vehicle_id = ve.id
    WHERE d.user_id = v_uid AND d.is_active AND d.relationship_type = 'previously_owned'
  ),
  vv AS (
    SELECT DISTINCT ON (x.vehicle_id) x.vehicle_id, x.estimated_value, x.valuation_date
    FROM vehicle_valuations x WHERE x.vehicle_id IN (SELECT id FROM v)
    ORDER BY x.vehicle_id, x.valuation_date DESC NULLS LAST
  )
  SELECT 'vehicles'::text, 'valuation / sold'::text, NULL::text, NULL::text, count(vv.vehicle_id), count(*), NULL::text, now(),
         string_agg(format('valuation %s from %s vs hammer %s', vv.estimated_value, vv.valuation_date::date, v.canonical_sold_price), ' | ' ORDER BY v.id), NULL::jsonb, 19
  FROM v LEFT JOIN vv ON vv.vehicle_id = v.id;
  END IF;

  IF p_section IS NULL OR p_section = 'books' THEN
  RETURN QUERY
  WITH cars AS (
    SELECT ve.id, concat_ws(' ', ve.year, ve.make, ve.model) AS name, ve.canonical_sold_price AS sold_usd, NULL::text AS sold_source, ve.purchase_price, 0::numeric AS hours, NULL::numeric AS purchase_usd
    FROM vehicles ve JOIN discovered_vehicles d ON d.vehicle_id = ve.id WHERE d.user_id = v_uid AND d.is_active AND d.relationship_type = 'previously_owned'
  )
  SELECT 'books'::text, 'books / cars'::text, NULL::text, NULL::text, count(*), count(*), NULL::text, now(), NULL::text,
         jsonb_agg(jsonb_build_object(
           'vehicle_id', c.id, 'vehicle', c.name, 'sold_usd', c.sold_usd,
           'sold_source', coalesce(c.sold_source, 'vehicles.canonical_sold_price'),
           'hours', c.hours, 'purchase_usd', c.purchase_usd,
           'purchase_on_row_unsourced', CASE WHEN c.purchase_usd IS NULL THEN c.purchase_price END,
           'return_per_hour', CASE WHEN c.purchase_usd IS NOT NULL AND c.hours > 0
                                   THEN round((c.sold_usd - c.purchase_usd) / c.hours, 2) END,
           'blocked_on', CASE WHEN c.purchase_usd IS NULL THEN 'purchase price has no source'
                              WHEN c.hours = 0 THEN 'no documented hours' END)
           ORDER BY c.sold_usd DESC NULLS LAST),
         5
  FROM cars c HAVING count(*) > 0;
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_vehicle_profile_data(p_vehicle_id uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  result json;
  v_uid uuid := auth.uid();
  v_service boolean := COALESCE(auth.jwt() ->> 'role', '') = 'service_role';
  v_public boolean;
  v_insider boolean;     -- same test as vehicles_private_select
  v_image_insider boolean := false;
  v_org_member boolean;  -- same test as "Organization members can view org vehicle images"
  v_redirect uuid;
BEGIN
  -- COALESCE: a NULL owner_id/uploaded_by makes the comparison NULL, and NOT (false OR NULL)
  -- is NULL, which IF treats as false -- that let a signed-in stranger open a private vehicle
  -- in the local test.
  -- profile_deleted_redirect_v1: public means vehicle_publicly_readable (public, and not deleted unless merged); a
  -- deleted merged car answers a non-insider with the redirect only, never its profile.
  SELECT public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id),
         CASE WHEN v.deleted_at IS NOT NULL THEN v.merged_into_vehicle_id END,
         COALESCE(v_service OR (v_uid IS NOT NULL AND (
           v_uid = v.user_id
           OR v_uid = v.owner_id
           OR v_uid = v.uploaded_by
           OR public.vehicle_user_has_access(v.id, v_uid))), false)
    INTO v_public, v_redirect, v_insider
  FROM public.vehicles v
  WHERE v.id = p_vehicle_id;

  IF NOT FOUND OR NOT (v_public OR v_insider) THEN
    RETURN NULL;
  END IF;
  IF v_redirect IS NOT NULL AND NOT v_insider THEN
    -- A redirect to a car that is not publicly readable (private, or deleted and unmerged) would name it to an outsider:
    -- answer as missing (2026-11-25, 2% sample: 194 of 748 public stubs point at one).
    IF NOT EXISTS (SELECT 1 FROM public.vehicles t WHERE t.id = v_redirect
                   AND public.vehicle_publicly_readable(t.is_public, t.deleted_at, t.merged_into_vehicle_id)) THEN
      RETURN NULL;
    END IF;
    RETURN json_build_object('vehicle', json_build_object('id', p_vehicle_id, 'merged_into_vehicle_id', v_redirect));
  END IF;

  SELECT json_build_object(
    'vehicle', json_build_object('id', p_vehicle_id, 'money_masked', NOT v_insider),
    'latest_valuation', (
      SELECT row_to_json(vv.*)
      FROM public.vehicle_valuations vv
      WHERE vv.vehicle_id = p_vehicle_id
      ORDER BY vv.valuation_date DESC
      LIMIT 1
    )
  ) INTO result;

  RETURN result;
EXCEPTION
  WHEN others THEN
    RAISE WARNING 'get_vehicle_profile_data failed for vehicle %: %', p_vehicle_id, SQLERRM;
    RETURN NULL;
END;
$function$;

CREATE TRIGGER auto_update_valuation_trigger AFTER INSERT OR UPDATE ON public.timeline_events FOR EACH ROW WHEN ((new.metadata ? 'ai_detected_parts'::text)) EXECUTE FUNCTION public.recalculate_vehicle_value_from_evidence();
CREATE TRIGGER trg_log_vehicle_price_history AFTER UPDATE OF msrp, purchase_price, current_value, asking_price, sale_price ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.log_vehicle_price_history();

ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "vehicles_anon_public_only" ON public.vehicles AS RESTRICTIVE FOR SELECT TO anon
  USING ((is_public = true));
CREATE POLICY "vehicles_private_select" ON public.vehicles AS PERMISSIVE FOR SELECT TO public
  USING (((NOT vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id)) AND (( SELECT auth.uid() AS uid) IS NOT NULL) AND ((( SELECT auth.uid() AS uid) = user_id) OR (( SELECT auth.uid() AS uid) = owner_id) OR (( SELECT auth.uid() AS uid) = uploaded_by) OR vehicle_user_has_access(id, ( SELECT auth.uid() AS uid)))));
CREATE POLICY "vehicles_public_select" ON public.vehicles AS PERMISSIVE FOR SELECT TO public
  USING ((vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) OR (auth.role() = 'service_role'::text)));
ALTER TABLE public.vehicle_valuations ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Public vehicle valuations" ON public.vehicle_valuations AS PERMISSIVE FOR SELECT TO public
  USING ((EXISTS ( SELECT 1
   FROM vehicles
  WHERE ((vehicles.id = vehicle_valuations.vehicle_id) AND vehicles.is_public))));
ALTER TABLE public.vehicle_price_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Owners can view all price history for their vehicles" ON public.vehicle_price_history AS PERMISSIVE FOR SELECT TO public
  USING ((EXISTS ( SELECT 1
   FROM vehicles v
  WHERE ((v.id = vehicle_price_history.vehicle_id) AND ((v.user_id = ( SELECT auth.uid() AS uid)) OR (v.owner_id = ( SELECT auth.uid() AS uid)))))));
CREATE POLICY "Users can view price history for public vehicles" ON public.vehicle_price_history AS PERMISSIVE FOR SELECT TO public
  USING (((price_type IS DISTINCT FROM 'purchase'::text) AND (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE ((v.id = vehicle_price_history.vehicle_id) AND (v.is_public = true))))));
ALTER TABLE public.vehicle_stats_cache ENABLE ROW LEVEL SECURITY;
CREATE POLICY "vehicle_stats_cache_public_read" ON public.vehicle_stats_cache AS PERMISSIVE FOR SELECT TO public
  USING (((vehicle_id IS NULL) OR (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE (v.id = vehicle_stats_cache.vehicle_id)))));
ALTER TABLE public.vehicle_validation_issues ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Anyone can view validation issues" ON public.vehicle_validation_issues AS PERMISSIVE FOR SELECT TO public
  USING (((vehicle_id IS NULL) OR (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE (v.id = vehicle_validation_issues.vehicle_id)))));
ALTER TABLE public.price_change_alerts ENABLE ROW LEVEL SECURITY;
CREATE POLICY "price_alerts_read" ON public.price_change_alerts AS PERMISSIVE FOR SELECT TO public
  USING (((changed_by = ( SELECT auth.uid() AS uid)) OR (reviewed_by = ( SELECT auth.uid() AS uid)) OR ((vehicle_id IS NULL) OR (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE (v.id = price_change_alerts.vehicle_id))))));
ALTER TABLE public.superseded_rows ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.field_evidence ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Public can view field evidence" ON public.field_evidence FOR SELECT USING (true);
ALTER TABLE public.nuke_estimates ENABLE ROW LEVEL SECURITY;
CREATE POLICY nuke_estimates_read ON public.nuke_estimates FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = nuke_estimates.vehicle_id));
CREATE POLICY nuke_estimates_service_write ON public.nuke_estimates USING (auth.role() = 'service_role'::text);

-- The live grants: visitors read the tables under test, of the cars all but what was paid for them, and may call the car page, the summary and the three sums; whoever is signed in may ask
-- for a garage, a reconciliation and a shop's priorities. The corrector and the refresh of the stored sums are the service role's.
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;
GRANT SELECT ON public.vehicle_valuations, public.vehicle_price_history, public.vehicle_valuations_cache, public.vehicle_stats_cache, public.vehicle_validation_issues, public.price_change_alerts, public.field_evidence, public.build_cost_summary, public.nuke_estimates, public.portfolio_stats_cache TO anon, authenticated;
GRANT SELECT (id, is_public, deleted_at, merged_into_vehicle_id, user_id, owner_id, uploaded_by, created_by_user_id, make, model, year, msrp, current_value, asking_price, sale_price, provenance_metadata, created_at, updated_at, value_score, value_breakdown, deal_score)
  ON public.vehicles TO anon, authenticated;
REVOKE ALL ON FUNCTION public.correct_vehicle_purchase_provenance(jsonb, text, text), public.refresh_portfolio_stats_cache() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.correct_vehicle_purchase_provenance(jsonb, text, text), public.refresh_portfolio_stats_cache() TO service_role;
REVOKE ALL ON FUNCTION public.get_user_garage(uuid), public.get_user_reconciliation(uuid, text), public.shop_priorities_read(timestamptz, uuid), public.work_order_org_member(uuid, uuid),
  public.shop_priority_default_assumptions(), public.lot_presence_read(timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_user_garage(uuid), public.get_user_reconciliation(uuid, text), public.shop_priorities_read(timestamptz, uuid) TO authenticated, service_role;
