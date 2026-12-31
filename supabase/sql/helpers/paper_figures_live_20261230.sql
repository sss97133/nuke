-- Live texts of 2026-12-30 (pg_get_functiondef, pg_policies) for test_paper_figures_stay_with_the_car.sql: the guards a car's sale price passes through, the writer
-- that archives an event, the price history and the trigger that fills it, the tie tests, the read rules of field_evidence and the watch's tables. Schema only; no
-- production row is copied. The tables hold the columns these functions name, with their live types. get_field_provenance stands here with its live header and the parts that read field_evidence alone, word for
-- word; the rest of its 760 lines reads twenty other relations and is not touched. Stubs, not under test: vehicle_user_has_access (the car's own people and
-- one administrator), vehicle_sale_basis, resolve_platform_slug, the dollar rate and label_holds_contact. Load into an empty disposable PG17 database.
-- guardrail-allow(center-key-fk): sale_correction_context.vehicle_id: test copy of the live table
CREATE SCHEMA auth;
CREATE SCHEMA viewer_text;
GRANT USAGE ON SCHEMA auth, viewer_text TO anon, authenticated, service_role;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT auth.jwt() ->> 'role' $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (auth.jwt() ->> 'sub')::uuid $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid, created_by_user_id uuid,
  year integer, make text, model text, source text, listing_source text, discovery_source text, auction_source text, listing_url text, discovery_url text, notes text, import_metadata jsonb,
  price integer, sale_price integer, sale_price_usd numeric, sale_price_currency text, sale_price_fx_rate numeric, sale_price_fx_date date, sale_price_fx_source text, sale_price_fx_provider text,
  sale_date date, sale_status text DEFAULT 'available', auction_outcome text, reserve_status text, canonical_platform text, canonical_outcome text, canonical_sold_price numeric,
  msrp numeric(10,2), purchase_price numeric(10,2), current_value numeric(10,2), asking_price numeric, bat_sold_price numeric(10,2), sold_price integer, high_bid integer, winning_bid integer, origin_metadata jsonb DEFAULT '{}', created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now(),
  CONSTRAINT vehicles_sale_price_fx_consistent CHECK (sale_price_currency IS NULL OR upper(sale_price_currency) = 'USD' OR sale_price_fx_rate IS NULL OR (sale_price IS NOT NULL
    AND sale_date IS NOT NULL AND sale_price_usd = round(sale_price::numeric * sale_price_fx_rate, 2) AND sale_price_fx_date BETWEEN sale_date - 7 AND sale_date)));
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), source_platform text NOT NULL, source_url text,
  source_listing_id text, event_type text NOT NULL DEFAULT 'auction', event_status text NOT NULL DEFAULT 'active', ended_at timestamptz, sold_at timestamptz, starting_price numeric,
  current_price numeric, final_price numeric, buy_now_price numeric, hammer_price numeric, gross_price numeric, high_bid numeric, currency_code text, metadata jsonb DEFAULT '{}',
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), image_url text);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL, display_name text,
  user_row_visibility text CHECK (user_row_visibility IN ('shown', 'hidden')));
CREATE TABLE public.field_evidence_source_type_map (raw_source_type text PRIMARY KEY, observation_source_slug text, method text NOT NULL, artifact_kind text NOT NULL, basis text NOT NULL);
CREATE TABLE public.field_evidence (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), field_name text NOT NULL, proposed_value text NOT NULL,
  source_type text NOT NULL, source_confidence integer, extraction_context text, status text DEFAULT 'pending', raw_extraction_data jsonb, supporting_signals jsonb, created_at timestamptz DEFAULT now(),
  UNIQUE (vehicle_id, field_name, source_type, proposed_value));
CREATE TABLE public.superseded_rows (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_table text NOT NULL, row_id uuid NOT NULL, row_data jsonb NOT NULL,
  superseded_at timestamptz NOT NULL DEFAULT now(), asserted_by text NOT NULL, source jsonb NOT NULL, reason text NOT NULL, restored_at timestamptz);
CREATE TABLE public.vehicle_price_history (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id) ON DELETE CASCADE,
  price_type text NOT NULL CHECK (price_type = ANY (ARRAY['msrp', 'purchase', 'current', 'asking', 'sale'])), value numeric NOT NULL, source text NOT NULL DEFAULT 'vehicles', as_of timestamptz NOT NULL DEFAULT now(),
  confidence integer NOT NULL DEFAULT 80, created_at timestamptz NOT NULL DEFAULT now(), is_estimate boolean DEFAULT false, is_approximate boolean DEFAULT false, logged_by uuid, proof_type text, proof_url text,
  seller_name text, buyer_name text, notes text, is_outlier boolean NOT NULL DEFAULT false, outlier_reason text);
CREATE TABLE public.projection_outcomes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), projection_type text NOT NULL, projected_value numeric NOT NULL,
  projected_at timestamptz NOT NULL DEFAULT now(), model_metadata jsonb, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.make_model_terminal_snapshot (subject_id uuid PRIMARY KEY, payload jsonb, computed_at timestamptz, compute_ms integer, attempted_at timestamptz NOT NULL DEFAULT now(), last_error text);
CREATE TABLE public.sale_correction_context (txid bigint NOT NULL, vehicle_id uuid NOT NULL, run_id text, source_ref text, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.private_row_probes (
  rank integer NOT NULL, relation text NOT NULL, row_key text NOT NULL DEFAULT 'id', subject_kind text NOT NULL CHECK (subject_kind IN ('image', 'vehicle', 'user', 'flag', 'visibility', 'withheld_column', 'private_column')),
  subject_column text NOT NULL, owner_lane text NOT NULL, note text NOT NULL CHECK (length(btrim(note)) >= 12),
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}' CHECK (audiences <@ '{anon,authenticated}'::text[] AND cardinality(audiences) > 0),
  sample_size integer NOT NULL DEFAULT 50 CHECK (sample_size BETWEEN 1 AND 500), active boolean NOT NULL DEFAULT true, added_at timestamptz NOT NULL DEFAULT now(),
  reader text NOT NULL DEFAULT '', reader_args text, reader_ids text, sample_filter text CHECK (position(';' IN sample_filter) = 0), reader_tail text,
  CHECK (reader ~ '^([a-z_][a-z0-9_]*)?$' AND (reader_ids IS NULL OR (reader <> '' AND reader_ids::jsonpath IS NOT NULL))), PRIMARY KEY (relation, subject_kind, subject_column, reader));
CREATE TABLE public.private_row_policy_copies (reader text NOT NULL, relation text NOT NULL, policy_filter text NOT NULL, recorded_hash text NOT NULL CHECK (recorded_hash ~ '^[0-9a-f]{32}$'),
  note text NOT NULL CHECK (note <> ''), owner_lane text, first_recorded_at timestamptz NOT NULL DEFAULT now(), recorded_at timestamptz NOT NULL DEFAULT now(), active boolean NOT NULL DEFAULT true,
  PRIMARY KEY (reader, relation, policy_filter));
CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0), said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30));
CREATE TABLE public.done_check_runs (key text NOT NULL REFERENCES public.done_checks (key), run_day date NOT NULL, left_n bigint, of_n bigint);
-- The one kind of row on the live database that can hold on to an event of a paper: its key says nothing about what happens when the event goes.
CREATE TABLE public.reported_spend_statements (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), since_event_id uuid REFERENCES public.vehicle_events (id));

CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT p_user_id = 'ad000000-0000-0000-0000-000000000001' OR EXISTS (SELECT 1 FROM vehicles v WHERE v.id = p_vehicle_id AND p_user_id IN (v.user_id, v.owner_id, v.uploaded_by)) $$;
CREATE FUNCTION public.vehicle_sale_basis(text, text, text, text, text, numeric, text, jsonb, timestamptz) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN $1 = 'sold' OR $2 = 'sold' THEN 'status' END $$;
CREATE FUNCTION public.resolve_platform_slug(text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT $1 $$;
CREATE FUNCTION public.vehicle_sale_price_fx_usd_preferred(numeric, text, date) RETURNS TABLE (amount_usd numeric, fx_rate numeric, fx_date date, fx_source text, fx_provider text) LANGUAGE sql AS $$
  SELECT round($1 * 2, 2), 2::numeric, $3, 'test rate', 'test' $$;
CREATE FUNCTION viewer_text.label_holds_contact(p_field text, p_value text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT p_value LIKE '%@%' $$;

CREATE OR REPLACE FUNCTION public.is_public_page(p_url text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  SELECT coalesce(p_url ~* '^https?://[^/\s]+\.[a-z]{2,}([/:?#]|$)'
    AND p_url !~* '^https?://([^/]*[.@])?(supabase\.(co|in)|nuke\.ag|(mail|drive|docs)\.google\.com|outlook\.[a-z.]+|facebook\.com/(groups|messages))([/:?#]|$)', false)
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

CREATE OR REPLACE FUNCTION public.vehicle_listing_viewer_tied(p_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_uid uuid;
BEGIN
  IF auth.role() = 'service_role' THEN
    RETURN true;
  END IF;
  v_uid := auth.uid();
  IF v_uid IS NULL THEN
    RETURN false;
  END IF;
  RETURN EXISTS (
    SELECT 1 FROM public.vehicles v
    WHERE v.id = p_vehicle_id
      AND (coalesce(v_uid IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by), false)
           OR public.vehicle_user_has_access(v.id, v_uid))
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sale_correction_context_ok(p_vehicle uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select exists (select 1 from sale_correction_context c
                  where c.txid = txid_current() and c.vehicle_id = p_vehicle
                    and nullif(c.run_id, '') is not null and nullif(c.source_ref, '') is not null)
$function$;

CREATE OR REPLACE FUNCTION public.register_sale_correction_context(p_vehicle uuid, p_run_id text, p_source_ref text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if nullif(p_run_id, '') is null or nullif(p_source_ref, '') is null then
    raise exception 'register_sale_correction_context: run id and source ref are both required (vehicle %)', p_vehicle;
  end if;
  insert into sale_correction_context (txid, vehicle_id, run_id, source_ref) values (txid_current(), p_vehicle, p_run_id, p_source_ref);
end $function$;

CREATE OR REPLACE FUNCTION public.guard_vehicle_sale_price()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  -- A NULL or non-positive sale_price claims nothing.
  IF NEW.sale_price IS NULL OR NEW.sale_price <= 0 THEN
    RETURN NEW;
  END IF;

  -- A status says money moved (the 'status' basis in vehicle_sale_basis()).
  IF NEW.sale_status = 'sold' OR NEW.auction_outcome = 'sold' THEN
    RETURN NEW;
  END IF;

  -- The correction chokepoint runs under this transaction-local flag (see 20260927020100).
  IF sale_correction_context_ok(NEW.id) THEN
    RETURN NEW;
  END IF;

  -- Legacy rows (247,954 priced-without-status on 2026-09-27): every other column stays writable;
  -- the price itself may only change with a status, or through the chokepoint.
  IF TG_OP = 'UPDATE' THEN
    IF NEW.sale_price IS NOT DISTINCT FROM OLD.sale_price THEN
      RETURN NEW;
    END IF;
  END IF;

  RAISE EXCEPTION USING
    ERRCODE    = 'check_violation',
    CONSTRAINT = 'vehicles_sale_price_requires_sold_status',
    TABLE      = 'vehicles',
    COLUMN     = 'sale_price',
    MESSAGE    = format('vehicles.sale_price = %s refused for %s: no sold status (sale_status = %L, auction_outcome = %L)',
                        NEW.sale_price, NEW.id, NEW.sale_status, NEW.auction_outcome),
    DETAIL     = 'A price alone is a bid, an ask or an estimate, never a sale (vehicle_sale_basis, 2026-09-27).',
    HINT       = 'Write a quote to asking_price and a bid to high_bid / winning_bid. Write a sale with sale_status = ''sold'' or auction_outcome = ''sold'' in the same statement. Supersede a wrong sale value through correct_vehicle_sale_provenance_batch(), never by overwriting it.';
END;
$function$;

CREATE OR REPLACE FUNCTION public.vehicles_guard_sale_fields()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if old.sale_price is not null and new.sale_price is null then
    if sale_correction_context_ok(new.id) then
      if new.sale_price_usd is not null and coalesce(new.sale_price_currency, 'USD') <> 'USD' then
        raise exception 'sale correction may not null sale_price while keeping sale_price_usd (vehicle %)', new.id
          using errcode = '23514';
      end if;
      return new;
    end if;
    new.sale_price := old.sale_price;
    new.sale_date := old.sale_date;
    new.sale_status := old.sale_status;
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.trg_resolve_canonical_columns()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
  raw_source TEXT;
  best_price NUMERIC;
  price_type TEXT;
  sale_basis TEXT;
BEGIN
  -- 1. canonical_platform: resolve from first non-null source column
  raw_source := COALESCE(NEW.source, NEW.listing_source, NEW.discovery_source, NEW.auction_source);
  IF raw_source IS NOT NULL THEN
    NEW.canonical_platform := resolve_platform_slug(raw_source);
  ELSE
    NEW.canonical_platform := 'unknown';
  END IF;

  -- 2. canonical_outcome: a consummated sale is a STATUS, or (pre-2026-09-27 rows only) the
  --    platform's own sale marker. A price alone is a bid, an ask or an estimate
  --    (2026-09-27: 30,612 unsold BaT lots, 4,612 Mecum bid-goes-on lots, 6,155 Cars & Bids
  --    reserve-not-met lots and 82 RM Sotheby's low estimates were all sitting in sale_price).
  sale_basis := vehicle_sale_basis(NEW.sale_status, NEW.auction_outcome, NEW.canonical_platform,
                                   NEW.listing_url, NEW.discovery_url, NEW.sale_price::numeric,
                                   NEW.notes, NEW.import_metadata, NEW.created_at);
  IF sale_basis IS NOT NULL THEN
    NEW.canonical_outcome := 'sold';
  ELSIF NEW.sale_status IN ('not_sold', 'unsold', 'bid_to') OR NEW.reserve_status = 'reserve_not_met'
        OR NEW.auction_outcome IN ('reserve_not_met', 'no_sale') THEN
    NEW.canonical_outcome := 'reserve_not_met';
  ELSIF NEW.sale_status IN ('auction_live', 'upcoming') THEN
    NEW.canonical_outcome := 'active';
  ELSIF NEW.sale_status = 'for_sale' OR (COALESCE(NEW.asking_price, 0) > 0 AND COALESCE(NEW.sale_status, 'available') NOT IN ('ended')) THEN
    NEW.canonical_outcome := 'for_sale';
  ELSIF NEW.sale_status = 'ended' THEN
    NEW.canonical_outcome := 'ended';
  ELSIF NEW.sale_status = 'available' AND (COALESCE(NEW.high_bid, 0) > 0 OR COALESCE(NEW.winning_bid, 0) > 0) THEN
    NEW.canonical_outcome := 'ended';
  ELSE
    NEW.canonical_outcome := 'unknown';
  END IF;

  -- A revert-by-run restore (no_sale_price_clear_revert_v1) sets canonical_sold_price explicitly and says so.
  IF current_setting('app.canonical_price_restore', true) = 'on' AND TG_OP = 'UPDATE' THEN
    RETURN NEW;
  END IF;

  -- 3. canonical_sold_price: a transaction price, or an ask for a for-sale car. Never a bid.
  CASE NEW.canonical_outcome
    WHEN 'sold' THEN
      best_price := COALESCE(
        NULLIF(NEW.sale_price, 0)::NUMERIC,
        NULLIF(NEW.winning_bid, 0)::NUMERIC,
        NULLIF(NEW.bat_sold_price, 0),
        NULLIF(NEW.sold_price, 0)::NUMERIC,
        NULLIF(NEW.high_bid, 0)::NUMERIC,
        NULLIF(NEW.price, 0)::NUMERIC
      );
    WHEN 'active' THEN
      -- T7 (2026-11-14): a live or upcoming lot has no sold price.
      best_price := NULL;
    WHEN 'for_sale' THEN
      best_price := COALESCE(
        NULLIF(NEW.asking_price, 0),
        NULLIF(NEW.price, 0)::NUMERIC
      );
    WHEN 'reserve_not_met' THEN
      -- FIR-15 (2026-12-09): an unsold lot has no sold price. Its high bid stays in
      -- vehicles.high_bid and auction_events.high_bid (price_kind 'high_bid_unsold').
      best_price := NULL;
    WHEN 'ended' THEN
      -- FIR-15: ended without a sale marker is not a sale either.
      best_price := NULL;
    ELSE
      best_price := COALESCE(
        NULLIF(NEW.sale_price, 0)::NUMERIC,
        NULLIF(NEW.bat_sold_price, 0),
        NULLIF(NEW.sold_price, 0)::NUMERIC,
        NULLIF(NEW.winning_bid, 0)::NUMERIC,
        NULLIF(NEW.high_bid, 0)::NUMERIC,
        NULLIF(NEW.asking_price, 0),
        NULLIF(NEW.price, 0)::NUMERIC
      );
  END CASE;

  NEW.canonical_sold_price := best_price;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.vehicles_sale_currency_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  ev_cur text;
  ev_day date;
  n_cur int;
  moved boolean := TG_OP = 'INSERT';  -- the amount or its currency was written
  inherited boolean := false;         -- the label on the row belongs to the amount being replaced
  fx record;
BEGIN
  IF NEW.sale_price IS NULL OR NEW.sale_price <= 0 THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' THEN
    moved := (NEW.sale_price, NEW.sale_price_currency) IS DISTINCT FROM (OLD.sale_price, OLD.sale_price_currency);
    inherited := NEW.sale_price IS DISTINCT FROM OLD.sale_price AND NEW.sale_price_currency IS NOT NULL
             AND NEW.sale_price_currency IS NOT DISTINCT FROM OLD.sale_price_currency;
    IF NOT moved AND NEW.sale_date IS NOT DISTINCT FROM OLD.sale_date THEN RETURN NEW; END IF;
  END IF;

  IF moved THEN
    SELECT min(upper(e.currency_code)), count(DISTINCT upper(coalesce(e.currency_code, '?'))),
           max((coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date)
      INTO ev_cur, n_cur, ev_day
      FROM public.vehicle_events e
     WHERE e.vehicle_id = NEW.id
       AND (e.final_price = NEW.sale_price OR e.hammer_price = NEW.sale_price);
    IF n_cur = 1 AND ev_cur IS NOT NULL THEN
      IF NEW.sale_price_currency IS NULL OR inherited THEN
        IF ev_cur <> coalesce(upper(NEW.sale_price_currency), 'USD') THEN
          NEW.sale_price_currency := nullif(ev_cur, 'USD');
        END IF;
      ELSIF upper(NEW.sale_price_currency) <> ev_cur THEN
        RAISE EXCEPTION 'vehicles.sale_price % labelled % but matches vehicle_events price in % (vehicle %)',
          NEW.sale_price, NEW.sale_price_currency, ev_cur, NEW.id
          USING ERRCODE = 'check_violation',
                HINT = 'Write the native amount with its currency, or the USD amount to sale_price_usd.';
      END IF;
    ELSIF inherited AND NEW.sale_date IS DISTINCT FROM OLD.sale_date THEN
      NEW.sale_price_currency := NULL;
    END IF;
  END IF;

  IF coalesce(upper(NEW.sale_price_currency), 'USD') = 'USD' THEN
    IF TG_OP = 'UPDATE' AND coalesce(upper(OLD.sale_price_currency), 'USD') <> 'USD' THEN
      NEW.sale_price_usd := NULL; NEW.sale_price_fx_rate := NULL; NEW.sale_price_fx_date := NULL;
      NEW.sale_price_fx_source := NULL; NEW.sale_price_fx_provider := NULL;
    END IF;
    RETURN NEW;
  END IF;

  NEW.sale_date := coalesce(NEW.sale_date, ev_day);
  -- The writer's own conversion, when it is one (the terms of vehicles_sale_price_fx_consistent).
  IF NEW.sale_price_fx_source IS NOT NULL AND NEW.sale_price_usd = round(NEW.sale_price * NEW.sale_price_fx_rate, 2)
     AND NEW.sale_price_fx_date BETWEEN NEW.sale_date - 7 AND NEW.sale_date THEN
    RETURN NEW;
  END IF;
  BEGIN
    SELECT * INTO STRICT fx
      FROM public.vehicle_sale_price_fx_usd_preferred(NEW.sale_price, NEW.sale_price_currency, NEW.sale_date);
    NEW.sale_price_usd := fx.amount_usd; NEW.sale_price_fx_rate := fx.fx_rate; NEW.sale_price_fx_date := fx.fx_date;
    NEW.sale_price_fx_source := fx.fx_source; NEW.sale_price_fx_provider := fx.fx_provider;
  EXCEPTION WHEN raise_exception THEN  -- the function's own "no rate" and "no date"
    RAISE WARNING 'vehicles_sale_currency_guard: % % of vehicle % is not on the car row: %',
      NEW.sale_price_currency, NEW.sale_price, NEW.id, SQLERRM;
    IF TG_OP = 'UPDATE' AND OLD.sale_price IS NOT NULL THEN
      NEW.sale_price := OLD.sale_price; NEW.sale_price_currency := OLD.sale_price_currency; NEW.sale_date := OLD.sale_date;
      NEW.sale_price_usd := OLD.sale_price_usd; NEW.sale_price_fx_rate := OLD.sale_price_fx_rate;
      NEW.sale_price_fx_date := OLD.sale_price_fx_date; NEW.sale_price_fx_source := OLD.sale_price_fx_source;
      NEW.sale_price_fx_provider := OLD.sale_price_fx_provider;
    ELSE
      NEW.sale_price_fx_source := 'currency_guard: ' || NEW.sale_price_currency || ' ' || NEW.sale_price || ' not written, no dollar rate for its day';
      NEW.sale_price := NULL; NEW.sale_price_currency := NULL; NEW.sale_price_usd := NULL;
      NEW.sale_price_fx_rate := NULL; NEW.sale_price_fx_date := NULL; NEW.sale_price_fx_provider := NULL;
    END IF;
  END;
  RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.correct_vehicle_event_link(p_rows jsonb, p_asserted_by text DEFAULT 'agent'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  r          jsonb;
  v_ev       vehicle_events%ROWTYPE;
  v_action   text;
  v_to       uuid;
  v_dup      uuid;
  v_moved    int := 0;
  v_dups     int := 0;
  v_archived int := 0;
  v_stale    jsonb := '[]'::jsonb;
  v_missing  jsonb := '[]'::jsonb;
BEGIN
  IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN
    RAISE EXCEPTION 'correct_vehicle_event_link: p_rows must be a JSON array';
  END IF;
  IF jsonb_array_length(p_rows) > 500 THEN
    RAISE EXCEPTION 'correct_vehicle_event_link: at most 500 rows per call (got %)', jsonb_array_length(p_rows);
  END IF;

  FOR r IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
    IF r -> 'source' IS NULL OR coalesce(r -> 'source' ->> 'ref', '') = '' THEN
      RAISE EXCEPTION 'correct_vehicle_event_link: event % has no cited source (source.ref)', r ->> 'event_id';
    END IF;
    v_action := r ->> 'action';
    IF v_action IS NULL OR v_action NOT IN ('move', 'archive') THEN
      RAISE EXCEPTION 'correct_vehicle_event_link: action % not allowed (move | archive)', v_action;
    END IF;

    SELECT * INTO v_ev FROM vehicle_events WHERE id = (r ->> 'event_id')::uuid FOR UPDATE;
    IF NOT FOUND THEN
      v_missing := v_missing || jsonb_build_array(r ->> 'event_id');
      CONTINUE;
    END IF;
    IF v_ev.vehicle_id IS DISTINCT FROM (r ->> 'expected_vehicle_id')::uuid THEN
      v_stale := v_stale || jsonb_build_array(jsonb_build_object('event_id', v_ev.id, 'live_vehicle_id', v_ev.vehicle_id,
                                                                 'expected_vehicle_id', r ->> 'expected_vehicle_id'));
      CONTINUE;
    END IF;

    IF v_action = 'move' THEN
      v_to := (r ->> 'to_vehicle_id')::uuid;
      IF v_to IS NULL OR NOT EXISTS (SELECT 1 FROM vehicles WHERE id = v_to AND deleted_at IS NULL) THEN
        RAISE EXCEPTION 'correct_vehicle_event_link: target vehicle % is missing or deleted', v_to;
      END IF;
      v_dup := NULL;
      SELECT t.id INTO v_dup FROM vehicle_events t
      WHERE t.vehicle_id = v_to AND t.id <> v_ev.id
        AND t.source_platform IS NOT DISTINCT FROM v_ev.source_platform
        AND ((v_ev.source_listing_id IS NOT NULL AND t.source_listing_id = v_ev.source_listing_id)
          OR (v_ev.source_listing_id IS NULL AND t.source_listing_id IS NULL AND t.source_url = v_ev.source_url))
      LIMIT 1;
      IF v_dup IS NULL THEN
        UPDATE vehicle_events SET
          vehicle_id = v_to,
          updated_at = now(),
          metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object('link_corrections',
            coalesce(metadata -> 'link_corrections', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
              'from_vehicle_id', v_ev.vehicle_id, 'to_vehicle_id', v_to, 'source', r -> 'source',
              'reason', r ->> 'reason', 'asserted_by', p_asserted_by, 'asserted_at', now())))
        WHERE id = v_ev.id;
        v_moved := v_moved + 1;
        CONTINUE;
      END IF;
      INSERT INTO superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
      VALUES ('vehicle_events', v_ev.id, to_jsonb(v_ev), p_asserted_by,
              (r -> 'source') || jsonb_build_object('duplicate_of_event', v_dup, 'lot_vehicle_id', v_to),
              coalesce(r ->> 'reason', 'misattached event') || ' — the lot''s own vehicle already holds this event (duplicate)');
      DELETE FROM vehicle_events WHERE id = v_ev.id;
      v_dups := v_dups + 1;
      CONTINUE;
    END IF;

    -- 'archive': the lot has no vehicle in the database
    INSERT INTO superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
    VALUES ('vehicle_events', v_ev.id, to_jsonb(v_ev), p_asserted_by, r -> 'source',
            coalesce(r ->> 'reason', 'misattached event; its lot has no vehicle in the database'));
    DELETE FROM vehicle_events WHERE id = v_ev.id;
    v_archived := v_archived + 1;
  END LOOP;

  RETURN jsonb_build_object('ok', true, 'moved', v_moved, 'retired_duplicates', v_dups, 'retired_no_vehicle', v_archived,
    'stale', v_stale, 'missing', v_missing, 'asserted_by', p_asserted_by);
END;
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
$function$
;
CREATE TRIGGER trg_log_vehicle_price_history AFTER UPDATE OF msrp, purchase_price, current_value, asking_price, sale_price ON public.vehicles FOR EACH ROW EXECUTE FUNCTION log_vehicle_price_history();
CREATE TRIGGER trg_guard_vehicle_sale_price BEFORE INSERT OR UPDATE OF sale_price, sale_status, auction_outcome ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.guard_vehicle_sale_price();
CREATE TRIGGER trg_resolve_canonical_columns BEFORE INSERT OR UPDATE OF source, listing_source, discovery_source, auction_source, price, asking_price, sale_price, sold_price, bat_sold_price, high_bid,
  winning_bid, sale_status, reserve_status, auction_outcome ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.trg_resolve_canonical_columns();
CREATE TRIGGER trg_vehicles_sale_currency_guard BEFORE INSERT OR UPDATE OF sale_price, sale_price_currency, sale_date ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.vehicles_sale_currency_guard();
CREATE TRIGGER vehicles_guard_sale_fields_bu BEFORE UPDATE OF sale_price, sale_date, sale_status ON public.vehicles FOR EACH ROW
  WHEN (old.sale_price IS NOT NULL AND new.sale_price IS NULL) EXECUTE FUNCTION public.vehicles_guard_sale_fields();

CREATE OR REPLACE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  _res := (
  with req as materialized (
    select case auth.role() when 'service_role' then 'service_role'
             when 'authenticated' then 'authenticated' else 'anon' end as role_name
  ), viewer as materialized (
    select r.role_name,
           (r.role_name = 'service_role'
             -- a caller with no user id is never tied; skip the call for anon
             or (auth.uid() is not null and coalesce(public.vehicle_viewer_tied(p_vehicle_id), false))) as privileged
    from req r
  ), visible_images as materialized (
    select i.id, i.image_url from public.vehicle_images i where i.vehicle_id = p_vehicle_id
  ), money_viewer as materialized (
    -- field_evidence_money_sources_v1: rows read from the owner's books (quickbooks, invoices, receipts, bank and
    -- card statements) are shown only to a viewer tied to the vehicle (and the service role), as the table's own
    -- read policy has required since 20261116014000.
    select coalesce(public.vehicle_listing_viewer_tied(p_vehicle_id), false) as tied
  ), current_field_evidence as materialized (
    -- Resolve an explicit source once. A malformed/withdrawn ID must not fall
    -- through to a coincidentally matching URL or become an uncited claim.
    select fe.*,i.id as visible_image_id,i.image_url as visible_image_url
    from public.field_evidence fe
    left join lateral (
      select vi.id, vi.image_url
      from (
        select vi.id, vi.image_url
        from visible_images vi
        where (fe.raw_extraction_data->>'photo_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
               or (fe.raw_extraction_data->>'photo_id' is null
                   and fe.raw_extraction_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'))
          and vi.id = coalesce(
                case when fe.raw_extraction_data->>'photo_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                     then (fe.raw_extraction_data->>'photo_id')::uuid end,
                case when fe.raw_extraction_data->>'photo_id' is null
                      and fe.raw_extraction_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                     then (fe.raw_extraction_data->>'image_id')::uuid end)
        union all
        select vi.id, vi.image_url
        from visible_images vi
        where fe.raw_extraction_data->>'photo_id' is null
          and fe.raw_extraction_data->>'image_id' is null
          and nullif(btrim(fe.raw_extraction_data->>'image_url'), '') is not null
          and vi.image_url = fe.raw_extraction_data->>'image_url'
      ) vi
      order by vi.id limit 1
    ) i on (
      fe.raw_extraction_data->>'photo_id' is not null
      or fe.raw_extraction_data->>'image_id' is not null
      or nullif(btrim(fe.raw_extraction_data->>'image_url'), '') is not null
    )
    where fe.vehicle_id=p_vehicle_id and fe.field_name=p_field
      and coalesce(fe.proposed_value,'')<>'' and fe.status<>'superseded' and fe.status not like 'rejected%'
      -- field_evidence_contact_v1 (20261230031500): field_evidence_contact_read hides a label that holds a contact likewise.
      and ((select privileged from viewer) or not viewer_text.label_holds_contact(fe.field_name, fe.proposed_value))
      and (coalesce(fe.source_type,'') not in ('quickbooks','invoice','email_receipt','receipt','bank_statement','card_statement')
        or (select tied from money_viewer))
      -- field_evidence's read policy "Anyone can view evidence": seller and buyer identity fields only for a signed-in
      -- caller; the service role bypasses RLS.
      and ((select role_name from req) = 'service_role'
        or (coalesce(fe.source_type,'') not in ('quickbooks','invoice','email_receipt','receipt','bank_statement','card_statement')
            and ((select role_name from req) = 'authenticated'
              or coalesce(fe.field_name,'') not in ('seller_name','seller_profile_url','seller_phone','seller_email','buyer_name')))
        or ((select role_name from req) = 'authenticated' and (select tied from money_viewer)))
      and (nullif(btrim(fe.raw_extraction_data->>'image_url'),'') is null
        or fe.raw_extraction_data->>'image_url'=i.image_url)
      and (fe.raw_extraction_data->>'photo_id' is null or fe.raw_extraction_data->>'image_id' is null
        or lower(fe.raw_extraction_data->>'photo_id')=lower(fe.raw_extraction_data->>'image_id'))
      and (not (fe.raw_extraction_data->>'photo_id' is not null or fe.raw_extraction_data->>'image_id' is not null
        or nullif(btrim(fe.raw_extraction_data->>'image_url'),'') is not null) or i.id is not null)
  ), evidence_rows as materialized (
          select jsonb_build_object(
            'source','field_evidence','value',fe.proposed_value,
            'source_type',fe.source_type,'confidence',fe.source_confidence,
            'verified',(fe.status='accepted'),'reasoning',fe.extraction_context,
            'image_id',fe.visible_image_id,'at',fe.created_at) as e
          from current_field_evidence fe
  )
  select jsonb_build_object(
    'source_image_url', coalesce(
        (select fe.visible_image_url from current_field_evidence fe
          where fe.visible_image_id is not null
          order by fe.source_confidence desc nulls last,fe.created_at desc limit 1)),
    'evidence', coalesce((select jsonb_agg(e order by (e->>'confidence')::numeric desc nulls last)
      from evidence_rows), '[]'::jsonb))
  );
  RETURN _res;
END;
$function$;

-- Who may read what, as live: the policies of field_evidence word for word (the contract checks their recorded hash).
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.field_evidence ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.field_evidence_source_type_map ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.superseded_rows ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_price_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT USING ((coalesce(is_public, false) AND deleted_at IS NULL) OR auth.role() = 'service_role' OR auth.uid() IN (user_id, owner_id));
CREATE POLICY vehicle_events_public_read ON public.vehicle_events FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_events.vehicle_id));
CREATE POLICY "Users can view price history for public vehicles" ON public.vehicle_price_history FOR SELECT USING ((price_type IS DISTINCT FROM 'purchase'::text) AND (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_price_history.vehicle_id AND v.is_public = true)));
CREATE POLICY "Owners can view all price history for their vehicles" ON public.vehicle_price_history FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_price_history.vehicle_id AND (v.user_id = (SELECT auth.uid()) OR v.owner_id = (SELECT auth.uid()))));
CREATE POLICY fesm_read ON public.field_evidence_source_type_map FOR SELECT USING (true);
CREATE POLICY "Anyone can view evidence" ON public.field_evidence FOR SELECT USING (
  (coalesce(source_type, '') <> ALL (ARRAY['quickbooks', 'invoice', 'email_receipt', 'receipt', 'bank_statement', 'card_statement'])
    AND ((SELECT auth.role()) = 'authenticated' OR coalesce(field_name, '') <> ALL (ARRAY['seller_name', 'seller_profile_url', 'seller_phone', 'seller_email', 'buyer_name']))
    AND (vehicle_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = field_evidence.vehicle_id)))
  OR ((SELECT auth.role()) = 'authenticated' AND public.vehicle_listing_viewer_tied(vehicle_id)));
CREATE POLICY "Service role manages evidence" ON public.field_evidence FOR ALL TO service_role USING (true);
CREATE POLICY field_evidence_contact_read ON public.field_evidence AS RESTRICTIVE FOR SELECT TO anon, authenticated USING (
  CASE WHEN (octet_length(proposed_value) > 9 OR proposed_value LIKE '%@%')
        AND field_name = ANY ('{make,model,normalized_model,title,listing_title,location,listing_location,listing_location_raw,city,trim,series,body_style,engine_type,engine_size,engine_code,transmission,drivetrain,fuel_type,color,interior_color,title_status,bat_listing_title,make_claim,model_claim,makemodel_text,engine,exterior_color,body_type,drive_type}'::text[])
        AND proposed_value ~ '@|\+[0-9]|[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]' AND viewer_text.label_holds_contact(field_name, proposed_value)
       THEN coalesce(public.vehicle_viewer_tied(vehicle_id), false) ELSE true END);
GRANT SELECT ON public.vehicles, public.vehicle_events, public.vehicle_price_history, public.field_evidence, public.field_evidence_source_type_map TO anon, authenticated;
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;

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

CREATE OR REPLACE FUNCTION public.private_row_policy_copy_hash_live()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE live text; n int;
BEGIN
  IF NOT NEW.active THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND OLD.active
     AND NEW.relation IS NOT DISTINCT FROM OLD.relation
     AND NEW.policy_filter IS NOT DISTINCT FROM OLD.policy_filter
     AND NEW.recorded_hash IS NOT DISTINCT FROM OLD.recorded_hash THEN
    RETURN NEW;
  END IF;
  -- shapes the table's CHECKs refuse never reach the hash (the hash would EXECUTE the filter)
  IF NEW.relation IS NULL OR NEW.relation !~ '^[a-z_][a-z0-9_]*$'
     OR NEW.policy_filter IS NULL OR NEW.policy_filter = '' OR position(';' IN NEW.policy_filter) > 0 THEN
    RETURN NEW;
  END IF;
  BEGIN
    SELECT h.policy_hash, h.policies INTO live, n FROM public.private_row_policy_hash(NEW.relation, NEW.policy_filter) h;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'private_row_policy_copies: policy_filter % on % does not evaluate (%)', NEW.policy_filter, NEW.relation, SQLERRM
      USING ERRCODE = 'check_violation';
  END;
  IF live IS NULL THEN
    RAISE EXCEPTION 'private_row_policy_copies: % copy of %: policy_filter % selects no live policy', NEW.reader, NEW.relation, NEW.policy_filter
      USING ERRCODE = 'check_violation';
  END IF;
  IF NEW.recorded_hash IS DISTINCT FROM live THEN
    RAISE EXCEPTION 'private_row_policy_copies: % copy of % records %, but the live hash is % (% policies); re-read the reader against the live policies, then record the live hash',
      NEW.reader, NEW.relation, NEW.recorded_hash, live, n
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $function$;

CREATE TRIGGER private_row_policy_copy_hash_live BEFORE INSERT OR UPDATE ON public.private_row_policy_copies FOR EACH ROW EXECUTE FUNCTION public.private_row_policy_copy_hash_live();
INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, note, owner_lane)
SELECT 'get_field_provenance(uuid,text)', 'field_evidence', x.f, h.policy_hash, 'restates the read policies in the definer body', 'ta-readers'
  FROM (VALUES ($q$p.cmd IN ('SELECT', 'ALL')$q$)) x (f), LATERAL public.private_row_policy_hash('field_evidence', x.f) h;
