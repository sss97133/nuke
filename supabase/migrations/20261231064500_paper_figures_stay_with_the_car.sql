-- What was copied out of a paper follows the label on the paper's source.
--
-- WHY. A paper somebody sent in (a dealer's file, a receipt, a statement) is closed to visitors by the label on its source
--   (observation_sources.user_row_visibility = 'hidden', 20261230235800). An amount copied out of it earlier did not carry that label along: it
--   stood in the evidence table and on the car's own row, and a copy of the car's price had been filed as an auction sale that never took place.
-- WHAT STAYS OPEN. The car, and what the paper says about the car itself: year, make, model, VIN, colour, engine, mileage (viewer_text.describes_the_car).
--   A figure a public page states too stays, whatever paper repeats it: on an event of the car, or in a reading of field_evidence that carries the page's address.
-- WHAT CLOSES. Everything else read off such a paper: what somebody paid, asked or earned, and the names on it.
--   field_evidence         a read policy (field_evidence_paper_read) and the same condition in get_field_provenance, which reads past row security.
--   vehicles               has no row to close, so the figure is taken off it by public.retire_paper_figures: price, sale_price and current_value when a
--                          paper is the only one to state them, and in origin_metadata everything but the pointer to the paper and the day it was read.
--   vehicle_events         the event made from such a price goes to superseded_rows with it (correct_vehicle_event_link, 'archive').
--   vehicle_price_history  so do the copies a trigger or a script made of the car's price there (types sale and current), and in field_evidence those filed
--                          under another kind. Purchase rows of the history stay: that table's own rule closes them to strangers.
--   projection_outcomes    and an estimate of the car that is that very price again: the log of a calculator that found no other sale to go by.
--   make_model_terminal_snapshot  holds a model page as it was last put together, for up to three days. A page that names a car whose price goes is dropped, so the
--                          next reader and the hourly job put it together from the rows as they are.
--   Everything taken off is kept whole in superseded_rows, which only the service role reads. correct_vehicle_sale_provenance_batch is not used for it: that
--   writer keeps the old amount on the car's own row, and here the amount has to leave the row.
-- WHO READS IT AFTERWARDS. The car's own people (vehicle_viewer_tied) and the service role. The whole reading, on a closed photo, is read by the people the photo
--   table itself names: who sent it in, and the car's owner and uploader.
-- THE WRITERS that put figures there stop doing so in the same change: link-document-entities, deal-jacket-pipeline, forensic-deal-jacket and
--   scripts/process-deal-jackets.py keep the pointer. The whole reading stays with the photo, which forensic-deal-jacket now closes to visitors before it
--   writes there, when the reading says more than the car and somebody sent the photo in.
-- NOT DONE BY THIS FILE. No car changes when it is applied. retire_paper_figures is called for named cars, first as a dry run, which is its default, and before
--   one of the four writers runs on them again: they replace the import record it reads.
--   The other writers of a car's sale price (auction imports, a form a person fills in, link_books_to_vehicles) have rules of their own and are not touched.
-- COST. A reader of field_evidence asks for the closed kinds once a query; the car's people are asked only for a row of such a kind that does not describe the car.
-- UNDO: supabase/rollbacks/20261231064500_paper_figures_stay_with_the_car_down.sql. What was taken off cars is put back from superseded_rows, by hand.
SET lock_timeout = '3s';
SET statement_timeout = '60s';

DO $needs$
DECLARE v_places int;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'observation_sources' AND column_name = 'user_row_visibility') THEN
    RAISE EXCEPTION 'paper_figures: needs observation_sources.user_row_visibility (20261230235800_user_rows_by_sender)';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.field_evidence_source_type_map m JOIN public.observation_sources s ON s.slug = m.observation_source_slug
                  WHERE m.raw_source_type = 'deal_jacket_ocr_listing' AND s.user_row_visibility = 'hidden') THEN
    RAISE EXCEPTION 'paper_figures: the evidence kind deal_jacket_ocr_listing maps to no hidden source; nothing would close';
  END IF;
  SELECT (length(d) - length(replace(d, a, ''))) / length(a) INTO v_places
    FROM (SELECT pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure) AS d,
                 E'      and ((select privileged from viewer) or not viewer_text.label_holds_contact(fe.field_name, fe.proposed_value))\n' AS a) x;
  IF v_places <> 1 THEN RAISE EXCEPTION 'paper_figures: the line get_field_provenance is patched after stands there % times', v_places; END IF;
END $needs$;

-- The fields of field_evidence that say what the car is. A field that is not listed is closed when a paper is its source.
CREATE OR REPLACE FUNCTION viewer_text.describes_the_car(p_field text) RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT coalesce(lower(btrim(p_field)) = ANY ('{year,make,model,normalized_model,trim,series,vin,body_style,body_type,doors,seats,color,exterior_color,interior_color,paint_code,engine,engine_type,engine_size,engine_liters,engine_displacement,engine_displacement_l,displacement,engine_code,horsepower,torque,fuel_type,fuel_system_type,transmission,drivetrain,drive_type,mileage,odometer}'::text[]), false)
$f$;
COMMENT ON FUNCTION viewer_text.describes_the_car(text) IS
  'Whether a field of field_evidence says what the car is (year, make, VIN, colour, engine, mileage and the like). Read off a paper somebody sent in, such a field stays open; any other, an amount or a name, is for the car''s own people. Asked by the policy field_evidence_paper_read, get_field_provenance, retire_paper_figures and private_row_probes.';

CREATE OR REPLACE FUNCTION viewer_text.paper_evidence_kinds() RETURNS text[]
LANGUAGE sql STABLE PARALLEL SAFE SECURITY DEFINER SET search_path = public, pg_temp AS $f$
  SELECT coalesce(array_agg(k.kind), '{}') FROM (
    SELECT m.raw_source_type FROM public.field_evidence_source_type_map m JOIN public.observation_sources s ON s.slug = m.observation_source_slug WHERE s.user_row_visibility = 'hidden'
    UNION
    SELECT n.kind FROM public.observation_sources s CROSS JOIN LATERAL unnest(ARRAY[s.slug, s.slug || '_listing', replace(s.slug, '-', '_'), replace(s.slug, '-', '_') || '_listing']) n (kind)
     WHERE s.user_row_visibility = 'hidden' AND NOT EXISTS (SELECT 1 FROM public.field_evidence_source_type_map m WHERE m.raw_source_type = n.kind AND m.observation_source_slug IS NOT NULL)) k (kind)
$f$;
COMMENT ON FUNCTION viewer_text.paper_evidence_kinds() IS
  'The values of field_evidence.source_type whose source is labelled hidden (observation_sources.user_row_visibility, through field_evidence_source_type_map): read off a paper somebody sent in. A kind the map gives no source yet counts when it carries such a source''s own name. Asked once a query, as (SELECT viewer_text.paper_evidence_kinds()).';

CREATE OR REPLACE FUNCTION viewer_text.amount_said(p_text text) RETURNS numeric
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT CASE WHEN pg_input_is_valid(t.said, 'numeric') AND t.said !~ '[[:alpha:]]' THEN t.said::numeric END
    FROM (SELECT regexp_replace(p_text, '(\mUSD|USD\M|\mUS(?=\$)|[$€£, ])', '', 'gi')) t (said)
$f$;
COMMENT ON FUNCTION viewer_text.amount_said(text) IS
  'The amount a text states ("$12,500", "USD 12,500"), or nothing when what is left without currency signs, commas and spaces is no plain number ("12.5k", "1e3", "NaN"). Asked by retire_paper_figures and private_row_probes.';

DO $grants$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['viewer_text.describes_the_car(text)', 'viewer_text.paper_evidence_kinds()', 'viewer_text.amount_said(text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO %s', f, CASE WHEN f LIKE '%amount_said%' THEN 'service_role' ELSE 'anon, authenticated, service_role' END);
  END LOOP;
END $grants$;

DO $policy$
DECLARE v_try int := 0;
BEGIN
  LOOP
    BEGIN
      v_try := v_try + 1;
      DROP POLICY IF EXISTS field_evidence_paper_read ON public.field_evidence;
      CREATE POLICY field_evidence_paper_read ON public.field_evidence AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING (CASE WHEN viewer_text.describes_the_car(field_name) OR coalesce(source_type, '') <> ALL ((SELECT viewer_text.paper_evidence_kinds())::text[]) THEN true
                    ELSE coalesce(public.vehicle_viewer_tied(vehicle_id), false) END);
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF v_try >= 10 THEN RAISE; END IF;
      PERFORM pg_sleep(1);
    END;
  END LOOP;
END $policy$;
COMMENT ON POLICY field_evidence_paper_read ON public.field_evidence IS
  'What a paper somebody sent in says beyond the car itself, an amount or a name, is read by the car''s own people only. The paper''s source carries the label (observation_sources.user_row_visibility).';

-- get_field_provenance reads past row security and repeats the table's rules. In place, on its live text.
DO $reader$
DECLARE
  v_def text := pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure);
  c_line text := E'      and ((select privileged from viewer) or not viewer_text.label_holds_contact(fe.field_name, fe.proposed_value))\n';
BEGIN
  IF position('paper_figures_v1' IN v_def) = 0 THEN
    EXECUTE replace(v_def, c_line, c_line
      || E'      -- paper_figures_v1: field_evidence_paper_read, the table''s own rule, likewise.\n'
      || E'      and ((select privileged from viewer) or viewer_text.describes_the_car(fe.field_name) or coalesce(fe.source_type,'''') <> all ((select viewer_text.paper_evidence_kinds())::text[]))\n');
  END IF;
END $reader$;

-- The one writer that takes a paper's figures off a car. A new function may be called by everybody until that is revoked, and this one not even for that moment:
-- it is made empty and closed in one statement, and the text below keeps what it finds.
DO $closed$
BEGIN
  IF to_regprocedure('public.retire_paper_figures(uuid[],jsonb,text,text,boolean)') IS NULL THEN
    CREATE FUNCTION public.retire_paper_figures(p_vehicle_ids uuid[], p_source jsonb, p_reason text, p_asserted_by text DEFAULT 'agent', p_dry_run boolean DEFAULT true)
      RETURNS jsonb LANGUAGE sql AS 'SELECT NULL::jsonb';
    REVOKE ALL ON FUNCTION public.retire_paper_figures(uuid[], jsonb, text, text, boolean) FROM PUBLIC, anon, authenticated;
  END IF;
END $closed$;

-- Each car is one step that holds or falls alone. A dry run does the whole step and takes it back, so it finds what a real run would find. Counts and column names come
-- back, never an amount; why a car was refused is a code, a constraint or a function's name, because the message of an error can hold the amount.
CREATE OR REPLACE FUNCTION public.retire_paper_figures(p_vehicle_ids uuid[], p_source jsonb, p_reason text, p_asserted_by text DEFAULT 'agent', p_dry_run boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $f$
DECLARE
  c_records constant text[] := ARRAY['deal_jacket_data', 'deal_jacket_ocr', 'deal_jacket_forensics', 'deal_jacket_decomposed'];  -- what the four writers filed on the car
  c_pointer constant text[] := ARRAY['image_id', 'deal_document_id', 'analyzed_at', 'extracted_at', 'decomposed_at', 'ocr_date'];   -- which paper, and when it was read
  c_amounts constant jsonpath[] := ARRAY['$.**.sale_price', '$.**.purchase_cost', '$.**.purchase_price', '$.**.total_cost']::jsonpath[];             -- the amounts in them that are a price of the car
  c_kept    constant text[] := ARRAY['price', 'sale_price', 'sale_price_usd', 'sale_price_currency', 'sale_price_fx_rate', 'sale_price_fx_date', 'sale_price_fx_source', 'sale_price_fx_provider', 'canonical_sold_price', 'canonical_outcome', 'canonical_platform', 'current_value'];
  c_dry     constant boolean := p_dry_run IS DISTINCT FROM false;
  v_id uuid; v_car public.vehicles; v_events jsonb; v_have jsonb; v_record jsonb; v_stated numeric[]; v_open numeric[]; v_closed numeric[];
  v_price boolean; v_sale boolean; v_worth boolean; v_history int; v_copies int; v_estimates int; v_unread int; v_pages uuid[]; v_says jsonb; v_left jsonb; v_code text; v_name text; v_where text;
  v_out jsonb := '[]'; v_missing jsonb := '[]'; v_closed_cars jsonb := '[]'; v_refused jsonb := '[]'; v_still jsonb := '[]'; v_blind jsonb := '[]';
BEGIN
  IF coalesce(cardinality(p_vehicle_ids), 0) NOT BETWEEN 1 AND 50 THEN RAISE EXCEPTION 'retire_paper_figures: between 1 and 50 cars a call'; END IF;
  IF coalesce(p_source ->> 'ref', '') = '' OR coalesce(btrim(p_reason), '') = '' OR coalesce(btrim(p_asserted_by), '') = '' THEN
    RAISE EXCEPTION 'retire_paper_figures: a cited source (source.ref), a reason and who says so are required';
  END IF;
  FOR v_id IN SELECT DISTINCT i FROM unnest(p_vehicle_ids) i WHERE i IS NOT NULL ORDER BY 1 LOOP
    v_says := NULL; v_left := NULL;
    BEGIN
      SELECT v.* INTO v_car FROM public.vehicles v WHERE v.id = v_id FOR UPDATE;
      IF NOT FOUND THEN v_missing := v_missing || to_jsonb(v_id); CONTINUE; END IF;
      -- A stranger does not read the row of a car that is not public: its people keep what stands there.
      IF v_car.is_public IS NOT TRUE OR v_car.deleted_at IS NOT NULL THEN v_closed_cars := v_closed_cars || to_jsonb(v_id); CONTINUE; END IF;
      -- The car's events: those a paper's price was filed as (a hidden source's platform, no public page) go; what one with a public page states is public.
      SELECT coalesce(jsonb_agg(DISTINCT jsonb_build_object('action', 'archive', 'event_id', e.id, 'expected_vehicle_id', e.vehicle_id, 'source', p_source, 'reason', p_reason)) FILTER (WHERE x.paper AND NOT x.page), '[]'),
             coalesce(array_agg(a) FILTER (WHERE x.paper), '{}'), coalesce(array_agg(a) FILTER (WHERE x.page), '{}')
        INTO v_events, v_stated, v_open
        FROM public.vehicle_events e
        CROSS JOIN LATERAL (SELECT public.is_public_page(e.source_url) AS page, EXISTS (SELECT 1 FROM public.observation_sources s
                              WHERE s.user_row_visibility = 'hidden' AND replace(s.slug, '-', '_') = replace(lower(e.source_platform), '-', '_')) AS paper) x
        CROSS JOIN LATERAL unnest(ARRAY[e.final_price, e.hammer_price, e.gross_price, e.current_price, e.high_bid, e.starting_price, e.buy_now_price]) a
       WHERE e.vehicle_id = v_id AND a IS NOT NULL;
      -- A reading that carries the address of a public page is that page's statement, with or without an event beside it. The kind's name does not say so: a copy
      -- of the car's own price was filed under a page's kind, without an address.
      SELECT v_open || coalesce(array_agg(viewer_text.amount_said(f.proposed_value)), '{}') INTO v_open FROM public.field_evidence f
       WHERE f.vehicle_id = v_id AND public.is_public_page(f.supporting_signals #>> '{0,url}') AND f.source_type <> ALL (viewer_text.paper_evidence_kinds())
         AND f.field_name ~* '(price|cost|bid) *$' AND coalesce(f.status, '') <> 'superseded' AND coalesce(f.status, '') NOT LIKE 'rejected%';
      -- The records of the import, and every price or cost a paper states of this car: in those events, in the evidence read off it, in those records.
      SELECT jsonb_object_agg(r.key, r.value) INTO v_have
        FROM jsonb_each(CASE WHEN jsonb_typeof(v_car.origin_metadata) = 'object' THEN v_car.origin_metadata ELSE '{}' END) r WHERE r.key = ANY (c_records);
      SELECT v_stated || coalesce(array_agg(viewer_text.amount_said(t.said)), '{}'), count(*) FILTER (WHERE t.said ~ '[0-9]' AND viewer_text.amount_said(t.said) IS NULL) INTO v_stated, v_unread
        FROM (SELECT f.proposed_value AS said FROM public.field_evidence f
               WHERE f.vehicle_id = v_id AND f.source_type = ANY (viewer_text.paper_evidence_kinds()) AND f.field_name ~* '(price|cost) *$'
                 AND coalesce(f.status, '') <> 'superseded' AND coalesce(f.status, '') NOT LIKE 'rejected%'
              UNION ALL
              SELECT j #>> '{}' FROM unnest(c_amounts) path CROSS JOIN LATERAL jsonb_path_query(v_have, path) j) t;
      -- What only a paper states, as it is written and as a column of whole numbers holds it: rounded, or cut.
      SELECT coalesce(array_agg(DISTINCT r), '{}') INTO v_closed FROM unnest(v_stated) a CROSS JOIN LATERAL unnest(ARRAY[a, round(a), trunc(a)]) r
       WHERE r > 0 AND NOT EXISTS (SELECT 1 FROM unnest(v_open) o WHERE r IN (o, round(o), trunc(o)));

      v_price := coalesce(v_car.price = ANY (v_closed), false);
      v_sale  := coalesce(v_car.sale_price = ANY (v_closed), false);
      v_worth := coalesce(v_car.current_value = ANY (v_closed), false);
      -- Each record of the import keeps its pointer. deal_jacket_ocr holds one such record for each kind of paper. NULL when they are pointers only already.
      SELECT nullif(jsonb_object_agg(r.key, coalesce(CASE WHEN jsonb_typeof(r.value) = 'object' THEN (
               SELECT jsonb_object_agg(i.key, CASE WHEN i.key = ANY (c_pointer) THEN i.value
                        ELSE coalesce((SELECT jsonb_object_agg(d.key, d.value) FROM jsonb_each(i.value) d WHERE d.key = ANY (c_pointer) AND jsonb_typeof(d.value) NOT IN ('object', 'array')), '{}') END)
                 FROM jsonb_each(r.value) i
                WHERE (i.key = ANY (c_pointer) AND jsonb_typeof(i.value) NOT IN ('object', 'array')) OR (r.key = 'deal_jacket_ocr' AND i.key <> ALL (c_pointer) AND jsonb_typeof(i.value) = 'object')) END, '{}')), v_have)
        INTO v_record FROM jsonb_each(coalesce(v_have, '{}')) r;

      -- A price that cannot be read may be the one on the car: the records stay as they are, and the answer names the car for a person to look at.
      IF v_unread > 0 THEN v_record := NULL; END IF;
      IF v_events <> '[]' THEN PERFORM public.correct_vehicle_event_link(v_events, p_asserted_by); END IF;
      -- The copies of such a price: what a trigger logged as it was set, and what a script filed as evidence of another kind.
      WITH gone AS (DELETE FROM public.vehicle_price_history h WHERE h.vehicle_id = v_id AND h.price_type IN ('sale', 'current') AND h.source IN ('db_trigger', 'expert_agent') AND h.value = ANY (v_closed) RETURNING h.*)
      INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason) SELECT 'vehicle_price_history', g.id, to_jsonb(g), p_asserted_by, p_source, p_reason FROM gone g;
      GET DIAGNOSTICS v_history = ROW_COUNT;
      WITH gone AS (DELETE FROM public.field_evidence f WHERE f.vehicle_id = v_id AND f.source_type <> ALL (viewer_text.paper_evidence_kinds()) AND f.field_name ~* '(price|cost|bid) *$'
                     AND NOT public.is_public_page(f.supporting_signals #>> '{0,url}') AND viewer_text.amount_said(f.proposed_value) = ANY (v_closed) RETURNING f.*)
      INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason) SELECT 'field_evidence', g.id, to_jsonb(g), p_asserted_by, p_source, p_reason FROM gone g;
      GET DIAGNOSTICS v_copies = ROW_COUNT;
      WITH gone AS (DELETE FROM public.projection_outcomes o WHERE o.vehicle_id = v_id AND o.projected_value = ANY (v_closed) RETURNING o.*)
      INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason) SELECT 'projection_outcomes', g.id, to_jsonb(g), p_asserted_by, p_source, p_reason FROM gone g;
      GET DIAGNOSTICS v_estimates = ROW_COUNT;

      IF v_price OR v_sale OR v_worth OR v_record IS NOT NULL THEN
        INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
        SELECT 'vehicles', v_id, jsonb_object_agg(k.key, k.value) || jsonb_build_object('origin_metadata', v_have), p_asserted_by, p_source, p_reason FROM jsonb_each(to_jsonb(v_car)) k WHERE k.key = ANY (c_kept);
      END IF;
      IF v_price OR v_sale THEN
        -- vehicles_guard_sale_fields puts a cleared sale price back unless the correction says who asks and why.
        IF v_sale THEN PERFORM public.register_sale_correction_context(v_id, 'retire_paper_figures', p_source ->> 'ref'); END IF;
        UPDATE public.vehicles v SET
          price = CASE WHEN v_price THEN NULL ELSE v.price END, sale_price = CASE WHEN v_sale THEN NULL ELSE v.sale_price END, sale_price_usd = CASE WHEN v_sale THEN NULL ELSE v.sale_price_usd END,
          sale_price_currency = CASE WHEN v_sale THEN NULL ELSE v.sale_price_currency END, sale_price_fx_rate = CASE WHEN v_sale THEN NULL ELSE v.sale_price_fx_rate END,
          sale_price_fx_date = CASE WHEN v_sale THEN NULL ELSE v.sale_price_fx_date END, sale_price_fx_source = CASE WHEN v_sale THEN NULL ELSE v.sale_price_fx_source END,
          sale_price_fx_provider = CASE WHEN v_sale THEN NULL ELSE v.sale_price_fx_provider END
         WHERE v.id = v_id;
      END IF;
      -- Apart from the prices: naming one would have the car's shown price worked out again, on a car that keeps it.
      IF v_worth OR v_record IS NOT NULL THEN
        UPDATE public.vehicles v SET current_value = CASE WHEN v_worth THEN NULL ELSE v.current_value END,
          origin_metadata = CASE WHEN v_record IS NULL THEN v.origin_metadata ELSE v.origin_metadata || v_record END WHERE v.id = v_id;
      END IF;
      IF EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = v_id AND (v_price AND v.price IS NOT NULL OR v_sale AND v.sale_price IS NOT NULL OR v_worth AND v.current_value IS NOT NULL
           OR (v_price OR v_sale) AND v.canonical_sold_price = ANY (v_closed) AND NOT coalesce(v.canonical_sold_price IN (v.asking_price, v.sold_price, v.bat_sold_price, v.winning_bid, v.high_bid), false))) THEN
        RAISE EXCEPTION USING ERRCODE = 'PF001', MESSAGE = 'retire_paper_figures: a trigger put the figure back';
      END IF;

      IF v_price OR v_sale OR v_worth OR v_record IS NOT NULL OR v_events <> '[]' OR v_history + v_copies + v_estimates > 0 THEN
        v_says := jsonb_build_object('vehicle_id', v_id, 'price', v_price, 'sale_price', v_sale, 'current_value', v_worth, 'events', jsonb_array_length(v_events), 'history', v_history, 'evidence', v_copies,
                                     'estimates', v_estimates, 'records', coalesce((SELECT jsonb_agg(k ORDER BY k) FROM jsonb_object_keys(v_record) k), '[]'));
        -- The price a car is shown with and its outcome are worked out again by a trigger. Another amount in its place goes to a person too.
        SELECT v_says || jsonb_build_object('outcome', v.canonical_outcome, 'shown', CASE WHEN v.canonical_sold_price IS NOT DISTINCT FROM v_car.canonical_sold_price THEN 'same'
                 WHEN v.canonical_sold_price IS NULL THEN 'cleared' ELSE 'another amount' END) INTO v_says FROM public.vehicles v WHERE v.id = v_id;
      END IF;
      -- Where such a figure still stands, for a person to look at: a column of the car, an event no page is named for, a row of the price history. Small amounts stand
      -- anywhere, so outside the car's price columns only those from 500 up are looked for.
      SELECT jsonb_agg(w.place ORDER BY w.place) INTO v_left FROM (
        SELECT k.key FROM public.vehicles v CROSS JOIN LATERAL jsonb_each_text(to_jsonb(v)) k
         WHERE v.id = v_id AND (EXISTS (SELECT 1 FROM unnest(v_closed) a WHERE a >= 500 AND regexp_replace(k.value, '(?<=[0-9]),(?=[0-9]{3})', '', 'g') ~ ('(^|[^0-9.])' || trunc(a) || '([^0-9]|$)'))
                                OR k.key ~ '(price|bid|value)$' AND viewer_text.amount_said(k.value) = ANY (v_closed))
        UNION ALL
        SELECT 'vehicle_events' WHERE EXISTS (SELECT 1 FROM public.vehicle_events e CROSS JOIN LATERAL unnest(ARRAY[e.final_price, e.hammer_price, e.gross_price, e.current_price, e.high_bid, e.starting_price, e.buy_now_price]) a
                                               WHERE e.vehicle_id = v_id AND a = ANY (v_closed))
        UNION ALL
        SELECT 'vehicle_price_history' WHERE EXISTS (SELECT 1 FROM public.vehicle_price_history h WHERE h.vehicle_id = v_id AND h.price_type <> 'purchase' AND h.value = ANY (v_closed))) w (place);
      IF c_dry THEN RAISE EXCEPTION USING ERRCODE = 'PF002', MESSAGE = 'retire_paper_figures: a dry run takes its work back'; END IF;
    EXCEPTION
      WHEN SQLSTATE 'PF002' THEN NULL;
      WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_name = CONSTRAINT_NAME, v_where = PG_EXCEPTION_CONTEXT;
        v_refused := v_refused || jsonb_build_object('vehicle_id', v_id, 'because', CASE WHEN v_code = 'PF001' THEN 'a trigger put the figure back'
                                    ELSE concat_ws(' ', v_code, nullif(v_name, ''), substring(v_where FROM 'function ([a-z0-9_.]+)')) END);
        CONTINUE;
    END;
    IF v_says IS NOT NULL THEN v_out := v_out || v_says; END IF;
    IF v_left IS NOT NULL THEN v_still := v_still || jsonb_build_object('vehicle_id', v_id, 'where', v_left); END IF;
    IF v_unread > 0 THEN v_blind := v_blind || jsonb_build_object('vehicle_id', v_id, 'prices', v_unread); END IF;
  END LOOP;
  -- The stored model pages that name a changed car: a copy put together from the rows, so nothing of it is kept.
  SELECT coalesce(array_agg(s.subject_id), '{}') INTO v_pages FROM public.make_model_terminal_snapshot s
   WHERE v_out <> '[]' AND EXISTS (SELECT 1 FROM jsonb_path_query(s.payload, '$.price_points.points[*].vehicle_id') p WHERE p #>> '{}' IN (SELECT c ->> 'vehicle_id' FROM jsonb_array_elements(v_out) c));
  IF NOT c_dry THEN DELETE FROM public.make_model_terminal_snapshot s WHERE s.subject_id = ANY (v_pages); END IF;
  RETURN jsonb_build_object('dry_run', c_dry, 'cars', jsonb_array_length(v_out), 'changed', v_out, 'model_pages', cardinality(v_pages), 'refused', v_refused, 'still_there', v_still, 'unread', v_blind,
                            'not_public', v_closed_cars, 'missing', v_missing);
END $f$;
REVOKE ALL ON FUNCTION public.retire_paper_figures(uuid[], jsonb, text, text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.retire_paper_figures(uuid[], jsonb, text, text, boolean) TO service_role;
COMMENT ON FUNCTION public.retire_paper_figures(uuid[], jsonb, text, text, boolean) IS
  'Takes off the named public cars what was copied there out of a paper somebody sent in: price, sale_price and current_value when only such a paper states them, the event such a price was filed as, its copies in the price history, in field_evidence and in projection_outcomes, and everything in the import records deal_jacket_* but the paper''s id and the day it was read. What it takes off stays whole in superseded_rows; the stored model pages that name a changed car (make_model_terminal_snapshot) are dropped and put together again. A figure a public page states too is left. Dry run unless p_dry_run is false. Answers with counts and names, never an amount: changed (with the outcome and whether the shown price is the same, cleared or another amount), model_pages (how many stored pages were dropped), refused (a car that could not be changed is left as it was, the others go on), still_there (where such a figure still stands and is not this function''s to take), unread (prices of a paper that are no plain number; its records stay), not_public and missing. Estimates of similar cars are not marked stale. Service role only.';

-- The table's rules changed, and get_field_provenance repeats them: the hash its copy is recorded with moves from the rules without the new one to the live ones.
-- A copy somebody else left behind stays as it is and goes on ringing.
DO $copies$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  v_without text; v_live text;
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NULL THEN RETURN; END IF;
  SELECT h.policy_hash INTO v_without FROM public.private_row_policy_hash('field_evidence', c_filter || $q$ AND p.policyname <> 'field_evidence_paper_read'$q$) h;
  SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('field_evidence', c_filter) h;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = v_live, recorded_at = now(), note = c.note || ' | 20261231064500 adds field_evidence_paper_read'
   WHERE c.reader = 'get_field_provenance(uuid,text)' AND c.relation = 'field_evidence' AND c.policy_filter = c_filter AND c.active AND c.recorded_hash = v_without;
END $copies$;

-- The four-hourly watch asks as a visitor: the evidence rows, a price filed as an event, and the price on a car that a paper is the only one to state. The kinds
-- stand here by name: asked through the function, the planner walks the whole table for them.
INSERT INTO public.private_row_probes (relation, subject_kind, subject_column, reader, row_key, sample_filter, sample_size, audiences, rank, owner_lane, note, active) VALUES
  ('field_evidence', 'private_column', 'proposed_value', '', 'id',
   $q$x.source_type IN ('deal_jacket_ocr_listing', 'email_receipt') AND NOT viewer_text.describes_the_car(x.field_name)$q$, 10, ARRAY['anon','authenticated'], 74, 'dealer-papers',
   'an amount or a name read off a paper somebody sent in is read by the people of the car, not by a visitor', true),
  ('vehicle_events', 'private_column', 'final_price', '', 'id',
   $q$x.source_platform = 'deal_jacket_ocr' AND NOT public.is_public_page(x.source_url)$q$, 10, ARRAY['anon','authenticated'], 75, 'dealer-papers',
   'a price read off a paper somebody sent in is no auction result: no event carries it', true),
  ('vehicles', 'private_column', 'sale_price', '', 'id',
   $q$x.id = ANY (ARRAY(SELECT v.id FROM public.field_evidence f JOIN public.vehicles v ON v.id = f.vehicle_id CROSS JOIN LATERAL viewer_text.amount_said(f.proposed_value) a
        WHERE f.source_type IN ('deal_jacket_ocr_listing', 'email_receipt') AND f.field_name ~* '(price|cost) *$' AND v.is_public AND v.deleted_at IS NULL
          AND coalesce(f.status, '') <> 'superseded' AND coalesce(f.status, '') NOT LIKE 'rejected%' AND v.sale_price IN (a, round(a), trunc(a))
          AND NOT EXISTS (SELECT 1 FROM public.vehicle_events e WHERE e.vehicle_id = v.id AND public.is_public_page(e.source_url)
            AND v.sale_price IN (e.final_price, e.hammer_price, e.gross_price, e.current_price, e.high_bid, e.starting_price, e.buy_now_price))
          AND NOT EXISTS (SELECT 1 FROM public.field_evidence p WHERE p.vehicle_id = v.id AND public.is_public_page(p.supporting_signals #>> '{0,url}') AND p.source_type NOT IN ('deal_jacket_ocr_listing', 'email_receipt')
            AND p.field_name ~* '(price|cost|bid) *$' AND coalesce(p.status, '') <> 'superseded' AND coalesce(p.status, '') NOT LIKE 'rejected%' AND v.sale_price = viewer_text.amount_said(p.proposed_value))))$q$,
   10, ARRAY['anon','authenticated'], 76, 'dealer-papers', 'a sale price that only a paper somebody sent in states does not stand on a public car', true)
ON CONFLICT (relation, subject_kind, subject_column, reader) DO UPDATE
  SET row_key = EXCLUDED.row_key, sample_filter = EXCLUDED.sample_filter, sample_size = EXCLUDED.sample_size, audiences = EXCLUDED.audiences, rank = EXCLUDED.rank, owner_lane = EXCLUDED.owner_lane,
      note = EXCLUDED.note, active = EXCLUDED.active;

-- A later version of the reader, written from an older text, would lose the line without a sound.
INSERT INTO public.done_checks (key, expectation, count_sql, stall_days, said_done_in) VALUES
  ('paper-figures-patch-in-place', 'get_field_provenance still leaves out what a paper somebody sent in says beyond the car itself.',
   $q$SELECT count(*) FILTER (WHERE coalesce(position('paper_figures_v1' IN p.prosrc), 0) = 0) AS left_n, count(*) AS of_n
        FROM (VALUES ('public.get_field_provenance(uuid,text)')) x (f) LEFT JOIN pg_catalog.pg_proc p ON p.oid = to_regprocedure(x.f)$q$,
   0, 'supabase/migrations/20261231064500_paper_figures_stay_with_the_car.sql')
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, stall_days = EXCLUDED.stall_days, said_done_in = EXCLUDED.said_done_in;
