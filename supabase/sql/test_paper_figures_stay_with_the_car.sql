-- Isolated PostgreSQL 17 regression: synthetic rows and placeholder links only, never production data.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in a disposable database.
-- Contract for 20261231064500_paper_figures_stay_with_the_car.sql, its undo and its writer retire_paper_figures. It proves:
--   what a paper says of the car stays open and what else it says is read by the car's people only, in the table and in get_field_provenance alike;
--   the label on the paper's source decides, so a kind mapped later closes and a source shown again opens, with no change here;
--   the writer takes a figure off a car, its event, its copies and its import records only when no public page states it, keeps everything whole in superseded_rows,
--   finds in a dry run what a real run finds and leaves nothing of it, answers without an amount, and leaves a car it cannot change as it was while the others go on;
--   the three lines of the watch ring before the writer has run and are quiet after; the reader's copy of the rules is recorded again; the daily count sees a lost patch;
--   nobody but the service role may call the writer, not even between two statements of the file; the undo puts the live texts back; both run twice.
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
SET statement_timeout = '30s';
\ir helpers/paper_figures_live_20261230.sql
CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', what; END IF; END $$;
SELECT public.t_assert(recorded_hash = 'cb541d88eb6a6fd704a6a361fd88f688', 'fixture: the read rules of field_evidence are the live ones, by their hash') FROM public.private_row_policy_copies;
CREATE TABLE public.t_texts AS SELECT pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure) AS reader;

-- Cars c1 to c21, the owner of c8 and c10, a stranger, an administrator. "Paper" is a dealer's file read into deal_jacket_ocr; 'Pat Example' and all amounts are made up.
CREATE FUNCTION public.c(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('c0000000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid $$;
CREATE FUNCTION public.t_be(p_who text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  PERFORM set_config('request.jwt.claims', CASE p_who WHEN 'visitor' THEN '{"role":"anon"}' WHEN 'service' THEN '{"role":"service_role"}'
    ELSE jsonb_build_object('role', 'authenticated', 'sub', CASE p_who WHEN 'owner' THEN '0a000000-0000-0000-0000-000000000001' WHEN 'stranger' THEN '0b000000-0000-0000-0000-000000000001'
      WHEN 'admin' THEN 'ad000000-0000-0000-0000-000000000001' END)::text END, true);
  PERFORM set_config('role', CASE p_who WHEN 'visitor' THEN 'anon' WHEN 'service' THEN 'service_role' ELSE 'authenticated' END, true);
END $$;
INSERT INTO public.observation_sources (slug, user_row_visibility) VALUES ('deal-jacket-ocr', 'hidden'), ('email_receipt', 'hidden'), ('title-document', 'hidden'), ('bat', NULL), ('owner-shown', 'shown'), ('window-sticker', NULL);
INSERT INTO public.field_evidence_source_type_map (raw_source_type, observation_source_slug, method, artifact_kind, basis) VALUES
  ('deal_jacket_ocr_listing', 'deal-jacket-ocr', 'ocr', 'paper', 'test'), ('email_receipt', 'email_receipt', 'ocr', 'paper', 'test'), ('bat_listing', 'bat', 'page', 'listing', 'test'),
  ('sticker_photo', 'window-sticker', 'ocr', 'paper', 'test'), ('title_document_listing', 'window-sticker', 'ocr', 'paper', 'test'), ('user-submission_listing', NULL, 'unknown', 'unknown', 'test'),
  ('email_receipt_listing', NULL, 'unknown', 'unknown', 'test');
-- The live rows with a price and no sold status are older than the guard that refuses such a price today; here they come in as a cited correction.
BEGIN;
DO $$ BEGIN PERFORM public.register_sale_correction_context(public.c(n), 'fixture', 'fixture') FROM generate_series(1, 21) n; END $$;
INSERT INTO public.vehicles (id, is_public, user_id, year, make, model, source, sale_status, price, sale_price, sale_price_usd, asking_price, origin_metadata) VALUES
  (c(1), true, NULL, 1971, 'Ford', 'Bronco', 'deal_jacket_ocr', 'available', 12500, 12500, NULL, NULL, '{"import": {"batch": 7}, "deal_jacket_forensics": {"image_id": "i-1", "analyzed_at": "2026-03-01", "sale_price": 12500, "buyer": "Pat Example", "trade_in": {"allowance": 900}, "extracted_at": {"nested": 1}}}'),
  (c(2), true, NULL, 1972, 'Ford', 'Bronco', 'bat', 'sold', 22000, 22000, NULL, NULL, '{}'),
  (c(3), true, NULL, 1973, 'Ford', 'Bronco', 'deal_jacket_ocr', 'available', 9000, 9000, NULL, NULL, NULL),
  (c(4), true, NULL, 1974, 'Ford', 'Bronco', 'deal_jacket_ocr', 'available', NULL, NULL, NULL, NULL,
    '{"deal_jacket_ocr": {"cost_sheet": {"extracted_at": "2026-03-02", "sale_price": "$7,100", "stock_number": "A7"}, "title": {"extracted_at": "2026-03-03", "deal_document_id": "d-4", "ocr_date": "2026-03-01"}, "note": "Pat Example"}, "deal_jacket_data": {"source": "x", "ocr_date": "2026-03-04", "purchase_cost": 5000, "sale_price": 0, "gross_profit": 2100}, "deal_jacket_decomposed": {"decomposed_at": "2026-03-05", "total_recon": 640}, "colour_note": "blue"}'),
  (c(5), true, NULL, 1975, 'Ford', 'Bronco', 'deal_jacket_ocr', 'available', NULL, NULL, NULL, NULL, '{"deal_jacket_forensics": {"image_id": "i-5", "analyzed_at": "2026-03-01"}}'),
  (c(6), true, NULL, 1976, 'Ford', 'Bronco', 'deal_jacket_ocr', 'available', 6400, NULL, NULL, 6900, '[]'),
  (c(7), true, NULL, 1977, 'Ford', 'Bronco', 'deal_jacket_ocr', 'available', 7700, 7000, 7000, NULL, '{}'),
  (c(8), true, '0a000000-0000-0000-0000-000000000001', 1978, 'Ford', 'Bronco', 'user', 'available', NULL, NULL, NULL, NULL, '{}'),
  (c(9), true, NULL, 1979, 'Ford', 'Bronco', 'bat', 'sold', 31000, 31000, NULL, NULL, '{}'),
  (c(10), false, '0a000000-0000-0000-0000-000000000001', 1980, 'Ford', 'Bronco', 'user', 'available', NULL, NULL, NULL, NULL, '{}'),
  (c(11), true, NULL, 1981, 'Ford', 'Bronco', 'deal_jacket_ocr', 'available', 8100, 8100, NULL, NULL, '"a word"'),
  (c(12), true, NULL, 1982, 'Ford', 'Bronco', 'deal_jacket_ocr', 'available', 5500, 5500, NULL, NULL, '{"deal_jacket_forensics": {"analyzed_at": "2026-03-06", "stock_number": "B2"}}');
-- c13 a price in another currency; c14 a price only a paper states beside a sale price a page states; c15 the same figure as an asking price; c16 an import record and a price its page states; c17 an event something
-- else holds on to; c18 a figure with cents and a word; c19 a copy filed as evidence of another kind; c20 amounts that are no price of the car; c21 records with more under a pointer's name.
INSERT INTO public.vehicles (id, year, make, model, source, sale_status, price, sale_price, sale_price_currency, sale_date, asking_price, high_bid, purchase_price, origin_metadata)
SELECT c(x.n), 1970 + x.n, 'Ford', 'Bronco', 'deal_jacket_ocr', x.status, x.price, x.sale, x.currency, x.day, x.asking, x.bid, x.paid, x.rec::jsonb FROM (VALUES
  (13, 'sold', NULL, 9100, 'CAD', date '2026-01-05', NULL, NULL, 8765.43, '{}'), (14, 'sold', 5000, 23000, NULL, NULL, NULL, NULL, NULL, '{}'), (15, 'available', NULL, 12600, NULL, NULL, 12600, NULL, NULL, '{}'),
  (16, 'available', NULL, NULL, NULL, NULL, NULL, 30000, NULL, '{"deal_jacket_data": {"buyer_name": "Pat Example", "extracted_at": "2026-03-07"}}'), (17, 'available', 7150, 7150, NULL, NULL, NULL, NULL, NULL, '{}'),
  (18, 'available', 7300, 7301, NULL, NULL, NULL, NULL, NULL, '{}'), (19, 'available', NULL, 4150, NULL, NULL, NULL, NULL, NULL, '{"deal_jacket_data": {"sale_price": 4150}}'),
  (20, 'available', 4500, 5500, NULL, NULL, NULL, NULL, NULL, '{}'),
  (21, 'available', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"deal_jacket_ocr": {"title": {"deal_document_id": ["d-9", "Pat Example"], "extracted_at": "2026-03-08"}, "image_id": {"buyer": "Pat Example"}}, "deal_jacket_data": {"image_id": ["Pat Example"], "ocr_date": "2026-03-09"}}'))
  x (n, status, price, sale, currency, day, asking, bid, paid, rec);
COMMIT;
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, source_url, final_price, hammer_price, metadata) VALUES
  ('e0000000-0000-0000-0000-000000000001', c(1), 'deal_jacket_ocr', NULL, 12500, 12500, '{"k": 1}'), ('e0000000-0000-0000-0000-000000000002', c(2), 'deal_jacket_ocr', NULL, 22000, NULL, '{}'),
  ('e0000000-0000-0000-0000-000000000012', c(2), 'bat', 'https://bringatrailer.com/listing/example', NULL, 22000, '{}'), ('e0000000-0000-0000-0000-000000000003', c(3), 'deal_jacket_ocr', NULL, 8000, NULL, '{}'),
  ('e0000000-0000-0000-0000-000000000004', c(4), 'deal_jacket_ocr', NULL, NULL, NULL, '{}'), ('e0000000-0000-0000-0000-000000000009', c(9), 'bat', NULL, 31000, NULL, '{}'),
  ('e0000000-0000-0000-0000-000000000011', c(11), 'deal_jacket_ocr', 'https://project.supabase.co/storage/v1/object/public/papers/11.jpg', 8100, NULL, '{}'),
  ('e0000000-0000-0000-0000-000000000022', c(12), 'deal_jacket_ocr', 'https://dealer.example.com/inventory/12', 5500, NULL, '{}');
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, source_url, final_price, current_price, high_bid) VALUES
  ('e0000000-0000-0000-0000-000000000031', c(1), 'bat', 'https://bringatrailer.com/listing/example-1', NULL, NULL, 11000),  -- a page that states another amount
  ('e0000000-0000-0000-0000-000000000041', c(14), 'bat', 'https://bringatrailer.com/listing/example-14', 23000, NULL, NULL), ('e0000000-0000-0000-0000-000000000042', c(16), 'bat', 'https://bringatrailer.com/listing/example-16', NULL, NULL, 30000),
  ('e0000000-0000-0000-0000-000000000043', c(17), 'deal_jacket_ocr', NULL, 7150, NULL, NULL), ('e0000000-0000-0000-0000-000000000044', c(5), 'Deal-Jacket-OCR', NULL, NULL, 3300, NULL);  -- the platform spelled another way, its amount in another column
INSERT INTO public.reported_spend_statements (since_event_id) VALUES ('e0000000-0000-0000-0000-000000000043');
-- The price history: what a trigger copied as a paper's price was set (the first three), a purchase, a price a page states too, others' prices, two figures that are no price (a repair, a profit),
-- a nothing, the same amount on a car whose paper says nothing of it; then the paper's amount as somebody asked it, as a dealer typed it and as the factory's price, and two more copies.
INSERT INTO public.vehicle_price_history (id, vehicle_id, price_type, value, source) VALUES
  ('a0000000-0000-0000-0000-000000000001', c(1), 'sale', 12500, 'db_trigger'), ('a0000000-0000-0000-0000-000000000004', c(4), 'sale', 7100, 'db_trigger'), ('a0000000-0000-0000-0000-000000000005', c(4), 'current', 5000, 'expert_agent'),
  ('a0000000-0000-0000-0000-000000000006', c(4), 'purchase', 5000, 'db_trigger'), ('a0000000-0000-0000-0000-000000000002', c(2), 'sale', 22000, 'db_trigger'), ('a0000000-0000-0000-0000-000000000003', c(3), 'sale', 9000, 'db_trigger'),
  ('a0000000-0000-0000-0000-000000000009', c(9), 'sale', 31000, 'db_trigger'), ('a0000000-0000-0000-0000-000000000007', c(4), 'asking', 640, 'db_trigger'), ('a0000000-0000-0000-0000-000000000008', c(8), 'sale', 4321, 'db_trigger'),
  ('a0000000-0000-0000-0000-000000000010', c(9), 'sale', 12500, 'db_trigger'), ('a0000000-0000-0000-0000-000000000011', c(4), 'current', 0, 'db_trigger'), ('a0000000-0000-0000-0000-000000000012', c(4), 'sale', 2100, 'db_trigger'),
  ('a0000000-0000-0000-0000-000000000013', c(1), 'asking', 12500, 'user'), ('a0000000-0000-0000-0000-000000000014', c(1), 'sale', 12500, 'dealer_input'), ('a0000000-0000-0000-0000-000000000015', c(1), 'msrp', 12500, 'factory'),
  ('a0000000-0000-0000-0000-000000000016', c(18), 'current', 7301, 'db_trigger'), ('a0000000-0000-0000-0000-000000000017', c(17), 'sale', 7150, 'db_trigger');
-- What a car is said to be worth now: a paper's cost, a price a page states too, a number that is no price, another car's cost, a figure with its cents, an amount only a rejected reading states, and one
-- no paper knows.
-- c7 holds the paper's figure in two more columns, c16 shows a price an older rule gave it, and c1 and c11 still count as sold by one, as the live cars with such a price do. The triggers are switched past, so the lines above stay the only ones.
SET session_replication_role = replica;
UPDATE public.vehicles v SET current_value = x.worth FROM (VALUES (2, 22000), (4, 5000), (5, 3300), (7, 7700), (9, 12500), (18, 7300.60), (20, 5000), (21, 1111)) x (n, worth) WHERE v.id = c(x.n);
UPDATE public.vehicles SET notes = 'sold at $7,000 cash', purchase_price = 7000, listing_url = 'https://example.com/97000' WHERE id = c(7);
UPDATE public.vehicles SET canonical_sold_price = 30000 WHERE id = c(16);
UPDATE public.vehicles SET canonical_outcome = 'sold' WHERE id IN (c(1), c(11));
RESET session_replication_role;
INSERT INTO public.vehicle_images (id, vehicle_id, image_url) VALUES ('f0000000-0000-0000-0000-000000000001', c(1), 'https://example.invalid/paper.jpg');
INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type, source_confidence, status, raw_extraction_data) VALUES
  (c(1), 'sale_price', '$12,500', 'deal_jacket_ocr_listing', 90, 'accepted', '{"photo_id": "f0000000-0000-0000-0000-000000000001"}'), (c(1), 'make', 'Ford', 'deal_jacket_ocr_listing', 90, 'accepted', NULL),
  (c(1), 'vin', 'U15EXAMPLE0000001', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(1), 'color', 'blue', 'deal_jacket_ocr_listing', 90, 'accepted', NULL),
  (c(1), 'buyer', 'Pat Example', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(1), 'sale_price', '13000', 'bat_listing', 50, 'pending', NULL),
  (c(2), 'sale_price', '22000', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(3), 'sale_price', '8000.00', 'deal_jacket_ocr_listing', 90, 'accepted', NULL),
  (c(6), 'sale_price', ' $ 6,400 ', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(7), 'sale_price', '7000', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(7), 'mileage', '7700', 'deal_jacket_ocr_listing', 90, 'accepted', NULL),
  (c(8), 'sale_price', '4321', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(8), 'spend:parts', '99.50', 'email_receipt', 90, 'accepted', NULL), (c(8), 'options', 'sticker words', 'sticker_photo', 90, 'accepted', NULL),
  (c(9), 'sale_price', '31000', 'bat_listing', 90, 'accepted', NULL), (c(10), 'sale_price', '1234', 'deal_jacket_ocr_listing', 90, 'accepted', NULL),
  (c(5), 'purchase_price', '3300', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(12), 'sale_price', '5500', 'deal_jacket_ocr_listing', 90, 'accepted', NULL),
  -- two kinds that carry a hidden source's own name, one not in the map and one there without a source; and one with such a name that the map gives to another source
  (c(8), 'owner_name', 'Pat Example', 'title_document', 90, 'accepted', NULL), (c(8), 'payer_name', 'Pat Example', 'email_receipt_listing', 90, 'accepted', NULL), (c(8), 'plate_note', 'seen', 'title_document_listing', 90, 'accepted', NULL),
  (c(13), 'sale_price', '9100', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(14), 'sale_price', '23000', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(14), 'Purchase_Price ', '5000', 'deal_jacket_ocr_listing', 90, NULL, NULL),
  (c(15), 'sale_price', '12600', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(16), 'sale_price', '30000', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(9), 'asking_price', '4150', 'bat_listing', 90, 'accepted', NULL), (c(18), 'sale_price', 'USD 7,300.60', 'deal_jacket_ocr_listing', 90, 'accepted', NULL),
  (c(19), 'sale_price', '$4,150', 'user-submission_listing', 50, 'accepted', NULL), (c(19), 'mileage', '4150', 'user-submission_listing', 50, 'accepted', NULL), (c(19), 'asking_price', '4200', 'user-submission_listing', 50, 'accepted', NULL),
  (c(20), 'spend:parts', '4500.00', 'email_receipt', 90, 'accepted', NULL), (c(20), 'stock_number', '5500', 'deal_jacket_ocr_listing', 90, 'accepted', NULL), (c(20), 'trade_in_allowance', '5000', 'deal_jacket_ocr_listing', 90, 'accepted', NULL),
  (c(20), 'sale_price', '5500', 'deal_jacket_ocr_listing', 90, 'rejected_wrong_car', NULL), (c(20), 'purchase_price', '5000', 'deal_jacket_ocr_listing', 90, 'superseded', NULL);

-- What a person reads: the fields of a car's evidence in the table, and the values get_field_provenance answers with.
CREATE FUNCTION public.t_fields(p_who text, p_car uuid) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  PERFORM t_be(p_who); SELECT string_agg(f.field_name || '=' || f.proposed_value, ', ' ORDER BY f.field_name, f.proposed_value COLLATE "C") INTO v FROM field_evidence f WHERE f.vehicle_id = p_car;
  PERFORM set_config('role', 'none', true); RETURN coalesce(v, 'nothing'); END $$;
CREATE FUNCTION public.t_reader(p_who text, p_car uuid, p_field text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v jsonb; t text; BEGIN
  PERFORM t_be(p_who); v := get_field_provenance(p_car, p_field); PERFORM set_config('role', 'none', true);
  SELECT string_agg(e ->> 'value', ', ' ORDER BY e ->> 'value' COLLATE "C") INTO t FROM jsonb_array_elements(v -> 'evidence') e;
  RETURN coalesce(t, 'nothing') || CASE WHEN v ->> 'source_image_url' IS NULL THEN '' ELSE ' + photo' END; END $$;
-- One line of the watch as assay_private_row_exposure asks it: the sample its filter picks, and how many of those a visitor and a signed-in stranger read a value from.
CREATE FUNCTION public.t_line(p_rank int) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r private_row_probes; v_ids text[]; v_seen int := 0; n int; who text; BEGIN
  SELECT * INTO STRICT r FROM private_row_probes WHERE rank = p_rank;
  EXECUTE format('SELECT array_agg(k) FROM (SELECT x.%I::text AS k FROM public.%I x WHERE x.%I IS NOT NULL AND (%s) LIMIT %s) s', r.row_key, r.relation, r.subject_column, r.sample_filter, r.sample_size) INTO v_ids;
  FOREACH who IN ARRAY ARRAY['visitor', 'stranger'] LOOP
    PERFORM t_be(who); EXECUTE format('SELECT count(*) FROM public.%I x WHERE x.%I::text = ANY ($1) AND x.%I IS NOT NULL', r.relation, r.row_key, r.subject_column) INTO n USING coalesce(v_ids, '{}');
    PERFORM set_config('role', 'none', true); v_seen := v_seen + n;
  END LOOP;
  RETURN coalesce(cardinality(v_ids), 0) || ' looked at, ' || v_seen || ' read'; END $$;

SELECT public.t_assert(public.t_fields('visitor', c(1)) = 'buyer=Pat Example, color=blue, make=Ford, sale_price=$12,500, sale_price=13000, vin=U15EXAMPLE0000001', 'before: a visitor reads what the paper says: ' || public.t_fields('visitor', c(1)));
SELECT public.t_assert(public.t_reader('visitor', c(1), 'sale_price') = '$12,500, 13000 + photo', 'before: and through the reader: ' || public.t_reader('visitor', c(1), 'sale_price'));
SELECT public.t_assert((canonical_sold_price, price, sale_price) = (12500, 12500, 12500), 'before: the car carries it three times') FROM public.vehicles WHERE id = c(1);
SELECT public.t_assert((sale_price_usd, sale_price_fx_rate, sale_price_fx_source) = (18200, 2, 'test rate'), 'before: a price in another currency has its dollars and its rate') FROM public.vehicles WHERE id = c(13);
CREATE TABLE public.t_before AS SELECT v.id, to_jsonb(v) AS row FROM public.vehicles v;

-- It says no before its first change: without the label, without a hidden source behind the paper's kind, or when the reader's text has moved. A sequence keeps its
-- count when a try is rolled back, so it tells a refusal before the first change from one halfway.
CREATE SEQUENCE public.t_ddl;
CREATE FUNCTION public.t_count_ddl() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM nextval('public.t_ddl'); END $$;
CREATE EVENT TRIGGER t_changes ON ddl_command_start WHEN TAG IN ('CREATE FUNCTION', 'DROP FUNCTION', 'CREATE POLICY', 'DROP POLICY') EXECUTE FUNCTION public.t_count_ddl();
CREATE FUNCTION public.t_refused(p_what text) RETURNS void LANGUAGE sql AS $$
  SELECT public.t_assert(NOT (SELECT is_called FROM t_ddl) AND NOT EXISTS (SELECT 1 FROM private_row_probes) AND (SELECT count(*) FROM pg_policies WHERE tablename = 'field_evidence') = 3, 'refused before its first change: ' || p_what) $$;
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set VERBOSITY terse
\set ON_ERROR_STOP off
BEGIN;
ALTER TABLE public.observation_sources RENAME COLUMN user_row_visibility TO label;
\ir ../migrations/20261231064500_paper_figures_stay_with_the_car.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_refused('no label on the sources');
\set ON_ERROR_STOP off
BEGIN;
UPDATE public.observation_sources SET user_row_visibility = 'shown' WHERE slug = 'deal-jacket-ocr';
\ir ../migrations/20261231064500_paper_figures_stay_with_the_car.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_refused('the paper''s source is not hidden');
BEGIN;
DO $$ BEGIN EXECUTE replace((SELECT reader FROM public.t_texts), 'not viewer_text.label_holds_contact(fe.field_name, fe.proposed_value)', 'not viewer_text.label_holds_contact(fe.field_name,fe.proposed_value)'); PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231064500_paper_figures_stay_with_the_car.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_refused('the reader''s line has moved');
\set VERBOSITY default
DROP EVENT TRIGGER t_changes;

-- The reader is patched after the rule stands, never before: no moment in which it hides a row the table still shows a visitor. And whenever a statement of the file has
-- taken effect (the last step of its transaction), nobody but the service role may call the writer. Both go on twice.
CREATE TABLE public.t_steps (n serial, tx bigint, tag text, in_table text, in_reader text, writer_open boolean);
CREATE FUNCTION public.t_step() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN
  INSERT INTO t_steps (tx, tag, in_table, in_reader, writer_open) VALUES (txid_current(), tg_tag, t_fields('visitor', c(1)), t_reader('visitor', c(1), 'sale_price'),
    coalesce(has_function_privilege('anon', to_regprocedure('public.retire_paper_figures(uuid[],jsonb,text,text,boolean)'), 'EXECUTE'), false)); END $$;
CREATE EVENT TRIGGER t_every_step ON ddl_command_end WHEN TAG IN ('CREATE FUNCTION', 'CREATE POLICY', 'GRANT', 'REVOKE') EXECUTE FUNCTION public.t_step();
\ir ../migrations/20261231064500_paper_figures_stay_with_the_car.sql
DROP EVENT TRIGGER t_every_step;
SELECT public.t_assert(count(*) > 5 AND bool_and(s.in_table IS NOT NULL AND s.in_reader IS NOT NULL) AND count(*) FILTER (WHERE s.in_table LIKE '%$12,500%' AND s.in_reader NOT LIKE '%$12,500%') = 0,
  'every step answers: ' || string_agg(s.tag || ' ' || s.in_reader, ' | ' ORDER BY s.n)) FROM public.t_steps s;
SELECT public.t_assert(count(*) > 5 AND NOT bool_or(l.writer_open), 'no statement leaves the writer open to everybody') FROM (SELECT DISTINCT ON (s.tx) s.writer_open FROM public.t_steps s ORDER BY s.tx, s.n DESC) l;
CREATE TABLE public.t_once AS SELECT pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure) AS reader, (SELECT note FROM public.private_row_policy_copies) AS note, (SELECT recorded_hash FROM public.private_row_policy_copies) AS hash;
UPDATE public.private_row_probes SET active = false, sample_filter = 'false', note = 'changed by somebody', sample_size = 1, audiences = '{anon}', owner_lane = 'nobody', rank = rank + 100;
UPDATE public.done_checks SET count_sql = 'SELECT 0 AS left_n, 0 AS of_n', stall_days = 9, expectation = 'changed by somebody';
GRANT EXECUTE ON FUNCTION public.retire_paper_figures(uuid[], jsonb, text, text, boolean), viewer_text.amount_said(text) TO PUBLIC;
\ir ../migrations/20261231064500_paper_figures_stay_with_the_car.sql
SELECT public.t_assert(count(*) = 3 AND bool_and(p.active AND p.sample_filter LIKE 'x.%' AND p.sample_size = 10 AND cardinality(p.audiences) = 2 AND p.owner_lane = 'dealer-papers' AND p.note <> 'changed by somebody') AND sum(p.rank) = 74 + 75 + 76, 'a second run puts the watch lines back')
  FROM public.private_row_probes p;
SELECT public.t_assert(count(*) = 1 AND bool_and(k.key = 'paper-figures-patch-in-place' AND k.stall_days = 0 AND k.said_done_in = 'supabase/migrations/20261231064500_paper_figures_stay_with_the_car.sql' AND k.expectation <> 'changed by somebody'), 'and the daily count') FROM public.done_checks k;
SELECT public.t_assert((SELECT reader FROM public.t_once) = pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure) AND (SELECT note FROM public.t_once) = (SELECT note FROM public.private_row_policy_copies)
  AND (SELECT count(*) FROM public.private_row_probes) = 3 AND (SELECT count(*) FROM pg_policies WHERE tablename = 'field_evidence') = 4, 'a second run changes nothing');
-- The daily count: nothing left while the reader has its line, one as soon as somebody's older text takes it away, or the reader is gone.
CREATE FUNCTION public.t_left() RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN EXECUTE 'SELECT x.left_n || '' of '' || x.of_n FROM (' || (SELECT count_sql FROM done_checks) || ') x' INTO v; RETURN v; END $$;
SELECT public.t_assert(public.t_left() = '0 of 1', 'the daily count is quiet: ' || public.t_left());
BEGIN;
DO $$ BEGIN EXECUTE (SELECT reader FROM public.t_texts); END $$;
SELECT public.t_assert(public.t_left() = '1 of 1', 'and sees a lost patch: ' || public.t_left());
DROP FUNCTION public.get_field_provenance(uuid, text);
SELECT public.t_assert(public.t_left() = '1 of 1', 'and a reader that is gone: ' || public.t_left());
ROLLBACK;

-- Who reads what is left in the table and in the reader.
CREATE FUNCTION public.t_reads(p_who text, p_car uuid, p_expect text) RETURNS void LANGUAGE sql AS $$
  SELECT public.t_assert(public.t_fields(p_who, p_car) = p_expect, p_who || ' on ' || right(p_car::text, 2) || ' reads: ' || public.t_fields(p_who, p_car)) $$;
SELECT public.t_reads(w, c(1), 'color=blue, make=Ford, sale_price=13000, vin=U15EXAMPLE0000001') FROM unnest(ARRAY['visitor', 'stranger', 'owner']) w;
SELECT public.t_reads(w, c(1), 'buyer=Pat Example, color=blue, make=Ford, sale_price=$12,500, sale_price=13000, vin=U15EXAMPLE0000001') FROM unnest(ARRAY['admin', 'service']) w;
SELECT public.t_reads('visitor', c(8), 'options=sticker words, plate_note=seen'), public.t_reads('stranger', c(8), 'options=sticker words, plate_note=seen'),
  public.t_reads('owner', c(8), 'options=sticker words, owner_name=Pat Example, payer_name=Pat Example, plate_note=seen, sale_price=4321, spend:parts=99.50'),
  public.t_reads('owner', c(10), 'sale_price=1234'), public.t_reads('stranger', c(10), 'nothing'), public.t_reads('visitor', c(9), 'asking_price=4150, sale_price=31000');
SELECT public.t_assert(public.t_reader(x.who, x.car, x.field) = x.expect, x.who || ' asks the reader for ' || x.field || ' of ' || right(x.car::text, 2) || ': ' || public.t_reader(x.who, x.car, x.field))
  FROM (VALUES ('visitor', c(1), 'sale_price', '13000'), ('stranger', c(1), 'sale_price', '13000'), ('admin', c(1), 'sale_price', '$12,500, 13000 + photo'), ('service', c(1), 'sale_price', '$12,500, 13000 + photo'),
    ('visitor', c(1), 'buyer', 'nothing'), ('visitor', c(1), 'vin', 'U15EXAMPLE0000001'), ('visitor', c(1), 'color', 'blue'), ('visitor', c(8), 'sale_price', 'nothing'), ('owner', c(8), 'sale_price', '4321'),
    ('stranger', c(8), 'sale_price', 'nothing'), ('visitor', c(8), 'options', 'sticker words'), ('visitor', c(8), 'owner_name', 'nothing'), ('owner', c(8), 'owner_name', 'Pat Example'), ('visitor', c(8), 'plate_note', 'seen'),
    ('visitor', c(9), 'sale_price', '31000')) x (who, car, field, expect);
-- The label decides: a source shown again opens its papers, one labelled later closes them, in both places, and nothing here is changed for it.
BEGIN;
UPDATE public.observation_sources SET user_row_visibility = CASE slug WHEN 'deal-jacket-ocr' THEN 'shown' WHEN 'window-sticker' THEN 'hidden' ELSE user_row_visibility END;
SELECT public.t_reads('visitor', c(8), 'sale_price=4321'), public.t_reads('owner', c(8), 'options=sticker words, owner_name=Pat Example, payer_name=Pat Example, plate_note=seen, sale_price=4321, spend:parts=99.50');
SELECT public.t_assert(public.t_reader('visitor', c(8), 'sale_price') = '4321' AND public.t_reader('visitor', c(8), 'options') = 'nothing' AND public.t_reader('owner', c(8), 'options') = 'sticker words', 'the reader follows the label too');
ROLLBACK;
-- With no source labelled hidden nothing is closed here; the table's older rule for the owner's books stays.
BEGIN;
UPDATE public.observation_sources SET user_row_visibility = NULL;
SELECT public.t_reads('visitor', c(8), 'options=sticker words, owner_name=Pat Example, payer_name=Pat Example, plate_note=seen, sale_price=4321'), public.t_reads('visitor', c(1), 'buyer=Pat Example, color=blue, make=Ford, sale_price=$12,500, sale_price=13000, vin=U15EXAMPLE0000001');
SELECT public.t_assert(public.t_reader('visitor', c(8), 'sale_price') = '4321' AND public.t_reader('visitor', c(8), 'options') = 'sticker words' AND public.t_reader('visitor', c(8), 'spend:parts') = 'nothing', 'nor in the reader');
ROLLBACK;
-- Every field that says what the car is, and no other. And what a text states as an amount.
SELECT public.t_assert(bool_and(viewer_text.describes_the_car(f)), 'these say what the car is: ' || coalesce(string_agg(f, ', ') FILTER (WHERE NOT viewer_text.describes_the_car(f)), ''))
  FROM unnest(ARRAY['year', 'make', 'model', 'trim', 'series', 'vin', 'VIN ', 'body_style', 'color', 'interior_color', 'paint_code', 'engine_size', 'engine_type', 'displacement', 'horsepower', 'transmission', 'drivetrain', 'mileage', 'Odometer']) f;
SELECT public.t_assert(NOT bool_or(viewer_text.describes_the_car(f)), 'these do not') FROM unnest(ARRAY['sale_price', 'purchase_price', 'price', 'buyer', 'buyer_name', 'seller_name', 'stock_number', 'sold_date', 'profit', 'spend:parts', '', NULL]) f;
SELECT public.t_assert(viewer_text.amount_said(x.said) IS NOT DISTINCT FROM x.amount, coalesce(x.said, 'nothing') || ' states ' || coalesce(viewer_text.amount_said(x.said)::text, 'no amount'))
  FROM (VALUES ('$12,500', 12500), (' $ 6,400 ', 6400), ('USD 12,500.50', 12500.50), ('8000.00', 8000), ('12 500', 12500), ('12,500 usd', 12500), ('USD12500', 12500), ('12500USD', 12500), ('US$ 12,500', 12500), ('€12,500', 12500), ('£ 9,000', 9000), ('12500', 12500), ('-40', -40), ('about 12-500', NULL), ('12.5k', NULL), ('1e3', NULL), ('NaN', NULL),
    ('Infinity', NULL), ('12,500 miles', NULL), ('{"amount": 12500}', NULL), ('[12500, 13000]', NULL), ('1.2.3', NULL), ('n/a', NULL), ('', NULL), (NULL, NULL)) x (said, amount);
SELECT public.t_assert(count(*) = 4 AND bool_and(has_function_privilege('service_role', p.oid, 'EXECUTE')) AND bool_and(has_function_privilege('anon', p.oid, 'EXECUTE') = (p.proname IN ('describes_the_car', 'paper_evidence_kinds')))
    AND bool_and(has_function_privilege('authenticated', p.oid, 'EXECUTE') = (p.proname IN ('describes_the_car', 'paper_evidence_kinds'))) AND NOT bool_or(p.proacl::text ~ '[{,]=X')
    AND bool_and(p.prosecdef AND p.proconfig IS NOT DISTINCT FROM '{"search_path=public, pg_temp"}') FILTER (WHERE p.proname IN ('paper_evidence_kinds', 'retire_paper_figures')), 'who may call what, and as whom it runs')
  FROM pg_proc p WHERE p.proname IN ('describes_the_car', 'paper_evidence_kinds', 'amount_said', 'retire_paper_figures');

-- The reader's copy of the rules is recorded again; a copy somebody else left behind is not touched and goes on ringing.
SELECT public.t_assert(c.recorded_hash = h.policy_hash AND c.recorded_hash <> 'cb541d88eb6a6fd704a6a361fd88f688' AND c.note LIKE 'restates % | 20261231064500 adds field_evidence_paper_read', 'the copy is recorded again: ' || c.note)
  FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h;

-- The watch's three lines. The evidence is closed by the rule already; the event and the price on the car wait for the writer.
SELECT public.t_assert(public.t_line(74) ~ '^[1-9][0-9]* looked at, 0 read$', 'line 74 is quiet: ' || public.t_line(74));
BEGIN; DROP POLICY field_evidence_paper_read ON public.field_evidence;
SELECT public.t_assert(public.t_line(74) ~ ' [1-9][0-9]* read$', 'line 74 rings without the rule: ' || public.t_line(74));
ROLLBACK;
SELECT public.t_assert(public.t_line(75) ~ ' [1-9][0-9]* read$' AND public.t_line(76) = '5 looked at, 10 read', 'lines 75 and 76 ring before the writer has run: ' || public.t_line(75) || '; ' || public.t_line(76));

-- The writer. What it refuses, and a dry run that writes nothing and names no amount.
CREATE FUNCTION public.t_says(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  PERFORM t_be(p_who); EXECUTE p_sql INTO v; PERFORM set_config('role', 'none', true); RETURN v; EXCEPTION WHEN OTHERS THEN PERFORM set_config('role', 'none', true); RETURN 'refused: ' || SQLERRM; END $$;
SELECT public.t_assert(public.t_says(x.who, x.q) LIKE x.expect, x.who || ' ' || x.q || ': ' || public.t_says(x.who, x.q))
  FROM (SELECT y.who, format('SELECT public.retire_paper_figures(%s, %L::jsonb, %L, %L, false)::text', y.ids, y.src, y.why, y.by) AS q, y.expect FROM (VALUES
    ('visitor', 'ARRAY[public.c(1)]', '{"ref": "r"}', 'why', 'test', 'refused: permission denied for function retire_paper_figures'), ('admin', 'ARRAY[public.c(1)]', '{"ref": "r"}', 'why', 'test', 'refused: permission denied%'),
    ('service', 'ARRAY[]::uuid[]', '{"ref": "r"}', 'why', 'test', 'refused: % between 1 and 50 cars a call'), ('service', 'NULL::uuid[]', '{"ref": "r"}', 'why', 'test', 'refused: % between 1 and 50 cars a call'),
    ('service', 'ARRAY(SELECT gen_random_uuid() FROM generate_series(1, 51))', '{"ref": "r"}', 'why', 'test', 'refused: % between 1 and 50 cars a call'), ('service', 'ARRAY[public.c(1)]', '{}', 'why', 'test', 'refused: %a cited source%'),
    ('service', 'ARRAY[public.c(1)]', '{"ref": "r"}', '  ', 'test', 'refused: %a reason and who says so are required'), ('service', 'ARRAY[public.c(1)]', '{"ref": "r"}', 'why', ' ', 'refused: %a reason and who says so are required'),
    ('service', 'ARRAY[public.c(1)]', '{"ref": "r"}', 'why', NULL, 'refused: %a reason and who says so are required')) y (who, ids, src, why, by, expect)) x;
CREATE FUNCTION public.t_state(p_car uuid DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT md5(concat_ws('#', (SELECT string_agg(v::text, '|' ORDER BY v.id) FROM vehicles v WHERE v.id = coalesce(p_car, v.id)), (SELECT string_agg(e::text, '|' ORDER BY e.id) FROM vehicle_events e WHERE e.vehicle_id = coalesce(p_car, e.vehicle_id)),
    (SELECT string_agg(f::text, '|' ORDER BY f.id) FROM field_evidence f WHERE f.vehicle_id = coalesce(p_car, f.vehicle_id)), (SELECT string_agg(h::text, '|' ORDER BY h.id) FROM vehicle_price_history h WHERE h.vehicle_id = coalesce(p_car, h.vehicle_id)),
    (SELECT string_agg(o::text, '|' ORDER BY o.id) FROM projection_outcomes o WHERE p_car IS NULL OR o.vehicle_id = p_car), (SELECT string_agg(m::text, '|' ORDER BY m.subject_id) FROM make_model_terminal_snapshot m WHERE p_car IS NULL),
    (SELECT count(*) FROM superseded_rows s WHERE p_car IS NULL OR s.row_id = p_car OR s.row_data ->> 'vehicle_id' = p_car::text))) $$;
-- Two estimates of c1, one the paper's price again; one of c2, whose price a public page states; one of no car. Five stored model pages: two name c1, one a car that keeps all, one no car, one is empty.
INSERT INTO public.projection_outcomes (id, vehicle_id, projection_type, projected_value) VALUES ('90000000-0000-0000-0000-000000000001', c(1), 'nuke_estimate', 12500), ('90000000-0000-0000-0000-000000000002', c(1), 'nuke_estimate', 13900),
  ('90000000-0000-0000-0000-000000000003', c(2), 'nuke_estimate', 22000), ('90000000-0000-0000-0000-000000000004', NULL, 'nuke_estimate', 12500);
INSERT INTO public.make_model_terminal_snapshot (subject_id, payload) SELECT c(x.n), x.payload FROM (VALUES
  (51, jsonb_build_object('price_points', jsonb_build_object('points', jsonb_build_array(jsonb_build_object('vehicle_id', c(9)), jsonb_build_object('vehicle_id', c(1), 'price', 12500))))),
  (52, jsonb_build_object('price_points', jsonb_build_object('points', jsonb_build_array(jsonb_build_object('vehicle_id', c(9)))), 'about', c(1))), (53, '{"price_points": null}'), (54, NULL),
  (55, jsonb_build_object('price_points', jsonb_build_object('points', jsonb_build_array(jsonb_build_object('vehicle_id', c(1)), jsonb_build_object('vehicle_id', c(6))))))) x (n, payload);
CREATE TABLE public.t_said (what text PRIMARY KEY, said jsonb);
CREATE TABLE public.t_was AS SELECT public.t_state() AS state;
INSERT INTO public.t_said SELECT 'dry', public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY(SELECT public.c(n) FROM generate_series(1, 21) n) || ARRAY[public.c(99), public.c(1), NULL], '{"ref": "rule"}', 'why')::text$q$)::jsonb;
INSERT INTO public.t_said SELECT 'null', public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY(SELECT public.c(n) FROM generate_series(1, 21) n) || ARRAY[public.c(99)], '{"ref": "rule"}', 'why', 'agent', NULL)::text$q$)::jsonb;
SELECT public.t_assert((SELECT state FROM public.t_was) = public.t_state(), 'a dry run, the default, writes nothing');
SELECT public.t_assert(count(DISTINCT said) = 1, 'and so is a run that says neither yes nor no') FROM public.t_said;
SELECT public.t_assert(said ->> 'dry_run' = 'true' AND said -> 'missing' = to_jsonb(ARRAY[public.c(99)]) AND (said ->> 'cars')::int = jsonb_array_length(said -> 'changed')
  AND said::text !~ '12500|22000|8000|6400|7000|8100|5500|7100|5000|3300|9100|8765|18200|23000|1111|12600|30000|7150|7300|7301|4150|4500|640|900|Pat', 'it answers without an amount or a name: ' || said::text) FROM public.t_said WHERE what = 'dry';
SELECT public.t_assert(count(*) > 0 AND bool_and(jsonb_typeof(c -> k) = 'boolean'), 'yes or no for each of the three prices') FROM public.t_said, jsonb_array_elements(said -> 'changed') c, unnest(ARRAY['price', 'sale_price', 'current_value']) k WHERE what = 'dry';
CREATE FUNCTION public.t_brief(p jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(right(c ->> 'vehicle_id', 2) || CASE WHEN (c ->> 'price')::boolean THEN ' price' ELSE '' END || CASE WHEN (c ->> 'sale_price')::boolean THEN ' sale_price' ELSE '' END || CASE WHEN (c ->> 'current_value')::boolean THEN ' worth' ELSE '' END
    || CASE WHEN (c ->> 'events')::int > 0 THEN ' events' || (c ->> 'events') ELSE '' END || CASE WHEN (c ->> 'history')::int > 0 THEN ' history' || (c ->> 'history') ELSE '' END || CASE WHEN (c ->> 'evidence')::int > 0 THEN ' evidence' || (c ->> 'evidence') ELSE '' END || CASE WHEN (c ->> 'estimates')::int > 0 THEN ' estimates' || (c ->> 'estimates') ELSE '' END
    || CASE WHEN c -> 'records' <> '[]' THEN ' ' || (SELECT string_agg(replace(r, 'deal_jacket_', ''), '+') FROM jsonb_array_elements_text(c -> 'records') r) ELSE '' END, ', ' ORDER BY c ->> 'vehicle_id'), 'nothing')
  FROM jsonb_array_elements(p -> 'changed') c $$;
SELECT public.t_assert(public.t_brief(said) = '01 price sale_price events1 history1 estimates1 forensics, 02 events1, 03 events1, 04 worth history2 data+decomposed+ocr, 05 worth events1, 06 price, 07 sale_price, 08 history1, '
  || '11 price sale_price events1, 12 forensics, 13 sale_price, 14 price, 15 sale_price, 16 data, 18 price sale_price worth history1, 19 sale_price evidence1 data, 21 data+ocr', 'what it would do: ' || public.t_brief(said)) FROM public.t_said WHERE what = 'dry';
SELECT public.t_assert(said -> 'refused' = jsonb_build_array(jsonb_build_object('vehicle_id', c(17), 'because', '23503 reported_spend_statements_since_event_id_fkey correct_vehicle_event_link')), 'the car it could not change, and why: ' || (said ->> 'refused')) FROM public.t_said WHERE what = 'dry';
SELECT public.t_assert(said -> 'still_there' = jsonb_build_array(jsonb_build_object('vehicle_id', c(1), 'where', ARRAY['vehicle_price_history']), jsonb_build_object('vehicle_id', c(7), 'where', ARRAY['notes', 'purchase_price']),
    jsonb_build_object('vehicle_id', c(15), 'where', ARRAY['asking_price', 'canonical_sold_price'])) AND said -> 'unread' = '[]' AND said -> 'not_public' = to_jsonb(ARRAY[c(10)]),
  'where such a figure stands that is not its own to take: ' || (said ->> 'still_there')) FROM public.t_said WHERE what = 'dry';

-- A car it cannot change stays whole, the others go on, and the answer says why without the words of the error: they can hold the amount.
BEGIN;
CREATE FUNCTION public.t_back() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
  IF NEW.id = c(7) THEN NEW.sale_price := OLD.sale_price; ELSIF NEW.id = c(5) THEN NEW.current_value := OLD.current_value; ELSIF NEW.id = c(6) THEN NEW.price := OLD.price; ELSIF NEW.id = c(11) THEN NEW.canonical_sold_price := OLD.canonical_sold_price;
  ELSIF NEW.id = c(4) THEN RAISE EXCEPTION 'the price % is wanted', OLD.current_value; END IF; RETURN NEW; END $$;
CREATE TRIGGER zz_back BEFORE UPDATE ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.t_back();
CREATE TABLE public.t_each AS SELECT n, public.t_state(public.c(n)) AS state FROM generate_series(1, 21) n;
INSERT INTO public.t_said SELECT 'back', public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY[public.c(1), public.c(4), public.c(5), public.c(6), public.c(7), public.c(8), public.c(11)], '{"ref": "rule"}', 'why', 'test', false)::text$q$)::jsonb;
SELECT public.t_assert(public.t_brief(said) = '01 price sale_price events1 history1 estimates1 forensics, 08 history1' AND said -> 'refused' = (SELECT jsonb_agg(jsonb_build_object('vehicle_id', c(n), 'because', CASE n WHEN 4 THEN 'P0001 t_back' ELSE 'a trigger put the figure back' END) ORDER BY n)
  FROM unnest(ARRAY[4, 5, 6, 7, 11]) n), 'two go on, five are refused: ' || said::text) FROM public.t_said WHERE what = 'back';
SELECT public.t_assert(string_agg(e.n::text, ' ' ORDER BY e.n) = '1 8', 'only those two changed: ' || string_agg(e.n::text, ' ' ORDER BY e.n)) FROM public.t_each e WHERE e.state <> public.t_state(public.c(e.n));
ROLLBACK;
SELECT public.t_assert((SELECT state FROM public.t_was) = public.t_state(), 'all as before');

SELECT public.t_assert(said -> 'model_pages' = '2', 'the stored model pages that name such a car: ' || (said ->> 'model_pages')) FROM public.t_said WHERE what = 'dry';

CREATE FUNCTION public.t_shown(p jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(right(c ->> 'vehicle_id', 2) || ' ' || (c ->> 'shown') || ' ' || coalesce(c ->> 'outcome', '-'), ', ' ORDER BY c ->> 'vehicle_id') FROM jsonb_array_elements(p -> 'changed') c $$;
SELECT public.t_assert(public.t_shown(said) = '01 cleared unknown, 02 same sold, 03 same unknown, 04 same unknown, 05 same unknown, 06 same for_sale, 07 another amount unknown, 08 same unknown, 11 cleared unknown, '
  || '12 same unknown, 13 cleared sold, 14 same sold, 15 same for_sale, 16 same ended, 18 cleared unknown, 19 cleared unknown, 21 same unknown', 'the price a car is shown with, and its outcome: ' || public.t_shown(said)) FROM public.t_said WHERE what = 'dry';

-- For real: the figures leave the car, whatever a public page or a person states stays, and everything taken off is kept whole.
INSERT INTO public.t_said SELECT 'real', public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY(SELECT public.c(n) FROM generate_series(1, 21) n) || ARRAY[public.c(99)], '{"ref": "rule"}', 'why', 'test', false)::text$q$)::jsonb;
SELECT public.t_assert((SELECT said - 'dry_run' FROM public.t_said WHERE what = 'real') = (SELECT said - 'dry_run' FROM public.t_said WHERE what = 'dry') AND (SELECT said ->> 'dry_run' FROM public.t_said WHERE what = 'real') = 'false', 'the run does what the dry run said');
SELECT public.t_assert(concat_ws('/', coalesce(v.price::text, '-'), coalesce(v.sale_price::text, '-'), coalesce(v.canonical_sold_price::text, '-')) = x.expect, right(v.id::text, 2) || ' price/sale/shown: ' || concat_ws('/', coalesce(v.price::text, '-'), coalesce(v.sale_price::text, '-'), coalesce(v.canonical_sold_price::text, '-')))
  FROM (VALUES (1, '-/-/-'), (2, '22000/22000/22000'), (3, '9000/9000/9000'), (4, '-/-/-'), (6, '-/-/6900'), (7, '7700/-/7700'), (8, '-/-/-'), (9, '31000/31000/31000'), (11, '-/-/-'), (12, '5500/5500/5500'), (13, '-/-/-'), (14, '-/23000/23000'),
    (15, '-/-/12600'), (16, '-/-/30000'), (17, '7150/7150/7150'), (18, '-/-/-'), (19, '-/-/-'), (20, '4500/5500/5500')) x (n, expect) JOIN public.vehicles v ON v.id = public.c(x.n);
SELECT public.t_assert(count(*) = 0, 'the dollars, the currency and the rate go with the price: ' || string_agg(right(v.id::text, 2), ' ')) FROM public.vehicles v
 WHERE v.sale_price IS NULL AND concat(v.sale_price_usd, v.sale_price_currency, v.sale_price_fx_rate, v.sale_price_fx_date, v.sale_price_fx_source, v.sale_price_fx_provider) <> '';
SELECT public.t_assert(string_agg(right(v.id::text, 2) || ' ' || v.current_value, ', ' ORDER BY v.id) = '02 22000.00, 07 7700.00, 09 12500.00, 20 5000.00, 21 1111.00', 'what the others are worth stays: ' || string_agg(right(v.id::text, 2) || ' ' || v.current_value, ', ' ORDER BY v.id)) FROM public.vehicles v WHERE v.current_value IS NOT NULL;
SELECT public.t_assert(v.origin_metadata = x.expect::jsonb, right(v.id::text, 2) || ' keeps of the import: ' || v.origin_metadata)
  FROM (VALUES (1, '{"import": {"batch": 7}, "deal_jacket_forensics": {"image_id": "i-1", "analyzed_at": "2026-03-01"}}'),
    (4, '{"deal_jacket_ocr": {"cost_sheet": {"extracted_at": "2026-03-02"}, "title": {"extracted_at": "2026-03-03", "deal_document_id": "d-4", "ocr_date": "2026-03-01"}}, "deal_jacket_data": {"ocr_date": "2026-03-04"}, "deal_jacket_decomposed": {"decomposed_at": "2026-03-05"}, "colour_note": "blue"}'),
    (5, '{"deal_jacket_forensics": {"image_id": "i-5", "analyzed_at": "2026-03-01"}}'), (6, '[]'), (11, '"a word"'), (12, '{"deal_jacket_forensics": {"analyzed_at": "2026-03-06"}}'), (16, '{"deal_jacket_data": {"extracted_at": "2026-03-07"}}'), (19, '{"deal_jacket_data": {}}'),
    (21, '{"deal_jacket_ocr": {"title": {"extracted_at": "2026-03-08"}}, "deal_jacket_data": {"ocr_date": "2026-03-09"}}')) x (n, expect) JOIN public.vehicles v ON v.id = public.c(x.n);
SELECT public.t_assert(string_agg(right(e.id::text, 2), ' ' ORDER BY e.id) = '04 09 12 22 31 41 42 43', 'the events that stay: one without a price, one of another source, five with a public page, one that is held: ' || string_agg(right(e.id::text, 2), ' ' ORDER BY e.id)) FROM public.vehicle_events e;
SELECT public.t_assert(string_agg(right(h.id::text, 2), ' ' ORDER BY h.id) = '02 03 06 07 09 10 11 12 13 14 15 17', 'the price history that stays, and clearing a price adds no line to it: ' || string_agg(right(h.id::text, 2), ' ' ORDER BY h.id)) FROM public.vehicle_price_history h;
SELECT public.t_reads('visitor', c(19), 'asking_price=4200, mileage=4150'), public.t_reads('visitor', c(9), 'asking_price=4150, sale_price=31000'), public.t_reads('visitor', c(1), 'color=blue, make=Ford, sale_price=13000, vin=U15EXAMPLE0000001');
SELECT public.t_assert(string_agg(right(o.id::text, 1), ' ' ORDER BY o.id) = '2 3 4', 'the estimates that stay: ' || string_agg(right(o.id::text, 1), ' ' ORDER BY o.id)) FROM public.projection_outcomes o;
SELECT public.t_assert(string_agg(right(m.subject_id::text, 2), ' ' ORDER BY m.subject_id) = '52 53 54', 'the stored model pages that stay: ' || string_agg(right(m.subject_id::text, 2), ' ' ORDER BY m.subject_id)) FROM public.make_model_terminal_snapshot m;
-- Everything that left is kept whole, and nothing is kept of a car that lost nothing.
SELECT public.t_assert(string_agg(x.source_table || ' ' || x.n, ', ' ORDER BY x.source_table) = 'field_evidence 1, projection_outcomes 1, vehicle_events 5, vehicle_price_history 5, vehicles 14' AND bool_and(x.said), 'what is kept: ' || string_agg(x.source_table || ' ' || x.n, ', ' ORDER BY x.source_table))
  FROM (SELECT s.source_table, count(*) AS n, bool_and(s.asserted_by = 'test' AND s.source = '{"ref": "rule"}' AND s.reason = 'why') AS said FROM public.superseded_rows s GROUP BY 1) x;
SELECT public.t_assert(bool_and(s.row_data ->> 'id' = s.row_id::text AND s.row_data ? CASE s.source_table WHEN 'field_evidence' THEN 'proposed_value' WHEN 'vehicle_price_history' THEN 'value' WHEN 'projection_outcomes' THEN 'projected_value' ELSE 'metadata' END)
  AND bool_or(s.row_id = 'e0000000-0000-0000-0000-000000000001' AND s.row_data -> 'metadata' = '{"k": 1}') AND bool_or(s.row_data ->> 'proposed_value' = '$4,150'), 'the rows themselves are kept whole') FROM public.superseded_rows s WHERE s.source_table <> 'vehicles';
SELECT public.t_assert(bool_and((SELECT count(*) = 13 AND bool_and(k.key = 'origin_metadata' OR k.value IS NOT DISTINCT FROM b.row -> k.key) FROM jsonb_each(s.row_data) k)), 'the fourteen cars'' own twelve values are kept as they were')
  FROM public.superseded_rows s JOIN public.t_before b ON b.id = s.row_id WHERE s.source_table = 'vehicles';
SELECT public.t_assert(s.row_data -> 'origin_metadata' = (b.row -> 'origin_metadata') - 'import' - 'colour_note', 'the import records are kept whole: ' || (s.row_data ->> 'origin_metadata'))
  FROM public.superseded_rows s JOIN public.t_before b ON b.id = s.row_id WHERE s.source_table = 'vehicles' AND s.row_id IN (public.c(1), public.c(4), public.c(16), public.c(21));
SELECT public.t_assert(count(*) = 0, 'moved besides: ' || string_agg(right(b.id::text, 2) || ' ' || k.key, ', ')) FROM public.t_before b JOIN public.vehicles v USING (id), LATERAL jsonb_each(b.row) k
 WHERE to_jsonb(v) -> k.key IS DISTINCT FROM k.value AND NOT (k.key IN ('price', 'sale_price', 'sale_price_usd', 'sale_price_currency', 'sale_price_fx_rate', 'sale_price_fx_date', 'sale_price_fx_source', 'sale_price_fx_provider', 'canonical_sold_price', 'canonical_outcome', 'current_value', 'origin_metadata')
   AND EXISTS (SELECT 1 FROM public.superseded_rows s WHERE s.source_table = 'vehicles' AND s.row_id = b.id));
SELECT public.t_assert(public.t_says(w, 'SELECT count(*)::text FROM public.superseded_rows') = 'refused: permission denied for table superseded_rows', w || ' does not read them there') FROM unnest(ARRAY['visitor', 'stranger', 'admin']) w;
SELECT public.t_reads('admin', c(1), 'buyer=Pat Example, color=blue, make=Ford, sale_price=$12,500, sale_price=13000, vin=U15EXAMPLE0000001');
-- The watch rings for the car that was refused, and is quiet once it could be changed.
SELECT public.t_assert(public.t_line(74) ~ '^[1-9][0-9]* looked at, 0 read$' AND public.t_line(75) = '1 looked at, 2 read' AND public.t_line(76) = '0 looked at, 0 read', 'the watch rings for one: ' || concat_ws('; ', public.t_line(74), public.t_line(75), public.t_line(76)));
DELETE FROM public.reported_spend_statements;
SELECT public.t_assert(public.t_brief(x.said) = '17 price sale_price events1 history1' AND x.said -> 'refused' = '[]', 'the last one goes: ' || x.said::text) FROM (SELECT public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY[public.c(17)], '{"ref": "rule"}', 'why', 'test', false)::text$q$)::jsonb) x (said);
SELECT public.t_assert(public.t_line(74) ~ '^[1-9][0-9]* looked at, 0 read$' AND public.t_line(75) = '0 looked at, 0 read' AND public.t_line(76) = '0 looked at, 0 read', 'the watch is quiet: ' || concat_ws('; ', public.t_line(74), public.t_line(75), public.t_line(76)));
-- A second run finds nothing to do.
DELETE FROM public.t_was; INSERT INTO public.t_was SELECT public.t_state();
SELECT public.t_assert(public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY(SELECT public.c(n) FROM generate_series(1, 21) n), '{"ref": "rule"}', 'why', 'test', false) ->> 'cars'$q$) = '0' AND (SELECT state FROM public.t_was) = public.t_state(), 'a second run changes nothing');
-- An estimate that comes back is a change of its own, and drops the pages put together since.
BEGIN;
INSERT INTO public.projection_outcomes (vehicle_id, projection_type, projected_value) VALUES (c(1), 'nuke_estimate', 12500);
INSERT INTO public.make_model_terminal_snapshot (subject_id, payload) VALUES (c(56), jsonb_build_object('price_points', jsonb_build_object('points', jsonb_build_array(jsonb_build_object('vehicle_id', c(1))))));
SELECT public.t_assert(public.t_brief(x.said) = '01 estimates1' AND x.said -> 'model_pages' = '1', 'only the estimate goes: ' || x.said::text)
  FROM (SELECT public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY[public.c(1), public.c(6)], '{"ref": "rule"}', 'why', 'test', false)::text$q$)::jsonb) x (said);
SELECT public.t_assert((SELECT count(*) FROM public.projection_outcomes) = 3 AND (SELECT count(*) FROM public.make_model_terminal_snapshot) = 3, 'and that page');
ROLLBACK;
-- Ten more cars. c22 a page's reading states the price, with no event beside it; c23 such a reading is withdrawn, a copy lies in our own storage and an e-mail names a page; c24 prices no one can
-- read; c25 not public, c26 deleted; c27 sold, with another amount in an ad; c28 the figure on an event no page is named for and as a dealer typed it; c29 the same number as a weight, a lot, a count and
-- in the owner's books, and on another car's event; c30 a small one that is asked too, and a number in the notes; c31 one that can be read beside one that cannot.
BEGIN;
DO $$ BEGIN PERFORM register_sale_correction_context(c(n), 'fixture', 'fixture') FROM generate_series(22, 31) n; END $$;
INSERT INTO public.vehicles (id, is_public, deleted_at, year, make, model, source, sale_status, price, sale_price, asking_price, origin_metadata)
SELECT c(x.n), x.n <> 25, CASE x.n WHEN 26 THEN now() END, 1970 + x.n, 'Ford', 'Bronco', 'deal_jacket_ocr', x.status, x.price, x.sale, x.asking, x.rec::jsonb FROM (VALUES (22, 'available', 22500, 22500, NULL, '{}'),
  (23, 'available', 23500, 23500, NULL, '{}'), (24, 'available', 12400, 12400, NULL, '{"deal_jacket_forensics": {"image_id": "i-24", "sale_price": {"amount": 12400}}, "deal_jacket_data": {"purchase_cost": "9,000 or 9,500", "sale_price": "n/a"}}'),
  (25, 'available', 2600, 2600, NULL, '{"deal_jacket_data": {"sale_price": 2600}}'), (26, 'available', 2700, 2700, NULL, '{"deal_jacket_data": {"sale_price": 2700}}'), (27, 'sold', 14900, 12700, NULL, '{}'), (28, 'available', 2800, NULL, NULL, '{}'),
  (29, 'available', 5600, NULL, NULL, '{}'), (30, 'available', 450, NULL, 450, '{}'), (31, 'available', 12300, NULL, NULL, '{"deal_jacket_data": {"image_id": "i-31", "sale_price": "12.3k"}}')) x (n, status, price, sale, asking, rec);
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, current_price, final_price) VALUES (c(27), 'craigslist', 'https://reno.craigslist.org/cto/27.html', 14900, NULL), (c(28), 'bat', NULL, NULL, 2800), (c(30), 'bat', NULL, NULL, 5600);
UPDATE public.vehicles SET notes = '450' WHERE id = c(30);
DELETE FROM public.vehicle_price_history WHERE vehicle_id = ANY (ARRAY(SELECT c(n) FROM generate_series(22, 31) n));
INSERT INTO public.vehicle_price_history (vehicle_id, price_type, value, source) VALUES (c(28), 'sale', 2800, 'dealer_input'), (c(29), 'current', 5600, 'user'), (c(29), 'purchase', 5600, 'db_trigger'), (c(31), 'purchase', 12300, 'db_trigger');
INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type, source_confidence, status, supporting_signals)
SELECT c(x.n), x.field, x.said, x.kind, 90, x.status, CASE WHEN x.page IS NOT NULL THEN jsonb_build_array(jsonb_build_object('url', x.page)) END FROM (VALUES
  (22, 'sale_price', '22500', 'deal_jacket_ocr_listing', 'accepted', NULL), (22, 'sale_price', '$22,500', 'bat_listing', 'accepted', 'https://bringatrailer.com/listing/example-22'),
  (23, 'sale_price', '23500', 'deal_jacket_ocr_listing', 'accepted', NULL), (23, 'sale_price', '$23,500', 'bat_listing', 'superseded', 'https://bringatrailer.com/listing/example-23'), (23, 'winning_bid', '23500', 'bat_listing', 'rejected_wrong_car', 'https://bringatrailer.com/listing/example-23b'),
  (23, 'sale_price', '23,500', 'user-submission_listing', 'accepted', 'https://project.supabase.co/storage/v1/object/public/papers/23.jpg'), (23, 'total_cost', '23500', 'email_receipt', 'accepted', 'https://shop.example.com/receipt/23'), (23, 'lot_number', '23500', 'bat_listing', 'accepted', 'https://bringatrailer.com/listing/example-23c'),
  (25, 'sale_price', '2600', 'deal_jacket_ocr_listing', 'accepted', NULL), (26, 'sale_price', '2700', 'deal_jacket_ocr_listing', 'accepted', NULL), (27, 'sale_price', '12700', 'deal_jacket_ocr_listing', 'accepted', NULL), (28, 'sale_price', '2800', 'deal_jacket_ocr_listing', 'accepted', NULL),
  (29, 'sale_price', '5600', 'deal_jacket_ocr_listing', 'accepted', NULL), (29, 'gvwr', '5,600', 'bat_listing', 'accepted', NULL), (29, 'lot_number', '5600', 'bat_listing', 'accepted', NULL), (29, 'production_count', '5600', 'user_input', 'accepted', NULL), (29, 'spend:purchase:2026-01-02', '5600.00', 'quickbooks', 'accepted', NULL),
  (30, 'sale_price', '450', 'deal_jacket_ocr_listing', 'accepted', NULL), (31, 'sale_price', '12300', 'deal_jacket_ocr_listing', 'accepted', NULL)) x (n, field, said, kind, status, page);
CREATE TABLE public.t_ten AS SELECT c(n) AS id, public.t_state(c(n)) AS state FROM generate_series(22, 31) n;
-- The watch sees the two the writer clears a sale price of (c23, c27): not c22, whose page states it, nor the two that are not public.
SELECT public.t_assert(public.t_line(76) = '2 looked at, 4 read', 'line 76 among the ten: ' || public.t_line(76));
INSERT INTO public.t_said SELECT 'ten dry', public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY(SELECT public.c(n) FROM generate_series(22, 31) n), '{"ref": "rule"}', 'why', 'test')::text$q$)::jsonb;
SELECT public.t_assert(bool_and(n.state = public.t_state(n.id)), 'a dry run over the ten writes nothing') FROM public.t_ten n;
INSERT INTO public.t_said SELECT 'ten', public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY(SELECT public.c(n) FROM generate_series(22, 31) n), '{"ref": "rule"}', 'why', 'test', false)::text$q$)::jsonb;
SELECT public.t_assert(count(DISTINCT said - 'dry_run') = 1, 'and says what the run does') FROM public.t_said WHERE what LIKE 'ten%';
SELECT public.t_assert(public.t_brief(said) = '23 price sale_price evidence1, 27 sale_price, 28 price, 29 price, 30 price, 31 price' AND said -> 'refused' = '[]' AND said -> 'model_pages' = '0', 'the ten: ' || said::text) FROM public.t_said WHERE what = 'ten';
SELECT public.t_assert(public.t_shown(said) = '23 cleared unknown, 27 another amount sold, 28 cleared unknown, 29 cleared unknown, 30 same for_sale, 31 cleared unknown', 'what they are shown with afterwards: ' || public.t_shown(said)) FROM public.t_said WHERE what = 'ten';
SELECT public.t_assert(said -> 'still_there' = jsonb_build_array(jsonb_build_object('vehicle_id', c(28), 'where', ARRAY['vehicle_events', 'vehicle_price_history']), jsonb_build_object('vehicle_id', c(29), 'where', ARRAY['vehicle_price_history']),
    jsonb_build_object('vehicle_id', c(30), 'where', ARRAY['asking_price', 'canonical_sold_price'])) AND said -> 'unread' = jsonb_build_array(jsonb_build_object('vehicle_id', c(24), 'prices', 2), jsonb_build_object('vehicle_id', c(31), 'prices', 1))
  AND said -> 'not_public' = to_jsonb(ARRAY[c(25), c(26)]) AND said::text !~ '22500|23500|12400|9,?000|2600|2700|14900|12700|2800|5600|450|12300', 'and what a person has to look at: ' || (said - 'changed')::text) FROM public.t_said WHERE what = 'ten';
SELECT public.t_assert(string_agg(right(n.id::text, 2), ' ' ORDER BY n.id) = '22 24 25 26', 'the cars that stay whole: ' || string_agg(right(n.id::text, 2), ' ' ORDER BY n.id)) FROM public.t_ten n WHERE n.state = public.t_state(n.id);
SELECT public.t_assert(v.origin_metadata = '{"deal_jacket_data": {"image_id": "i-31", "sale_price": "12.3k"}}', 'a record with a price no one can read stays: ' || v.origin_metadata::text) FROM public.vehicles v WHERE v.id = c(31);
SELECT public.t_assert(public.t_line(76) = '0 looked at, 0 read', 'and none after the run: ' || public.t_line(76));
SELECT public.t_reads('service', c(23), 'lot_number=23500, sale_price=$23,500, sale_price=23500, total_cost=23500, winning_bid=23500'), public.t_reads('service', c(29), 'gvwr=5,600, lot_number=5600, production_count=5600, sale_price=5600, spend:purchase:2026-01-02=5600.00');
ROLLBACK;
-- A price a paper alone states that lands on a public car again makes the watch ring, with its cents or without.
BEGIN;
DO $$ BEGIN PERFORM register_sale_correction_context(c(3), 'x', 'x'), register_sale_correction_context(c(18), 'x', 'x'); UPDATE vehicles SET sale_price = 8000 WHERE id = c(3); UPDATE vehicles SET sale_price = 7301 WHERE id = c(18);
  INSERT INTO vehicle_events (vehicle_id, source_platform, final_price) VALUES (c(5), 'deal_jacket_ocr', 1); END $$;
SELECT public.t_assert(public.t_line(75) = '1 looked at, 2 read' AND public.t_line(76) = '2 looked at, 4 read', 'it rings again: ' || public.t_line(75) || '; ' || public.t_line(76));
ROLLBACK;

-- 20261231134710: a car merged into another one (c32) still answers a stranger, so the writer changes it too; one that was only deleted (c33) and a merged one that is not public (c34) stay as they are.
BEGIN;
ALTER TABLE public.vehicles ADD COLUMN merged_into_vehicle_id uuid REFERENCES public.vehicles (id);
CREATE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamptz, p_merged_into_vehicle_id uuid) RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL) $$;
INSERT INTO public.vehicles (id, is_public, deleted_at, merged_into_vehicle_id, year, make, model, source, sale_status, origin_metadata)
SELECT c(n), n <> 34, now(), CASE WHEN n <> 33 THEN c(2) END, 1970, 'Ford', 'Bronco', 'deal_jacket_ocr', 'available', '{"deal_jacket_forensics": {"image_id": "i-32", "sale_price": 3200, "adjusted_profit": 640}}' FROM generate_series(32, 34) n;
CREATE TABLE public.t_writer AS SELECT pg_get_functiondef('public.retire_paper_figures(uuid[],jsonb,text,text,boolean)'::regprocedure) AS f, (SELECT proacl FROM pg_proc WHERE proname = 'retire_paper_figures') AS acl;
CREATE FUNCTION public.t_merged() RETURNS text LANGUAGE sql AS $f$ SELECT concat_ws('; ', public.t_brief(s), s -> 'not_public', s -> 'refused') FROM (SELECT
  public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY(SELECT public.c(n) FROM generate_series(32, 34) n), '{"ref": "rule"}', 'why', 'test')::text$q$)::jsonb) x (s) $f$;
SELECT public.t_assert(jsonb_array_length(split_part(public.t_merged(), '; ', 2)::jsonb) = 3, 'before, all three are left alone: ' || public.t_merged());
\ir ../migrations/20261231134710_paper_figures_merged_cars.sql
\ir ../migrations/20261231134710_paper_figures_merged_cars.sql
SELECT public.t_assert(public.t_merged() = concat_ws('; ', '32 forensics', to_jsonb(ARRAY[c(33), c(34)])::text, '[]'), 'then only the two a stranger does not read: ' || public.t_merged());
SELECT public.t_assert(proacl = w.acl AND pg_get_functiondef(p.oid) <> w.f, 'the same callers as before') FROM pg_proc p, public.t_writer w WHERE p.proname = 'retire_paper_figures';
SELECT public.t_says('service', $q$SELECT public.retire_paper_figures(ARRAY(SELECT public.c(n) FROM generate_series(32, 34) n), '{"ref": "rule"}', 'why', 'test', false)::text$q$) IS NOT NULL;
SELECT public.t_assert(string_agg(v.origin_metadata ->> 'deal_jacket_forensics', ' ' ORDER BY v.id) = concat_ws(' ', '{"image_id": "i-32"}', o.x, o.x), 'the record leaves the merged car alone: ' || string_agg(v.origin_metadata::text, ' ' ORDER BY v.id))
  FROM public.vehicles v, (SELECT '{"image_id": "i-32", "sale_price": 3200, "adjusted_profit": 640}'::jsonb::text AS x) o WHERE v.id IN (c(32), c(33), c(34)) GROUP BY o.x;
\ir ../rollbacks/20261231134710_paper_figures_merged_cars_down.sql
\ir ../rollbacks/20261231134710_paper_figures_merged_cars_down.sql
SELECT public.t_assert(pg_get_functiondef('public.retire_paper_figures(uuid[],jsonb,text,text,boolean)'::regprocedure) = w.f, 'undone, the writer has its earlier text') FROM public.t_writer w;
SAVEPOINT s;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.retire_paper_figures(uuid[],jsonb,text,text,boolean)'::regprocedure), 'v_car.deleted_at IS NOT NULL THEN', '(v_car.deleted_at IS NOT NULL) THEN'); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231134710_paper_figures_merged_cars.sql
\set refused :ERROR
\set ON_ERROR_STOP on
ROLLBACK TO s;
SELECT public.t_assert(:'refused' = 'true', 'a line somebody changed is refused');
ROLLBACK;

-- The undo: the live texts and rules back, the copy recorded as before, nothing of the file left; twice; and the file goes on again after it. What was taken off cars stays off.
INSERT INTO public.done_check_runs (key, run_day, left_n, of_n) VALUES ('paper-figures-patch-in-place', '2026-12-31', 0, 1);
\ir ../rollbacks/20261231064500_paper_figures_stay_with_the_car_down.sql
\ir ../rollbacks/20261231064500_paper_figures_stay_with_the_car_down.sql
SELECT public.t_assert((SELECT reader FROM public.t_texts) = pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure), 'undone, the reader has its earlier text');
SELECT public.t_assert((SELECT count(*) FROM pg_policies WHERE tablename = 'field_evidence') = 3 AND NOT EXISTS (SELECT 1 FROM public.private_row_probes) AND NOT EXISTS (SELECT 1 FROM public.done_checks)
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname IN ('describes_the_car', 'paper_evidence_kinds', 'amount_said', 'retire_paper_figures'))
  AND (SELECT recorded_hash = 'cb541d88eb6a6fd704a6a361fd88f688' AND note = 'restates the read policies in the definer body' FROM public.private_row_policy_copies), 'undone, nothing of the file is left');
SELECT public.t_reads('visitor', c(8), 'options=sticker words, owner_name=Pat Example, payer_name=Pat Example, plate_note=seen, sale_price=4321');
SELECT public.t_assert((SELECT state FROM public.t_was) = public.t_state(), 'undone, the cars stay as the writer left them');
-- A copy recorded against other rules is left alone by both, and goes on ringing.
BEGIN;
CREATE POLICY somebody_elses ON public.field_evidence AS RESTRICTIVE FOR SELECT TO anon USING (true);
CREATE TABLE public.t_copy AS SELECT * FROM public.private_row_policy_copies;
\ir ../migrations/20261231064500_paper_figures_stay_with_the_car.sql
SELECT public.t_assert(NOT EXISTS (SELECT * FROM public.private_row_policy_copies EXCEPT SELECT * FROM public.t_copy), 'the file leaves such a copy alone');
\ir ../rollbacks/20261231064500_paper_figures_stay_with_the_car_down.sql
SELECT public.t_assert(NOT EXISTS (SELECT * FROM public.private_row_policy_copies EXCEPT SELECT * FROM public.t_copy), 'and so does the undo');
ROLLBACK;
\ir ../migrations/20261231064500_paper_figures_stay_with_the_car.sql
SELECT public.t_assert((SELECT reader FROM public.t_once) = pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure) AND (SELECT hash FROM public.t_once) = (SELECT recorded_hash FROM public.private_row_policy_copies), 'the file goes on again');
-- Somebody else's rule that came after the file rings before the undo and after it.
BEGIN;
CREATE POLICY somebody_elses ON public.field_evidence AS RESTRICTIVE FOR SELECT TO anon USING (true);
\ir ../rollbacks/20261231064500_paper_figures_stay_with_the_car_down.sql
SELECT public.t_assert(c.recorded_hash <> h.policy_hash AND c.recorded_hash = (SELECT hash FROM public.t_once), 'the undo does not silence the watch on a rule nobody recorded') FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h;
ROLLBACK;
-- The undo stops before its first change when something else asks the helpers, by its text or by its rule, or when the reader's two lines were changed.
CREATE EVENT TRIGGER t_changes ON ddl_command_start WHEN TAG IN ('CREATE FUNCTION', 'DROP FUNCTION', 'CREATE POLICY', 'DROP POLICY') EXECUTE FUNCTION public.t_count_ddl();
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION public.somebody_elses() RETURNS boolean LANGUAGE sql AS $$ SELECT viewer_text.describes_the_car('make') $$;
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
SAVEPOINT s;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231064500_paper_figures_stay_with_the_car_down.sql
\set ON_ERROR_STOP on
ROLLBACK TO s;
SELECT public.t_assert(NOT (SELECT is_called FROM public.t_ddl), 'the undo stops at somebody else''s reader, before its first change');
ROLLBACK;
BEGIN;
CREATE POLICY somebody_elses ON public.vehicle_events AS RESTRICTIVE FOR SELECT TO anon USING (viewer_text.describes_the_car('vin'));
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
SAVEPOINT s;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231064500_paper_figures_stay_with_the_car_down.sql
\set ON_ERROR_STOP on
ROLLBACK TO s;
SELECT public.t_assert(NOT (SELECT is_called FROM public.t_ddl), 'and at somebody else''s rule');
ROLLBACK;
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure), 'viewer_text.describes_the_car(fe.field_name) or', 'viewer_text.describes_the_car( fe.field_name) or'); PERFORM setval('public.t_ddl', 1, false); END $$;
SAVEPOINT s;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231064500_paper_figures_stay_with_the_car_down.sql
\set ON_ERROR_STOP on
ROLLBACK TO s;
SELECT public.t_assert(NOT (SELECT is_called FROM public.t_ddl), 'and at lines somebody changed');
ROLLBACK;
\set VERBOSITY default
DROP EVENT TRIGGER t_changes;
\echo PASS paper_figures_stay_with_the_car
