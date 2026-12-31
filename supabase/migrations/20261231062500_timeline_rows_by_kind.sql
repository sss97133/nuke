-- Who reads a timeline row is a label on its kind.
--
-- The owner, 2026-12-30: "if you find a phone number, rather than calling it private information it first has to be categorized [...] then its as simple as
-- labeling that with rls or sql to display of hide that data"; "the data coming from a user is user source data so it can be rls protected immediately right
-- there". His rule for work, 2026-10-18 (docs/library/technical/work-order-intelligence.md): job data and prices are open, money between two parties is
-- theirs, names of private people are withheld.
--
-- timeline_events (1.35M rows, 85 sources, counted 2026-12-30) and vehicle_timeline (72 rows) hold both: lines copied from public pages, and lines drawn
-- from what a person gave. One table now says which is which, and both tables and the readers of a page ask it:
--
--   timeline_row_labels(field, value, read_by)   field: source | event_type      read_by: everyone | car_people | author
--
--   a kind labelled car_people (a receipt, an invoice, a payment, words between two people) is read by the people of the car and by who wrote the row;
--   a kind labelled everyone is read by everyone, also when a person wrote the row: work done on a car is open. On people's public cars that is 1,110 lines,
--   404 of them with an author (2026-12-30);
--   a kind labelled author (a phone's messages and calls, health data) is read by whoever wrote the row and by nobody else, as the older policy
--   timeline_events_private_source_read has it on the table;
--   a kind nobody labelled is read by everyone only while neither the row nor the car belongs to a person. A new kind on a person's car stays with them
--   until somebody labels it, and a daily count in done_checks says when there is one.
--
-- A car is a person's when an account holds it, loaded it, made its record, works on it or has proven it, or when a company with people here owns or consigns it
-- (viewer_text.car_is_a_persons): the ways vehicle_viewer_tied lets somebody in. A shop that worked on a car is not one of its people.
--
-- Pictures. A timeline row stores copies of picture addresses (image_urls, metadata, photo_analysis). Whether a visitor may see a picture is decided on
-- vehicle_images and changes there; the copy does not follow. So on a person's car the table gives a visitor no row that names a picture in our own storage,
-- and the readers of a page give the line without the picture and with the number of pictures: get_vehicle_profile_data in its own text; those that run with the
-- caller's rights through viewer_text.timeline_lines: vehicle_profile_read (the phone's page), get_vehicle_mileage_history, get_vehicle_work_sessions,
-- get_service_vehicles_for_org (a shop's page), and get_org_page, org_vehicle_contact and user_org_relations, which ask when a shop or a person last worked on a
-- car. A page that asks for the lines alone asks public.vehicle_timeline_rows(car), which gives them the same way. Pictures are read from vehicle_images. On a car
-- without a person (listing imports) rows without an author, and pictures on other sites, are as before; a row its author wrote there is read whole by its author.
-- What a form, a phone or a model noted about whoever added a line (name, address, skill, the exact place of a photo) stays with the people of the car the same way; the account
-- that wrote a row (user_id) stands on it as before. Looked at for this are image_urls, metadata and photo_analysis: outside the closed kinds no line of a
-- person's car fills another column with an address or a place (receipt_data, parts_used, verification_documents, warranty_info, location_address,
-- location_coordinates: 0 of 6,333 lines, 2026-12-31).
-- Two readers that run as their owner took a price from a line without asking for its kind: a shop's page shows the proof of a sale (sold_vehicle_proof: the sale
-- stays, the line's words and amount come only to those who read the line), and vehicle_price_signal takes the sold price of a car from it.
--
-- Not changed: the five sources only their author reads (timeline_events_private_source_read), who may write, any stored row.
-- Cost, best of ten on a local copy with 1.35M made-up rows, before -> after. A visitor's page of an import car 4.8 -> 5.0 ms, of a person's car with 1,500 lines 5.6 -> 21 ms (its owner
-- 1.1 -> 12); the phone's reader of that car 3.9 -> 7.3 ms; the cars a shop worked on, 200 of them, 1.7 -> 12 ms; a shop's own page 1.9 -> 8 ms; when a shop last worked on which car, asked by
-- somebody signed in, 1.1 -> 22 ms with that car among them; 500 import cars at once 10 -> 33 ms. The one screen that sorts the whole table is an admin's (354 -> 365 ms, which is why the
-- rule asks for an admin first). A visitor who counts the whole table waits 0.3 -> 4 s; nothing on the site does.
-- Undo: supabase/rollbacks/20261231062500_timeline_rows_by_kind_down.sql. Contract: supabase/sql/test_timeline_rows_by_kind.sql.

SET statement_timeout = '60s';
SET lock_timeout = '5s';

-- Everything this file stands on is checked before the first change.
DO $guard$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  c_note CONSTANT text := ' | 20261231062500 adds timeline_events_kind_read, restated through viewer_text.timeline_row_open';
  c_sale CONSTANT text := $q$((te.vehicle_id = ov.vehicle_id) AND (te.event_type = 'sale'::text))$q$;
  r record; v_def text; v_live text; v_cars text;
BEGIN
  IF to_regnamespace('viewer_text') IS NULL OR NOT has_schema_privilege('anon', 'viewer_text', 'USAGE') OR NOT has_schema_privilege('authenticated', 'viewer_text', 'USAGE')
     OR to_regprocedure('public.vehicle_viewer_tied(uuid)') IS NULL OR to_regclass('public.vehicle_timeline') IS NULL OR to_regclass('public.vehicle_timeline_events') IS NULL
     OR to_regclass('public.labor_rate_comparison') IS NULL OR to_regclass('public.sold_vehicle_proof') IS NULL
     OR to_regprocedure('public.vehicle_publicly_readable(boolean,timestamptz,uuid)') IS NULL OR to_regprocedure('public.vehicle_user_has_access(uuid,uuid)') IS NULL OR to_regprocedure('public.search_timeline_events_fulltext(text,integer)') IS NULL
     OR to_regclass('public.private_row_probes') IS NULL OR to_regclass('public.private_row_policy_copies') IS NULL OR to_regclass('public.done_checks') IS NULL
     OR to_regclass('public.vehicle_contributors') IS NULL OR to_regclass('public.ownership_verifications') IS NULL OR to_regclass('public.organization_vehicles') IS NULL
     OR to_regclass('public.organization_contributors') IS NULL THEN
    RAISE EXCEPTION 'timeline_rows_by_kind: the viewer_text schema, vehicle_viewer_tied(uuid), vehicle_timeline, vehicle_timeline_events, labor_rate_comparison, sold_vehicle_proof, vehicle_publicly_readable(boolean,timestamptz,uuid), vehicle_user_has_access(uuid,uuid), search_timeline_events_fulltext(text,integer), private_row_probes, private_row_policy_copies, done_checks, vehicle_contributors, ownership_verifications, organization_vehicles and organization_contributors must be live first';
  END IF;
  FOR r IN SELECT * FROM (VALUES
      ('public.get_vehicle_profile_data(uuid)', E'event_date, image_urls,\n               metadata, created_at, updated_at'),
      ('public.get_vehicle_profile_data(uuid)', E'OR user_id = v_uid)\n        ORDER BY event_date DESC\n        LIMIT 100'),
      ('public.get_vehicle_profile_data(uuid)', E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service'),
      ('public.get_vehicle_profile_data(uuid)', E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service'),
      ('public.vehicle_graph_edges(uuid)', E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    GROUP BY 1'),
      ('public.vehicle_profile_read(uuid)', 'SELECT event_date, event_type, created_at FROM public.timeline_events WHERE vehicle_id = p_vehicle_id'),
      ('public.get_vehicle_mileage_history(uuid)', E'FROM timeline_events te\n  WHERE te.vehicle_id = p_vehicle_id\n    AND te.mileage_at_event IS NOT NULL'),
      ('public.get_service_vehicles_for_org(uuid)', 'ELSE COALESCE(array_length(te.image_urls, 1), 0)'),
      ('public.get_service_vehicles_for_org(uuid)', E'FROM timeline_events te\n    JOIN service_vehicles sv ON sv.vehicle_id = te.vehicle_id\n'),
      ('public.get_org_page(uuid,timestamptz,integer)', E'FROM timeline_events te\n        WHERE te.organization_id = p_org_id AND te.vehicle_id IS NOT NULL'),
      ('public.org_vehicle_contact(uuid,timestamptz,double precision,integer)', E'FROM timeline_events te\n    WHERE te.organization_id = p_org_id\n      AND te.vehicle_id IS NOT NULL'),
      ('public.user_org_relations(uuid,timestamptz)', E'FROM timeline_events te\n    JOIN m USING (organization_id)\n'),
      ('public.get_vehicle_work_sessions(uuid)', E'WITH work_sessions AS (\n'),
      ('public.get_vehicle_work_sessions(uuid)', E'FROM timeline_events te\n         WHERE te.vehicle_id = p_vehicle_id\n           AND DATE(te.event_date)'),
      ('public.vehicle_price_signal(uuid[])', E'WHERE vehicle_id = ANY(vehicle_ids)\n    AND (event_type IN (')) x (f, anchor) LOOP
    IF to_regprocedure(r.f) IS NULL THEN RAISE EXCEPTION 'timeline_rows_by_kind: % is not live', r.f; END IF;
    v_def := pg_get_functiondef(to_regprocedure(r.f));
    IF position('timeline_kinds_v1' IN v_def) = 0 AND (length(v_def) - length(replace(v_def, r.anchor, ''))) <> length(r.anchor) THEN
      RAISE EXCEPTION 'timeline_rows_by_kind: % no longer holds, once, the line this patch stands on (%); read the live text and rebuild the patch', r.f, split_part(r.anchor, E'\n', 1);
    END IF;
  END LOOP;
  -- A reader that carries only some of its patches is put right first: the mark alone would let it through.
  FOR r IN SELECT * FROM (VALUES ('public.get_vehicle_profile_data(uuid)', 5), ('public.vehicle_graph_edges(uuid)', 1), ('public.vehicle_profile_read(uuid)', 1), ('public.get_vehicle_mileage_history(uuid)', 1),
      ('public.get_service_vehicles_for_org(uuid)', 1), ('public.get_org_page(uuid,timestamptz,integer)', 1), ('public.org_vehicle_contact(uuid,timestamptz,double precision,integer)', 1),
      ('public.user_org_relations(uuid,timestamptz)', 1), ('public.get_vehicle_work_sessions(uuid)', 1), ('public.vehicle_price_signal(uuid[])', 1)) x (f, calls) LOOP
    v_def := pg_get_functiondef(to_regprocedure(r.f));
    IF position('timeline_kinds_v1' IN v_def) > 0 AND regexp_count(v_def, 'viewer_text\.timeline_') < r.calls THEN
      RAISE EXCEPTION 'timeline_rows_by_kind: % carries only a part of this patch; put its text right in a migration of its own', r.f;
    END IF;
  END LOOP;
  v_def := pg_get_viewdef('public.sold_vehicle_proof'::regclass);
  IF position('viewer_text.timeline_row_open' IN v_def) = 0 AND (length(v_def) - length(replace(v_def, c_sale, ''))) <> length(c_sale) THEN
    RAISE EXCEPTION 'timeline_rows_by_kind: public.sold_vehicle_proof no longer joins, once, the sale line this patch stands on; read the live text and rebuild the patch';
  END IF;
  IF (SELECT c.reloptions FROM pg_class c WHERE c.oid = 'public.sold_vehicle_proof'::regclass) IS DISTINCT FROM ARRAY['security_barrier=true'] THEN
    RAISE EXCEPTION 'timeline_rows_by_kind: public.sold_vehicle_proof has other options than the ones this file gives it again; rebuild the patch';
  END IF;
  -- timeline_lines restates two rules by hand: who reads a line of a car, and which cars are open. The live rules have to be the ones it was written from.
  SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('timeline_events', c_filter || $q$ AND p.policyname <> 'timeline_events_kind_read'$q$) h;
  SELECT h.policy_hash INTO v_cars FROM public.private_row_policy_hash('vehicles', c_filter) h;
  IF v_live IS DISTINCT FROM '59207833e1b8f9ab3f0dfd6663388f71' OR v_cars IS DISTINCT FROM 'fb3d2cb8951c330e9ce66ea96a72150c' THEN
    RAISE EXCEPTION 'timeline_rows_by_kind: the read policies of timeline_events or vehicles are not the ones viewer_text.timeline_lines restates (% and %); read them and rebuild it', v_live, v_cars;
  END IF;
  -- The page's reader repeats this table's read rule. Its recorded copy has to be in step before a policy is added, or the watch would be told it is. A copy this file moved
  -- already is in step again once the policy stands.
  IF NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = 'timeline_events' AND p.policyname = 'timeline_events_kind_read') THEN
    IF EXISTS (SELECT 1 FROM public.private_row_policy_copies c WHERE c.relation = 'timeline_events' AND c.policy_filter = c_filter AND c.active AND c.recorded_hash <> v_live
                 AND c.owner_lane IS DISTINCT FROM 'timeline-rows' AND position(c_note IN c.note) = 0) THEN
      RAISE EXCEPTION 'timeline_rows_by_kind: the read policies of timeline_events changed since a reader''s copy of them was recorded; re-read that reader first';
    END IF;
  END IF;
END $guard$;

CREATE TABLE IF NOT EXISTS public.timeline_row_labels (
  field text NOT NULL CHECK (field IN ('source', 'event_type')),
  value text NOT NULL CHECK (value <> '' AND value = btrim(value)),
  read_by text NOT NULL CHECK (read_by IN ('everyone', 'car_people', 'author')),
  why text NOT NULL CHECK (length(btrim(why)) >= 12),
  labelled_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (field, value),
  CHECK (field = 'source' OR read_by = 'car_people'));  -- an event_type is open until it is closed, and closed for the car's people
ALTER TABLE public.timeline_row_labels ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.timeline_row_labels FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.timeline_row_labels TO service_role;
COMMENT ON TABLE public.timeline_row_labels IS
  'timeline_rows_by_kind_v1: who reads a timeline row, by its kind. Grain: one value of source or event_type (timeline_events, vehicle_timeline). read_by everyone: open. car_people: only the people of the car (vehicle_viewer_tied) and the row''s author. author: only the row''s author. A source without a row here is open only while neither the row nor its car belongs to a person. Change a source''s label to show or hide every row of that kind; an event_type stands here only to close it. Read by viewer_text.timeline_row_open and viewer_text.timeline_kinds.';
COMMENT ON COLUMN public.timeline_row_labels.field IS 'The column of the timeline row the label is about: source or event_type. A closed event_type closes the row whatever its source.';
COMMENT ON COLUMN public.timeline_row_labels.value IS 'The value as it stands in that column, spelled exactly so.';
COMMENT ON COLUMN public.timeline_row_labels.read_by IS 'everyone, car_people or author.';
COMMENT ON COLUMN public.timeline_row_labels.why IS 'What the kind is and why it is read by these people.';
COMMENT ON COLUMN public.timeline_row_labels.labelled_at IS 'When the label was given.';

INSERT INTO public.timeline_row_labels (field, value, read_by, why)
SELECT 'source', s.value, x.read_by, x.why
  FROM (VALUES
    ('everyone', 'copied from a public page: a listing, an auction, or an archive or report of one',
     ARRAY['bat', 'bat_import', 'bat_listing', 'bat_manual', 'bat_resale_import', 'Bring a Trailer', 'bring_a_trailer', 'cars_and_bids', 'Cars_And_Bids', 'Barrettjackson',
           'bonhams_import', 'Bonhams', 'Pcarmarket', 'rmsothebys_import', 'Rmsothebys', 'mecum_import', 'mecum', 'Mecum', 'Broad_Arrow', 'Gooding', 'Hagerty', 'Collecting_Cars',
           'sbx_cars', 'Sbx', 'historics_import', 'lartdelautomobile', 'Classic_Com', 'theclassicvaluer', 'classiccars', 'racingsportscars', 'craigslist', 'Craigslist',
           'craigslist_listing', 'Facebook_Marketplace', 'KSL Cars', 'Ksl', 'ksl_scrape', 'ksl_automated_import', 'Blocket', 'Collective Auto Group', 'automated_import', 'auction',
           'Web Scrape', 'rescrape', 'wayback', 'manual_research', 'nhtsa', 'carfax']),
    ('everyone', 'copied from a public page; no line has this name yet, a writer in the code gives it',
     ARRAY['Russoandsteele', 'Ebay_Motors', 'Autotrader', 'Hemmings', 'Copart', 'Iaai', 'external_listing', 'hagerty_import', 'nzero_auction']),
    ('everyone', 'a line about photos or work on a car; job data is open, and the pictures come from vehicle_images',
     ARRAY['photo_upload', 'User Upload', 'user_upload', 'Dropbox Import', 'drop-folder', 'iphoto', 'iphoto_intake', 'backfill', 'user_input', 'Manual Entry', 'manual_edit', 'work_session',
           'work_sessions', 'session_detector', 'forensic_image_bundle', 'AI-generated work log from shop images', 'ai_consolidated', 'ai_agent_detected', 'photo_analysis', 'AI Vision',
           'AI Vision OCR', 'gopro_timelapse', 'owner']),
    ('everyone', 'a line the system wrote about its own record of the car', ARRAY['system', 'system_merge']),
    ('car_people', 'drawn from a paper a person gave: a receipt, an invoice or another document', ARRAY['receipt', 'receipt_upload', 'receipt_extraction', 'document_upload', 'invoice']),
    ('car_people', 'drawn from a job''s order or its payments: it names the parties and what passed between them', ARRAY['work_order', 'work_orders', 'work_order_payments']),
    ('car_people', 'typed by hand from the running of a job or a sale: names, charges and what was agreed', ARRAY['manual']),
    ('car_people', 'what a person told an agent about their own car, as with vehicle_statements', ARRAY['owner_request_2026-11-02']),
    ('author', 'a phone''s messages, calls or health data: read by whoever wrote the row, as timeline_events_private_source_read has it', ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export'])) x (read_by, why, list)
  CROSS JOIN LATERAL unnest(x.list) s (value)
UNION ALL
SELECT 'event_type', v.value, 'car_people', v.why
  FROM (VALUES ('payment', 'money between two parties is read by those parties'), ('communication', 'words between two people are read by the people of the car'),
               ('parts_received', 'an order for parts: where they were bought and what was paid')) v (value, why)
ON CONFLICT (field, value) DO NOTHING;

CREATE OR REPLACE FUNCTION viewer_text.timeline_kinds(p_field text, p_read_by text) RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
  SELECT coalesce(array_agg(l.value ORDER BY l.value), '{}') FROM public.timeline_row_labels l WHERE l.field = p_field AND l.read_by = p_read_by
$f$;
COMMENT ON FUNCTION viewer_text.timeline_kinds(text, text) IS 'timeline_rows_by_kind_v1: the values of source or event_type with one label. The read policy on timeline_events asks it once a query.';

-- By the path, not the host: the same file can be reached under more than one.
CREATE OR REPLACE FUNCTION viewer_text.names_our_picture(p_urls text[], p_meta jsonb, p_analysis jsonb DEFAULT NULL) RETURNS boolean
LANGUAGE sql STABLE PARALLEL SAFE AS $f$
  SELECT coalesce(pg_catalog.array_to_string(p_urls, ' ') LIKE '%/storage/v1/%', false) OR coalesce(p_meta::text LIKE '%/storage/v1/%', false)
      OR coalesce(p_analysis::text LIKE '%/storage/v1/%', false)
$f$;
COMMENT ON FUNCTION viewer_text.names_our_picture(text[], jsonb, jsonb) IS 'timeline_rows_by_kind_v1: whether a timeline row holds the address of a file in our own storage: in image_urls, metadata or photo_analysis.';

CREATE OR REPLACE FUNCTION viewer_text.timeline_writer_keys() RETURNS text[]
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$ SELECT '{creator_info,created_by,contributors,who,where,image_maker,uploaded_by,contextual_analysis,user_commitment_score,extracted_metadata,location_coords,location_gps,coordinates,gps_lat,gps_lng}'::text[] $f$;
COMMENT ON FUNCTION viewer_text.timeline_writer_keys() IS 'timeline_rows_by_kind_v1: the metadata keys of a timeline row under which a form or a phone notes who added the line and where their photos were taken.';

CREATE OR REPLACE FUNCTION viewer_text.timeline_holds_back(p_urls text[], p_meta jsonb, p_analysis jsonb DEFAULT NULL) RETURNS boolean
LANGUAGE sql STABLE PARALLEL SAFE AS $f$
  SELECT viewer_text.names_our_picture(p_urls, p_meta, p_analysis) OR coalesce(p_meta ?| viewer_text.timeline_writer_keys() OR p_meta -> 'location' ? 'latitude', false)
$f$;
COMMENT ON FUNCTION viewer_text.timeline_holds_back(text[], jsonb, jsonb) IS 'timeline_rows_by_kind_v1: whether a timeline row, taken whole, holds something that stays with the people of a person''s car, or with whoever wrote the row: a picture address of ours, or what was noted about whoever added the line.';

-- By the columns and tables vehicle_viewer_tied lets people in by. A company counts with somebody of it here: a dealer's import would otherwise make every car it lists a person's.
CREATE OR REPLACE FUNCTION viewer_text.car_is_a_persons(p_vehicle_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
BEGIN
  RETURN EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND coalesce(v.user_id, v.uploaded_by, v.owner_id, v.created_by_user_id) IS NOT NULL)
      OR EXISTS (SELECT 1 FROM public.vehicle_contributors c WHERE c.vehicle_id = p_vehicle_id AND coalesce(c.status, 'active') = 'active'
                    AND c.role = ANY ('{owner,co_owner,restorer,moderator,consigner,mechanic,appraiser,photographer,sales_agent}'))
      OR EXISTS (SELECT 1 FROM public.ownership_verifications o WHERE o.vehicle_id = p_vehicle_id AND o.status = 'approved')
      OR EXISTS (SELECT 1 FROM public.organization_vehicles ov JOIN public.organization_contributors oc ON oc.organization_id = ov.organization_id
                  WHERE ov.vehicle_id = p_vehicle_id AND ov.relationship_type IN ('owner', 'consigner') AND ov.status = 'active' AND ov.linked_by_user_id IS NULL  -- a link the car's own account made is settled above
                    AND oc.status = 'active' AND oc.role IN ('owner', 'co_founder', 'board_member', 'manager', 'employee'));
END $f$;
COMMENT ON FUNCTION viewer_text.car_is_a_persons(uuid) IS 'timeline_rows_by_kind_v1: whether a car has people of its own: an account that holds, loaded or made it, somebody who works on it or has proven it, or a company with people here that owns or consigns it.';

CREATE OR REPLACE FUNCTION viewer_text.asker_is_admin() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
  SELECT EXISTS (SELECT 1 FROM public.admin_users au WHERE au.user_id = (SELECT auth.uid()) AND au.is_active) $f$;
COMMENT ON FUNCTION viewer_text.asker_is_admin() IS 'timeline_rows_by_kind_v1: whether whoever asks is an active admin, whom the tie test lets into every car. The read policy on timeline_events asks it once a query, so an admin''s read of many rows does not ask row by row.';

CREATE OR REPLACE FUNCTION viewer_text.timeline_row_open(p_vehicle_id uuid, p_author uuid, p_source text, p_type text, p_holds_back boolean) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
DECLARE v_source text; v_type_closed boolean;
BEGIN
  SELECT l.read_by INTO v_source FROM public.timeline_row_labels l WHERE l.field = 'source' AND l.value = p_source;
  IF v_source = 'author' THEN RETURN coalesce(auth.role() = 'service_role', false); END IF;  -- the author is let in by the caller of this function
  v_type_closed := EXISTS (SELECT 1 FROM public.timeline_row_labels l WHERE l.field = 'event_type' AND l.value = p_type AND l.read_by = 'car_people');
  IF v_source = 'everyone' AND NOT v_type_closed AND p_holds_back IS NOT TRUE THEN RETURN true; END IF;
  IF p_vehicle_id IS NOT NULL AND public.vehicle_viewer_tied(p_vehicle_id) THEN RETURN true; END IF;
  RETURN v_source IS DISTINCT FROM 'car_people' AND NOT v_type_closed AND p_author IS NULL
     AND NOT viewer_text.car_is_a_persons(p_vehicle_id);
END $f$;
COMMENT ON FUNCTION viewer_text.timeline_row_open(uuid, uuid, text, text, boolean) IS
  'timeline_rows_by_kind_v1: whether the caller reads a timeline row, by its kind''s label. The people of the car read every kind but those labelled author. Pass p_holds_back true where the row goes out whole and holds something back (timeline_holds_back). The row''s author is let in by the caller of this function.';

CREATE OR REPLACE FUNCTION viewer_text.timeline_pictures(p_vehicle_id uuid, p_author uuid, p_urls text[]) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
BEGIN
  IF NOT viewer_text.names_our_picture(p_urls, NULL) OR p_author = (SELECT auth.uid()) OR viewer_text.timeline_row_open(p_vehicle_id, p_author, NULL, NULL, true) THEN RETURN p_urls; END IF;
  RETURN ARRAY(SELECT u.url FROM unnest(p_urls) WITH ORDINALITY u (url, n) WHERE NOT viewer_text.names_our_picture(ARRAY[u.url], NULL) ORDER BY u.n);
END $f$;
COMMENT ON FUNCTION viewer_text.timeline_pictures(uuid, uuid, text[]) IS 'timeline_rows_by_kind_v1: a timeline row''s picture addresses for the caller; on a person''s car, and in a row somebody wrote, a visitor gets those on other sites only.';

CREATE OR REPLACE FUNCTION viewer_text.timeline_meta(p_vehicle_id uuid, p_author uuid, p_meta jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
BEGIN
  IF NOT viewer_text.timeline_holds_back(NULL, p_meta) OR p_author = (SELECT auth.uid()) OR viewer_text.timeline_row_open(p_vehicle_id, p_author, NULL, NULL, true) THEN RETURN p_meta; END IF;
  IF jsonb_typeof(p_meta) <> 'object' THEN RETURN '{}'::jsonb; END IF;
  -- A listing's own place stays; a place written down with the person who added the line, or as a point on the map, goes with them.
  RETURN (SELECT coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) FROM jsonb_each(p_meta) e
           WHERE NOT viewer_text.names_our_picture(ARRAY[e.key], e.value) AND e.key <> ALL (viewer_text.timeline_writer_keys()) AND NOT (e.key = 'location' AND (p_meta ?| viewer_text.timeline_writer_keys() OR e.value ? 'latitude')));
END $f$;
COMMENT ON FUNCTION viewer_text.timeline_meta(uuid, uuid, jsonb) IS 'timeline_rows_by_kind_v1: a timeline row''s metadata for the caller; on a person''s car, and in a row somebody wrote, a visitor gets it without the keys that hold a picture address of ours or say who added the line and where.';

-- The lines of one car for readers that run with the caller's rights and give no picture. It restates the table's read rule, as get_vehicle_profile_data does, except that a
-- line stays when it names a picture of ours, and says how many it names. The service key and the jobs read every line, as on the table.
CREATE OR REPLACE FUNCTION viewer_text.timeline_lines(p_vehicle_id uuid)
RETURNS TABLE (id uuid, vehicle_id uuid, organization_id uuid, event_date date, event_type text, source text, title text, created_at timestamptz, duration_hours numeric, labor_hours numeric,
               mileage_at_event integer, pictures integer, metadata jsonb, user_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
DECLARE
  v_system boolean := coalesce(current_setting('role', true), '') NOT IN ('anon', 'authenticated');
  v_uid uuid := auth.uid();
  v_car_open boolean := EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id))
                        OR public.vehicle_user_has_access(p_vehicle_id, v_uid);
  v_everyone text[] := viewer_text.timeline_kinds('source', 'everyone');
  v_closed_types text[] := viewer_text.timeline_kinds('event_type', 'car_people');
BEGIN
  RETURN QUERY
  SELECT t.id, t.vehicle_id, t.organization_id, t.event_date::date, t.event_type::text, t.source::text, t.title::text, t.created_at, t.duration_hours::numeric, t.labor_hours::numeric,
         t.mileage_at_event::integer, coalesce(array_length(t.image_urls, 1), 0), CASE WHEN v_system OR NOT viewer_text.timeline_holds_back(NULL, t.metadata) THEN t.metadata ELSE viewer_text.timeline_meta(t.vehicle_id, t.user_id, t.metadata) END, t.user_id
    FROM public.timeline_events t
   WHERE t.vehicle_id = p_vehicle_id
     AND (v_system OR t.user_id = v_uid
          OR (v_car_open AND ((t.source = ANY (v_everyone) AND t.event_type <> ALL (v_closed_types))
                              OR viewer_text.timeline_row_open(t.vehicle_id, t.user_id, t.source, t.event_type, false))));
END $f$;
COMMENT ON FUNCTION viewer_text.timeline_lines(uuid) IS 'timeline_rows_by_kind_v1: the timeline rows of one car the caller may read, without a picture address and with the number of pictures. Asked by vehicle_profile_read, get_vehicle_mileage_history, get_vehicle_work_sessions, get_service_vehicles_for_org, timeline_shop_lines and timeline_rows.';

-- The days a shop has lines for, for readers that ask when it last worked on which car.
CREATE OR REPLACE FUNCTION viewer_text.timeline_shop_lines(p_organization_id uuid) RETURNS TABLE (organization_id uuid, vehicle_id uuid, event_date date, user_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
  SELECT l.organization_id, l.vehicle_id, l.event_date, l.user_id
    FROM (SELECT DISTINCT t.vehicle_id FROM public.timeline_events t WHERE t.organization_id = p_organization_id AND t.vehicle_id IS NOT NULL) c
    CROSS JOIN LATERAL viewer_text.timeline_lines(c.vehicle_id) l
   WHERE l.organization_id = p_organization_id
  UNION ALL  -- a line without a car is read by whoever wrote it, as on the table
  SELECT t.organization_id, NULL, t.event_date::date, t.user_id FROM public.timeline_events t WHERE t.organization_id = p_organization_id AND t.vehicle_id IS NULL AND t.user_id = (SELECT auth.uid())
$f$;
COMMENT ON FUNCTION viewer_text.timeline_shop_lines(uuid) IS 'timeline_rows_by_kind_v1: car, day and author of a shop''s timeline rows the caller may read, whatever picture they name. Asked by get_org_page, org_vehicle_contact and user_org_relations.';

-- The rows of one car as a page shows them, for a screen that asks for them alone: those timeline_lines gives, whole, less the addresses of our pictures and the notes on who added them.
CREATE OR REPLACE FUNCTION viewer_text.timeline_rows(p_vehicle_id uuid) RETURNS SETOF public.timeline_events
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
DECLARE r public.timeline_events;
BEGIN
  FOR r IN SELECT t.* FROM viewer_text.timeline_lines(p_vehicle_id) l JOIN public.timeline_events t ON t.id = l.id LOOP
    r.image_urls := viewer_text.timeline_pictures(r.vehicle_id, r.user_id, r.image_urls);
    r.metadata := viewer_text.timeline_meta(r.vehicle_id, r.user_id, r.metadata);
    r.photo_analysis := viewer_text.timeline_meta(r.vehicle_id, r.user_id, r.photo_analysis);
    r.search_vector := NULL;  -- the index's words, of no use to a screen
    RETURN NEXT r;
  END LOOP;
END $f$;
COMMENT ON FUNCTION viewer_text.timeline_rows(uuid) IS 'timeline_rows_by_kind_v1: the timeline rows of one car the caller may read, whole, without the addresses of our pictures and without the notes on who added them where the caller may not have those. Asked by public.vehicle_timeline_rows.';
CREATE OR REPLACE FUNCTION public.vehicle_timeline_rows(p_vehicle_id uuid) RETURNS SETOF public.timeline_events
LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public' AS $f$ SELECT r.* FROM viewer_text.timeline_rows(p_vehicle_id) r $f$;
COMMENT ON FUNCTION public.vehicle_timeline_rows(uuid) IS 'The timeline of one car for a screen: every row the caller may read, as the car page gives it. A person''s pictures come from vehicle_images, not from here. Order, filter and limit it like a table.';

DO $grants$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['timeline_kinds(text,text)', 'names_our_picture(text[],jsonb,jsonb)', 'timeline_writer_keys()', 'timeline_holds_back(text[],jsonb,jsonb)', 'car_is_a_persons(uuid)', 'asker_is_admin()',
                           'timeline_row_open(uuid,uuid,text,text,boolean)', 'timeline_pictures(uuid,uuid,text[])', 'timeline_meta(uuid,uuid,jsonb)', 'timeline_lines(uuid)', 'timeline_shop_lines(uuid)', 'timeline_rows(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION viewer_text.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION viewer_text.%s TO service_role', f);
  END LOOP;
  -- A policy runs as whoever reads the table, and so do the readers that ask for lines.
  GRANT EXECUTE ON FUNCTION viewer_text.timeline_kinds(text, text), viewer_text.names_our_picture(text[], jsonb, jsonb), viewer_text.timeline_writer_keys(), viewer_text.timeline_holds_back(text[], jsonb, jsonb),
    viewer_text.asker_is_admin(), viewer_text.timeline_row_open(uuid, uuid, text, text, boolean), viewer_text.timeline_lines(uuid), viewer_text.timeline_shop_lines(uuid), viewer_text.timeline_rows(uuid) TO anon, authenticated;
  REVOKE ALL ON FUNCTION public.vehicle_timeline_rows(uuid) FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION public.vehicle_timeline_rows(uuid) TO anon, authenticated, service_role;
END $grants$;

-- The readers. Three run as their owner, where the policy does not reach; the others run with the caller's rights and would lose the line of a photo row with its picture. All are patched
-- in the live text, so what others changed there stays. get_vehicle_profile_data answers NULL when anything inside it fails, which would empty every car page without an error. So the
-- readers are asked for one car with an open line before this block ends: a missing answer undoes the block. They come before the policies: each statement here commits by itself,
-- and a page that asked the table under the new rule with its old text would show, for that moment, fewer lines than before or after.
DO $readers$
DECLARE r record; v_def text; v_new text; v_car uuid; v_page jsonb; v_phone boolean := false;
BEGIN
  SELECT t.vehicle_id INTO v_car FROM public.timeline_events t JOIN public.vehicles v ON v.id = t.vehicle_id
   WHERE v.is_public AND v.deleted_at IS NULL AND coalesce(v.user_id, v.uploaded_by, v.owner_id) IS NULL
     AND t.source = ANY (viewer_text.timeline_kinds('source', 'everyone')) AND t.event_type <> ALL (viewer_text.timeline_kinds('event_type', 'car_people')) LIMIT 1;
  IF public.get_vehicle_profile_data(v_car) IS NULL THEN
    v_car := NULL;
    RAISE WARNING 'timeline_rows_by_kind: found no car with an open line to try the patched readers on';
  ELSE
    BEGIN v_phone := public.vehicle_profile_read(v_car) IS NOT NULL; EXCEPTION WHEN OTHERS THEN RAISE WARNING 'timeline_rows_by_kind: vehicle_profile_read did not answer for % before its patch: %', v_car, SQLERRM; END;
  END IF;
  FOR r IN SELECT x.f, array_agg(x.anchor ORDER BY x.n) AS anchors, array_agg(x.instead ORDER BY x.n) AS insteads
             FROM (VALUES
      (1, 'public.get_vehicle_profile_data(uuid)', E'event_date, image_urls,\n               metadata, created_at, updated_at',
          E'event_date, viewer_text.timeline_pictures(vehicle_id, user_id, image_urls) AS image_urls /* timeline_kinds_v1 */, coalesce(cardinality(image_urls), 0) AS pictures,\n               viewer_text.timeline_meta(vehicle_id, user_id, metadata) AS metadata, created_at, updated_at'),
      (2, 'public.get_vehicle_profile_data(uuid)', E'OR user_id = v_uid)\n        ORDER BY event_date DESC\n        LIMIT 100',
          E'OR user_id = v_uid)\n          -- timeline_kinds_v1: timeline_events_kind_read restated; the line of a photo row stays, its pictures come from vehicle_images.\n          AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        ORDER BY event_date DESC\n        LIMIT 100'),
      (3, 'public.get_vehicle_profile_data(uuid)', E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service',
          E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        AND (v_service'),
      (4, 'public.get_vehicle_profile_data(uuid)', E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service',
          E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        AND (v_service'),
      (5, 'public.vehicle_graph_edges(uuid)', E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    GROUP BY 1',
          E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    WHERE (e.user_id = (SELECT auth.uid()) OR viewer_text.timeline_row_open(e.vehicle_id, e.user_id, e.source, e.event_type, false)) /* timeline_kinds_v1 */\n    GROUP BY 1'),
      (6, 'public.vehicle_profile_read(uuid)', 'SELECT event_date, event_type, created_at FROM public.timeline_events WHERE vehicle_id = p_vehicle_id',
          'SELECT event_date, event_type, created_at FROM viewer_text.timeline_lines(p_vehicle_id) /* timeline_kinds_v1 */'),
      (7, 'public.get_vehicle_mileage_history(uuid)', E'FROM timeline_events te\n  WHERE te.vehicle_id = p_vehicle_id\n    AND te.mileage_at_event IS NOT NULL',
          E'FROM viewer_text.timeline_lines(p_vehicle_id) te /* timeline_kinds_v1 */\n  WHERE te.mileage_at_event IS NOT NULL'),
      (8, 'public.get_service_vehicles_for_org(uuid)', 'ELSE COALESCE(array_length(te.image_urls, 1), 0)', 'ELSE te.pictures'),
      (9, 'public.get_service_vehicles_for_org(uuid)', E'FROM timeline_events te\n    JOIN service_vehicles sv ON sv.vehicle_id = te.vehicle_id\n',
          E'FROM service_vehicles sv\n    CROSS JOIN LATERAL viewer_text.timeline_lines(sv.vehicle_id) te /* timeline_kinds_v1 */\n'),
      (10, 'public.get_org_page(uuid,timestamptz,integer)', E'FROM timeline_events te\n        WHERE te.organization_id = p_org_id AND te.vehicle_id IS NOT NULL',
          E'FROM viewer_text.timeline_shop_lines(p_org_id) te /* timeline_kinds_v1 */\n        WHERE te.vehicle_id IS NOT NULL'),
      (11, 'public.org_vehicle_contact(uuid,timestamptz,double precision,integer)', E'FROM timeline_events te\n    WHERE te.organization_id = p_org_id\n      AND te.vehicle_id IS NOT NULL',
          E'FROM viewer_text.timeline_shop_lines(p_org_id) te /* timeline_kinds_v1 */\n    WHERE te.vehicle_id IS NOT NULL'),
      (12, 'public.user_org_relations(uuid,timestamptz)', E'FROM timeline_events te\n    JOIN m USING (organization_id)\n',
          E'FROM m CROSS JOIN LATERAL viewer_text.timeline_shop_lines(m.organization_id) te /* timeline_kinds_v1 */\n'),
      (13, 'public.get_vehicle_work_sessions(uuid)', E'WITH work_sessions AS (\n',
          E'WITH lines AS MATERIALIZED (  -- timeline_kinds_v1: the lines the asker may read, asked for once\n    SELECT l.event_date, l.labor_hours FROM viewer_text.timeline_lines(p_vehicle_id) l WHERE l.labor_hours IS NOT NULL\n  ), work_sessions AS (\n'),
      (14, 'public.get_vehicle_work_sessions(uuid)', E'FROM timeline_events te\n         WHERE te.vehicle_id = p_vehicle_id\n           AND DATE(te.event_date)',
          E'FROM lines te\n         WHERE DATE(te.event_date)'),
      (15, 'public.vehicle_price_signal(uuid[])', E'WHERE vehicle_id = ANY(vehicle_ids)\n    AND (event_type IN (',
          E'WHERE vehicle_id = ANY(vehicle_ids)\n    AND (user_id = (SELECT auth.uid()) OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false)) /* timeline_kinds_v1 */\n    AND (event_type IN (')) x (n, f, anchor, instead)
            GROUP BY x.f LOOP
    v_def := pg_get_functiondef(to_regprocedure(r.f));
    IF position('timeline_kinds_v1' IN v_def) > 0 THEN CONTINUE; END IF;
    v_new := v_def;
    FOR i IN 1..cardinality(r.anchors) LOOP
      IF position(r.anchors[i] IN v_new) = 0 THEN RAISE EXCEPTION 'timeline_rows_by_kind: % lost the line of patch % between the check and the patch', r.f, i; END IF;
      v_new := replace(v_new, r.anchors[i], r.insteads[i]);
    END LOOP;
    EXECUTE v_new;
  END LOOP;
  IF v_car IS NOT NULL THEN
    v_page := public.get_vehicle_profile_data(v_car)::jsonb;
    IF v_page IS NULL OR jsonb_array_length(v_page -> 'timeline_events') = 0 OR public.vehicle_graph_edges(v_car) IS NULL THEN
      RAISE EXCEPTION 'timeline_rows_by_kind: a patched reader no longer answers for a car with an open line; the patch is undone';
    END IF;
    IF public.get_vehicle_mileage_history(v_car) IS NULL OR (v_phone AND public.vehicle_profile_read(v_car) IS NULL) THEN
      RAISE EXCEPTION 'timeline_rows_by_kind: the phone''s page or the mileage history no longer answers for a car with an open line; the patch is undone';
    END IF;
  END IF;
  IF v_car IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.vehicle_timeline_rows(v_car)) THEN RAISE EXCEPTION 'timeline_rows_by_kind: vehicle_timeline_rows gives no row for a car with an open line'; END IF;
  -- Nobody's shop and nobody's page: that the texts still read.
  PERFORM count(*) FROM public.get_service_vehicles_for_org(gen_random_uuid()), public.org_vehicle_contact(gen_random_uuid(), now()), public.get_vehicle_work_sessions(v_car), public.vehicle_price_signal(ARRAY[v_car]);
  PERFORM public.get_org_page(gen_random_uuid(), now(), 1), public.user_org_relations(gen_random_uuid(), now());
END $readers$;

DO $policy$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      LOCK TABLE public.timeline_events, public.vehicle_timeline IN ACCESS EXCLUSIVE MODE;
      DROP POLICY IF EXISTS timeline_events_kind_read ON public.timeline_events;
      CREATE POLICY timeline_events_kind_read ON public.timeline_events AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING ((SELECT viewer_text.asker_is_admin())
               OR (source = ANY ((SELECT viewer_text.timeline_kinds('source', 'everyone'))::text[])
                AND event_type <> ALL ((SELECT viewer_text.timeline_kinds('event_type', 'car_people'))::text[])
                AND NOT viewer_text.timeline_holds_back(image_urls, metadata, photo_analysis))
               OR user_id = (SELECT auth.uid())
               OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, viewer_text.timeline_holds_back(image_urls, metadata, photo_analysis)));
      DROP POLICY IF EXISTS vehicle_timeline_kind_read ON public.vehicle_timeline;
      CREATE POLICY vehicle_timeline_kind_read ON public.vehicle_timeline AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING ((SELECT viewer_text.asker_is_admin())
               OR creator_id = (SELECT auth.uid())
               OR viewer_text.timeline_row_open(vehicle_id, creator_id, source::text, event_type::text, viewer_text.timeline_holds_back(NULL, metadata)));
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $policy$;

-- The readers whose copy of the read rule is recorded: both now ask for the kind too.
DO $copies$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  c_note CONSTANT text := ' | 20261231062500 adds timeline_events_kind_read, restated through viewer_text.timeline_row_open';
  v_without text; v_live text;
BEGIN
  SELECT h.policy_hash INTO v_without FROM public.private_row_policy_hash('timeline_events', c_filter || $q$ AND p.policyname <> 'timeline_events_kind_read'$q$) h;
  SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('timeline_events', c_filter) h;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = v_live, recorded_at = now(), note = replace(c.note, c_note, '') || c_note
   WHERE c.relation = 'timeline_events' AND c.policy_filter = c_filter AND c.active AND c.recorded_hash = v_without AND v_without <> v_live;
  -- The watch looks a recorded reader up in public, so the line reader stands here under the name of the page that asks it.
  INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, note, owner_lane)
  SELECT 'vehicle_profile_read(uuid)', x.relation, c_filter, h.policy_hash, x.note, 'timeline-rows'
    FROM (VALUES ('timeline_events', 'through viewer_text.timeline_lines, which restates who reads a line of a car, by its label; not the test for pictures, whose number alone it gives'),
                 ('vehicles', 'through viewer_text.timeline_lines, which restates whose lines are read: a car anyone may open (vehicle_publicly_readable), or one the caller is let into')) x (relation, note),
         LATERAL public.private_row_policy_hash(x.relation, c_filter) h
  ON CONFLICT (reader, relation, policy_filter) DO NOTHING;
END $copies$;

-- The proof of a sale on a shop's page: the label is asked in the join, so the sale itself stays.
DO $sold$
DECLARE v_def text := pg_get_viewdef('public.sold_vehicle_proof'::regclass);
BEGIN
  IF position('viewer_text.timeline_row_open' IN v_def) = 0 THEN
    EXECUTE 'CREATE OR REPLACE VIEW public.sold_vehicle_proof WITH (security_barrier = true) AS ' || replace(v_def, $q$((te.vehicle_id = ov.vehicle_id) AND (te.event_type = 'sale'::text))$q$,
      $q$((te.vehicle_id = ov.vehicle_id) AND (te.event_type = 'sale'::text) AND ((te.user_id = (SELECT auth.uid())) OR viewer_text.timeline_row_open(te.vehicle_id, te.user_id, te.source, te.event_type, false)))$q$);
  END IF;
END $sold$;

-- A comparison over the hours of a job: it answers for the job's table, by the reader's own rights.
ALTER VIEW public.labor_rate_comparison SET (security_invoker = true);
-- Finds no table (its search_path is empty), so it answers nobody. Whoever repairs it gets a search that follows the policies.
ALTER FUNCTION public.search_timeline_events_fulltext(text, integer) SECURITY INVOKER;

DO $verify$
BEGIN
  IF (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.permissive = 'RESTRICTIVE' AND p.cmd = 'SELECT' AND p.roles @> '{anon,authenticated}'::name[]
        AND (p.tablename, p.policyname) IN (('timeline_events', 'timeline_events_kind_read'), ('vehicle_timeline', 'vehicle_timeline_kind_read'))) <> 2
     OR NOT (SELECT bool_and(c.relrowsecurity) FROM pg_class c WHERE c.oid IN ('public.timeline_events'::regclass, 'public.vehicle_timeline'::regclass, 'public.timeline_row_labels'::regclass))
     OR EXISTS (SELECT 1 FROM (VALUES ('public.get_vehicle_profile_data(uuid)', 5), ('public.vehicle_graph_edges(uuid)', 1), ('public.vehicle_profile_read(uuid)', 1), ('public.get_vehicle_mileage_history(uuid)', 1),
      ('public.get_service_vehicles_for_org(uuid)', 1), ('public.get_org_page(uuid,timestamptz,integer)', 1), ('public.org_vehicle_contact(uuid,timestamptz,double precision,integer)', 1),
      ('public.user_org_relations(uuid,timestamptz)', 1), ('public.get_vehicle_work_sessions(uuid)', 1), ('public.vehicle_price_signal(uuid[])', 1)) x (f, calls) JOIN pg_proc p ON p.oid = x.f::regprocedure
                 WHERE position('timeline_kinds_v1' IN p.prosrc) = 0 OR regexp_count(p.prosrc, 'viewer_text\.timeline_') < x.calls)
     OR position('viewer_text.timeline_row_open' IN pg_get_viewdef('public.sold_vehicle_proof'::regclass)) = 0
     OR (SELECT c.reloptions FROM pg_class c WHERE c.oid = 'public.sold_vehicle_proof'::regclass) IS DISTINCT FROM ARRAY['security_barrier=true']
     OR NOT has_function_privilege('anon', 'viewer_text.timeline_row_open(uuid,uuid,text,text,boolean)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'viewer_text.timeline_row_open(uuid,uuid,text,text,boolean)', 'EXECUTE')
     OR NOT has_function_privilege('anon', 'viewer_text.timeline_lines(uuid)', 'EXECUTE') OR NOT has_function_privilege('authenticated', 'viewer_text.timeline_lines(uuid)', 'EXECUTE')
     OR NOT has_function_privilege('anon', 'public.vehicle_timeline_rows(uuid)', 'EXECUTE') OR NOT has_function_privilege('authenticated', 'public.vehicle_timeline_rows(uuid)', 'EXECUTE')
     OR has_table_privilege('anon', 'public.timeline_row_labels', 'SELECT') OR has_table_privilege('authenticated', 'public.timeline_row_labels', 'SELECT') THEN
    RAISE EXCEPTION 'timeline_rows_by_kind: a policy, a patch or a grant is not as expected';
  END IF;
END $verify$;

-- The filters name the kinds themselves instead of asking the label or the functions above: a label that was emptied would otherwise leave the line nothing to look at. The line on the
-- car page takes one car a run and leaves out the cars with the most photos, whose page can take seconds when nothing of it is in memory; the first two lines still read their rows.
INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter, sample_size, reader, reader_ids, audiences)
VALUES
  (69, 'timeline_events', 'id', 'user', 'source', 'timeline-rows', 'a row drawn from a person''s papers is read by the people of that car',
   $q$x.vehicle_id IN (SELECT v.id FROM public.vehicles v WHERE v.user_id IS NOT NULL AND v.is_public AND v.deleted_at IS NULL) AND x.source = ANY ('{receipt,receipt_upload,receipt_extraction,document_upload,invoice,work_order,work_order_payments,manual,owner_request_2026-11-02}') AND concat(x.image_urls, x.metadata, x.photo_analysis) NOT LIKE '%/storage/v1/%'$q$,
   10, '', NULL, '{anon,authenticated}'),
  (70, 'timeline_events', 'id', 'user', 'image_urls', 'timeline-rows', 'on a person''s car, a row that names a picture in our storage is read by the people of that car',
   $q$x.vehicle_id IN (SELECT v.id FROM public.vehicles v WHERE v.user_id IS NOT NULL AND v.is_public AND v.deleted_at IS NULL) AND x.source <> ALL ('{receipt,receipt_upload,receipt_extraction,document_upload,invoice,work_order,work_order_payments,manual,owner_request_2026-11-02}') AND x.image_urls::text LIKE '%/storage/v1/%'$q$,
   10, '', NULL, '{anon,authenticated}'),
  (71, 'timeline_events', 'vehicle_id', 'user', 'source', 'timeline-rows', 'definer reader: the car page''s timeline gives a visitor no line drawn from a person''s papers, no picture address of ours and nothing noted about whoever added a line',
   $q$x.vehicle_id = (SELECT c.id FROM (SELECT v.id, row_number() OVER (ORDER BY v.id) - 1 AS n, count(*) OVER () AS cars FROM public.vehicles v WHERE v.user_id IS NOT NULL AND v.is_public AND v.deleted_at IS NULL AND coalesce(v.image_count, 0) < 1300 AND EXISTS (SELECT 1 FROM public.timeline_events t WHERE t.vehicle_id = v.id AND (t.source = ANY ('{receipt,receipt_upload,receipt_extraction,document_upload,invoice,work_order,work_order_payments,manual,owner_request_2026-11-02}') OR t.image_urls::text LIKE '%/storage/v1/%'))) c WHERE c.n = (extract(epoch FROM now())::bigint / 14400) % c.cars)$q$,
   1, 'get_vehicle_profile_data',
   $q$$.timeline_events[*] ? (@.source == "receipt" || @.source == "receipt_upload" || @.source == "receipt_extraction" || @.source == "document_upload" || @.source == "invoice" || @.source == "work_order" || @.source == "work_order_payments" || @.source == "manual" || @.source == "owner_request_2026-11-02" || @.event_type == "payment" || @.event_type == "communication" || @.source like_regex "^(whatsapp_ingest|call_history|imessage_thread|apple_health)" || exists(@.image_urls[*] ? (@ like_regex "/storage/v1/")) || exists(@.metadata.creator_info) || exists(@.metadata.created_by) || exists(@.metadata.contributors) || exists(@.metadata.extracted_metadata) || exists(@.metadata.contextual_analysis) || exists(@.metadata.** ? (@ like_regex "/storage/v1/")))$q$,
   '{anon}'),
  (72, 'vehicle_timeline', 'id', 'user', 'source', 'timeline-rows', 'a line drawn from a job''s order or its payments is read by the people of that car',
   $q$x.source = ANY ('{work_orders,work_order_payments}') OR x.event_type = 'payment'$q$, 10, '', NULL, '{anon,authenticated}'),
  (77, 'timeline_events', 'id', 'user', 'event_type', 'timeline-rows', 'the same on a car whose person stands in owner_id alone',
   $q$x.vehicle_id IN (SELECT v.id FROM public.vehicles v WHERE v.owner_id IS NOT NULL AND v.user_id IS NULL AND v.is_public AND v.deleted_at IS NULL) AND x.image_urls::text LIKE '%/storage/v1/%'$q$,
   10, '', NULL, '{anon,authenticated}'),
  (78, 'timeline_events', 'id', 'user', 'title', 'timeline-rows', 'the same on a car that is a person''s through vehicle_contributors alone',
   $q$x.vehicle_id IN (SELECT v.id FROM public.vehicle_contributors c JOIN public.vehicles v ON v.id = c.vehicle_id WHERE coalesce(c.status, 'active') = 'active' AND c.role = ANY ('{owner,co_owner,restorer,moderator,consigner,mechanic,appraiser,photographer,sales_agent}') AND v.user_id IS NULL AND v.owner_id IS NULL AND v.uploaded_by IS NULL AND v.is_public AND v.deleted_at IS NULL) AND x.image_urls::text LIKE '%/storage/v1/%'$q$,
   10, '', NULL, '{anon,authenticated}'),
  (81, 'timeline_events', 'id', 'user', 'created_at', 'timeline-rows', 'an open line of a person''s car names no picture of ours in a column the read rule does not look at; there is none, so this line has nothing to read',
   $q$x.vehicle_id IN (SELECT v.id FROM public.vehicles v WHERE v.user_id IS NOT NULL AND v.is_public AND v.deleted_at IS NULL) AND x.source <> ALL ('{receipt,receipt_upload,receipt_extraction,document_upload,invoice,work_order,work_order_payments,manual,owner_request_2026-11-02}') AND concat(x.description, x.receipt_data, x.parts_used, x.verification_documents, x.warranty_info, x.location_name, x.location_address) LIKE '%/storage/v1/%'$q$,
   10, '', NULL, '{anon,authenticated}'),
  (82, 'timeline_events', 'vehicle_id', 'user', 'source', 'timeline-rows', 'definer reader: the lines a screen asks for by themselves, as line 71 has it for the car page',
   $q$x.vehicle_id = (SELECT c.id FROM (SELECT v.id, row_number() OVER (ORDER BY v.id) - 1 AS n, count(*) OVER () AS cars FROM public.vehicles v WHERE v.user_id IS NOT NULL AND v.is_public AND v.deleted_at IS NULL AND EXISTS (SELECT 1 FROM public.timeline_events t WHERE t.vehicle_id = v.id AND (t.source = ANY ('{receipt,receipt_upload,receipt_extraction,document_upload,invoice,work_order,work_order_payments,manual,owner_request_2026-11-02}') OR t.image_urls::text LIKE '%/storage/v1/%'))) c WHERE c.n = (extract(epoch FROM now())::bigint / 14400) % c.cars)$q$,
   1, 'vehicle_timeline_rows', $q$$ ? (@.source == "receipt" || @.source == "receipt_upload" || @.source == "receipt_extraction" || @.source == "document_upload" || @.source == "invoice" || @.source == "work_order" || @.source == "work_order_payments" || @.source == "manual" || @.source == "owner_request_2026-11-02" || @.event_type == "payment" || @.event_type == "communication" || @.source like_regex "^(whatsapp_ingest|call_history|imessage_thread|apple_health)" || exists(@.image_urls[*] ? (@ like_regex "/storage/v1/")) || exists(@.metadata.creator_info) || exists(@.metadata.created_by) || exists(@.metadata.contributors) || exists(@.metadata.extracted_metadata) || exists(@.metadata.contextual_analysis) || exists(@.metadata.** ? (@ like_regex "/storage/v1/")))$q$, '{anon}')
ON CONFLICT (relation, subject_kind, subject_column, reader) DO NOTHING;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES
  ('timeline-kinds-have-a-label', 'Every source that wrote a timeline row on a person''s car has a label that says who reads it.',
   $q$SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.timeline_row_labels l WHERE l.field = 'source' AND l.value = k.source)) AS left_n, count(*) AS of_n
        FROM (SELECT DISTINCT t.source FROM public.timeline_events t WHERE t.vehicle_id IN (SELECT v.id FROM public.vehicles v WHERE v.user_id IS NOT NULL UNION SELECT v.id FROM public.vehicles v WHERE v.owner_id IS NOT NULL)
                AND t.source <> ALL ('{test_source,History File (OCR),recovery_2026-05-01}')) k$q$, 'supabase/migrations/20261231062500_timeline_rows_by_kind.sql', 0),
  ('timeline-kinds-patches-in-place', 'The ten readers and the view this work patched in place still carry every patch.',
   $q$SELECT count(*) FILTER (WHERE coalesce(regexp_count(y.def, 'viewer_text\.timeline_'), 0) < y.calls) AS left_n, count(*) AS of_n
        FROM (SELECT p.prosrc AS def, x.calls FROM (VALUES ('public.get_vehicle_profile_data(uuid)', 5), ('public.vehicle_graph_edges(uuid)', 1), ('public.vehicle_profile_read(uuid)', 1), ('public.get_vehicle_mileage_history(uuid)', 1),
      ('public.get_service_vehicles_for_org(uuid)', 1), ('public.get_org_page(uuid,timestamptz,integer)', 1), ('public.org_vehicle_contact(uuid,timestamptz,double precision,integer)', 1),
      ('public.user_org_relations(uuid,timestamptz)', 1), ('public.get_vehicle_work_sessions(uuid)', 1), ('public.vehicle_price_signal(uuid[])', 1)) x (f, calls) LEFT JOIN pg_catalog.pg_proc p ON p.oid = to_regprocedure(x.f)
              UNION ALL SELECT pg_get_viewdef(to_regclass('public.sold_vehicle_proof')), 1) y$q$, 'supabase/migrations/20261231062500_timeline_rows_by_kind.sql', 0)
ON CONFLICT (key) DO NOTHING;

RESET lock_timeout;
RESET statement_timeout;
