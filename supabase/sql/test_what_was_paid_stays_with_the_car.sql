-- Isolated PostgreSQL 17 regression: synthetic rows only, never production data.
-- Contract for 20261231134700_what_was_paid_stays_with_the_car.sql, its undo and its writer retire_purchase_copies. It proves:
--   a valuation worked out from an owner's papers, and what it logged as a price, is read by the car's people only, in the tables, on the car page and in an account's
--   reconciliation alike, while a valuation from public sales, an asking price and a price a person typed stay open;
--   an account's garage, its reconciliation and a shop's priorities give what was paid, and when, to the car's people and to nobody else, whatever list names the car;
--   the curve of what went into a car lists the purchase, its day included, for the car's people only, and says the same to a visitor whether or not a price is known;
--   the four sums over all public cars and a segment's figures count it for nothing and are otherwise as before; the trigger on timeline rows neither reads it nor writes a value of the car;
--   the five working relations and the summary over two of them answer the service role only;
--   the corrector of a purchase price keeps old and new in superseded_rows, also when nobody gave a reason or a name, and leaves nothing on the car's row;
--   the writer takes the copies off a car: a shown value by what set it and when, not by its amount alone, the score worked out from it, and every log of either; it keeps
--   everything whole, leaves what a person typed, finds in a dry run what a real run finds and leaves nothing of it, answers without an amount, and leaves a car it cannot
--   change, or that somebody else is writing, as it was while the others go on;
--   the lines of the watch ring where a copy stands open and are quiet once the writer has run; the page's copy of the rules is recorded; the daily count sees a lost patch and a new grant;
--   nobody but the service role may call the writer, not even between two statements of the file; the undo puts the live texts, comments, rules and grants back; both run twice.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r', 'p', 'v', 'm')) THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
SET client_min_messages = warning;
\ir helpers/paid_facts_live_20261231.sql

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', p_what; END IF; END $$;
CREATE FUNCTION public.c(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('c0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.t_be(p_who text) RETURNS void LANGUAGE plpgsql AS $$ DECLARE v_id text := CASE p_who WHEN 'owner' THEN 'a1000000-0000-0000-0000-000000000001' WHEN 'creator' THEN 'a2000000-0000-0000-0000-000000000002'
    WHEN 'stranger' THEN 'a3000000-0000-0000-0000-000000000003' WHEN 'admin' THEN 'ad000000-0000-0000-0000-000000000001' END; v_role text := CASE p_who WHEN 'visitor' THEN 'anon' WHEN 'service' THEN 'service_role' ELSE 'authenticated' END;
  BEGIN PERFORM set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('role', v_role, 'sub', v_id))::text, true); PERFORM set_config('role', v_role, true); END $$;

-- c1 paid 20,000, valued at just that, corrected from 18,000. c2 paid 20,000, valued with 6,000 spent since. c3 paid 15,000, its owner typed that as today's value; valued at 17,000.
-- c4 paid 9,000 and asks 9,000; its value comes from a valuation that names no method. c5 deleted, c6 private, both valued. c7 valued from public sales and later from papers. c8 a trigger puts its value back.
-- c9 its owner typed the very figure of its valuation, and its notes are a list. c10 was valued at nothing. c11 shows what was paid, which no valuation set and nobody typed.
-- c12 paid 10,000, and two rows of its timeline name four parts: the trigger makes 10,500 of it. c13 showed 12,000 for a month when a valuation came to the same. c14 paid 12,500, corrected
-- at the end. c15 its price was taken back, and only the closed log knows it. c16 as c12, and its owner typed that very figure. c10 has, by chance, logged what others paid or were valued at.
-- c17 its owner once typed what they paid, and shows more today. c18 its owner typed the figure of its valuation. c19 a dealer typed it, and asks the same. c20 a trigger refuses, and says how much.
-- c21 as c8, for its score. c22 is known by nothing but what was paid.
INSERT INTO public.vehicles (id, is_public, deleted_at, user_id, created_by_user_id, make, model, year, purchase_price, purchase_date, purchase_location, current_value, asking_price, provenance_metadata)
SELECT c(n), n <> 6, CASE n WHEN 5 THEN now() END, 'a1000000-0000-0000-0000-000000000001', 'a2000000-0000-0000-0000-000000000002', 'Ford', 'Example', 1970, paid, CASE n WHEN 1 THEN date '2024-03-01' END, 'Example City', worth, asks, kept::jsonb FROM (VALUES
  (1, 20000, 20000, NULL, '{"lot": "7", "purchase_provenance_corrections": [{"field": "purchase_price", "original": "18000.00", "corrected": "20000", "reason": "the wire says 20000", "asserted_by": "agent"}, {"field": "purchase_location", "original": "21000", "corrected": "Example City"}]}'),
  (2, 20000, 26000, NULL, '{"lot": "8"}'), (3, 15000, 15000, NULL, NULL), (4, 9000, 8800, 9000, '{}'), (5, 5000, 5000, NULL, NULL), (6, 6000, 6000, NULL, NULL), (7, 7000, 7100, NULL, NULL), (8, 8000, 8000, NULL, NULL),
  (9, 4000, 4000, NULL, '["a list"]'), (10, NULL, 0, NULL, NULL), (11, 20000, 20000, NULL, '{"purchase_provenance_corrections": []}'), (12, 10000, NULL, NULL, NULL),
  (13, 11000, 12000, NULL, NULL), (14, 12500, NULL, NULL, NULL), (15, NULL, NULL, NULL, NULL), (16, 10000, NULL, NULL, NULL), (17, 3000, 3300, NULL, NULL), (18, 4500, 4500, NULL, NULL), (19, 2200, 2200, 2200, NULL),
  (20, 1700, 1700, NULL, NULL), (21, 1900, 1900, NULL, NULL), (22, 900, NULL, NULL, NULL)) x (n, paid, worth, asks, kept);
INSERT INTO public.vehicle_valuations (id, vehicle_id, estimated_value, methodology, value_justification, valuation_date) SELECT ('b0000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, c(n), v, m, j, now() - make_interval(days => 40 - i) FROM (VALUES
  (1, 1, 20000, 'expert_agent_v1', 'Purchase price: $20,000'), (2, 2, 26000, 'expert_agent_v1', 'Purchase price: $20,000 + $6,000 of parts'), (3, 3, 17000, 'expert_agent_v1', 'Purchase price: $15,000'), (4, 5, 5000, 'expert_agent_v1', 'paid 5000'),
  (5, 6, 6000, 'expert_agent_v1', 'paid 6000'), (6, 7, 9900, 'market_comps_v1', 'five public sales'), (7, 7, 7100, 'expert_agent_v1', 'paid 7000'), (8, 8, 8000, 'expert_agent_v1', 'paid 8000'), (9, 9, 4000, 'expert_agent_v1', 'paid 4000'),
  (10, 10, 0, 'expert_agent_v1', 'nothing known'), (11, 4, 8800, NULL, 'no method written'), (12, 13, 12000, 'expert_agent_v1', 'paid 11000'),
  (13, 18, 4500, 'expert_agent_v1', 'paid 4500'), (14, 19, 2200, 'expert_agent_v1', 'paid 2200'), (15, 20, 1700, 'expert_agent_v1', 'paid 1700'), (16, 21, 1900, 'expert_agent_v1', 'paid 1900')) x (i, n, v, m, j);
INSERT INTO public.vehicle_price_history (id, vehicle_id, price_type, value, source) SELECT ('d0000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, c(n), t, v, s FROM (VALUES
  (1, 1, 'current', 20000, 'expert_agent'), (2, 1, 'current', 20000, 'db_trigger'), (3, 1, 'current', 18000, 'backfill_vehicles'), (4, 1, 'purchase', 20000, 'db_trigger'), (5, 1, 'current', 20000, 'dealer_input'), (6, 1, 'current', 21000, 'db_trigger'),
  (7, 2, 'current', 26000, 'db_trigger'), (8, 2, 'current', 20000, 'db_trigger'), (9, 2, 'asking', 20000, 'db_trigger'), (10, 3, 'current', 15000, 'db_trigger'), (11, 3, 'current', 17000, 'db_trigger'), (12, 4, 'asking', 9000, 'db_trigger'),
  (13, 8, 'current', 8000, 'db_trigger'), (14, 11, 'current', 21500, 'db_trigger'), (15, 11, 'current', 20000, 'db_trigger'), (16, 4, 'current', 8800, 'db_trigger'), (17, 7, 'sale', 7000, 'db_trigger'),
  (18, 13, 'current', 12000, 'db_trigger'), (19, 14, 'current', 12500, 'db_trigger'), (20, 15, 'purchase', 6500.004, 'db_trigger'), (21, 15, 'current', 6500.004, 'db_trigger'), (22, 2, 'current', 26000, 'db_trigger'),
  (23, 5, 'current', 5000, 'db_trigger'), (24, 6, 'current', 6000, 'db_trigger'), (25, 7, 'current', 7100, 'db_trigger'), (26, 7, 'current', 9900, 'db_trigger'),
  (27, 15, 'purchase', 0, 'db_trigger'), (28, 15, 'current', 0, 'db_trigger'), (29, 15, 'current', 6500, 'admin_bulk_editor'), (30, 15, 'current', 6500, 'admin_csv_import'), (31, 15, 'sale', 9100, 'db_trigger'), (32, 15, 'current', 9100, 'db_trigger'),
  (33, 10, 'current', 0, 'db_trigger'), (34, 10, 'current', 6500, 'db_trigger'), (35, 10, 'current', 5000, 'db_trigger'), (36, 10, 'current', 12500, 'db_trigger'), (37, 9, 'current', 4000, 'db_trigger'), (38, 17, 'current', 3000, 'db_trigger'),
  (39, 18, 'current', 4500, 'db_trigger'), (40, 19, 'current', 2200, 'dealer_input'), (41, 19, 'asking', 2200, 'db_trigger'), (42, 20, 'current', 1700, 'db_trigger'), (43, 21, 'current', 1900, 'db_trigger')) x (i, n, t, v, s);
UPDATE public.vehicle_price_history SET created_at = now() - interval '30 days' WHERE id IN ('d0000000-0000-0000-0000-000000000018', 'd0000000-0000-0000-0000-000000000022');
-- What was logged a week and a month ago: a purchase and the script's own rows, which no figure of a segment may count, and an asking price, which it does.
INSERT INTO public.vehicle_price_history (vehicle_id, price_type, value, source, as_of) SELECT c(n), t, v, s, now() - make_interval(days => d) FROM (VALUES (4, 'purchase', 9000, 'db_trigger', 10), (4, 'purchase', 9000, 'db_trigger', 35),
  (7, 'current', 3000, 'expert_agent', 10), (7, 'current', 3000, 'expert_agent', 35), (13, 'asking', 10000, 'db_trigger', 10), (13, 'asking', 9000, 'db_trigger', 35)) x (n, t, v, s, d);
INSERT INTO public.market_segments (id, name, makes) VALUES ('5e000000-0000-0000-0000-000000000001', 'one make', ARRAY['Ford']);
-- Public estimates and the score each gives the shown value, on the estimate and on the car. c1, c2 and c7 lose the value; c2's own row knows no score, c7 has no estimate. c3 keeps a value its owner
-- typed and c11 one that nobody can place. c5 has an estimate without a score.
INSERT INTO public.nuke_estimates (vehicle_id, estimated_value, value_low, value_high, confidence_score, price_tier, signal_weights, model_version, deal_score, deal_score_label)
SELECT c(n), v, v, v, 50, 'mid', '{}', 'v1', s, l FROM (VALUES (1, 25000, 20, 'plus_2'), (2, 32500, 20, 'plus_2'), (3, 20000, 25, 'plus_3'), (5, 6000, NULL, NULL), (11, 25000, 20, 'plus_2'), (21, 2000, 5, 'plus_1')) x (n, v, s, l);
UPDATE public.vehicles v SET deal_score = s FROM (VALUES (1, 20), (3, 25), (7, 11), (11, 20), (21, 5)) x (n, s) WHERE v.id = c(x.n);
UPDATE public.vehicles SET auction_outcome = CASE WHEN id = c(14) THEN 'reserve_not_met' ELSE 'unknown' END;
INSERT INTO public.receipts (vehicle_id, vendor_name, receipt_date, total_amount) VALUES (c(1), 'a parts shop', '2024-04-01', 700), (c(2), 'a parts shop', '2024-05-01', 600), (c(2), 'a parts shop', NULL, 50);
INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type) VALUES (c(3), 'current_value', '$15,000', 'user_input_verified'), (c(2), 'current_value', '26,500', 'user_input_verified'), (c(2), 'asking_price', '26000', 'user_input_verified'),
  (c(1), 'current_value', '20000', 'expert_agent'), (c(7), 'current_value', 'about seven', 'user_input_verified'), (c(9), 'current_value', '$ 4,000', 'user_input'), (c(4), 'current_value', '20000', 'user_input_verified'), (c(16), 'current_value', '10,500', 'user_input'),
  (c(17), 'current_value', '3000', 'user_input'), (c(18), 'current_value', '$4,500', 'user_input_verified');
INSERT INTO public.vehicle_stats_cache (vehicle_id, total_images, total_receipts_value, total_labor_hours) VALUES (c(1), 12, 20000, 3);
INSERT INTO public.vehicle_validation_issues (vehicle_id, field_name, current_value) VALUES (c(1), 'price', '20000');
INSERT INTO public.price_change_alerts (vehicle_id, old_value, new_value) VALUES (c(1), 20000, 25000);
INSERT INTO public.build_cost_comparison (vehicle_id, estimated_cost, best_actual, cost_status) VALUES (c(1), 25000, 20000, 'confirmed');
REFRESH MATERIALIZED VIEW public.vehicle_valuations_cache;
-- The timeline, through the live trigger. A row whose parts are no list came in past it.
INSERT INTO public.timeline_events (vehicle_id, title, metadata, created_at) SELECT c(n), 'work', '{"ai_detected_parts": ["a", "b", "c"]}'::jsonb, now() - interval '2 hours' FROM unnest(ARRAY[12, 16]) n;
INSERT INTO public.timeline_events (vehicle_id, title, metadata, created_at) SELECT c(n), 'work', '{"ai_detected_parts": ["d"]}'::jsonb, now() - interval '1 hour' FROM unnest(ARRAY[12, 16]) n;
SET session_replication_role = replica;
INSERT INTO public.timeline_events (vehicle_id, title, metadata) VALUES (c(2), 'work', '{"ai_detected_parts": "none"}'), (c(3), 'work', '{"note": "no parts"}'), (c(12), 'work', '{"note": "no parts"}');
SET session_replication_role = origin;
-- Lists that name a car: a stranger's own, the owner's, that of whoever made its page and an administrator's; and two shops, a stranger's and the owner's.
INSERT INTO public.discovered_vehicles (user_id, vehicle_id, relationship_type) VALUES ('a3000000-0000-0000-0000-000000000003', c(1), 'previously_owned'), ('a3000000-0000-0000-0000-000000000003', c(7), 'previously_owned'),
  ('a2000000-0000-0000-0000-000000000002', c(1), 'previously_owned'), ('ad000000-0000-0000-0000-000000000001', c(1), 'previously_owned');
INSERT INTO public.vehicle_user_permissions (user_id, vehicle_id, role, granted_by) VALUES ('a3000000-0000-0000-0000-000000000003', c(2), 'previously_owned', 'a3000000-0000-0000-0000-000000000003'),
  ('a1000000-0000-0000-0000-000000000001', c(1), 'owner', 'ad000000-0000-0000-0000-000000000001');
INSERT INTO public.business_ownership (business_id, owner_id) VALUES ('0a000000-0000-0000-0000-000000000003', 'a3000000-0000-0000-0000-000000000003'), ('0a000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001');
INSERT INTO public.organization_vehicles (organization_id, vehicle_id, relationship_type, cost_basis, start_date) SELECT o::uuid, c(n), 'owner', basis, day::date FROM (VALUES
  ('0a000000-0000-0000-0000-000000000003', 1, NULL, '2025-06-01'), ('0a000000-0000-0000-0000-000000000003', 2, 555, '2025-06-01'), ('0a000000-0000-0000-0000-000000000003', 3, NULL, NULL),
  ('0a000000-0000-0000-0000-000000000001', 1, NULL, '2025-06-01'), ('0a000000-0000-0000-0000-000000000001', 15, NULL, NULL)) x (o, n, basis, day);

-- What a person reads of a car: its valuations and its logged prices, each as method or source and amount; and the valuation the car page shows.
CREATE FUNCTION public.t_reads(p_who text, p_car uuid) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; h text; BEGIN
  PERFORM t_be(p_who); SELECT string_agg(coalesce(x.methodology, 'none') || ' ' || x.estimated_value, ', ' ORDER BY x.id) INTO v FROM vehicle_valuations x WHERE x.vehicle_id = p_car;
  SELECT string_agg(x.source || ' ' || x.price_type || ' ' || x.value, ', ' ORDER BY x.id) INTO h FROM vehicle_price_history x WHERE x.vehicle_id = p_car;
  PERFORM set_config('role', 'none', true); RETURN coalesce(v, 'no valuation') || ' | ' || coalesce(h, 'no price'); END $$;
CREATE FUNCTION public.t_page(p_who text, p_car uuid) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v json; BEGIN
  PERFORM t_be(p_who); v := get_vehicle_profile_data(p_car); PERFORM set_config('role', 'none', true);
  RETURN CASE WHEN v IS NULL THEN 'no page' ELSE coalesce(v #>> '{latest_valuation,estimated_value}', 'no valuation') END; END $$;
CREATE FUNCTION public.t_may(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  PERFORM t_be(p_who); BEGIN EXECUTE p_sql INTO v; EXCEPTION WHEN insufficient_privilege THEN v := 'refused'; END; PERFORM set_config('role', 'none', true); RETURN coalesce(v, 'nothing'); END $$;
-- One line of the watch as assay_private_row_exposure asks it: the sample its filter picks, and how many of those a visitor and a signed-in stranger read a value from.
CREATE FUNCTION public.t_line(p_rank int) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r private_row_probes; v_ids text[]; v_seen int := 0; n int; who text; BEGIN
  SELECT * INTO STRICT r FROM private_row_probes WHERE rank = p_rank;
  EXECUTE format('SELECT array_agg(k) FROM (SELECT x.%I::text AS k FROM public.%I x WHERE x.%I IS NOT NULL AND (%s) LIMIT %s) s', r.row_key, r.relation, r.subject_column, r.sample_filter, r.sample_size) INTO v_ids;
  FOREACH who IN ARRAY ARRAY['visitor', 'stranger'] LOOP
    PERFORM t_be(who); EXECUTE format('SELECT count(*) FROM public.%I x WHERE x.%I::text = ANY ($1) AND x.%I IS NOT NULL', r.relation, r.row_key, r.subject_column) INTO n USING coalesce(v_ids, '{}');
    PERFORM set_config('role', 'none', true); v_seen := v_seen + n;
  END LOOP;
  RETURN coalesce(cardinality(v_ids), 0) || ' looked at, ' || v_seen || ' read'; END $$;
-- What an account's own garage, its reconciliation and a shop's priorities say of what was paid, car by car.
CREATE FUNCTION public.t_garage(p_who text) RETURNS text LANGUAGE sql AS $$ SELECT t_may(p_who, 'SELECT string_agg(right(g.vehicle_id::text, 2) || '' '' || coalesce(g.purchase_price::int::text, ''-''), '', '' ORDER BY g.vehicle_id)
  FROM get_user_garage(auth.uid()) g WHERE g.relationship <> ''profile_record''') $$;
CREATE FUNCTION public.t_recon(p_who text) RETURNS text LANGUAGE sql AS $$ SELECT t_may(p_who, 'SELECT (SELECT string_agg(split_part(x, '' '', 2), '', '') FROM regexp_split_to_table(r.note, '' \| '') x) FROM get_user_reconciliation(NULL, ''vehicles'') r') || ' | '
  || t_may(p_who, 'SELECT string_agg(coalesce(e ->> ''purchase_on_row_unsourced'', ''-''), '', '' ORDER BY e ->> ''vehicle_id'') FROM get_user_reconciliation(NULL, ''books'') r, jsonb_array_elements(r.examples) e') $$;
CREATE FUNCTION public.t_shop(p_who text, p_org text) RETURNS text LANGUAGE sql AS $$ SELECT t_may(p_who, format('SELECT string_agg(concat_ws('' '', right(s.vehicle_id::text, 2), s.details #>> ''{held,cost_basis}'', s.details #>> ''{held,cost_basis_source}'',
  s.details #>> ''{held,acquired_on}'', CASE WHEN s.details -> ''missing'' ? ''purchase_price'' THEN ''unknown'' END,
  CASE WHEN s.details -> ''missing'' ? ''acquisition_date'' THEN ''no day'' END), '', '' ORDER BY s.vehicle_id) FROM shop_priorities_read(now(), %L) s', p_org)) $$;
-- The curve of what went into a car: how many points, the purchase with its day and amount or the note in its place, and every point.
CREATE FUNCTION public.t_curve(p_who text, p_car uuid) RETURNS text LANGUAGE sql AS $$ SELECT t_may(p_who, format('SELECT CASE WHEN t IS NOT NULL THEN concat_ws('' '', t ->> ''n_points'', t #>> ''{baseline,date}'', t #>> ''{baseline,delta}'', t #>> ''{baseline,note}'')
  || '' | '' || coalesce((SELECT string_agg(concat_ws('' '', p ->> ''kind'', p ->> ''date'', p ->> ''delta''), '', '') FROM jsonb_array_elements(t -> ''points'') p), '''') END FROM get_vehicle_investment_timeline(%L) t', p_car)) $$;
-- A segment as a visitor asks for it: its cars, and by how much they are worth more than a week and a month ago; and the same worked out here from the rows that may count.
CREATE FUNCTION public.t_segment() RETURNS text LANGUAGE sql AS $$ SELECT t_may('visitor', 'SELECT concat_ws('' '', s.vehicle_count, s.market_cap_usd, s.change_7d_pct, s.change_30d_pct) FROM market_segment_stats(''5e000000-0000-0000-0000-000000000001'') s') $$;
CREATE FUNCTION public.t_segment_from(p_week numeric, p_month numeric) RETURNS text LANGUAGE sql AS $$ SELECT concat_ws(' ', count(*), sum(v.current_value)::numeric(15,2), round(-p_week / (sum(v.current_value) + p_week) * 100, 2),
  round(-p_month / (sum(v.current_value) + p_month) * 100, 2)) FROM vehicles v WHERE v.is_public AND v.current_value > 0 $$;
-- The stored sums, refreshed by the service role and read by a visitor.
CREATE FUNCTION public.t_stored() RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE v jsonb; BEGIN
  PERFORM t_be('service'); PERFORM refresh_portfolio_stats_cache(); PERFORM t_be('visitor'); SELECT to_jsonb(p) - 'updated_at' INTO v FROM portfolio_stats_cache p; PERFORM set_config('role', 'none', true); RETURN v; END $$;
-- The three sums over all public cars, as a visitor asks for them; the clock and the day are left out.
CREATE FUNCTION public.t_sums() RETURNS jsonb LANGUAGE sql AS $$ SELECT t_may('visitor', 'SELECT jsonb_build_object(''days'', (SELECT to_jsonb(d) - ''date'' FROM get_daily_value_trends(0) d), ''in'', (SELECT to_jsonb(d) - ''date'' FROM get_daily_import_trends(0) d),
  ''all'', calculate_portfolio_value_server() - ''calculated_at'')')::jsonb $$;
-- What the public cars are worth there without what was paid for them.
CREATE FUNCTION public.t_else() RETURNS numeric LANGUAGE sql AS $$ SELECT sum(coalesce(nullif(v.sale_price, 0), nullif(v.asking_price, 0), nullif(v.current_value, 0), 0)) FROM vehicles v WHERE v.is_public $$;
CREATE TABLE public.t_working AS SELECT * FROM (VALUES ('build_cost_summary', 'total_actual'), ('vehicle_valuations_cache', 'base_value'), ('vehicle_stats_cache', 'total_receipts_value'), ('vehicle_validation_issues', 'current_value'), ('price_change_alerts', 'old_value')) x (t, col);
COMMENT ON FUNCTION public.correct_vehicle_purchase_provenance(jsonb, text, text) IS
  'Sanctioned writer for vehicles.purchase_price/purchase_date/purchase_location. Cited (source.ref), expected-value guarded, audited in provenance_metadata.purchase_provenance_corrections. Service role only.';
CREATE TABLE public.t_texts AS SELECT p.oid::regprocedure::text AS f, pg_get_functiondef(p.oid) AS d, coalesce(obj_description(p.oid), '') AS said FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('get_vehicle_profile_data', 'correct_vehicle_purchase_provenance', 'get_vehicle_summary', 'get_user_garage', 'get_user_reconciliation', 'shop_priorities_read', 'get_daily_value_trends',
                     'get_daily_import_trends', 'calculate_portfolio_value_server', 'recalculate_vehicle_value_from_evidence', 'refresh_portfolio_stats_cache', 'market_segment_stats',
                     'get_vehicle_investment_timeline');
CREATE TABLE public.t_rules AS SELECT tablename, policyname, permissive, cmd, roles::text AS roles, qual FROM pg_policies WHERE schemaname = 'public';

SELECT public.t_assert(public.t_reads('visitor', c(1)) = 'expert_agent_v1 20000 | expert_agent current 20000, db_trigger current 20000, backfill_vehicles current 18000, dealer_input current 20000, db_trigger current 21000', 'before: a visitor reads what was paid: ' || public.t_reads('visitor', c(1)));
SELECT public.t_assert(public.t_page('visitor', c(2)) = '26000', 'before: and on the car page');
SELECT public.t_assert(public.t_may('visitor', format('SELECT x.%I::numeric::int FROM public.%I x WHERE x.vehicle_id = %L', w.col, w.t, c(1))) = '20000', 'before: and in ' || w.t) FROM public.t_working w;
SELECT public.t_assert(public.t_may('visitor', format('SELECT s.total_investment FROM public.get_vehicle_summary(%L) s', c(1))) = '700', 'before: the summary says what was spent');
SELECT public.t_assert(public.t_garage('stranger') = '01 20000, 02 20000, 07 7000' AND public.t_garage('owner') = '01 20000', 'before: a garage gives what was paid: ' || public.t_garage('stranger') || '; ' || public.t_garage('owner'));
SELECT public.t_assert(public.t_recon('stranger') = '20000, 7100 | 20000.00, 7000.00', 'before: and a reconciliation: ' || public.t_recon('stranger'));
SELECT public.t_assert(public.t_shop('stranger', '0a000000-0000-0000-0000-000000000003') = '01 20000.00 vehicles.purchase_price 2024-03-01, 02 555 organization_vehicles.cost_basis 2025-06-01, 03 15000.00 vehicles.purchase_price no day',
  'before: and a shop: ' || public.t_shop('stranger', '0a000000-0000-0000-0000-000000000003'));
SELECT public.t_assert(public.t_may('visitor', format('SELECT v.current_value::int || '' '' || (v.value_breakdown ->> ''purchase_price'') FROM public.vehicles v WHERE v.id = %L', c(n))) = '10500 10000.00', 'before: the trigger makes a value of it and writes it down') FROM unnest(ARRAY[12, 16]) n;
CREATE TABLE public.t_sum AS SELECT public.t_sums() AS s, (SELECT sum(v.purchase_price) FROM public.vehicles v WHERE v.is_public) AS paid,
  (SELECT sum(v.purchase_price) FROM public.vehicles v WHERE v.is_public AND coalesce(nullif(v.sale_price, 0), nullif(v.asking_price, 0), nullif(v.current_value, 0)) IS NULL) AS only_paid;
SELECT public.t_assert(only_paid > 0 AND (s #>> '{days,daily_cost_value}')::numeric = paid AND (s #>> '{all,value_cost_total}')::numeric = paid AND (s #>> '{days,daily_total_value}')::numeric = public.t_else() + only_paid
   AND (s #>> '{in,import_value}')::numeric = public.t_else() + only_paid AND (s #>> '{all,total_value}')::numeric = public.t_else() + only_paid, 'before: the sums count it: ' || s::text) FROM public.t_sum;
CREATE TABLE public.t_kept AS SELECT public.t_stored() AS s;
SELECT public.t_assert((k.s ->> 'total_value')::numeric = public.t_else() + b.only_paid, 'before: so do the stored ones: ' || k.s::text) FROM public.t_kept k, public.t_sum b;
SELECT public.t_assert(public.t_segment() = public.t_segment_from(200 - 4100 - 2000, 200 - 4100 - 3000), 'before: a segment compares with what was paid: ' || public.t_segment() || '; ' || public.t_segment_from(200 - 4100 - 2000, 200 - 4100 - 3000));
SELECT public.t_assert(public.t_curve('visitor', c(1)) = '2 2024-03-01 | purchase 2024-03-01, parts 2024-04-01' AND public.t_curve('visitor', c(2)) = '2 2024-05-01 | purchase 2024-05-01, parts 2024-05-01',
  'before: the curve gives a visitor the day: ' || public.t_curve('visitor', c(1)) || '; ' || public.t_curve('visitor', c(2)));
SELECT public.t_assert(public.t_may('visitor', format('SELECT v.deal_score || '' '' || e.deal_score || '' '' || round(e.estimated_value * (1 - e.deal_score / 100), 2) FROM public.vehicles v JOIN public.nuke_estimates e ON e.vehicle_id = v.id WHERE v.id = %L', c(1))) = '20.00 20.00 20000.00',
  'before: an estimate and its score give the value back');
-- compute_vehicle_value writes its own breakdown over the trigger's, as it does live.
UPDATE public.vehicles SET value_breakdown = '{}' WHERE id IN (c(12), c(16));

-- It says no before its first change when something it stands on is missing or has moved, or when the price itself is open. A sequence keeps its count when a try is
-- rolled back, so it tells a refusal before the first change from one halfway.
CREATE SEQUENCE public.t_ddl;
CREATE FUNCTION public.t_count_ddl() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM nextval('public.t_ddl'); END $$;
CREATE EVENT TRIGGER t_changes ON ddl_command_start WHEN TAG IN ('CREATE FUNCTION', 'DROP FUNCTION', 'CREATE POLICY', 'DROP POLICY', 'REVOKE') EXECUTE FUNCTION public.t_count_ddl();
CREATE FUNCTION public.t_refused(p_what text) RETURNS void LANGUAGE sql AS $$
  SELECT public.t_assert(NOT (SELECT is_called FROM t_ddl) AND NOT EXISTS (SELECT 1 FROM private_row_probes) AND NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname LIKE '%paid_read'), 'refused before its first change: ' || p_what) $$;
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set VERBOSITY terse
\set ON_ERROR_STOP off
BEGIN;
GRANT SELECT (purchase_price) ON public.vehicles TO anon;
\ir ../migrations/20261231134700_what_was_paid_stays_with_the_car.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_refused('the price itself is open');
\set ON_ERROR_STOP off
BEGIN;
SELECT replace(d, 'WHERE vv.vehicle_id = p_vehicle_id', 'WHERE p_vehicle_id = vv.vehicle_id') AS moved FROM public.t_texts WHERE f LIKE 'get_vehicle_profile_data%' \gset
:moved ;
SELECT setval('public.t_ddl', 1, false) AS x \gset
\ir ../migrations/20261231134700_what_was_paid_stays_with_the_car.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_refused('the car page has moved');
\set ON_ERROR_STOP off
BEGIN;
SELECT replace(d, 'WHERE id = v_id;', 'WHERE vehicles.id = v_id;') AS moved FROM public.t_texts WHERE f LIKE 'correct_vehicle%' \gset
:moved ;
SELECT setval('public.t_ddl', 1, false) AS x \gset
\ir ../migrations/20261231134700_what_was_paid_stays_with_the_car.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_refused('the corrector has moved');
\set ON_ERROR_STOP off
BEGIN;
SELECT replace(d, 'coalesce(ov.cost_basis, v.purchase_price) NULLS LAST', 'coalesce(ov.cost_basis, v.purchase_price) NULLS FIRST') AS moved FROM public.t_texts WHERE f LIKE 'shop_priorities_read%' \gset
:moved ;
SELECT setval('public.t_ddl', 1, false) AS x \gset
\ir ../migrations/20261231134700_what_was_paid_stays_with_the_car.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_refused('the last line of a shop''s priorities has moved');
\set VERBOSITY default
DROP EVENT TRIGGER t_changes;

-- A new function may be called by everybody until that is revoked: after no single statement of the file does a person hold the right to call the writer.
CREATE TABLE public.t_steps (n int GENERATED ALWAYS AS IDENTITY, may boolean);
CREATE FUNCTION public.t_step() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN
  INSERT INTO t_steps (may) SELECT has_function_privilege('anon', p.oid, 'EXECUTE') OR has_function_privilege('authenticated', p.oid, 'EXECUTE') FROM pg_proc p WHERE p.proname = 'retire_purchase_copies'; END $$;
CREATE EVENT TRIGGER t_every_step ON ddl_command_end WHEN TAG IN ('CREATE FUNCTION', 'CREATE POLICY', 'GRANT', 'REVOKE', 'COMMENT') EXECUTE FUNCTION public.t_step();
\ir ../migrations/20261231134700_what_was_paid_stays_with_the_car.sql
DROP EVENT TRIGGER t_every_step;
SELECT public.t_assert(count(*) > 2, 'the writer was looked at after each step') FROM public.t_steps;
-- Inside the block that makes it the right exists for a moment no other session can see: the block commits as one.
SELECT public.t_assert(count(*) FILTER (WHERE may) <= 1 AND NOT bool_or(may) FILTER (WHERE n > 1), 'no step leaves the writer open') FROM public.t_steps;
SELECT public.t_assert(NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE') AND has_function_privilege('service_role', f, 'EXECUTE'), 'only the service role calls the writer')
  FROM (VALUES ('public.retire_purchase_copies(uuid[],jsonb,text,text,boolean)'::regprocedure)) x (f);
SELECT public.t_assert(p.prosecdef AND p.proconfig = ARRAY['search_path=public, pg_temp', 'lock_timeout=2s'], 'the writer works as its owner, on a fixed path, and does not wait long') FROM pg_proc p WHERE p.proname = 'retire_purchase_copies';

-- The rows. A stranger with an account is a stranger; the car's people, the one who made its page and an administrator read all of it.
SELECT public.t_assert(public.t_reads(w, c(1)) = 'no valuation | db_trigger current 20000, backfill_vehicles current 18000, dealer_input current 20000, db_trigger current 21000', w || ' reads neither the valuation nor what it logged: ' || public.t_reads(w, c(1)))
  FROM unnest(ARRAY['visitor', 'stranger']) w;
SELECT public.t_assert(public.t_reads(w, c(2)) LIKE 'expert_agent_v1 26000 |%' AND public.t_reads(w, c(1)) LIKE 'expert_agent_v1 20000 | expert_agent current 20000, db_trigger current 20000,%', w || ' reads all of it: ' || public.t_reads(w, c(1)))
  FROM unnest(ARRAY['owner', 'creator', 'admin', 'service']) w;
SELECT public.t_assert(public.t_reads(w, c(4)) = 'none 8800 | db_trigger asking 9000, db_trigger current 8800', w || ' still reads a valuation without a method and an asking price: ' || public.t_reads(w, c(4))) FROM unnest(ARRAY['visitor', 'stranger']) w;
SELECT public.t_assert(public.t_reads(w, c(7)) = 'market_comps_v1 9900 | db_trigger sale 7000, db_trigger current 7100, db_trigger current 9900', w || ' reads the valuation from public sales, not the one from papers: ' || public.t_reads(w, c(7))) FROM unnest(ARRAY['visitor', 'stranger']) w;
SELECT public.t_assert(public.t_reads(w, c(n)) LIKE 'no valuation |%', w || ' reads nothing of c' || n) FROM unnest(ARRAY['visitor', 'stranger']) w, unnest(ARRAY[5, 6]) n;
-- The car page, which reads past those rules: the newest valuation a reader may see, not the newest one.
SELECT public.t_assert(public.t_page(w, c(1)) = 'no valuation' AND public.t_page(w, c(7)) = '9900' AND public.t_page(w, c(4)) = '8800' AND public.t_page(w, c(5)) = 'no page', w || ' sees no such valuation on a car page') FROM unnest(ARRAY['visitor', 'stranger']) w;
SELECT public.t_assert(public.t_page(w, c(1)) = '20000' AND public.t_page(w, c(7)) = '7100', w || ' sees it: ' || public.t_page(w, c(7))) FROM unnest(ARRAY['owner', 'admin', 'service']) w;
-- An account's garage, its reconciliation and a shop's priorities: the car says who its people are, not a list. What a shop wrote down itself stays with the shop.
SELECT public.t_assert(public.t_garage('stranger') = '01 -, 02 -, 07 -', 'a stranger''s garage gives nothing that was paid: ' || public.t_garage('stranger'));
SELECT public.t_assert(public.t_garage(w) = '01 20000', w || ' reads it in the garage: ' || public.t_garage(w)) FROM unnest(ARRAY['owner', 'creator', 'admin']) w;
SELECT public.t_assert(public.t_may('service', 'SELECT string_agg(coalesce(g.purchase_price::int::text, ''-''), '', '' ORDER BY g.vehicle_id) FROM get_user_garage(''a3000000-0000-0000-0000-000000000003'') g') = '20000, 20000, 7000', 'the service role reads any garage whole');
SELECT public.t_assert(public.t_recon('stranger') = ', 9900 | -, -', 'a stranger''s reconciliation: the newest valuation a stranger may read, and no price: ' || public.t_recon('stranger'));
SELECT public.t_assert(public.t_recon(w) = '20000 | 20000.00', w || ' reads both: ' || public.t_recon(w)) FROM unnest(ARRAY['creator', 'admin']) w;
SELECT public.t_assert(public.t_shop('stranger', '0a000000-0000-0000-0000-000000000003') = '01 2025-06-01, 02 555 organization_vehicles.cost_basis 2025-06-01, 03', 'a stranger''s shop, which calls nothing missing that is only not its own: ' || public.t_shop('stranger', '0a000000-0000-0000-0000-000000000003'));
SELECT public.t_assert(public.t_shop('owner', '0a000000-0000-0000-0000-000000000001') = '01 20000.00 vehicles.purchase_price 2024-03-01, 15 unknown no day', 'the owner''s shop, and what is missing there: ' || public.t_shop('owner', '0a000000-0000-0000-0000-000000000001'));
-- The curve: the purchase and its day for the car's people, and for everybody else the same words whether a price is known or not. Receipts stay.
SELECT public.t_assert(public.t_curve(w, c(1)) = '1 What was paid for a car is for its own people. | parts 2024-04-01' AND public.t_curve(w, c(2)) = '1 What was paid for a car is for its own people. | parts 2024-05-01'
   AND public.t_curve(w, c(10)) = '0 What was paid for a car is for its own people. | ' AND public.t_curve(w, c(6)) = 'nothing', w || ' reads no purchase in the curve: ' || public.t_curve(w, c(1)) || '; ' || public.t_curve(w, c(2)) || '; ' || public.t_curve(w, c(10)))
  FROM unnest(ARRAY['visitor', 'stranger']) w;
SELECT public.t_assert(public.t_curve(w, c(1)) = '2 2024-03-01 20000.00 | purchase 2024-03-01 20000.00, parts 2024-04-01 700.00' AND public.t_curve(w, c(2)) = '2 2024-05-01 20000.00 | purchase 2024-05-01 20000.00, parts 2024-05-01 600.00'
   AND public.t_curve(w, c(10)) = '0 No purchase_price or no dated receipt to anchor a baseline. | ', w || ' reads it whole: ' || public.t_curve(w, c(1)) || '; ' || public.t_curve(w, c(10))) FROM unnest(ARRAY['owner', 'creator', 'admin']) w;
SELECT public.t_assert(public.t_segment() = public.t_segment_from(-2000, -3000), 'a segment counts neither what was paid nor what the script logged: ' || public.t_segment() || '; ' || public.t_segment_from(-2000, -3000));
SELECT public.t_assert((n ->> 'total_value')::numeric = public.t_else() AND n - 'total_value' = k.s - 'total_value', 'the stored sums count it for nothing, and nothing else has changed: ' || n::text) FROM (SELECT public.t_stored() AS n) x, public.t_kept k;
-- The sums: what was paid is gone from them, and nothing else has changed.
SELECT public.t_assert((n #>> '{days,daily_cost_value}')::numeric = 0 AND (n #>> '{days,cumulative_cost_value}')::numeric = 0 AND (n #>> '{all,value_cost_total}')::numeric = 0 AND (n #>> '{days,daily_total_value}')::numeric = public.t_else()
   AND (n #>> '{in,import_value}')::numeric = public.t_else() AND (n #>> '{all,total_value}')::numeric = public.t_else()
   AND round((n #>> '{in,avg_import_value}')::numeric, 2) = (SELECT round(avg(coalesce(nullif(v.sale_price, 0), nullif(v.asking_price, 0), nullif(v.current_value, 0), 0)), 2) FROM public.vehicles v WHERE v.is_public AND coalesce(v.sale_price, v.asking_price, v.current_value) > 0), 'the sums count it for nothing: ' || n::text)
  FROM (SELECT public.t_sums() AS n) x;
SELECT public.t_assert((n -> 'days') - ARRAY['daily_cost_value', 'cumulative_cost_value', 'daily_total_value', 'cumulative_total_value'] = (b.s -> 'days') - ARRAY['daily_cost_value', 'cumulative_cost_value', 'daily_total_value', 'cumulative_total_value']
   AND (n -> 'in') - ARRAY['import_value', 'avg_import_value', 'cumulative_import_value'] = (b.s -> 'in') - ARRAY['import_value', 'avg_import_value', 'cumulative_import_value']
   AND (n -> 'all') - ARRAY['value_cost_total', 'total_value', 'avg_value', 'vehicles_with_value', 'value_imported_today', 'value_imported_24h', 'value_imported_7d']
     = (b.s -> 'all') - ARRAY['value_cost_total', 'total_value', 'avg_value', 'vehicles_with_value', 'value_imported_today', 'value_imported_24h', 'value_imported_7d'],
   'every other figure is as before') FROM (SELECT public.t_sums() AS n) x, public.t_sum b;
-- The trigger on timeline rows: it still counts parts and photos, and leaves the value of the car and what was paid alone.
BEGIN;
INSERT INTO public.timeline_events (vehicle_id, title, metadata) VALUES (c(12), 'work', '{"ai_detected_parts": ["e", "f", "g", "h"]}');
SELECT public.t_assert(v.current_value = 10500 AND v.value_score = 50 AND v.value_breakdown - 'last_updated' = '{"parts_value": 400, "labor_value": 450, "photo_count": 0, "calculation_method": "Photo evidence + AI parts detection"}',
   'the trigger writes no value: ' || v.value_breakdown::text) FROM public.vehicles v WHERE v.id = c(12);
SELECT public.t_assert(string_agg(h.value::int::text, ' ' ORDER BY h.value) = '10300 10500', 'and logs none') FROM public.vehicle_price_history h WHERE h.vehicle_id = c(12);
ROLLBACK;
-- The working relations and the summary.
SELECT public.t_assert(public.t_may(who, format('SELECT x.%I::text FROM public.%I x WHERE x.vehicle_id = %L', w.col, w.t, c(1))) = 'refused', who || ' reads ' || w.t) FROM public.t_working w, unnest(ARRAY['visitor', 'stranger', 'owner']) who;
SELECT public.t_assert(public.t_may('service', format('SELECT x.%I::numeric::int FROM public.%I x WHERE x.vehicle_id = %L', w.col, w.t, c(1))) = '20000', 'the service role keeps ' || w.t) FROM public.t_working w;
SELECT public.t_assert(public.t_may(who, format('SELECT s.total_investment FROM public.get_vehicle_summary(%L) s', c(1))) = 'refused', who || ' calls the summary') FROM unnest(ARRAY['visitor', 'stranger']) who;
SELECT public.t_assert(NOT has_function_privilege(r, 'public.get_vehicle_summary(uuid)', 'EXECUTE'), r || ' holds the right to call the summary') FROM unnest(ARRAY['anon', 'authenticated']) r;
SELECT public.t_assert(public.t_may('service', format('SELECT s.total_investment FROM public.get_vehicle_summary(%L) s', c(1))) = '700', 'the service role keeps the summary');

-- The watch: the first two lines find rows and nobody reads them; the last two ring until the writer has run. The page's copy of the rules is recorded with the live hash.
SELECT public.t_assert(public.t_line(83) = '10 looked at, 0 read' AND public.t_line(84) = '3 looked at, 0 read', 'the lines on the rows are quiet: ' || public.t_line(83) || '; ' || public.t_line(84));
SELECT public.t_assert(public.t_line(85) = '8 looked at, 12 read' AND public.t_line(86) = '1 looked at, 2 read' AND public.t_line(88) = '0 looked at, 0 read', 'the lines on the cars ring, and the one on scores finds none without a value: '
  || public.t_line(85) || '; ' || public.t_line(86) || '; ' || public.t_line(88));
SELECT public.t_assert(count(*) = 1 AND bool_and(c.recorded_hash = h.policy_hash AND c.active AND h.policies = 2), 'the page''s copy of the rules is recorded')
  FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h WHERE c.reader = 'get_vehicle_profile_data(uuid)' AND c.relation = 'vehicle_valuations';
CREATE FUNCTION public.t_left() RETURNS text LANGUAGE plpgsql AS $$ DECLARE a bigint; b bigint; BEGIN
  EXECUTE (SELECT d.count_sql FROM done_checks d WHERE d.key = 'paid-facts-patches-in-place') INTO a, b; RETURN a || ' of ' || b; END $$;
SELECT public.t_assert(public.t_left() = '0 of 17', 'the daily count: ' || public.t_left());

-- The corrector: old and new are kept with the reason, by whom and from what, and nothing of it stays on the car. It needs neither a reason nor a name, as before.
CREATE TABLE public.t_answer (n text PRIMARY KEY, a jsonb);
CREATE FUNCTION public.t_fix(p_rows jsonb, p_by text, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE v jsonb; BEGIN
  PERFORM t_be('service'); v := correct_vehicle_purchase_provenance(p_rows, p_by, p_reason); PERFORM set_config('role', 'none', true); RETURN v; END $$;
INSERT INTO public.t_answer SELECT 'fix', public.t_fix(jsonb_build_array(jsonb_build_object('vehicle_id', c(4), 'source', '{"ref": "paper 1"}'::jsonb, 'reason', 'the wire', 'corrections', '{"purchase_price": {"value": "9500", "expected": "9000"}, "purchase_location": {"value": "Other City"}}'::jsonb),
   jsonb_build_object('vehicle_id', c(2), 'source', '{"ref": "paper 2"}'::jsonb, 'corrections', '{"purchase_date": {"value": "2024-05-01"}}'::jsonb), jsonb_build_object('vehicle_id', c(3), 'source', '{"ref": "paper 3"}'::jsonb, 'corrections', '{"purchase_price": {"value": "15000"}}'::jsonb)), NULL, NULL);
SELECT public.t_assert(a = '{"ok": true, "vehicles_corrected": 2, "fields_corrected": 3, "fields_noop": 1, "fields_skipped_null_spec": 0, "stale": [], "missing": [], "asserted_by": null}', 'the corrector answers as before: ' || a::text) FROM public.t_answer WHERE n = 'fix';
SELECT public.t_assert(purchase_price = 9500 AND purchase_location = 'Other City' AND provenance_metadata = '{}', 'the corrected car carries the new price and no trace of the old: ' || provenance_metadata::text) FROM public.vehicles WHERE id = c(4);
SELECT public.t_assert(purchase_date = '2024-05-01' AND provenance_metadata = '{"lot": "8"}', 'what else its notes hold stays: ' || provenance_metadata::text) FROM public.vehicles WHERE id = c(2);
SELECT public.t_assert(count(*) = 2 AND bool_and(asserted_by = 'agent') AND bool_or(row_id = c(4) AND reason = 'the wire' AND source = '{"ref": "paper 1"}' AND row_data #>> '{purchase_provenance_corrections,0,original}' = '9000.00'
     AND row_data #>> '{purchase_provenance_corrections,0,corrected}' = '9500' AND jsonb_array_length(row_data -> 'purchase_provenance_corrections') = 2) AND bool_or(row_id = c(2) AND length(reason) > 12), 'old and new are kept, a row for each car')
  FROM public.superseded_rows WHERE source_table = 'vehicles';
UPDATE public.vehicles SET purchase_price = 9000 WHERE id = c(4);
DELETE FROM public.superseded_rows;
CREATE TABLE public.t_before AS SELECT v.id, to_jsonb(v) - 'updated_at' AS row FROM public.vehicles v;
CREATE TABLE public.t_history AS SELECT h.id, to_jsonb(h) AS row FROM public.vehicle_price_history h;
CREATE TABLE public.t_estimates AS SELECT e.id, to_jsonb(e) AS row FROM public.nuke_estimates e;

-- The writer says no without a source, a reason, a name or a number of cars it can hold.
CREATE FUNCTION public.t_retire(p_ids uuid[], p_dry boolean DEFAULT true, p_source jsonb DEFAULT '{"ref": "contract"}', p_reason text DEFAULT 'a test of the writer', p_by text DEFAULT 'tester') RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE v jsonb; BEGIN
  PERFORM t_be('service'); BEGIN v := retire_purchase_copies(p_ids, p_source, p_reason, p_by, p_dry); EXCEPTION WHEN raise_exception THEN v := to_jsonb(SQLERRM); END; PERFORM set_config('role', 'none', true); RETURN v; END $$;
SELECT public.t_assert(jsonb_typeof(public.t_retire(ids, false, s::jsonb, r, b)) = 'string', 'the writer refuses ' || what) FROM (VALUES
  (ARRAY[c(1)], '{}', 'a reason', 'me', 'no source'), (ARRAY[c(1)], '{"ref": "x"}', ' ', 'me', 'no reason'), (ARRAY[c(1)], '{"ref": "x"}', 'a reason', '', 'no name'), ('{}', '{"ref": "x"}', 'a reason', 'me', 'no car'),
  (array_fill(c(1), ARRAY[51]), '{"ref": "x"}', 'a reason', 'me', 'too many cars')) x (ids, s, r, b, what);

-- Somebody else is writing one of two cars: that one is refused after two seconds, and the other goes on.
CREATE EXTENSION dblink;
SELECT dblink_connect('other', format('host=%s port=%s dbname=%s user=%s', CASE WHEN current_setting('unix_socket_directories') = '' THEN 'localhost' ELSE split_part(current_setting('unix_socket_directories'), ',', 1) END,
  current_setting('port'), current_database(), current_user));
SELECT dblink_exec('other', 'BEGIN');
SELECT dblink_exec('other', format('UPDATE public.vehicles SET updated_at = now() WHERE id = %L', c(1)));
INSERT INTO public.t_answer SELECT 'locked', public.t_retire(ARRAY[c(1), c(2), c(99)]);
SELECT dblink_exec('other', 'ROLLBACK');
SELECT dblink_disconnect('other');
SELECT public.t_assert(a - 'changed' = jsonb_build_object('dry_run', true, 'cars', 1, 'missing', jsonb_build_array(c(99)), 'refused', jsonb_build_array(jsonb_build_object('vehicle_id', c(1), 'because', '55P03 retire_purchase_copies')))
   AND a #>> '{changed,0,vehicle_id}' = c(2)::text, 'a car somebody else is writing: ' || a::text) FROM public.t_answer WHERE n = 'locked';

-- A trigger puts one car's value back and another's score, as some guard on the live table might; another refuses a car and says the amount in its message.
CREATE FUNCTION public.t_put_back() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN IF NEW.id = c(8) THEN NEW.current_value := OLD.current_value; END IF;
  IF NEW.id = c(21) THEN NEW.deal_score := OLD.deal_score; END IF; RETURN NEW; END $$;
CREATE TRIGGER t_put_back BEFORE UPDATE OF current_value ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.t_put_back();
CREATE FUNCTION public.t_no() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN IF NEW.id = c(20) THEN RAISE EXCEPTION 'not without the %', OLD.current_value; END IF; RETURN NEW; END $$;
CREATE TRIGGER t_no BEFORE UPDATE OF current_value ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.t_no();
INSERT INTO public.t_answer SELECT 'dry', public.t_retire(array_agg(c(n)) || ARRAY[c(99), NULL, c(1)]) FROM generate_series(1, 22) n WHERE n <> 14;
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.superseded_rows) AND (SELECT count(*) FROM public.vehicles v JOIN public.t_before b USING (id) WHERE to_jsonb(v) - 'updated_at' = b.row) = 22
   AND (SELECT count(*) FROM public.nuke_estimates e JOIN public.t_estimates b USING (id) WHERE to_jsonb(e) = b.row) = 6
   AND (SELECT count(*) FROM public.vehicle_price_history h JOIN public.t_history b USING (id) WHERE to_jsonb(h) = b.row) = (SELECT count(*) FROM public.t_history), 'a dry run leaves nothing');
INSERT INTO public.t_answer SELECT 'null', public.t_retire(ARRAY[c(1)], NULL);
SELECT public.t_assert((a ->> 'dry_run')::boolean AND (a ->> 'cars')::int = 1 AND NOT EXISTS (SELECT 1 FROM public.superseded_rows), 'not saying is a dry run') FROM public.t_answer WHERE n = 'null';
INSERT INTO public.t_answer SELECT 'real', public.t_retire(array_agg(c(n)) || ARRAY[c(99), NULL, c(1)], false) FROM generate_series(1, 22) n WHERE n <> 14;
SELECT public.t_assert(d.a - 'dry_run' = r.a - 'dry_run' AND (d.a ->> 'dry_run')::boolean AND NOT (r.a ->> 'dry_run')::boolean, 'a dry run finds what a real run finds: ' || d.a::text || ' against ' || r.a::text) FROM public.t_answer d, public.t_answer r WHERE d.n = 'dry' AND r.n = 'real';
SELECT public.t_assert(a - 'dry_run' = jsonb_build_object('cars', 9, 'missing', jsonb_build_array(c(99)), 'refused', jsonb_build_array(jsonb_build_object('vehicle_id', c(8), 'because', 'a trigger put the figure back'),
      jsonb_build_object('vehicle_id', c(20), 'because', 'P0001 t_no'), jsonb_build_object('vehicle_id', c(21), 'because', 'a trigger put the figure back')),
    'changed', (SELECT jsonb_agg(jsonb_build_object('vehicle_id', c(n), 'current_value', worth, 'deal_score', score, 'corrections', kept, 'history', logged) ORDER BY n) FROM (VALUES (1, true, true, true, 2), (2, true, true, false, 3),
      (3, false, false, false, 1), (5, true, false, false, 1), (6, true, false, false, 1), (7, true, true, false, 1), (11, false, false, true, 0), (12, true, false, false, 1), (15, false, false, false, 1)) x (n, worth, score, kept, logged))), 'the answer: ' || a::text) FROM public.t_answer WHERE n = 'real';
SELECT public.t_assert(a::text !~ '(18000|20000|26000|15000|17000|8000|7100|4000|21500|10300|10500|12000|6500|5000|6000|3000|3300|4500|2200|1700|1900|9100|9900)', 'no amount in the answer') FROM public.t_answer WHERE n = 'real';

-- On the cars: the value a valuation or the trigger set is gone and its score with it; what a person typed, what stood there before the valuation came to the same or nobody can place stays; and
-- nothing else changed.
SELECT public.t_assert((to_jsonb(v) - 'updated_at') = b.row || CASE WHEN b.id IN (c(1), c(2), c(5), c(6), c(7), c(12)) THEN '{"current_value": null, "deal_score": null}'::jsonb ELSE '{}' END
     || CASE b.id WHEN c(1) THEN '{"provenance_metadata": {"lot": "7"}}'::jsonb WHEN c(11) THEN '{"provenance_metadata": {}}' ELSE '{}' END, 'the car afterwards: ' || v.id) FROM public.vehicles v JOIN public.t_before b USING (id);
-- The estimates: the score and its words are gone where the value is, the estimate itself stays, and the score of a value that stays stands.
SELECT public.t_assert(count(*) = 6 AND bool_and(to_jsonb(e) = b.row || CASE WHEN e.vehicle_id IN (c(1), c(2)) THEN '{"deal_score": null, "deal_score_label": null}'::jsonb ELSE '{}' END), 'the estimates afterwards') FROM public.nuke_estimates e JOIN public.t_estimates b USING (id);
SELECT public.t_assert(public.t_may('visitor', format('SELECT concat_ws('' '', v.deal_score, e.deal_score, e.deal_score_label, e.estimated_value) FROM public.vehicles v JOIN public.nuke_estimates e ON e.vehicle_id = v.id WHERE v.id = %L', c(n))) = says, 'a visitor reads of c' || n)
  FROM (VALUES (1, '25000.00'), (3, '25.00 25.00 plus_3 20000.00'), (11, '20.00 20.00 plus_2 25000.00')) x (n, says);
-- In the history: what the trigger on vehicles logged of it is gone, whenever that was, the sum of the trigger on timeline rows included. Other prices, the log of a value that stays, a sum
-- from fewer timeline rows than there are now, a dealer's own entry and the valuation's rows stay, the last closed by the rule.
CREATE TABLE public.t_gone AS SELECT string_agg(right(b.row ->> 'vehicle_id', 2) || ' ' || (b.row ->> 'value')::numeric::int || ' ' || (b.row ->> 'source'), ', ' ORDER BY b.row ->> 'vehicle_id', (b.row ->> 'value')::numeric) AS rows
  FROM public.t_history b WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_price_history h WHERE h.id = b.id);
SELECT public.t_assert(rows = '01 18000 backfill_vehicles, 01 20000 db_trigger, 02 20000 db_trigger, 02 26000 db_trigger, 02 26000 db_trigger, 03 17000 db_trigger, 05 5000 db_trigger, 06 6000 db_trigger, 07 7100 db_trigger, 12 10500 db_trigger, 15 6500 db_trigger',
   'the rows that left the history: ' || rows) FROM public.t_gone;
SELECT public.t_assert(count(*) = 1, 'the log of a value that stood a month before the valuation came to the same stays with it') FROM public.vehicle_price_history h JOIN public.vehicles v ON v.id = h.vehicle_id AND v.current_value = h.value WHERE h.id = 'd0000000-0000-0000-0000-000000000018';
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.vehicle_price_history h WHERE NOT EXISTS (SELECT 1 FROM public.t_history b WHERE b.id = h.id AND b.row = to_jsonb(h))), 'nothing new was logged and nothing left was changed');
-- Whole, with who, from what and why.
SELECT public.t_assert(count(*) = 11 AND bool_and(s.row_data = b.row), 'the history rows are kept whole') FROM public.superseded_rows s JOIN public.t_history b ON b.id = s.row_id WHERE s.source_table = 'vehicle_price_history';
SELECT public.t_assert(count(*) = 7 AND bool_and(s.row_data = CASE WHEN s.row_id = c(11) THEN '{}' ELSE jsonb_strip_nulls(jsonb_build_object('current_value', b.row -> 'current_value', 'deal_score', b.row -> 'deal_score')) END
     || CASE WHEN s.row_id IN (c(1), c(11)) THEN jsonb_build_object('purchase_provenance_corrections', b.row #> '{provenance_metadata,purchase_provenance_corrections}') ELSE '{}' END), 'what left the cars is kept whole')
  FROM public.superseded_rows s JOIN public.t_before b ON b.id = s.row_id WHERE s.source_table = 'vehicles';
SELECT public.t_assert(count(*) = 2 AND bool_and(s.row_data = jsonb_build_object('deal_score', b.row -> 'deal_score', 'deal_score_label', b.row -> 'deal_score_label')), 'the scores are kept with their words')
  FROM public.superseded_rows s JOIN public.t_estimates b ON b.id = s.row_id WHERE s.source_table = 'nuke_estimates';
SELECT public.t_assert(count(*) = 20 AND bool_and(asserted_by = 'tester' AND source = '{"ref": "contract"}' AND reason = 'a test of the writer'), 'with who, from what and why') FROM public.superseded_rows;
SELECT public.t_assert(public.t_may(w, 'SELECT count(*) FROM public.superseded_rows') = 'refused', w || ' reads what was kept') FROM unnest(ARRAY['visitor', 'stranger', 'owner']) w;
-- A second run finds nothing more; once those triggers are gone the last three cars go too; then the watch is quiet.
SELECT public.t_assert((a ->> 'cars')::int = 0 AND jsonb_array_length(a -> 'refused') = 3, 'a second run finds nothing: ' || a::text) FROM (SELECT public.t_retire(array_agg(c(n)), false) AS a FROM generate_series(1, 22) n WHERE n <> 14) x;
DROP TRIGGER t_put_back ON public.vehicles;
DROP TRIGGER t_no ON public.vehicles;
SELECT public.t_assert(a -> 'changed' = (SELECT jsonb_agg(jsonb_build_object('vehicle_id', c(n), 'current_value', true, 'deal_score', n = 21, 'corrections', false, 'history', 1) ORDER BY n) FROM unnest(ARRAY[8, 20, 21]) n), 'the last cars: ' || a::text)
  FROM (SELECT public.t_retire(ARRAY[c(8), c(20), c(21)], false) AS a) x;
SELECT public.t_assert(public.t_line(n) = '0 looked at, 0 read', 'the lines on the cars are quiet: ' || n || ': ' || public.t_line(n)) FROM unnest(ARRAY[85, 86, 88]) n;
-- A score that comes back to a car without a value rings; one beside an asking price does not.
BEGIN;
UPDATE public.nuke_estimates SET deal_score = 20 WHERE vehicle_id IN (c(1), c(2));
UPDATE public.vehicles SET asking_price = 30000 WHERE id = c(2);
SELECT public.t_assert(public.t_line(88) = '1 looked at, 2 read', 'the line on scores rings: ' || public.t_line(88));
ROLLBACK;
SELECT public.t_assert(public.t_reads('visitor', c(1)) = 'no valuation | dealer_input current 20000, db_trigger current 21000', 'what a visitor reads of the first car now: ' || public.t_reads('visitor', c(1)));
-- 20261231171400: a score whose value went before goes too, on a car without an estimate as well (c7). Not one beside an asking price (c2) or a value typed since (c6), nor one of a car whose value nobody took off (c3) or that has it back (c5).
CREATE TEMP TABLE t_writer AS SELECT pg_get_functiondef('public.retire_purchase_copies(uuid[],jsonb,text,text,boolean)'::regprocedure) AS d;
SELECT public.t_assert((a ->> 'cars')::int = 0, 'before it, the writer leaves such a score') FROM (SELECT public.t_retire(ARRAY[c(1)], false) AS a) x;
\ir ../migrations/20261231171400_score_follows_the_value.sql
\ir ../migrations/20261231171400_score_follows_the_value.sql
RESET lock_timeout; RESET statement_timeout;
BEGIN;
UPDATE public.vehicles SET deal_score = 20, asking_price = CASE WHEN id = c(2) THEN 30000 END, current_value = CASE WHEN id = c(6) THEN 5000 END WHERE id IN (c(1), c(2), c(3), c(5), c(6), c(7));
UPDATE public.nuke_estimates SET deal_score = 20, deal_score_label = 'plus_2' WHERE vehicle_id IN (c(1), c(2));
UPDATE public.superseded_rows SET restored_at = now() WHERE source_table = 'vehicles' AND row_id = c(5);
SELECT public.t_assert(a -> 'changed' = jsonb_build_array(jsonb_build_object('vehicle_id', c(1), 'current_value', false, 'deal_score', true, 'corrections', false, 'history', 0),
                                                           jsonb_build_object('vehicle_id', c(7), 'current_value', false, 'deal_score', true, 'corrections', false, 'history', 0)) AND a -> 'refused' = '[]', 'the score left behind: ' || a::text)
  FROM (SELECT public.t_retire(ARRAY[c(1), c(2), c(3), c(5), c(6), c(7)], false) AS a) x;
SELECT public.t_assert(array_agg(v.id ORDER BY v.id) = ARRAY[c(2), c(3), c(5), c(6)], 'the other scores stay') FROM public.vehicles v WHERE v.id IN (c(1), c(2), c(3), c(5), c(6), c(7)) AND v.deal_score = 20 AND (v.id <> c(6) OR v.current_value = 5000);
SELECT public.t_assert(array_agg(e.vehicle_id) = ARRAY[c(2)], 'and their estimates') FROM public.nuke_estimates e WHERE e.deal_score IS NOT NULL AND e.vehicle_id IN (c(1), c(2));
SELECT public.t_assert(count(*) = 2 AND bool_or(s.row_data = '{"deal_score": 20}'), 'both are kept') FROM public.superseded_rows s
 WHERE s.superseded_at = now() AND (s.source_table = 'vehicles' AND s.row_id = c(1) OR s.source_table = 'nuke_estimates' AND s.row_id = (SELECT e.id FROM public.nuke_estimates e WHERE e.vehicle_id = c(1)));
SELECT public.t_assert((a ->> 'cars')::int = 0, 'and a second run finds nothing') FROM (SELECT public.t_retire(ARRAY[c(1), c(2), c(3), c(5), c(6), c(7)], false) AS a) x;
UPDATE public.vehicles SET deal_score = NULL, current_value = 1 WHERE id IN (c(3), c(5));  -- cars this block made up
SELECT public.t_assert(public.t_line(88) = '0 looked at, 0 read', 'the line on scores is quiet about the first two: ' || public.t_line(88));
ROLLBACK;
\ir ../rollbacks/20261231171400_score_follows_the_value_down.sql
\ir ../rollbacks/20261231171400_score_follows_the_value_down.sql
RESET lock_timeout; RESET statement_timeout;
SELECT public.t_assert(pg_get_functiondef('public.retire_purchase_copies(uuid[],jsonb,text,text,boolean)'::regprocedure) = w.d, 'its undo puts the writer back') FROM t_writer w;

-- A price that is corrected first: the row of the car knows the new one only, and the writer finds what logged the old one by the correction kept in superseded_rows.
-- Another car that logged the same amount keeps it.
INSERT INTO public.t_answer SELECT 'fix then retire', public.t_fix(jsonb_build_array(jsonb_build_object('vehicle_id', c(14), 'source', '{"ref": "paper 4"}'::jsonb, 'corrections', '{"purchase_price": {"value": "13000", "expected": "12500"}}'::jsonb)), 'me', 'the wire');
SELECT public.t_assert(a -> 'changed' = jsonb_build_array(jsonb_build_object('vehicle_id', c(14), 'current_value', false, 'deal_score', false, 'corrections', false, 'history', 1)), 'the corrected car: ' || a::text) FROM (SELECT public.t_retire(ARRAY[c(10), c(14)], false) AS a) x;
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.vehicle_price_history h WHERE h.id = 'd0000000-0000-0000-0000-000000000019') AND (SELECT purchase_price FROM public.vehicles WHERE id = c(14)) = 13000, 'the log of the old price is gone, the new price stands');

-- The daily count sees each function that loses its lines and each relation opened again to either role, one by one.
DO $$ DECLARE r record; v_now text; BEGIN
  FOR r IN SELECT x.f, x.d FROM t_texts x WHERE x.f NOT LIKE 'get_vehicle_summary%' LOOP
    v_now := pg_get_functiondef(r.f::regprocedure); EXECUTE r.d;
    PERFORM t_assert(t_left() = '1 of 17', 'the daily count without the lines of ' || r.f || ': ' || t_left()); EXECUTE v_now;
  END LOOP;
  FOR r IN SELECT w.t, a FROM t_working w, unnest(ARRAY['anon', 'authenticated']) a LOOP
    EXECUTE format('GRANT SELECT ON public.%I TO %I', r.t, r.a);
    PERFORM t_assert(t_left() = '1 of 17', 'the daily count with ' || r.t || ' open to ' || r.a || ': ' || t_left()); EXECUTE format('REVOKE SELECT ON public.%I FROM %I', r.t, r.a);
  END LOOP;
  PERFORM t_assert(t_left() = '0 of 17', 'and nothing once all of it is back: ' || t_left());
END $$;

-- The file again: nothing doubles, every function keeps its patch once. Then the undo, twice: the live texts, rules and grants are back and the watch has forgotten the lines.
CREATE TABLE public.t_once AS SELECT p.oid::regprocedure::text AS f, pg_get_functiondef(p.oid) AS d FROM pg_proc p WHERE p.proname = 'retire_purchase_copies' OR p.oid IN (SELECT x.f::regprocedure FROM public.t_texts x);
\ir ../migrations/20261231134700_what_was_paid_stays_with_the_car.sql
SELECT public.t_assert(count(*) = 14 AND bool_and(pg_get_functiondef(o.f::regprocedure) = o.d), 'a second run of the file changes no text') FROM public.t_once o;
SELECT public.t_assert((SELECT count(*) FROM public.private_row_probes) = 5 AND (SELECT count(*) FROM public.private_row_policy_copies) = 1 AND (SELECT count(*) FROM public.done_checks) = 1, 'nor doubles a line');
INSERT INTO public.done_check_runs (key, run_day, left_n, of_n) VALUES ('paid-facts-patches-in-place', current_date, 0, 17);
\ir ../rollbacks/20261231134700_what_was_paid_stays_with_the_car_down.sql
\ir ../rollbacks/20261231134700_what_was_paid_stays_with_the_car_down.sql
SELECT public.t_assert(count(*) = 13 AND bool_and(pg_get_functiondef(p.oid) = t.d AND coalesce(obj_description(p.oid), '') = t.said), 'the undo puts the live texts and comments back') FROM public.t_texts t JOIN pg_proc p ON p.oid = t.f::regprocedure;
SELECT public.t_assert(NOT EXISTS (SELECT tablename, policyname, permissive, cmd, roles::text, qual FROM pg_policies WHERE schemaname = 'public' EXCEPT SELECT * FROM public.t_rules) AND (SELECT count(*) FROM public.t_rules) = (SELECT count(*) FROM pg_policies WHERE schemaname = 'public'), 'and the live rules');
SELECT public.t_assert(public.t_may('visitor', format('SELECT x.%I::numeric::int FROM public.%I x WHERE x.vehicle_id = %L', w.col, w.t, c(1))) = '20000', 'and ' || w.t) FROM public.t_working w;
SELECT public.t_assert(public.t_may('visitor', format('SELECT s.total_investment FROM public.get_vehicle_summary(%L) s', c(1))) = '700', 'and the summary');
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.private_row_probes) AND NOT EXISTS (SELECT 1 FROM public.private_row_policy_copies) AND NOT EXISTS (SELECT 1 FROM public.done_checks) AND NOT EXISTS (SELECT 1 FROM public.done_check_runs)
   AND to_regprocedure('public.retire_purchase_copies(uuid[],jsonb,text,text,boolean)') IS NULL, 'the watch, the count and the writer are gone');
SELECT public.t_assert(count(*) = 29, 'what was kept stays kept') FROM public.superseded_rows;
\ir ../migrations/20261231134700_what_was_paid_stays_with_the_car.sql
SELECT public.t_assert(public.t_page('visitor', c(1)) = 'no valuation' AND public.t_page('owner', c(1)) = '20000', 'and it can be applied again');
\echo PASS paid facts
