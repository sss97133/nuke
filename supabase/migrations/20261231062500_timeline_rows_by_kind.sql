-- Who reads a timeline row is a label on its kind.
--
-- The owner, 2026-12-30: "if you find a phone number, rather than calling it private information it first has to be categorized [...] then its as simple as
-- labeling that with rls or sql to display of hide that data"; "the data coming from a user is user source data so it can be rls protected immediately right
-- there". His rule for work, 2026-10-18 (docs/library/technical/work-order-intelligence.md): job data and prices are open, money between two parties is
-- theirs, names of private people are withheld.
--
-- timeline_events (1.35M rows, 85 sources, counted 2026-12-30) and vehicle_timeline (72 rows) hold both: lines copied from public pages, and lines drawn
-- from what a person gave. One table now says which is which, and both tables, the page's reader and the graph's reader ask it:
--
--   timeline_row_labels(field, value, read_by)   field: source | event_type      read_by: everyone | car_people
--
--   a kind labelled car_people (a receipt, an invoice, a payment, words between two people) is read by the people of the car;
--   a kind labelled everyone is read by everyone;
--   a kind nobody labelled is read by everyone only while neither the row nor the car belongs to a person. A new kind on a person's car stays with them
--   until somebody labels it.
--
-- Pictures. A timeline row stores copies of picture addresses (image_urls, metadata, photo_analysis). Whether a visitor may see a picture is decided on
-- vehicle_images and changes there; the copy does not follow. So on a person's car the table gives a visitor no row that names a picture in our own storage,
-- and the page's reader gives the line without the picture. Pictures are read from vehicle_images. Cars without a person (listing imports) and pictures on
-- other sites are as before.
--
-- Not changed: the five sources only their author reads (timeline_events_private_source_read), who may write, any stored row.
-- Cost, on a local copy with 1.35M made-up rows: the page of a car with 1,500 timeline rows 6 -> 23 ms, any other car's page and a table read by car under 1 ms.
-- Undo: supabase/rollbacks/20261231062500_timeline_rows_by_kind_down.sql. Contract: supabase/sql/test_timeline_rows_by_kind.sql.

SET statement_timeout = '60s';
SET lock_timeout = '5s';

-- Everything this file stands on is checked before the first change.
DO $guard$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  r record; v_def text; v_live text;
BEGIN
  IF to_regnamespace('viewer_text') IS NULL OR NOT has_schema_privilege('anon', 'viewer_text', 'USAGE') OR NOT has_schema_privilege('authenticated', 'viewer_text', 'USAGE')
     OR to_regprocedure('public.vehicle_viewer_tied(uuid)') IS NULL OR to_regclass('public.vehicle_timeline') IS NULL OR to_regclass('public.vehicle_timeline_events') IS NULL
     OR to_regclass('public.labor_rate_comparison') IS NULL OR to_regprocedure('public.search_timeline_events_fulltext(text,integer)') IS NULL
     OR to_regclass('public.private_row_probes') IS NULL OR to_regclass('public.private_row_policy_copies') IS NULL THEN
    RAISE EXCEPTION 'timeline_rows_by_kind: the viewer_text schema, vehicle_viewer_tied(uuid), vehicle_timeline, vehicle_timeline_events, labor_rate_comparison, search_timeline_events_fulltext(text,integer), private_row_probes and private_row_policy_copies must be live first';
  END IF;
  FOR r IN SELECT * FROM (VALUES
      ('public.get_vehicle_profile_data(uuid)', E'event_date, image_urls,\n               metadata, created_at, updated_at'),
      ('public.get_vehicle_profile_data(uuid)', E'OR user_id = v_uid)\n        ORDER BY event_date DESC\n        LIMIT 100'),
      ('public.get_vehicle_profile_data(uuid)', E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service'),
      ('public.get_vehicle_profile_data(uuid)', E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service'),
      ('public.vehicle_graph_edges(uuid)', E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    GROUP BY 1')) x (f, anchor) LOOP
    IF to_regprocedure(r.f) IS NULL THEN RAISE EXCEPTION 'timeline_rows_by_kind: % is not live', r.f; END IF;
    v_def := pg_get_functiondef(to_regprocedure(r.f));
    IF position('timeline_kinds_v1' IN v_def) = 0 AND (length(v_def) - length(replace(v_def, r.anchor, ''))) <> length(r.anchor) THEN
      RAISE EXCEPTION 'timeline_rows_by_kind: % no longer holds, once, the line this patch stands on (%); read the live text and rebuild the patch', r.f, split_part(r.anchor, E'\n', 1);
    END IF;
  END LOOP;
  -- The page's reader repeats this table's read rule. Its recorded copy has to be in step before a policy is added, or the watch would be told it is.
  IF NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = 'timeline_events' AND p.policyname = 'timeline_events_kind_read') THEN
    SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('timeline_events', c_filter) h;
    IF EXISTS (SELECT 1 FROM public.private_row_policy_copies c WHERE c.relation = 'timeline_events' AND c.policy_filter = c_filter AND c.active AND c.recorded_hash <> v_live) THEN
      RAISE EXCEPTION 'timeline_rows_by_kind: the read policies of timeline_events changed since a reader''s copy of them was recorded; re-read that reader first';
    END IF;
  END IF;
END $guard$;

CREATE TABLE IF NOT EXISTS public.timeline_row_labels (
  field text NOT NULL CHECK (field IN ('source', 'event_type')),
  value text NOT NULL CHECK (value <> '' AND value = btrim(value)),
  read_by text NOT NULL CHECK (read_by IN ('everyone', 'car_people')),
  why text NOT NULL CHECK (length(btrim(why)) >= 12),
  labelled_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (field, value));
ALTER TABLE public.timeline_row_labels ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.timeline_row_labels FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.timeline_row_labels TO service_role;
COMMENT ON TABLE public.timeline_row_labels IS
  'timeline_rows_by_kind_v1: who reads a timeline row, by its kind. Grain: one value of source or event_type (timeline_events, vehicle_timeline). read_by everyone: open. car_people: only the people of the car (vehicle_viewer_tied) and the row''s author. A kind without a row here is open only while neither the row nor its car belongs to a person. Change a label to show or hide every row of that kind. Read by viewer_text.timeline_row_open and viewer_text.timeline_kinds.';
COMMENT ON COLUMN public.timeline_row_labels.field IS 'The column of the timeline row the label is about: source or event_type. A closed event_type closes the row whatever its source.';
COMMENT ON COLUMN public.timeline_row_labels.value IS 'The value as it stands in that column, spelled exactly so.';
COMMENT ON COLUMN public.timeline_row_labels.read_by IS 'everyone or car_people.';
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
    ('everyone', 'a line about photos or work on a car; job data is open, and the pictures come from vehicle_images',
     ARRAY['photo_upload', 'User Upload', 'user_upload', 'Dropbox Import', 'drop-folder', 'iphoto', 'iphoto_intake', 'backfill', 'user_input', 'Manual Entry', 'manual_edit', 'work_session',
           'work_sessions', 'session_detector', 'forensic_image_bundle', 'AI-generated work log from shop images', 'ai_consolidated', 'ai_agent_detected', 'photo_analysis', 'AI Vision',
           'AI Vision OCR', 'gopro_timelapse', 'owner']),
    ('everyone', 'a line the system wrote about its own record of the car', ARRAY['system', 'system_merge']),
    ('car_people', 'drawn from a paper a person gave: a receipt, an invoice or another document', ARRAY['receipt', 'receipt_upload', 'receipt_extraction', 'document_upload', 'invoice']),
    ('car_people', 'drawn from a job''s order or its payments: it names the parties and what passed between them', ARRAY['work_order', 'work_orders', 'work_order_payments']),
    ('car_people', 'typed by hand from the running of a job or a sale: names, charges and what was agreed', ARRAY['manual']),
    ('car_people', 'what a person told an agent about their own car, as with vehicle_statements', ARRAY['owner_request_2026-11-02'])) x (read_by, why, list)
  CROSS JOIN LATERAL unnest(x.list) s (value)
UNION ALL
SELECT 'event_type', v.value, 'car_people', v.why
  FROM (VALUES ('payment', 'money between two parties is read by those parties'), ('communication', 'words between two people are read by the people of the car')) v (value, why)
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

CREATE OR REPLACE FUNCTION viewer_text.timeline_row_open(p_vehicle_id uuid, p_author uuid, p_source text, p_type text, p_our_picture boolean) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
DECLARE v_source text; v_type_closed boolean;
BEGIN
  SELECT l.read_by INTO v_source FROM public.timeline_row_labels l WHERE l.field = 'source' AND l.value = p_source;
  v_type_closed := EXISTS (SELECT 1 FROM public.timeline_row_labels l WHERE l.field = 'event_type' AND l.value = p_type AND l.read_by = 'car_people');
  IF v_source = 'everyone' AND NOT v_type_closed AND p_our_picture IS NOT TRUE THEN RETURN true; END IF;
  IF p_vehicle_id IS NOT NULL AND public.vehicle_viewer_tied(p_vehicle_id) THEN RETURN true; END IF;
  RETURN v_source IS DISTINCT FROM 'car_people' AND NOT v_type_closed AND p_author IS NULL
     AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND coalesce(v.user_id, v.uploaded_by, v.owner_id) IS NOT NULL);
END $f$;
COMMENT ON FUNCTION viewer_text.timeline_row_open(uuid, uuid, text, text, boolean) IS
  'timeline_rows_by_kind_v1: whether the caller reads a timeline row, by its kind''s label. The people of the car read every kind. Pass p_our_picture true where the row goes out with the picture addresses it holds. The row''s author is let in by the caller of this function.';

CREATE OR REPLACE FUNCTION viewer_text.timeline_pictures(p_vehicle_id uuid, p_author uuid, p_urls text[]) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
BEGIN
  IF NOT viewer_text.names_our_picture(p_urls, NULL) OR p_author = (SELECT auth.uid()) OR viewer_text.timeline_row_open(p_vehicle_id, p_author, NULL, NULL, true) THEN RETURN p_urls; END IF;
  RETURN ARRAY(SELECT u.url FROM unnest(p_urls) WITH ORDINALITY u (url, n) WHERE NOT viewer_text.names_our_picture(ARRAY[u.url], NULL) ORDER BY u.n);
END $f$;
COMMENT ON FUNCTION viewer_text.timeline_pictures(uuid, uuid, text[]) IS 'timeline_rows_by_kind_v1: a timeline row''s picture addresses for the caller; on a person''s car a visitor gets those on other sites only.';

CREATE OR REPLACE FUNCTION viewer_text.timeline_meta(p_vehicle_id uuid, p_author uuid, p_meta jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $f$
BEGIN
  IF NOT viewer_text.names_our_picture(NULL, p_meta) OR p_author = (SELECT auth.uid()) OR viewer_text.timeline_row_open(p_vehicle_id, p_author, NULL, NULL, true) THEN RETURN p_meta; END IF;
  IF jsonb_typeof(p_meta) <> 'object' THEN RETURN '{}'::jsonb; END IF;
  RETURN (SELECT coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) FROM jsonb_each(p_meta) e WHERE NOT viewer_text.names_our_picture(NULL, e.value));
END $f$;
COMMENT ON FUNCTION viewer_text.timeline_meta(uuid, uuid, jsonb) IS 'timeline_rows_by_kind_v1: a timeline row''s metadata for the caller; on a person''s car a visitor gets it without the keys that hold a picture address of ours.';

DO $grants$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['timeline_kinds(text,text)', 'names_our_picture(text[],jsonb,jsonb)', 'timeline_row_open(uuid,uuid,text,text,boolean)', 'timeline_pictures(uuid,uuid,text[])', 'timeline_meta(uuid,uuid,jsonb)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION viewer_text.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION viewer_text.%s TO service_role', f);
  END LOOP;
  -- A policy runs as whoever reads the table.
  GRANT EXECUTE ON FUNCTION viewer_text.timeline_kinds(text, text), viewer_text.names_our_picture(text[], jsonb, jsonb), viewer_text.timeline_row_open(uuid, uuid, text, text, boolean) TO anon, authenticated;
END $grants$;

DO $policy$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      LOCK TABLE public.timeline_events, public.vehicle_timeline IN ACCESS EXCLUSIVE MODE;
      DROP POLICY IF EXISTS timeline_events_kind_read ON public.timeline_events;
      CREATE POLICY timeline_events_kind_read ON public.timeline_events AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING ((source = ANY ((SELECT viewer_text.timeline_kinds('source', 'everyone'))::text[])
                AND event_type <> ALL ((SELECT viewer_text.timeline_kinds('event_type', 'car_people'))::text[])
                AND NOT viewer_text.names_our_picture(image_urls, metadata, photo_analysis))
               OR user_id = (SELECT auth.uid())
               OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, viewer_text.names_our_picture(image_urls, metadata, photo_analysis)));
      DROP POLICY IF EXISTS vehicle_timeline_kind_read ON public.vehicle_timeline;
      CREATE POLICY vehicle_timeline_kind_read ON public.vehicle_timeline AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING (creator_id = (SELECT auth.uid())
               OR viewer_text.timeline_row_open(vehicle_id, creator_id, source::text, event_type::text, viewer_text.names_our_picture(NULL, metadata)));
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $policy$;

-- The two readers that run as their owner, where the policy does not reach. Patched in the live text, so what others changed there stays.
-- get_vehicle_profile_data answers NULL when anything inside it fails, which would empty every car page without an error. So both are asked for one car with an open
-- line before this block ends: a missing answer undoes the block.
DO $readers$
DECLARE r record; v_def text; v_new text; v_car uuid; v_page jsonb;
BEGIN
  SELECT t.vehicle_id INTO v_car FROM public.timeline_events t JOIN public.vehicles v ON v.id = t.vehicle_id
   WHERE v.is_public AND v.deleted_at IS NULL AND coalesce(v.user_id, v.uploaded_by, v.owner_id) IS NULL
     AND t.source = ANY (viewer_text.timeline_kinds('source', 'everyone')) AND t.event_type <> ALL (viewer_text.timeline_kinds('event_type', 'car_people')) LIMIT 1;
  IF public.get_vehicle_profile_data(v_car) IS NULL THEN v_car := NULL; END IF;
  FOR r IN SELECT x.f, array_agg(x.anchor ORDER BY x.n) AS anchors, array_agg(x.instead ORDER BY x.n) AS insteads
             FROM (VALUES
      (1, 'public.get_vehicle_profile_data(uuid)', E'event_date, image_urls,\n               metadata, created_at, updated_at',
          E'event_date, viewer_text.timeline_pictures(vehicle_id, user_id, image_urls) AS image_urls /* timeline_kinds_v1 */,\n               viewer_text.timeline_meta(vehicle_id, user_id, metadata) AS metadata, created_at, updated_at'),
      (2, 'public.get_vehicle_profile_data(uuid)', E'OR user_id = v_uid)\n        ORDER BY event_date DESC\n        LIMIT 100',
          E'OR user_id = v_uid)\n          -- timeline_kinds_v1: timeline_events_kind_read restated; the line of a photo row stays, its pictures come from vehicle_images.\n          AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        ORDER BY event_date DESC\n        LIMIT 100'),
      (3, 'public.get_vehicle_profile_data(uuid)', E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service',
          E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        AND (v_service'),
      (4, 'public.get_vehicle_profile_data(uuid)', E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service',
          E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        AND (v_service'),
      (5, 'public.vehicle_graph_edges(uuid)', E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    GROUP BY 1',
          E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    WHERE viewer_text.timeline_row_open(e.vehicle_id, e.user_id, e.source, e.event_type, false) /* timeline_kinds_v1 */\n    GROUP BY 1')) x (n, f, anchor, instead)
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
  END IF;
END $readers$;

-- The readers whose copy of the read rule is recorded: both now ask for the kind too.
DO $copies$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  v_without text; v_live text;
BEGIN
  SELECT h.policy_hash INTO v_without FROM public.private_row_policy_hash('timeline_events', c_filter || $q$ AND p.policyname <> 'timeline_events_kind_read'$q$) h;
  SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('timeline_events', c_filter) h;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = v_live, recorded_at = now(), note = c.note || ' | 20261231062500 adds timeline_events_kind_read, restated through viewer_text.timeline_row_open'
   WHERE c.relation = 'timeline_events' AND c.policy_filter = c_filter AND c.active AND c.recorded_hash = v_without AND v_without <> v_live;
END $copies$;

-- A comparison over the hours of a job: it answers for the job's table, by the reader's own rights.
ALTER VIEW public.labor_rate_comparison SET (security_invoker = true);
-- Finds no table (its search_path is empty), so it answers nobody. Whoever repairs it gets a search that follows the policies.
ALTER FUNCTION public.search_timeline_events_fulltext(text, integer) SECURITY INVOKER;

DO $verify$
BEGIN
  IF (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.permissive = 'RESTRICTIVE' AND p.cmd = 'SELECT' AND p.roles @> '{anon,authenticated}'::name[]
        AND (p.tablename, p.policyname) IN (('timeline_events', 'timeline_events_kind_read'), ('vehicle_timeline', 'vehicle_timeline_kind_read'))) <> 2
     OR NOT (SELECT bool_and(c.relrowsecurity) FROM pg_class c WHERE c.oid IN ('public.timeline_events'::regclass, 'public.vehicle_timeline'::regclass, 'public.timeline_row_labels'::regclass))
     OR position('timeline_kinds_v1' IN (SELECT p.prosrc FROM pg_proc p WHERE p.oid = 'public.get_vehicle_profile_data(uuid)'::regprocedure)) = 0
     OR position('timeline_kinds_v1' IN (SELECT p.prosrc FROM pg_proc p WHERE p.oid = 'public.vehicle_graph_edges(uuid)'::regprocedure)) = 0
     OR NOT has_function_privilege('anon', 'viewer_text.timeline_row_open(uuid,uuid,text,text,boolean)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'viewer_text.timeline_row_open(uuid,uuid,text,text,boolean)', 'EXECUTE')
     OR has_table_privilege('anon', 'public.timeline_row_labels', 'SELECT') OR has_table_privilege('authenticated', 'public.timeline_row_labels', 'SELECT') THEN
    RAISE EXCEPTION 'timeline_rows_by_kind: a policy, a patch or a grant is not as expected';
  END IF;
END $verify$;

-- The filters name the kinds themselves instead of asking the label or the functions above: a label that was emptied would otherwise leave the line nothing to look at.
INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter, sample_size, reader, reader_ids, audiences)
VALUES
  (69, 'timeline_events', 'id', 'user', 'source', 'timeline-rows', 'a row drawn from a person''s papers is read by the people of that car',
   $q$x.vehicle_id IN (SELECT v.id FROM public.vehicles v WHERE v.user_id IS NOT NULL AND v.is_public AND v.deleted_at IS NULL) AND x.source = ANY ('{receipt,receipt_upload,receipt_extraction,document_upload,invoice,work_order,work_order_payments,manual,owner_request_2026-11-02}') AND concat(x.image_urls, x.metadata, x.photo_analysis) NOT LIKE '%/storage/v1/%'$q$,
   10, '', NULL, '{anon,authenticated}'),
  (70, 'timeline_events', 'id', 'user', 'image_urls', 'timeline-rows', 'on a person''s car, a row that names a picture in our storage is read by the people of that car',
   $q$x.vehicle_id IN (SELECT v.id FROM public.vehicles v WHERE v.user_id IS NOT NULL AND v.is_public AND v.deleted_at IS NULL) AND x.source <> ALL ('{receipt,receipt_upload,receipt_extraction,document_upload,invoice,work_order,work_order_payments,manual,owner_request_2026-11-02}') AND x.image_urls::text LIKE '%/storage/v1/%'$q$,
   10, '', NULL, '{anon,authenticated}'),
  (71, 'timeline_events', 'vehicle_id', 'user', 'source', 'timeline-rows', 'definer reader: the car page''s timeline gives a visitor no line drawn from a person''s papers and no picture address of ours',
   $q$x.vehicle_id = (SELECT c.id FROM (SELECT v.id, row_number() OVER (ORDER BY v.id) - 1 AS n, count(*) OVER () AS cars FROM public.vehicles v WHERE v.user_id IS NOT NULL AND v.is_public AND v.deleted_at IS NULL AND EXISTS (SELECT 1 FROM public.timeline_events t WHERE t.vehicle_id = v.id AND (t.source = ANY ('{receipt,receipt_upload,receipt_extraction,document_upload,invoice,work_order,work_order_payments,manual,owner_request_2026-11-02}') OR t.image_urls::text LIKE '%/storage/v1/%'))) c WHERE c.n = (extract(epoch FROM now())::bigint / 14400) % c.cars)$q$,
   1, 'get_vehicle_profile_data',
   $q$$.timeline_events[*] ? (@.source == "receipt" || @.source == "receipt_upload" || @.source == "receipt_extraction" || @.source == "document_upload" || @.source == "invoice" || @.source == "work_order" || @.source == "work_order_payments" || @.source == "manual" || @.source == "owner_request_2026-11-02" || @.event_type == "payment" || @.event_type == "communication" || exists(@.image_urls[*] ? (@ like_regex "/storage/v1/")))$q$,
   '{anon}'),
  (72, 'vehicle_timeline', 'id', 'user', 'source', 'timeline-rows', 'a line drawn from a job''s order or its payments is read by the people of that car',
   $q$x.source = ANY ('{work_orders,work_order_payments}') OR x.event_type = 'payment'$q$, 10, '', NULL, '{anon,authenticated}')
ON CONFLICT (relation, subject_kind, subject_column, reader) DO NOTHING;

RESET lock_timeout;
RESET statement_timeout;
