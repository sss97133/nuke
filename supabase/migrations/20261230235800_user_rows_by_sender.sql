-- A row a person sends is theirs from the moment it lands.
--
-- WHY. Skylar, 2026-12-30: "the data coming from a user is user source data so it can be rls protected immediately right there".
--   ingest-observation now writes the sender's account (vehicle_observations.submitted_by_user_id) in the insert itself, for a person signed in or calling
--   with their own key. This file is the other half: the policies that read that key, so no later step has to sort such a row by what it says.
-- WHAT.
--   vo_own_row_read            a person reads every row that carries their key, on whichever car. Until now they could not read back what they sent about a
--                              car that is not theirs, unless every visitor could.
--   vo_user_row_private_read   nobody else reads it but the people of the car it is about (vehicle_viewer_tied) or, for a row about a company, those who run
--                              the company (vo_subject_owner_read), and everyone when the car's own people filed it under a source labelled as shown. A row
--                              without a key (a public page, a feed, our own readings) keeps the policies it had, but for one an agent wrote that names
--                              neither a source nor a public page (is_public_page: another row, a session or a file of ours is none): nobody can say where it
--                              came from, so it is read by the people of its car.
--   observation_sources.user_row_visibility   the label on a source. shown = everyone reads the rows a car's own people file under it: not a stranger's, and not
--                              what was read off a photo of a document, or off one marked sensitive. hidden = the source holds a person's own papers: a row
--                              under it is a person's whether or not it carries a key, and is closed. Empty = a row with a key is closed, one without a key
--                              keeps the policies it had. Nine sources are labelled shown here: the seven that hold a build's published wiring
--                              specification, the photo readings car pages show, and owner-shown. Twelve are labelled hidden: spreadsheets, receipts,
--                              statements, titles, messages, uploads and a dealer's files. receipt_ocr is not one of them: it files what a photo shows, and
--                              most of its photos stand on a public page. The lines one batch read off receipts and filed there are closed by a rule row of
--                              their own (vehicle_observation_private_shapes). To change a label:
--                              UPDATE observation_sources SET user_row_visibility = 'shown' WHERE slug = '...';
--   owner-shown                a new source: what an owner puts on their car's public page on purpose. set_vehicle_before_image and set_vehicle_build_image file
--                              the two pictures of a build under it, so a visitor still sees the pair.
--   viewer_text.user_row_open  the one test, called by the policy and by the readers below; viewer_text.user_row_shown is its middle part: whether everyone reads
--                              a row that carries a key. viewer_text.closed_sources lists the sources labelled hidden, once a query, so that a row without a
--                              key is settled without calling the test.
--   Readers that run as their owner, past row security, and answer visitors: get_field_provenance, get_vehicle_specs (all three), listing_work_plan_read,
--                              treemap_family_models and vehicle_build_log_public ask the same test. The build log, which prints a day, words and minutes
--                              and no amount, also keeps the lines the car's own people filed, under any source but papers. retained_projection_verdicts_for
--                              states what a visitor reads, so it asks for no key or user_row_shown; a value drawn from a person's row goes with that row.
--                              The other readers run as whoever asks, answer with ids and counts, or keep the rule they were written with: a job's readers
--                              show a visitor the rows of a job its owner has opened, and the readers of photo readings follow the photo.
--   vehicle_canonical          the view that picks one row per property. Inside a reader that runs as its owner it picked among all rows: a closed one that is the
--                              surest would win, be withheld, and leave the visitor without the page's value. It now picks among the rows the caller may read.
--   detect_field_conflicts     folds one value per field that everyone reads, the newest listing's first. It now takes the rows everyone may read, by the same
--                              two conditions: a person's newer row would have won the fold and then been closed, and the car's public value with it.
--   add_photo_comment          a note on one's own photo lands with its writer's key. Nothing else about it changes.
--   private_row_probes         the four-hourly watch opens ten rows people sent, ten values drawn from such rows, ten rows of a person's papers, ten rows that
--                              stay closed under a source labelled shown and ten an agent wrote without an origin, as a visitor and as another account.
--   done_checks                counts every day what is patched here and lost its patch: a later CREATE OR REPLACE written from an older text drops it.
-- COST. The key, the source, the page and the writer are columns of the row in hand: a row without a key is settled by them. One with a key, or not settled so, costs up to
--   three lookups by primary key, its source, its car and the photo it names: 0.07 ms a row on production, read only. The build with the most rows people sent has
--   1,860, the car with the most papers 568. The policy's first version, which asked for the source and the car alone, was measured as a visitor on the four busiest
--   reads of the table: the same index and the same plan each time; that build reads a tenth more pages (475 to 500 ms), the other three were not slower.
-- NOT HERE. No observation changes. A value drawn from a paper, filed without a key under a source of its own, is read from the table as before: none is live, and
--   get_field_provenance and the verdicts leave it out.
-- Undo: supabase/rollbacks/20261230235800_user_rows_by_sender_down.sql. Contract: supabase/sql/test_user_rows_by_sender.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $guard$
DECLARE
  c_public CONSTANT text := 'public.observation_is_public(o.kind,o.structured_data)';
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  c_pick CONSTANT text := $t$(( SELECT (NOT row_security_active('public.vehicle_observations'::text))) OR vehicle_observation_readable(o.id))$t$;
  r record; v_def text; v_without text; v_live text;
BEGIN
  IF to_regnamespace('viewer_text') IS NULL OR to_regprocedure('public.vehicle_viewer_tied(uuid)') IS NULL OR to_regprocedure('public.vehicle_user_has_access(uuid,uuid)') IS NULL
     OR to_regprocedure('public.add_photo_comment(uuid,text)') IS NULL OR to_regclass('public.private_row_probes') IS NULL OR to_regclass('public.done_checks') IS NULL
     OR to_regclass('public.vehicle_observation_private_shapes') IS NULL OR to_regprocedure('public.vehicle_build_reconstruction(uuid)') IS NULL
     OR to_regprocedure('public.is_public_page(text)') IS NULL OR to_regclass('public.vehicle_canonical') IS NULL THEN
    RAISE EXCEPTION 'user_rows_by_sender: the viewer_text schema, vehicle_viewer_tied(uuid), vehicle_user_has_access(uuid,uuid), add_photo_comment(uuid,text), private_row_probes, done_checks, vehicle_observation_private_shapes, vehicle_build_reconstruction(uuid), is_public_page(text) and vehicle_canonical must be live first';
  END IF;
  SELECT s.slug INTO r FROM unnest(ARRAY['k5_cut_list_v2', 'k5_milspec_termination_inference', 'k5_wire_paths_yaml', 'k5_wire_labels_md', 'k5_landmark_estimate_2026_05_22',
    'k5_wire_closure_receipts', 'k5_splice_design', 'nuke-vision', 'numbers-spreadsheet', 'deal-jacket-ocr', 'receipt-scan', 'email_receipt', 'k5_owner_email_provenance', 'imessage',
    'bank_statement', 'card_statement', 'stripe', 'title-document', 'manual_upload', 'desktop_archive']) s(slug)
   WHERE NOT EXISTS (SELECT 1 FROM public.observation_sources o WHERE o.slug = s.slug) LIMIT 1;
  IF FOUND THEN RAISE EXCEPTION 'user_rows_by_sender: source % has no row in observation_sources; its rows would not follow the label', r.slug; END IF;
  -- Each function patched below still holds the line its patch stands on, as many times as the patch expects.
  FOR r IN SELECT * FROM (VALUES
    ('public.get_field_provenance(uuid,text)', 1, E'      and (' || c_public || E'\n'),
    ('public.retained_projection_verdicts_for(uuid[])', 1, E'     AND coalesce(p.extraction_method, \'\') <> ALL (ARRAY[\'garage_owner_correction_v1\', \'owner_statement_v1\',\n'),
    ('public.get_vehicle_specs(uuid)', 2, c_public), ('public.get_vehicle_specs(uuid[],boolean)', 1, c_public),
    ('public.get_vehicle_specs(uuid[],boolean,jsonb)', 1, c_public), ('public.listing_work_plan_read(uuid)', 1, replace(c_public, ',', ', ')),
    ('public.treemap_family_models(text,text,boolean,uuid,integer)', 2, c_public),
    ('public.vehicle_build_log_public(uuid)', 1, 'o.kind = ''work_record'''),
    ('public.detect_field_conflicts(uuid)', 1, E'      AND ' || replace(c_public, ',', ', ') || E'\n'),
    ('public.set_vehicle_before_image(uuid,uuid)', 1, 'slug=''owner-input'''),
    ('public.set_vehicle_build_image(uuid,uuid,text)', 1, 'slug=''owner-input''')) x(reader, places, anchor) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    IF position('user_rows_v1' IN v_def) = 0 AND position('slug=''owner-shown''' IN v_def) = 0 AND (length(v_def) - length(replace(v_def, r.anchor, ''))) / length(r.anchor) <> r.places THEN
      RAISE EXCEPTION '%: the line this patch stands on is not there % time(s); re-read the reader', r.reader, r.places;
    END IF;
  END LOOP;
  v_def := pg_get_viewdef('public.vehicle_canonical'::regclass);
  IF position('user_row_open' IN v_def) = 0 AND (length(v_def) - length(replace(v_def, c_pick, ''))) / length(c_pick) <> 1 THEN
    RAISE EXCEPTION 'vehicle_canonical: the line this patch stands on is not there 1 time(s); re-read the view';
  END IF;
  -- Two readers restate the read policies of this table, and a register holds what the policies were when they were written. They have to be those policies still,
  -- but for the two below, and no third reader may have joined.
  IF to_regclass('public.private_row_policy_copies') IS NOT NULL THEN
    SELECT h.policy_hash INTO v_without
      FROM public.private_row_policy_hash('vehicle_observations', c_filter || $q$ AND p.policyname NOT IN ('vo_user_row_private_read', 'vo_own_row_read')$q$) h;
    SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('vehicle_observations', c_filter) h;
    IF EXISTS (SELECT 1 FROM public.private_row_policy_copies c
                WHERE c.relation = 'vehicle_observations' AND c.policy_filter = c_filter AND c.active
                  AND (c.recorded_hash NOT IN (v_without, v_live) OR c.reader NOT IN ('get_field_provenance(uuid,text)', 'retained_projection_verdicts_for(uuid[])'))) THEN
      RAISE EXCEPTION 'the read policies of vehicle_observations, or the readers that restate them, changed by more than this file; re-read those readers';
    END IF;
  END IF;
END $guard$;

-- Every landing row reads this table, so the column waits for its lock in short tries.
DO $label$
BEGIN
  SET LOCAL lock_timeout = '1s';
  FOR i IN 1..20 LOOP
    BEGIN
      ALTER TABLE public.observation_sources ADD COLUMN IF NOT EXISTS user_row_visibility text
        CONSTRAINT observation_sources_user_row_visibility_check CHECK (user_row_visibility IN ('shown', 'hidden'));
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $label$;
COMMENT ON COLUMN public.observation_sources.user_row_visibility IS
  'Who reads the observations people file under this source. shown = everyone, when one of the car''s own people filed the row and it was not read off a photo of a document or one marked sensitive. hidden = the source holds a person''s own papers: every row under it, with or without submitted_by_user_id, is read by the person who sent it and the people of its car. NULL = that holds for the rows with a key; the others follow the older policies. To close a source write hidden: 20261230235800 labels its own again when it finds them empty. Read by viewer_text.user_row_open and viewer_text.closed_sources, for policy vo_user_row_private_read.';

INSERT INTO public.observation_sources (slug, display_name, category, base_trust_score, supported_observations, notes, species, species_set, species_evidence)
VALUES ('owner-shown', 'Shown by the owner', 'owner', 0.70, ARRAY['media', 'specification']::public.observation_kind[],
  'What an owner puts on their car''s public page on purpose: the before and after pictures of a build, a build''s specification. The rows carry the owner''s key and everyone reads them.',
  'owner_private', '{owner_private}',
  '{"doc": "docs/ledger/theory/data-machine-cases.md §6 names an owner''s own statements under Owner''s private data", "seen": "What an owner picks for their car''s page: the two pictures set_vehicle_before_image and set_vehicle_build_image file.", "examined": ["the rows both functions filed under owner-input until now", "observation_sources owner-input notes"], "examined_at": "2026-12-30"}')
ON CONFLICT (slug) DO NOTHING;

DO $labels$
DECLARE
  c_shown CONSTANT text[] := ARRAY['k5_cut_list_v2', 'k5_milspec_termination_inference', 'k5_wire_paths_yaml', 'k5_wire_labels_md',
    'k5_landmark_estimate_2026_05_22', 'k5_wire_closure_receipts', 'k5_splice_design', 'nuke-vision', 'owner-shown'];
  c_papers CONSTANT text[] := ARRAY['numbers-spreadsheet', 'deal-jacket-ocr', 'receipt-scan', 'email_receipt', 'k5_owner_email_provenance', 'imessage',
    'bank_statement', 'card_statement', 'stripe', 'title-document', 'manual_upload', 'desktop_archive'];
BEGIN
  -- A label somebody set by hand stays.
  UPDATE public.observation_sources SET user_row_visibility = CASE WHEN slug = ANY (c_shown) THEN 'shown' ELSE 'hidden' END
   WHERE slug = ANY (c_shown || c_papers) AND user_row_visibility IS NULL;
  IF (SELECT count(*) FROM public.observation_sources WHERE slug = ANY (c_shown || c_papers)) <> cardinality(c_shown || c_papers) THEN
    RAISE EXCEPTION 'user_rows_by_sender: a source this file labels has no row in observation_sources; its rows would not follow the label';
  END IF;
END $labels$;
INSERT INTO public.vehicle_observation_private_shapes (shape_key, structured_match, reader, reason)
VALUES ('receipt_lines_batch_2026_05_23', '{"extraction_method": "batch_line_item_extraction_2026-05-23"}', 'public.vehicle_build_reconstruction(uuid)',
  'lines one batch read off receipts a person holds, partly filed under a source that also holds what photos on public pages show; the page of a build shows the work behind its papers through this reader, without amounts')
ON CONFLICT (shape_key) DO NOTHING;

CREATE OR REPLACE FUNCTION viewer_text.user_row_shown(p_submitted_by uuid, p_source_id uuid, p_vehicle_id uuid, p_image_id text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  -- The source is labelled shown; the sender is one of the car's own people, by the test that lets them read the car; and the photo the row was read off, when it
  -- names one, is still there and is neither a document nor marked sensitive: what stands on a paper is that person's, whatever the source.
  RETURN EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = p_source_id AND s.user_row_visibility = 'shown')
    AND coalesce(public.vehicle_user_has_access(p_vehicle_id, p_submitted_by), false)
    AND (p_image_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicle_images i WHERE i.is_document IS NOT TRUE AND i.is_sensitive IS NOT TRUE
           AND i.id = CASE WHEN p_image_id ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' THEN p_image_id::uuid END));
END $f$;
REVOKE ALL ON FUNCTION viewer_text.user_row_shown(uuid, uuid, uuid, text) FROM PUBLIC;
-- detect_field_conflicts runs as the job that calls it.
GRANT EXECUTE ON FUNCTION viewer_text.user_row_shown(uuid, uuid, uuid, text) TO service_role;
COMMENT ON FUNCTION viewer_text.user_row_shown(uuid, uuid, uuid, text) IS
  'Whether everyone reads an observation that carries a person''s key: its source is labelled shown (observation_sources.user_row_visibility), one of the car''s own people filed it (vehicle_user_has_access), and it was not read off a photo of a document, one marked sensitive or one that is gone. Arguments: submitted_by_user_id, source_id, vehicle_id, structured_data ->> ''image_id''. Asked by viewer_text.user_row_open and by the two readers that state what a visitor reads.';
CREATE OR REPLACE FUNCTION viewer_text.user_row_open(p_submitted_by uuid, p_source_id uuid, p_vehicle_id uuid, p_image_id text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  -- In order: a row that carries no key and names its source, the reader's own, one everyone reads, one of the car's people (and the service key). A row under a
  -- source that holds papers is a person's, also when it names nobody. A row without a key or a source is settled by its caller, who sees its page and its writer.
  RETURN coalesce((p_submitted_by IS NULL AND EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = p_source_id AND s.user_row_visibility IS DISTINCT FROM 'hidden'))
    OR p_submitted_by = (SELECT auth.uid())
    OR viewer_text.user_row_shown(p_submitted_by, p_source_id, p_vehicle_id, p_image_id)
    OR public.vehicle_viewer_tied(p_vehicle_id), false);
END $f$;
REVOKE ALL ON FUNCTION viewer_text.user_row_open(uuid, uuid, uuid, text) FROM PUBLIC;
-- A policy calls its functions as the reader.
GRANT EXECUTE ON FUNCTION viewer_text.user_row_open(uuid, uuid, uuid, text) TO anon, authenticated, service_role;
COMMENT ON FUNCTION viewer_text.user_row_open(uuid, uuid, uuid, text) IS
  'Whether the caller may read an observation, from whose row it is: nobody''s (no key, and under a source that is not labelled hidden), the caller''s own, one everyone reads (viewer_text.user_row_shown), or one about a car the caller is tied to. Arguments: submitted_by_user_id, source_id, vehicle_id, structured_data ->> ''image_id''. Policy vo_user_row_private_read and the readers that run as their owner ask it.';
CREATE OR REPLACE FUNCTION viewer_text.closed_sources() RETURNS uuid[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT coalesce(array_agg(s.id), '{}') FROM public.observation_sources s WHERE s.user_row_visibility = 'hidden'
$f$;
REVOKE ALL ON FUNCTION viewer_text.closed_sources() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION viewer_text.closed_sources() TO anon, authenticated, service_role;
COMMENT ON FUNCTION viewer_text.closed_sources() IS
  'The ids of the sources labelled hidden (observation_sources.user_row_visibility): they hold a person''s papers. Asked once a query, as (SELECT viewer_text.closed_sources()), before viewer_text.user_row_open is called for a row without a key.';

-- The two pictures an owner picks for the page everyone sees were filed as the owner's own words, whose source the policy below closes. This goes first: a picture
-- picked in between would land closed.
DO $pictures$
DECLARE f text; v_def text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.set_vehicle_before_image(uuid,uuid)', 'public.set_vehicle_build_image(uuid,uuid,text)'] LOOP
    v_def := pg_get_functiondef(f::regprocedure);
    CONTINUE WHEN position('slug=''owner-shown''' IN v_def) > 0;
    EXECUTE replace(v_def, 'slug=''owner-input''', 'slug=''owner-shown''');
  END LOOP;
END $pictures$;

-- The test of a page is asked by the policy and by the view, and both call it as the reader. It reads nothing but the address it is given.
GRANT EXECUTE ON FUNCTION public.is_public_page(text) TO anon, authenticated;
DO $pick$
DECLARE
  c_pick CONSTANT text := $t$(( SELECT (NOT row_security_active('public.vehicle_observations'::text))) OR vehicle_observation_readable(o.id))$t$;
  c_term CONSTANT text := $t$CASE WHEN (SELECT NOT row_security_active('public.vehicle_observations'))
    THEN (o.submitted_by_user_id IS NULL AND (o.source_id = ANY ((SELECT viewer_text.closed_sources())::uuid[])) IS NOT TRUE AND (o.source_id IS NOT NULL OR o.extracted_by IS NULL OR public.is_public_page(o.source_url)))
      OR viewer_text.user_row_open(o.submitted_by_user_id, o.source_id, o.vehicle_id, o.structured_data ->> 'image_id')
    ELSE vehicle_observation_readable(o.id) END$t$;
  v_def text := pg_get_viewdef('public.vehicle_canonical'::regclass);
  v_options text := (SELECT ' WITH (' || array_to_string(c.reloptions, ', ') || ')' FROM pg_class c WHERE c.oid = 'public.vehicle_canonical'::regclass);
BEGIN
  IF position('user_row_open' IN v_def) > 0 THEN RETURN; END IF;
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      EXECUTE 'CREATE OR REPLACE VIEW public.vehicle_canonical' || coalesce(v_options, '') || ' AS ' || replace(v_def, c_pick, c_term);
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $pick$;

DO $policy$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      LOCK TABLE public.vehicle_observations IN ACCESS EXCLUSIVE MODE;
      DROP POLICY IF EXISTS vo_user_row_private_read ON public.vehicle_observations;
      CREATE POLICY vo_user_row_private_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING ((submitted_by_user_id IS NULL AND (source_id = ANY ((SELECT viewer_text.closed_sources())::uuid[])) IS NOT TRUE
                AND (source_id IS NOT NULL OR extracted_by IS NULL OR public.is_public_page(source_url)))
               OR viewer_text.user_row_open(submitted_by_user_id, source_id, vehicle_id, structured_data ->> 'image_id')
               -- A row about a company has no car. vo_subject_owner_read lets those who run the company read it, whichever of them sent it. The source left
               -- out is the one everyone reads (vo_public_broadcast_read). A paper without a car or a key is read by the person it is about, by the same policy.
               OR (vehicle_id IS NULL AND subject_type = 'organization' AND source_id IS DISTINCT FROM 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4'::uuid)
               OR (vehicle_id IS NULL AND subject_type = 'user' AND submitted_by_user_id IS NULL AND subject_id = (SELECT auth.uid())));
      DROP POLICY IF EXISTS vo_own_row_read ON public.vehicle_observations;
      CREATE POLICY vo_own_row_read ON public.vehicle_observations FOR SELECT TO authenticated USING (submitted_by_user_id = (SELECT auth.uid()));
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $policy$;

-- The readers that run as their owner and answer visitors, and the fold they read from. Each is patched where it already asks whether a row is public.
DO $readers$
DECLARE
  c_key CONSTANT text := $t$((o.submitted_by_user_id IS NULL AND (o.source_id = ANY ((SELECT viewer_text.closed_sources())::uuid[])) IS NOT TRUE AND (o.source_id IS NOT NULL OR o.extracted_by IS NULL OR public.is_public_page(o.source_url))) OR viewer_text.user_row_open(o.submitted_by_user_id,o.source_id,o.vehicle_id,o.structured_data->>'image_id')) /* user_rows_v1 */ AND $t$;
  -- The build log is the page's own reader of work lines: day, words, minutes, no amount. It keeps the lines the car's own people filed, under any source but papers.
  c_log CONSTANT text := $t$(((o.source_id = ANY ((SELECT viewer_text.closed_sources())::uuid[])) IS NOT TRUE
         AND CASE WHEN o.submitted_by_user_id IS NULL THEN o.source_id IS NOT NULL OR o.extracted_by IS NULL OR public.is_public_page(o.source_url)
                  ELSE public.vehicle_user_has_access(o.vehicle_id, o.submitted_by_user_id) END)
     OR viewer_text.user_row_open(o.submitted_by_user_id, o.source_id, o.vehicle_id, o.structured_data->>'image_id')) /* user_rows_v1 */ AND $t$;
  r record; v_def text; v_new text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_field_provenance(uuid,text)',
     E'      and (public.observation_is_public(o.kind,o.structured_data)\n',
     $t$      -- user_rows_v1 (20261230235800): vo_user_row_private_read closes a row a person sent, unless everyone may read it, and a person's papers; a
      -- claim drawn from such a row goes with it.
      and ((select privileged from viewer)
        or (((o.submitted_by_user_id is null and (o.source_id = any ((select viewer_text.closed_sources())::uuid[])) is not true
              and (o.source_id is not null or o.extracted_by is null or public.is_public_page(o.source_url)))
             or viewer_text.user_row_open(o.submitted_by_user_id, o.source_id, o.vehicle_id, o.structured_data ->> 'image_id'))
          and ((a.submitted_by_user_id is null and (a.source_id = any ((select viewer_text.closed_sources())::uuid[])) is not true
              and (a.source_id is not null or a.extracted_by is null or public.is_public_page(a.source_url)))
             or viewer_text.user_row_open(a.submitted_by_user_id, a.source_id, a.vehicle_id, a.structured_data ->> 'image_id'))))
$t$),
    ('public.retained_projection_verdicts_for(uuid[])',
     E'     AND coalesce(p.extraction_method, \'\') <> ALL (ARRAY[\'garage_owner_correction_v1\', \'owner_statement_v1\',\n',
     $t$     -- user_rows_v1 (20261230235800): vo_user_row_private_read closes a row a person sent to anon, unless everyone may read it, and a person's
     -- papers: neither the source p nor the projection o may be such a row
     AND NOT EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id IN (p.source_id, o.source_id) AND s.user_row_visibility = 'hidden')
     AND NOT EXISTS (SELECT 1 FROM (VALUES (p.submitted_by_user_id, p.source_id, p.source_url, p.extracted_by), (o.submitted_by_user_id, o.source_id, o.source_url, o.extracted_by)) n(sender, source, page, writer)
                      WHERE n.sender IS NULL AND n.source IS NULL AND n.writer IS NOT NULL AND NOT public.is_public_page(n.page))
     AND (p.submitted_by_user_id IS NULL OR viewer_text.user_row_shown(p.submitted_by_user_id, p.source_id, p.vehicle_id, p.structured_data ->> 'image_id'))
     AND (o.submitted_by_user_id IS NULL OR viewer_text.user_row_shown(o.submitted_by_user_id, o.source_id, o.vehicle_id, o.structured_data ->> 'image_id'))
$t$),
    ('public.get_vehicle_specs(uuid)', 'public.observation_is_public(o.kind,o.structured_data)', c_key),
    ('public.get_vehicle_specs(uuid[],boolean)', 'public.observation_is_public(o.kind,o.structured_data)', c_key),
    ('public.get_vehicle_specs(uuid[],boolean,jsonb)', 'public.observation_is_public(o.kind,o.structured_data)', c_key),
    ('public.listing_work_plan_read(uuid)', 'public.observation_is_public(o.kind, o.structured_data)', c_key),
    ('public.treemap_family_models(text,text,boolean,uuid,integer)', 'public.observation_is_public(o.kind,o.structured_data)', c_key),
    ('public.vehicle_build_log_public(uuid)', 'o.kind = ''work_record''', c_log),
    ('public.detect_field_conflicts(uuid)', E'      AND public.observation_is_public(o.kind, o.structured_data)\n',
     $t$      -- user_rows_v1 (20261230235800): everyone reads the value this fold leaves, so it takes no row that is closed to them.
      AND s.user_row_visibility IS DISTINCT FROM 'hidden'
      AND (o.submitted_by_user_id IS NOT NULL OR o.source_id IS NOT NULL OR o.extracted_by IS NULL OR public.is_public_page(o.source_url))
      AND (o.submitted_by_user_id IS NULL OR viewer_text.user_row_shown(o.submitted_by_user_id, o.source_id, o.vehicle_id, o.structured_data ->> 'image_id'))
$t$)
  ) x(reader, anchor, term) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    CONTINUE WHEN position('user_rows_v1' IN v_def) > 0;
    v_new := replace(v_def, r.anchor, r.term || r.anchor);
    IF v_new = v_def THEN RAISE EXCEPTION '%: the line this patch stands on is gone', r.reader; END IF;
    EXECUTE v_new;
  END LOOP;
END $readers$;

-- The register of readers that restate these policies records what is live now, where it still held what was live before the two above. What the two readers on it
-- answer is stated for a visitor, or for the car's people: vo_own_row_read adds to neither.
DO $copies$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  v_without text; v_live text;
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NULL THEN RETURN; END IF;
  SELECT h.policy_hash INTO v_without
    FROM public.private_row_policy_hash('vehicle_observations', c_filter || $q$ AND p.policyname NOT IN ('vo_user_row_private_read', 'vo_own_row_read')$q$) h;
  SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('vehicle_observations', c_filter) h;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = v_live, recorded_at = now(), note = c.note || ' | 20261230235800 adds vo_user_row_private_read and vo_own_row_read'
   WHERE c.relation = 'vehicle_observations' AND c.policy_filter = c_filter AND c.active AND c.recorded_hash = v_without AND v_without <> v_live;
END $copies$;

-- The note a person writes on their own photo. Before: the row named its writer only inside observer_raw.
-- guardrail-allow(testimony-write): add_photo_comment: the existing writer of a note on one's own photo, as production runs it; no new writer, its insert gains the writer's key.
CREATE OR REPLACE FUNCTION public.add_photo_comment(p_image_id uuid, p_comment text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_owner   uuid;
  v_vehicle uuid;
  v_source  uuid;
  v_text    text := btrim(p_comment);
  v_hash    text;
  v_obs_id  uuid;
BEGIN
  SELECT user_id, vehicle_id INTO v_owner, v_vehicle
  FROM vehicle_images WHERE id = p_image_id;
  IF v_owner IS NULL OR v_owner <> auth.uid() THEN
    RETURN jsonb_build_object('ok', false, 'error', 'not_authorized');
  END IF;
  IF v_text IS NULL OR length(v_text) = 0 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'empty');
  END IF;

  SELECT id INTO v_source FROM observation_sources WHERE slug = 'owner-input';

  v_hash := md5('owner_comment|' || p_image_id::text || '|' || v_text);
  SELECT id INTO v_obs_id FROM vehicle_observations WHERE content_hash = v_hash LIMIT 1;
  IF v_obs_id IS NOT NULL THEN
    RETURN jsonb_build_object('ok', true, 'observation_id', v_obs_id, 'duplicate', true);
  END IF;

  INSERT INTO vehicle_observations (
    vehicle_id, observed_at, source_id, kind, content_text, content_hash,
    structured_data, confidence, confidence_score, observer_raw, submitted_by_user_id
  ) VALUES (
    v_vehicle, now(), v_source, 'comment', v_text, v_hash,
    jsonb_build_object(
      'analysis_kind', 'owner_comment',
      'image_id', p_image_id::text,
      'needs_distill', true
    ),
    'high', 0.95,
    jsonb_build_object('owner_user_id', auth.uid(), 'authored', 'owner_free_text'),
    auth.uid()
  )
  RETURNING id INTO v_obs_id;

  RETURN jsonb_build_object('ok', true, 'observation_id', v_obs_id, 'image_id', p_image_id);
END;
$function$;

DO $verify$
BEGIN
  IF (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = 'vehicle_observations' AND p.policyname = 'vo_user_row_private_read'
        AND p.permissive = 'RESTRICTIVE' AND p.cmd = 'SELECT' AND p.roles @> '{anon,authenticated}'::name[]) <> 1
     OR (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = 'vehicle_observations' AND p.policyname = 'vo_own_row_read'
        AND p.permissive = 'PERMISSIVE' AND p.cmd = 'SELECT' AND p.roles = '{authenticated}'::name[]) <> 1
     OR NOT has_function_privilege('anon', 'viewer_text.user_row_open(uuid,uuid,uuid,text)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'viewer_text.user_row_open(uuid,uuid,uuid,text)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'viewer_text.user_row_shown(uuid,uuid,uuid,text)', 'EXECUTE')
     OR NOT has_function_privilege('anon', 'viewer_text.closed_sources()', 'EXECUTE') OR NOT has_function_privilege('authenticated', 'viewer_text.closed_sources()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.add_photo_comment(uuid,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'the policies on rows people send, or a grant they need, were not created as expected';
  END IF;
END $verify$;

-- The filters read the label from its table, not through the functions above: a function that went wrong would hide the rows from its own watch. The line on papers
-- names its sources too: a label that was emptied opens them, and would leave the line nothing to look at.
INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter, sample_size)
SELECT x.rank, 'vehicle_observations', 'id', 'user', x.subject, 'user-rows', x.note, x.filter, 10
  FROM (VALUES
    (65, 'submitted_by_user_id', 'a row a person sent about a public car is read by them and the people of that car',
     $q$x.vehicle_id IS NOT NULL AND public.observation_is_public(x.kind, x.structured_data) AND NOT EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = x.source_id AND s.user_row_visibility = 'shown') AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id AND v.is_public AND v.deleted_at IS NULL)$q$),
    (66, 'source_observation_id', 'a value drawn from a row a person sent goes with that row; one car a run, by the hour',
     $q$x.submitted_by_user_id IS NULL AND x.vehicle_id = (SELECT c.vehicle_id FROM (SELECT k.vehicle_id, row_number() OVER (ORDER BY k.vehicle_id) - 1 AS n, count(*) OVER () AS cars FROM public.vehicle_observations k WHERE k.submitted_by_user_id IS NOT NULL AND k.vehicle_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = k.source_id AND s.user_row_visibility = 'shown') GROUP BY k.vehicle_id) c WHERE c.n = (extract(epoch FROM now())::bigint / 14400) % c.cars) AND EXISTS (SELECT 1 FROM public.vehicle_observations k WHERE k.id = x.source_observation_id AND k.submitted_by_user_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = k.source_id AND s.user_row_visibility = 'shown'))$q$),
    (67, 'source_id', 'a row of a person''s papers about a public car is read by the people of that car, also when it names nobody',
     $q$x.submitted_by_user_id IS NULL AND x.source_id IN (SELECT s.id FROM public.observation_sources s WHERE s.user_row_visibility = 'hidden' OR (s.user_row_visibility IS NULL AND s.slug = ANY ('{numbers-spreadsheet,deal-jacket-ocr,receipt-scan,email_receipt,k5_owner_email_provenance,imessage,bank_statement,card_statement,stripe,title-document,manual_upload,desktop_archive}'))) AND public.observation_is_public(x.kind, x.structured_data) AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id AND v.is_public AND v.deleted_at IS NULL)$q$),
    (68, 'kind', 'under a source everyone reads, what a stranger to the car filed and what was read off a document stay closed',
     $q$x.submitted_by_user_id IS NOT NULL AND x.source_id IN (SELECT s.id FROM public.observation_sources s WHERE s.user_row_visibility = 'shown') AND public.observation_is_public(x.kind, x.structured_data) AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id AND v.is_public AND v.deleted_at IS NULL) AND (public.vehicle_user_has_access(x.vehicle_id, x.submitted_by_user_id) IS NOT TRUE OR EXISTS (SELECT 1 FROM public.vehicle_images i WHERE (i.is_document OR i.is_sensitive) AND i.id = CASE WHEN x.structured_data ->> 'image_id' ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' THEN (x.structured_data ->> 'image_id')::uuid END))$q$),
    (73, 'extracted_by', 'a row an agent wrote about a public car without naming a source or a page is read by the people of that car',
     $q$x.source_id IS NULL AND (x.source_url ~* '^https?://') IS NOT TRUE AND x.submitted_by_user_id IS NULL AND public.observation_is_public(x.kind, x.structured_data) AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id AND v.is_public AND v.deleted_at IS NULL)$q$)) x (rank, subject, note, filter)
 WHERE NOT EXISTS (SELECT 1 FROM public.private_row_probes p WHERE p.relation = 'vehicle_observations' AND p.subject_column = x.subject);

-- Eleven functions and a view carry their patch only in the live text: a later CREATE OR REPLACE written from an older file would drop it with every check green.
INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES
  ('user-rows-patches-in-place', 'The functions and the view this work patched in place still carry their patch.',
   $q$SELECT count(*) FILTER (WHERE coalesce(position(x.mark IN coalesce(p.prosrc, pg_catalog.pg_get_viewdef(to_regclass(x.f)))), 0) = 0) AS left_n, count(*) AS of_n
        FROM (VALUES ('public.get_field_provenance(uuid,text)', 'user_rows_v1'), ('public.retained_projection_verdicts_for(uuid[])', 'user_rows_v1'),
                     ('public.get_vehicle_specs(uuid)', 'user_rows_v1'), ('public.get_vehicle_specs(uuid[],boolean)', 'user_rows_v1'),
                     ('public.get_vehicle_specs(uuid[],boolean,jsonb)', 'user_rows_v1'), ('public.listing_work_plan_read(uuid)', 'user_rows_v1'),
                     ('public.treemap_family_models(text,text,boolean,uuid,integer)', 'user_rows_v1'), ('public.vehicle_build_log_public(uuid)', 'user_rows_v1'),
                     ('public.detect_field_conflicts(uuid)', 'user_rows_v1'), ('public.set_vehicle_before_image(uuid,uuid)', 'owner-shown'),
                     ('public.set_vehicle_build_image(uuid,uuid,text)', 'owner-shown'), ('public.vehicle_canonical', 'user_row_open')) x (f, mark)
        LEFT JOIN pg_catalog.pg_proc p ON p.oid = to_regprocedure(x.f)$q$,
   'supabase/migrations/20261230235800_user_rows_by_sender.sql', 0)
ON CONFLICT (key) DO NOTHING;

RESET lock_timeout;
RESET statement_timeout;
