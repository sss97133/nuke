-- A listing row whose title, trim, model or item-specific box holds a phone number or an email is read directly only by a
-- viewer tied to the car. The row itself is testimony and stays as landed: this file adds read policies and changes no value.
-- 20261230013500 does the same for the car's own labels, and its label_contact_at is the only detector used here.
--
--   contact_withheld_rows            the listing observations withheld: relation and row id, never the text. No visitor reads it.
--   trg_listing_contact_withheld     on vehicle_observations: puts a listing on the list in the transaction that lands it. It
--                                    never raises, so no writer starts to fail.
--   vo_contact_withheld_read         RESTRICTIVE read policy: a listed row needs a tied viewer (vehicle_viewer_tied).
--   field_evidence_contact_read,     the same for the two tables with one label a row. They test the row's own value, so they
--   extraction_metadata_contact_read need no list and no trigger, and hold for every row from the start.
--   contact_withheld_scan(ids)       the trigger's test for the listings of up to 500 cars, as counts. service_role only.
--   get_field_provenance and         read as their owner, so a policy does not reach them: they take the same test. Their rows
--   retained_projection_verdicts_for in private_row_policy_copies record the new policies. A claim drawn from a withheld
--                                    listing goes with it, as both already do for any other restricted source.
--
-- Why a yes/no test and not one array of ids a query: PostgreSQL hashes `<> ALL (array)` only when the array is a constant at
-- plan time, so an array read from the list is searched end to end for every row (PostgreSQL 17, 1,000 ids: 24 ms more on a
-- 5,000-row read of field_evidence), and a hashed sub-select reads the whole list again for every query. An observation read
-- already costs far more than one primary-key probe. The two functions a policy calls are in viewer_text, a schema the API does
-- not expose, and neither can list ids.
--
-- Cost (local PostgreSQL 17, 300,000 observations and 600,000 rows in each of the other two, read as anon): 3 us a listing, on an
-- observation read that already takes 40 us a row or more. An evidence row costs 0.3 to 0.6 us more: 0.03 ms for one car, 1.5 to
-- 3 ms for 5,000 rows. That is over 10% of a bare count of them, as any test of a row would be. The trigger adds 0.02 to 0.04 ms
-- to a listing, 0.2 ms to the few that need the full test, and nothing to other kinds.
--
-- Scope: these three tables. A policy on a table that many readers count by index alone would slow them, so any other table is a
-- change of its own.
-- Contract: supabase/sql/test_contact_withheld_rows.sql.
-- Undo: supabase/rollbacks/20261230031500_contact_withheld_rows_down.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regprocedure('public.label_contact_at(text)') IS NULL THEN
    RAISE EXCEPTION 'label_contact_at (20261230013500) is not live; apply it first';
  END IF;
  IF to_regnamespace('viewer_text') IS NULL OR to_regprocedure('public.vehicle_viewer_tied(uuid)') IS NULL THEN
    RAISE EXCEPTION 'the viewer_text schema or vehicle_viewer_tied(uuid) is missing';
  END IF;
END $guard$;

CREATE TABLE IF NOT EXISTS public.contact_withheld_rows (
  relation text NOT NULL CHECK (relation = 'vehicle_observations'),
  row_id uuid NOT NULL,
  noted_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (relation, row_id)
);
ALTER TABLE public.contact_withheld_rows ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.contact_withheld_rows FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, DELETE ON public.contact_withheld_rows TO service_role;

-- The names a short label goes by: the car's own label columns (vehicle_labels_of), and what a landed row calls the same boxes.
CREATE OR REPLACE FUNCTION public.listing_label_keys() RETURNS text[]
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
  SELECT ARRAY['make', 'model', 'normalized_model', 'title', 'listing_title', 'location', 'listing_location', 'listing_location_raw',
    'city', 'trim', 'series', 'body_style', 'engine_type', 'engine_size', 'engine_code', 'transmission', 'drivetrain', 'fuel_type',
    'color', 'interior_color', 'title_status',
    'bat_listing_title', 'make_claim', 'model_claim', 'makemodel_text', 'engine', 'exterior_color', 'body_type', 'drive_type']
$f$;

CREATE OR REPLACE FUNCTION viewer_text.label_holds_contact(p_field text, p_value text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  -- Every contact label_contact_at finds has an @, a + before a digit, or seven digits laid out like a phone number. That test
  -- is about 200 times cheaper than the detector, and almost every label stops at it.
  RETURN coalesce(p_field = ANY (public.listing_label_keys())
    AND p_value ~ '@|\+[0-9]|[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]'
    AND public.label_contact_at(p_value) IS NOT NULL, false);
END $f$;

CREATE OR REPLACE FUNCTION viewer_text.contact_withheld(p_relation text, p_row_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  RETURN EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.relation = p_relation AND w.row_id = p_row_id);
END $f$;

-- One listing's labels: its structured_data, and in extraction_metadata.raw the title, the two parsed models and the item
-- specifics. A VIN box holds a VIN, and a short old one looks like a phone number.
CREATE OR REPLACE FUNCTION public.listing_labels_hold_contact(p_data jsonb, p_metadata jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
DECLARE v_specifics jsonb := p_metadata #> '{raw,specifics}';
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM unnest(public.listing_label_keys()) k WHERE viewer_text.label_holds_contact(k, p_data ->> k)
  ) OR EXISTS (
    SELECT 1 FROM unnest(ARRAY[p_metadata #>> '{raw,title}', p_metadata #>> '{raw,identity_claims,model,value}',
                               p_metadata #>> '{raw,title_parse,model}']) v
     WHERE viewer_text.label_holds_contact('title', v)
  ) OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_specifics) = 'array' THEN v_specifics ELSE '[]'::jsonb END) s
     WHERE coalesce(s ->> 'name', '') !~* '(^|[^a-z])vin([^a-z]|$)|vehicle identification'
       AND viewer_text.label_holds_contact('title', s ->> 'value')
  );
END $f$;

CREATE OR REPLACE FUNCTION public.trg_listing_contact_withheld() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  IF public.listing_labels_hold_contact(NEW.structured_data, NEW.extraction_metadata) THEN
    INSERT INTO public.contact_withheld_rows (relation, row_id) VALUES ('vehicle_observations', NEW.id) ON CONFLICT DO NOTHING;
  END IF;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'contact_withheld_rows: listing % was not tested (%)', NEW.id, SQLSTATE;
  RETURN NULL;
END $f$;

CREATE OR REPLACE FUNCTION public.contact_withheld_scan(p_vehicle_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE v_listed integer; v_added integer; v_evidence integer; v_metadata integer;
BEGIN
  IF coalesce(cardinality(p_vehicle_ids), 0) > 500 THEN RAISE EXCEPTION 'contact_withheld_scan: at most 500 cars a call'; END IF;
  WITH held AS MATERIALIZED (
    SELECT o.id FROM public.vehicle_observations o
     WHERE o.vehicle_id = ANY (p_vehicle_ids) AND o.kind = 'listing'
       AND public.listing_labels_hold_contact(o.structured_data, o.extraction_metadata)
  ), added AS (
    INSERT INTO public.contact_withheld_rows (relation, row_id) SELECT 'vehicle_observations', h.id FROM held h
    ON CONFLICT DO NOTHING RETURNING 1
  )
  SELECT (SELECT count(*) FROM held), (SELECT count(*) FROM added) INTO v_listed, v_added;
  SELECT count(*) INTO v_evidence FROM public.field_evidence e
   WHERE e.vehicle_id = ANY (p_vehicle_ids) AND viewer_text.label_holds_contact(e.field_name, e.proposed_value);
  SELECT count(*) INTO v_metadata FROM public.extraction_metadata e
   WHERE e.vehicle_id = ANY (p_vehicle_ids) AND viewer_text.label_holds_contact(e.field_name, e.field_value);
  RETURN jsonb_build_object('cars', (SELECT count(DISTINCT i) FROM unnest(p_vehicle_ids) i),
    'vehicle_observations', v_listed, 'added', v_added, 'field_evidence', v_evidence, 'extraction_metadata', v_metadata);
END $f$;

DO $acl$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.listing_label_keys()', 'public.listing_labels_hold_contact(jsonb, jsonb)',
    'public.trg_listing_contact_withheld()', 'public.contact_withheld_scan(uuid[])',
    'viewer_text.label_holds_contact(text, text)', 'viewer_text.contact_withheld(text, uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END $acl$;
-- A policy calls its functions as the reader.
GRANT EXECUTE ON FUNCTION viewer_text.label_holds_contact(text, text), viewer_text.contact_withheld(text, uuid) TO anon, authenticated;

COMMENT ON TABLE public.contact_withheld_rows IS
  'Listing observations whose title, trim, model or item-specific box holds a phone number or an email: ids only, never the text. Policy vo_contact_withheld_read shows them only to a viewer tied to the car. Written by trg_listing_contact_withheld and contact_withheld_scan; service_role takes a row off by deleting its entry.';
COMMENT ON FUNCTION public.contact_withheld_scan(uuid[]) IS
  'Puts the landed listings of up to 500 cars that hold a contact in a label on contact_withheld_rows, and counts the field_evidence and extraction_metadata rows their policies withhold. Counts only; safe to run again. service_role.';
COMMENT ON FUNCTION viewer_text.contact_withheld(text, uuid) IS
  'Whether one row is on contact_withheld_rows, for the read policy. It answers for an id the caller already has; it cannot list ids.';
COMMENT ON FUNCTION viewer_text.label_holds_contact(text, text) IS
  'Whether a short label (listing_label_keys) holds a phone number or an email, for the read policies. Tests only the text it is given.';

-- Writers and readers use these tables all the time, so each change waits for its lock in short tries, one table at a time.
DO $observations$
DECLARE
  v_labels text := (SELECT string_agg(format('NEW.structured_data ->> %L', k), ', ') FROM unnest(public.listing_label_keys()) k);
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      LOCK TABLE public.vehicle_observations IN ACCESS EXCLUSIVE MODE;
      -- The same cheap test over the label values alone: an ordinary listing stops here.
      EXECUTE format($t$
        CREATE OR REPLACE TRIGGER trg_listing_contact_withheld
          AFTER INSERT OR UPDATE OF kind, structured_data, extraction_metadata ON public.vehicle_observations FOR EACH ROW
          WHEN (NEW.kind = 'listing' AND concat_ws(' x ', %s, NEW.extraction_metadata #>> '{raw,title}',
                  NEW.extraction_metadata #>> '{raw,identity_claims,model,value}', NEW.extraction_metadata #>> '{raw,title_parse,model}',
                  NEW.extraction_metadata #>> '{raw,specifics}') ~ '@|\+[0-9]|[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]')
          EXECUTE FUNCTION public.trg_listing_contact_withheld()$t$, v_labels);
      DROP POLICY IF EXISTS vo_contact_withheld_read ON public.vehicle_observations;
      CREATE POLICY vo_contact_withheld_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING (CASE WHEN kind = 'listing' AND viewer_text.contact_withheld('vehicle_observations', id)
                    THEN coalesce(public.vehicle_viewer_tied(vehicle_id), false) ELSE true END);
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $observations$;

CREATE OR REPLACE FUNCTION pg_temp.label_value_policy(p_table text, p_policy text, p_value_column text) RETURNS void
LANGUAGE plpgsql AS $f$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      EXECUTE format('LOCK TABLE public.%I IN ACCESS EXCLUSIVE MODE', p_table);
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', p_policy, p_table);
      -- Cheapest test first: no phone number is shorter than 10 characters, and a shorter email has an @.
      EXECUTE format($p$
        CREATE POLICY %1$I ON public.%2$I AS RESTRICTIVE FOR SELECT TO anon, authenticated
          USING (CASE WHEN (octet_length(%3$I) > 9 OR %3$I LIKE '%%@%%') AND field_name = ANY (%4$L::text[])
                       AND %3$I ~ '@|\+[0-9]|[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]'
                       AND viewer_text.label_holds_contact(field_name, %3$I)
                      THEN coalesce(public.vehicle_viewer_tied(vehicle_id), false) ELSE true END)$p$,
        p_policy, p_table, p_value_column, public.listing_label_keys());
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $f$;
SELECT pg_temp.label_value_policy('field_evidence', 'field_evidence_contact_read', 'proposed_value');
SELECT pg_temp.label_value_policy('extraction_metadata', 'extraction_metadata_contact_read', 'field_value');

-- The two readers that restate these policies because they run as their owner.
DO $readers$
DECLARE
  r record; v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_field_provenance(uuid,text)', 'contact_withheld_rows_v1',
     E'      and (public.observation_is_public(o.kind,o.structured_data)\n',
     $t$      -- contact_withheld_rows_v1 (20261230031500): vo_contact_withheld_read hides a listed row from a caller not tied to the
      -- vehicle; a claim drawn from a listed row goes with it.
      and ((select privileged from viewer)
        or not exists (select 1 from public.contact_withheld_rows w
                        where w.relation = 'vehicle_observations' and w.row_id in (o.id, a.id)))
$t$),
    ('public.get_field_provenance(uuid,text)', 'field_evidence_contact_v1',
     E'      and (coalesce(fe.source_type,\'\') not in (\'quickbooks\',\'invoice\',\'email_receipt\',\'receipt\',\'bank_statement\',\'card_statement\')\n        or (select tied from money_viewer))\n',
     $t$      -- field_evidence_contact_v1 (20261230031500): field_evidence_contact_read hides a label that holds a contact likewise.
      and ((select privileged from viewer) or not viewer_text.label_holds_contact(fe.field_name, fe.proposed_value))
$t$),
    ('public.retained_projection_verdicts_for(uuid[])', 'contact_withheld_rows_v1',
     E'     AND coalesce(p.extraction_method, \'\') <> ALL (ARRAY[\'garage_owner_correction_v1\', \'owner_statement_v1\',\n',
     $t$     -- contact_withheld_rows_v1 (20261230031500): vo_contact_withheld_read hides a listed row from anon: neither the source p
     -- nor the projection o may be listed
     AND NOT EXISTS (SELECT 1 FROM public.contact_withheld_rows w
                      WHERE w.relation = 'vehicle_observations' AND w.row_id IN (p.id, o.id))
$t$)) x(reader, marker, anchor, term) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    CONTINUE WHEN position(r.marker IN v_def) > 0;
    IF (length(v_def) - length(replace(v_def, r.anchor, ''))) / length(r.anchor) <> 1 THEN
      RAISE EXCEPTION '%: the line before % is not where this patch expects it; re-read the reader', r.reader, r.marker;
    END IF;
    EXECUTE replace(v_def, r.anchor, r.term || r.anchor);
  END LOOP;
END $readers$;

-- The register of readers that restate these policies records what is live now, but only when the policies differ from what it
-- last recorded by the ones above and no other reader is on it.
DO $copies$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  r record; v_without text; v_live text;
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NULL THEN RETURN; END IF;
  FOR r IN SELECT * FROM (VALUES
    ('vehicle_observations', 'vo_contact_withheld_read', ARRAY['get_field_provenance(uuid,text)', 'retained_projection_verdicts_for(uuid[])']),
    ('field_evidence', 'field_evidence_contact_read', ARRAY['get_field_provenance(uuid,text)'])) x(rel, pol, readers) LOOP
    SELECT h.policy_hash INTO v_without FROM public.private_row_policy_hash(r.rel, c_filter || format(' AND p.policyname <> %L', r.pol)) h;
    SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash(r.rel, c_filter) h;
    IF EXISTS (SELECT 1 FROM public.private_row_policy_copies c
                WHERE c.relation = r.rel AND c.policy_filter = c_filter AND c.active
                  AND (c.recorded_hash NOT IN (v_without, v_live) OR c.reader <> ALL (r.readers))) THEN
      RAISE EXCEPTION 'the read policies of %, or the readers that restate them, changed by more than this file; re-read those readers', r.rel;
    END IF;
    UPDATE public.private_row_policy_copies c
       SET recorded_hash = v_live, recorded_at = now(), note = c.note || ' | 20261230031500 adds ' || r.pol
     WHERE c.relation = r.rel AND c.policy_filter = c_filter AND c.active AND c.recorded_hash = v_without AND v_without <> v_live;
  END LOOP;
END $copies$;

DO $verify$
BEGIN
  IF (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.permissive = 'RESTRICTIVE' AND p.cmd = 'SELECT'
        AND p.roles @> '{anon,authenticated}'::name[]
        AND (p.tablename, p.policyname) IN (('vehicle_observations', 'vo_contact_withheld_read'),
             ('field_evidence', 'field_evidence_contact_read'), ('extraction_metadata', 'extraction_metadata_contact_read'))) <> 3
     OR has_table_privilege('anon', 'public.contact_withheld_rows', 'SELECT')
     OR has_table_privilege('authenticated', 'public.contact_withheld_rows', 'SELECT')
     OR has_function_privilege('anon', 'public.contact_withheld_scan(uuid[])', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.contact_withheld_scan(uuid[])', 'EXECUTE') THEN
    RAISE EXCEPTION 'the contact policies or their register were not created as expected';
  END IF;
END $verify$;

RESET lock_timeout;
RESET statement_timeout;
