-- Listing papers: invoices, repair orders and receipts a seller photographed into a sale listing, read into rows.
--
-- Skylar, 2026-12-17/18: "thats where image analysis has fallen short"; "ocr the receipts and build the missing
-- postgres and sql and schemas"; "spans cohort wide imagine all the receipts ... in the bat data set of 280k vehicles".
--
-- Measured 2026-12-18 ~02:30Z:
--   * The galleries are already here and unread: vehicle_images holds the listing photos (one 2006 M3, vehicle
--     5dff653f, has 297 rows, every one category 'general', image_type 'general', no angle or stage rows). Its 2024
--     listing shows 22 pages of paper among 164 photos.
--   * Read by eye from those 22 pages: 9 documents from 2 shops plus one parts-cart screenshot, dated across 27
--     months of the span, every shop page printing the car's VIN. Their totals sum to about 107% of the seller's
--     stated spend (reported_spend_statements). The job groups sum to the invoice total on 7 of 7 that print them.
--     Amounts are not written here; they land as rows.
--   * receipts / receipt_items / land_document_pages are the owner's books (user_id, one account, outflows): a
--     stranger's invoice in a public listing is evidence about that car's span, not a purchase of ours, so it does
--     not land there.
--   * One page shows the customer's name, phone and email unredacted. These tables have no column that can hold a
--     person: a paper is a shop, a number, a date, a car and its jobs.
--
--   listing_papers            new (grain: one document: sale event x vendor x document number). Kind, vendor, dates,
--                             total, the VIN and mileage printed on it, whether the VIN is the car's, whether it
--                             counts toward spend (a payment receipt that settles an invoice does not: settles_paper_id),
--                             disposition admitted | held with reasons. Append-only; supersession only.
--   listing_paper_pages       new (grain: paper x gallery image, FK vehicle_images): which photos are its pages.
--                             An image is a page of one paper only.
--   listing_paper_jobs        new (grain: paper x job group as the shop printed it): label, system_key FK
--                             receipt_line_systems, parts, labor, hours, total.
--   record_listing_paper(sell_event, paper, pages, jobs, reader) -> jsonb   the one writer (service role). Refuses
--                             with reasons; holds a paper whose jobs do not reconcile to its total (over 1% and over
--                             $1) or whose printed VIN is not the car's; a replay returns the landed row.
--   listing_paper_candidates  new (grain: one gallery image a detector scored as paper; PK image_id). The queue the
--                             cohort-wide read drains: state queued | read | not_paper. Written by
--                             queue_listing_paper_candidates(rows), service role.
--   vehicle_paper_spend(vehicle)  new reader (service role): per sale event, counted admitted papers dated inside
--                             the resale span: papers, total, by system, first and last paper date, beside the
--                             seller's stated spend.
--
-- New tables only. Takes brief FK locks on vehicle_events, vehicles and vehicle_images.
-- REVERT: DROP FUNCTION public.vehicle_paper_spend(uuid), public.queue_listing_paper_candidates(jsonb),
--   public.record_listing_paper(uuid, jsonb, jsonb, jsonb, jsonb), public.guard_listing_paper();
--   DROP TABLE public.listing_paper_candidates, public.listing_paper_jobs, public.listing_paper_pages, public.listing_papers;

BEGIN;
SET LOCAL lock_timeout = '4s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.listing_papers (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sell_event_id    uuid NOT NULL REFERENCES public.vehicle_events(id),
  vehicle_id       uuid NOT NULL REFERENCES public.vehicles(id),
  paper_kind       text NOT NULL CHECK (paper_kind IN ('invoice','repair_order','estimate','payment_receipt','parts_order','other')),
  vendor_name      text NOT NULL CHECK (char_length(vendor_name) BETWEEN 2 AND 120),
  vendor_region    text,
  document_number  text NOT NULL CHECK (char_length(document_number) BETWEEN 1 AND 60),
  paper_date       date NOT NULL,
  total_usd        numeric(12,2) NOT NULL CHECK (total_usd >= 0),
  total_is_partial boolean NOT NULL DEFAULT false,      -- the page shows part of the document; the total is what is visible
  vin_on_paper     text,
  vin_matches      boolean,                             -- NULL when the paper prints no VIN
  mileage_in       integer,
  mileage_out      integer,
  counts_as_spend  boolean NOT NULL,
  settles_paper_id uuid REFERENCES public.listing_papers(id),
  disposition      text NOT NULL CHECK (disposition IN ('admitted','held')),
  held_reasons     text[] NOT NULL DEFAULT '{}',
  reader           jsonb NOT NULL DEFAULT '{}'::jsonb,
  read_at          timestamptz NOT NULL,
  superseded_by    uuid REFERENCES public.listing_papers(id),
  superseded_at    timestamptz,
  landed_at        timestamptz NOT NULL DEFAULT now(),
  CHECK ((superseded_by IS NULL) = (superseded_at IS NULL)),
  CHECK ((disposition = 'held') = (cardinality(held_reasons) > 0))
);
CREATE UNIQUE INDEX IF NOT EXISTS listing_papers_live ON public.listing_papers (sell_event_id, lower(vendor_name), document_number, paper_kind)
  WHERE superseded_by IS NULL;
CREATE INDEX IF NOT EXISTS listing_papers_vehicle ON public.listing_papers (vehicle_id);

CREATE TABLE IF NOT EXISTS public.listing_paper_pages (
  paper_id  uuid NOT NULL REFERENCES public.listing_papers(id),
  image_id  uuid NOT NULL REFERENCES public.vehicle_images(id),
  page_no   smallint NOT NULL CHECK (page_no BETWEEN 1 AND 200),
  PRIMARY KEY (paper_id, page_no)
);
CREATE INDEX IF NOT EXISTS listing_paper_pages_image ON public.listing_paper_pages (image_id);

CREATE TABLE IF NOT EXISTS public.listing_paper_jobs (
  paper_id   uuid NOT NULL REFERENCES public.listing_papers(id),
  job_no     smallint NOT NULL CHECK (job_no BETWEEN 1 AND 200),
  label      text NOT NULL CHECK (char_length(label) BETWEEN 2 AND 200),
  system_key text REFERENCES public.receipt_line_systems(system_key),
  parts_usd  numeric(12,2),
  labor_usd  numeric(12,2),
  hours      numeric(6,2),
  total_usd  numeric(12,2) NOT NULL,
  PRIMARY KEY (paper_id, job_no)
);

CREATE TABLE IF NOT EXISTS public.listing_paper_candidates (
  image_id      uuid PRIMARY KEY REFERENCES public.vehicle_images(id),
  sell_event_id uuid REFERENCES public.vehicle_events(id),
  vehicle_id    uuid NOT NULL REFERENCES public.vehicles(id),
  detector      text NOT NULL,
  score         numeric(5,4) NOT NULL CHECK (score BETWEEN 0 AND 1),
  state         text NOT NULL DEFAULT 'queued' CHECK (state IN ('queued','read','not_paper')),
  queued_at     timestamptz NOT NULL DEFAULT now(),
  decided_at    timestamptz
);
CREATE INDEX IF NOT EXISTS listing_paper_candidates_queue ON public.listing_paper_candidates (state, score DESC) WHERE state = 'queued';

COMMENT ON TABLE public.listing_papers IS
  'One document a seller photographed into a sale listing (grain: sale event x vendor x document number x kind). Evidence about that car''s span, not the owner''s books. No person columns. Written only by record_listing_paper; append-only, supersession only.';
COMMENT ON TABLE public.listing_paper_pages IS 'Which gallery images (vehicle_images) are the pages of a listing paper (grain: paper x page).';
COMMENT ON TABLE public.listing_paper_jobs IS 'Job groups as the shop printed them on a listing paper (grain: paper x job), keyed to receipt_line_systems.';
COMMENT ON TABLE public.listing_paper_candidates IS 'Gallery images a detector scored as paper (grain: image). The queue a paper reader drains; state queued | read | not_paper.';

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['listing_papers','listing_paper_pages','listing_paper_jobs','listing_paper_candidates'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated, service_role', t);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', t);
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.guard_listing_paper()
RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, public AS $fn$
DECLARE pid uuid;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION '%: a landed paper is never deleted; supersede it', TG_TABLE_NAME USING ERRCODE = '42501';
  END IF;
  pid := coalesce(to_jsonb(NEW) ->> 'paper_id', to_jsonb(NEW) ->> 'id')::uuid;
  IF TG_OP = 'INSERT' THEN
    IF coalesce(current_setting('nuke.listing_paper_writer', true), '') IS DISTINCT FROM pid::text THEN
      RAISE EXCEPTION '%: rows land only through record_listing_paper', TG_TABLE_NAME USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;
  IF TG_TABLE_NAME <> 'listing_papers'
     OR (to_jsonb(NEW) - 'superseded_by' - 'superseded_at') IS DISTINCT FROM (to_jsonb(OLD) - 'superseded_by' - 'superseded_at')
     OR OLD.superseded_by IS NOT NULL THEN
    RAISE EXCEPTION '%: only an unset supersession may be set', TG_TABLE_NAME USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END $fn$;

DROP TRIGGER IF EXISTS trg_guard_listing_papers ON public.listing_papers;
CREATE TRIGGER trg_guard_listing_papers BEFORE INSERT OR UPDATE OR DELETE ON public.listing_papers
  FOR EACH ROW EXECUTE FUNCTION public.guard_listing_paper();
DROP TRIGGER IF EXISTS trg_guard_listing_paper_pages ON public.listing_paper_pages;
CREATE TRIGGER trg_guard_listing_paper_pages BEFORE INSERT OR UPDATE OR DELETE ON public.listing_paper_pages
  FOR EACH ROW EXECUTE FUNCTION public.guard_listing_paper();
DROP TRIGGER IF EXISTS trg_guard_listing_paper_jobs ON public.listing_paper_jobs;
CREATE TRIGGER trg_guard_listing_paper_jobs BEFORE INSERT OR UPDATE OR DELETE ON public.listing_paper_jobs
  FOR EACH ROW EXECUTE FUNCTION public.guard_listing_paper();

CREATE OR REPLACE FUNCTION public.record_listing_paper(
  p_sell_event_id uuid, p_paper jsonb, p_pages jsonb, p_jobs jsonb, p_reader jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE
  d        jsonb := coalesce(p_paper, '{}'::jsonb);
  pages    jsonb := CASE WHEN jsonb_typeof(p_pages) = 'array' THEN p_pages ELSE '[]'::jsonb END;
  jobs     jsonb := CASE WHEN jsonb_typeof(p_jobs) = 'array' THEN p_jobs ELSE '[]'::jsonb END;
  ev       public.vehicle_events%ROWTYPE;
  v_vin    text;
  reasons  text[] := '{}';
  held     text[] := '{}';
  existing uuid;
  new_id   uuid := gen_random_uuid();
  v_total  numeric := NULLIF(d ->> 'total_usd', '')::numeric;
  v_jobsum numeric;
  v_pvin   text := upper(NULLIF(btrim(d ->> 'vin_on_paper'), ''));
  v_match  boolean;
  v_settle uuid := NULLIF(d ->> 'settles_paper_id', '')::uuid;
  v_counts boolean;
BEGIN
  SELECT * INTO ev FROM public.vehicle_events e WHERE e.id = p_sell_event_id;
  IF NOT FOUND OR ev.vehicle_id IS NULL THEN reasons := array_append(reasons, 'sell_event_unknown'); END IF;
  IF coalesce(d ->> 'paper_kind', '') NOT IN ('invoice','repair_order','estimate','payment_receipt','parts_order','other') THEN reasons := array_append(reasons, 'paper_kind'); END IF;
  IF char_length(btrim(coalesce(d ->> 'vendor_name', ''))) < 2 THEN reasons := array_append(reasons, 'vendor_name'); END IF;
  IF char_length(btrim(coalesce(d ->> 'document_number', ''))) < 1 THEN reasons := array_append(reasons, 'document_number'); END IF;
  IF NULLIF(d ->> 'paper_date', '') IS NULL THEN reasons := array_append(reasons, 'paper_date'); END IF;
  IF v_total IS NULL OR v_total < 0 THEN reasons := array_append(reasons, 'total_usd'); END IF;
  IF NULLIF(d ->> 'read_at', '') IS NULL THEN reasons := array_append(reasons, 'read_at_missing'); END IF;
  IF jsonb_array_length(pages) = 0 THEN reasons := array_append(reasons, 'no_pages'); END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(pages) x(id)
              WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_images i WHERE i.id = x.id::uuid AND i.vehicle_id = ev.vehicle_id)) THEN
    reasons := array_append(reasons, 'page_image_not_of_this_vehicle');
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(jobs) j
              WHERE j ->> 'system_key' IS NOT NULL
                AND NOT EXISTS (SELECT 1 FROM public.receipt_line_systems s WHERE s.system_key = j ->> 'system_key')) THEN
    reasons := array_append(reasons, 'system_key_unknown');
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(jobs) j WHERE NULLIF(j ->> 'total_usd', '') IS NULL OR char_length(coalesce(j ->> 'label', '')) < 2) THEN
    reasons := array_append(reasons, 'job_incomplete');
  END IF;
  IF v_settle IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.listing_papers p WHERE p.id = v_settle AND p.sell_event_id = p_sell_event_id) THEN
    reasons := array_append(reasons, 'settles_paper_unknown');
  END IF;
  IF cardinality(reasons) > 0 THEN
    RETURN jsonb_build_object('disposition', 'refused', 'reasons', to_jsonb(reasons), 'writes', 0);
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('listing_paper_v1:' || p_sell_event_id || ':' || lower(btrim(d ->> 'vendor_name')) || ':'
                                                 || btrim(d ->> 'document_number') || ':' || (d ->> 'paper_kind'), 0));
  SELECT p.id INTO existing FROM public.listing_papers p
   WHERE p.sell_event_id = p_sell_event_id AND lower(p.vendor_name) = lower(btrim(d ->> 'vendor_name'))
     AND p.document_number = btrim(d ->> 'document_number') AND p.paper_kind = d ->> 'paper_kind' AND p.superseded_by IS NULL;
  IF existing IS NOT NULL AND NULLIF(d ->> 'supersedes', '')::uuid IS DISTINCT FROM existing THEN
    RETURN jsonb_build_object('disposition', 'landed', 'paper_id', existing, 'duplicate', true, 'writes', 0);
  END IF;

  SELECT upper(v.vin) INTO v_vin FROM public.vehicles v WHERE v.id = ev.vehicle_id;
  v_match := CASE WHEN v_pvin IS NULL THEN NULL ELSE (v_vin IS NOT NULL AND v_pvin = v_vin) END;
  IF v_match IS FALSE THEN held := array_append(held, 'vin_on_paper_is_not_this_car'); END IF;
  SELECT sum((j ->> 'total_usd')::numeric) INTO v_jobsum FROM jsonb_array_elements(jobs) j;
  IF v_jobsum IS NOT NULL AND abs(v_jobsum - v_total) > greatest(1, v_total * 0.01) AND NOT coalesce((d ->> 'total_is_partial')::boolean, false) THEN
    held := array_append(held, 'jobs_do_not_reconcile');
  END IF;
  v_counts := (d ->> 'paper_kind') IN ('invoice','repair_order','parts_order','payment_receipt','estimate')
              AND v_settle IS NULL AND coalesce((d ->> 'counts_as_spend')::boolean, true);

  IF existing IS NOT NULL THEN
    UPDATE public.listing_papers SET superseded_by = new_id, superseded_at = now() WHERE id = existing;
  END IF;
  PERFORM set_config('nuke.listing_paper_writer', new_id::text, true);
  INSERT INTO public.listing_papers (id, sell_event_id, vehicle_id, paper_kind, vendor_name, vendor_region, document_number,
    paper_date, total_usd, total_is_partial, vin_on_paper, vin_matches, mileage_in, mileage_out, counts_as_spend,
    settles_paper_id, disposition, held_reasons, reader, read_at)
  VALUES (new_id, p_sell_event_id, ev.vehicle_id, d ->> 'paper_kind', btrim(d ->> 'vendor_name'), NULLIF(btrim(d ->> 'vendor_region'), ''),
    btrim(d ->> 'document_number'), (d ->> 'paper_date')::date, v_total, coalesce((d ->> 'total_is_partial')::boolean, false),
    v_pvin, v_match, NULLIF(d ->> 'mileage_in', '')::integer, NULLIF(d ->> 'mileage_out', '')::integer, v_counts, v_settle,
    CASE WHEN cardinality(held) > 0 THEN 'held' ELSE 'admitted' END, held, coalesce(p_reader, '{}'::jsonb), (d ->> 'read_at')::timestamptz);
  INSERT INTO public.listing_paper_pages (paper_id, image_id, page_no)
    SELECT new_id, x.id::uuid, x.ord::smallint FROM jsonb_array_elements_text(pages) WITH ORDINALITY x(id, ord);
  INSERT INTO public.listing_paper_jobs (paper_id, job_no, label, system_key, parts_usd, labor_usd, hours, total_usd)
    SELECT new_id, j.ord::smallint, left(j.e ->> 'label', 200), j.e ->> 'system_key', NULLIF(j.e ->> 'parts_usd', '')::numeric,
           NULLIF(j.e ->> 'labor_usd', '')::numeric, NULLIF(j.e ->> 'hours', '')::numeric, (j.e ->> 'total_usd')::numeric
      FROM jsonb_array_elements(jobs) WITH ORDINALITY j(e, ord);
  PERFORM set_config('nuke.listing_paper_writer', '', true);

  UPDATE public.listing_paper_candidates c SET state = 'read', decided_at = now()
   WHERE c.image_id IN (SELECT x::uuid FROM jsonb_array_elements_text(pages) x) AND c.state = 'queued';

  RETURN jsonb_build_object('disposition', CASE WHEN cardinality(held) > 0 THEN 'held' ELSE 'admitted' END, 'paper_id', new_id,
    'held_reasons', to_jsonb(held), 'counts_as_spend', v_counts, 'duplicate', false,
    'writes', 1 + jsonb_array_length(pages) + jsonb_array_length(jobs));
END $fn$;
COMMENT ON FUNCTION public.record_listing_paper(uuid, jsonb, jsonb, jsonb, jsonb) IS
  'The one writer of listing_papers, its pages and jobs. paper: paper_kind, vendor_name, vendor_region, document_number, paper_date, total_usd, total_is_partial, vin_on_paper, mileage_in, mileage_out, settles_paper_id, counts_as_spend, read_at, supersedes. pages: vehicle_images ids in page order. jobs: label, system_key, parts_usd, labor_usd, hours, total_usd. Refuses with reasons; holds on a VIN that is not the car''s or jobs that do not reconcile.';
REVOKE ALL ON FUNCTION public.record_listing_paper(uuid, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_listing_paper(uuid, jsonb, jsonb, jsonb, jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.queue_listing_paper_candidates(p_rows jsonb)
RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
  WITH ins AS (
    INSERT INTO public.listing_paper_candidates (image_id, sell_event_id, vehicle_id, detector, score)
    SELECT i.id, NULLIF(r ->> 'sell_event_id', '')::uuid, i.vehicle_id, r ->> 'detector', (r ->> 'score')::numeric
      FROM jsonb_array_elements(p_rows) r JOIN public.vehicle_images i ON i.id = (r ->> 'image_id')::uuid
     WHERE i.vehicle_id IS NOT NULL
    ON CONFLICT (image_id) DO NOTHING RETURNING 1)
  SELECT count(*)::integer FROM ins;
$fn$;
REVOKE ALL ON FUNCTION public.queue_listing_paper_candidates(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.queue_listing_paper_candidates(jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.vehicle_paper_spend(p_vehicle_id uuid)
RETURNS TABLE (sell_event_id uuid, bought_on date, sold_on date, papers integer, papers_held integer, paper_usd numeric,
               first_paper date, last_paper date, by_system jsonb, stated_low_usd numeric, stated_kind text, paper_over_stated numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public AS $fn$
  WITH sp AS (SELECT * FROM public.vehicle_resale_spans(p_vehicle_id) WHERE usable),
  p AS (
    SELECT lp.*, sp.bought_on, sp.sold_on FROM public.listing_papers lp JOIN sp ON sp.sell_event_id = lp.sell_event_id
     WHERE lp.vehicle_id = p_vehicle_id AND lp.superseded_by IS NULL
       AND lp.paper_date > sp.bought_on AND lp.paper_date <= sp.sold_on
  ), c AS (SELECT * FROM p WHERE disposition = 'admitted' AND counts_as_spend),
  sys AS (
    SELECT c.sell_event_id, coalesce(j.system_key, 'unkeyed') AS k, sum(j.total_usd) AS usd
      FROM c JOIN public.listing_paper_jobs j ON j.paper_id = c.id GROUP BY 1, 2
  )
  SELECT sp.sell_event_id, sp.bought_on, sp.sold_on,
         (SELECT count(*)::integer FROM c WHERE c.sell_event_id = sp.sell_event_id),
         (SELECT count(*)::integer FROM p WHERE p.sell_event_id = sp.sell_event_id AND p.disposition = 'held'),
         (SELECT sum(c.total_usd) FROM c WHERE c.sell_event_id = sp.sell_event_id),
         (SELECT min(c.paper_date) FROM c WHERE c.sell_event_id = sp.sell_event_id),
         (SELECT max(c.paper_date) FROM c WHERE c.sell_event_id = sp.sell_event_id),
         (SELECT jsonb_object_agg(s.k, s.usd ORDER BY s.usd DESC) FROM sys s WHERE s.sell_event_id = sp.sell_event_id),
         st.low_usd, st.statement_kind,
         round((SELECT sum(c.total_usd) FROM c WHERE c.sell_event_id = sp.sell_event_id) / NULLIF(st.low_usd, 0), 3)
    FROM sp LEFT JOIN public.reported_spend_statements st
         ON st.sell_event_id = sp.sell_event_id AND st.superseded_by IS NULL AND st.spend_scope <> 'task';
$fn$;
COMMENT ON FUNCTION public.vehicle_paper_spend(uuid) IS
  'Per sale event of one vehicle: admitted, counted listing papers dated inside the resale span (count, total, by system, first and last date) beside the seller''s stated spend and the ratio of paper to statement.';
REVOKE ALL ON FUNCTION public.vehicle_paper_spend(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vehicle_paper_spend(uuid) TO service_role;

COMMIT;
