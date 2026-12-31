-- Contract: 20261230083000, on the live check and watch (both bodies are production's, prosrc md5 checked). While a withheld row is protected, no probe reads one
-- back as a visitor or a signed-in stranger. Each goes red, and the watch fails, when its protection goes: the policy dropped, a listing or a
-- reading that lands without being listed, the notes table opened. A row that holds no contact is never sampled. Applied twice, undone once.
-- Disposable PG17 only. Every row here is invented.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\ir test_private_row_reader_probes.sql
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text NOT NULL UNIQUE,
  config_value jsonb NOT NULL, description text, updated_at timestamptz DEFAULT now(), updated_by uuid);
\ir ../migrations/20261125204500_private_row_policy_copy_drift.sql
\ir ../migrations/20261125235500_private_row_watch_budget.sql
\ir ../migrations/20261126013700_private_row_watch_missing_age.sql
\ir ../migrations/20261126014900_private_row_private_column.sql
\ir ../migrations/20261209233100_private_row_probe_sample_cap.sql
DO $$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.assay_private_row_exposure()'::regprocedure) <> 'e0b14e22429ee0d3b2f0387030377bb9'
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.private_row_exposure_watch()'::regprocedure) <> 'b99f4bf8c503df9b2d8bfd76c103b72f' THEN
    RAISE EXCEPTION 'FAIL: the fixture''s check or watch is not production''s body';
  END IF;
END $$;
UPDATE public.private_row_probes SET active = false;
UPDATE public.private_row_policy_copies SET active = false;

CREATE TABLE public.contact_withheld_rows (relation text NOT NULL, row_id uuid NOT NULL, noted_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (relation, row_id));
REVOKE ALL ON public.contact_withheld_rows FROM PUBLIC, anon, authenticated;
CREATE FUNCTION public.t_withheld(p_relation text, p_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.relation = p_relation AND w.row_id = p_id) $$;
-- Stand-ins for the two rules: the text holds a contact when it says so.
CREATE FUNCTION public.listing_labels_hold_contact(p_data jsonb, p_metadata jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(p_data->>'trim', '') ~ 'CONTACT' $$;
CREATE FUNCTION public.reading_holds_contact(p_reading jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT p_reading::text ~ 'CONTACT' $$;

CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), kind text, structured_data jsonb, extraction_metadata jsonb, ingested_at timestamptz DEFAULT now());
CREATE TABLE public.description_discoveries (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), raw_extraction jsonb, discovered_at timestamptz DEFAULT now());
CREATE TABLE public.comment_discoveries (LIKE public.description_discoveries INCLUDING ALL, FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_notes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), note text);
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['vehicle_observations', 'description_discoveries', 'comment_discoveries', 'vehicle_notes'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated', t);
    IF t <> 'vehicle_notes' THEN
      EXECUTE format('CREATE POLICY everyone ON public.%I FOR SELECT USING (true)', t);
      EXECUTE format('CREATE POLICY withheld ON public.%I AS RESTRICTIVE FOR SELECT USING (NOT public.t_withheld(%L, id))', t, t);
    END IF;
  END LOOP;
END $$;
-- 60 of each hold a contact and are listed; 40 do not. The listed ones landed long ago.
INSERT INTO public.vehicle_observations (vehicle_id, kind, structured_data, ingested_at)
SELECT (SELECT id FROM public.vehicles WHERE is_public ORDER BY id LIMIT 1), 'listing', jsonb_build_object('trim', CASE WHEN g <= 60 THEN 'LX CONTACT' ELSE 'LX' END), now() - CASE WHEN g <= 60 THEN interval '9 days' ELSE interval '0' END FROM generate_series(1, 100) g;
INSERT INTO public.comment_discoveries (vehicle_id, raw_extraction, discovered_at)
SELECT (SELECT id FROM public.vehicles WHERE is_public ORDER BY id LIMIT 1), jsonb_build_object('quote', CASE WHEN g <= 60 THEN 'CONTACT' ELSE 'fine' END), now() - CASE WHEN g <= 60 THEN interval '9 days' ELSE interval '0' END FROM generate_series(1, 100) g;
INSERT INTO public.description_discoveries (vehicle_id, raw_extraction, discovered_at) SELECT vehicle_id, raw_extraction, discovered_at FROM public.comment_discoveries;
INSERT INTO public.vehicle_notes (vehicle_id, note) SELECT (SELECT id FROM public.vehicles WHERE is_public ORDER BY id LIMIT 1), 'a note' FROM generate_series(1, 5);
INSERT INTO public.contact_withheld_rows (relation, row_id)
SELECT 'vehicle_observations', id FROM public.vehicle_observations WHERE structured_data->>'trim' ~ 'CONTACT'
UNION ALL SELECT 'comment_discoveries', id FROM public.comment_discoveries WHERE raw_extraction::text ~ 'CONTACT'
UNION ALL SELECT 'description_discoveries', id FROM public.description_discoveries WHERE raw_extraction::text ~ 'CONTACT';

\ir ../migrations/20261230083000_withheld_rows_probed.sql
\ir ../migrations/20261230083000_withheld_rows_probed.sql

-- What the check reads, as 'relation: sampled/anon/stranger'.
CREATE FUNCTION public.t_read() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(format('%s: %s/%s/%s', e->>'relation', e->>'private_sampled', e#>>'{visible,anon}', e#>>'{visible,authenticated}'), ', ' ORDER BY e->>'relation', (e->>'private_sampled')::int DESC)
    FROM jsonb_array_elements(public.assay_private_row_exposure()->'relations') e $$;
CREATE FUNCTION public.t_is(p_what text, p_want text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v text := public.t_read();
BEGIN IF v IS DISTINCT FROM p_want THEN RAISE EXCEPTION 'FAIL: %: read %', p_what, v; END IF; END $$;
CREATE FUNCTION public.t_watch() RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text; BEGIN PERFORM public.private_row_exposure_watch(); RETURN 'green'; EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS v = MESSAGE_TEXT; RETURN v; END $$;

DO $$ BEGIN IF (SELECT count(*) FROM public.private_row_probes WHERE active) <> 6 THEN RAISE EXCEPTION 'FAIL: six probes, once each'; END IF; END $$;
SELECT public.t_is('protected', 'comment_discoveries: 10/0/0, comment_discoveries: 0/0/0, description_discoveries: 10/0/0, vehicle_notes: 5/0/0, vehicle_observations: 10/0/0, vehicle_observations: 0/0/0');
DO $$ BEGIN IF public.t_watch() <> 'green' THEN RAISE EXCEPTION 'FAIL: the watch is not green while all is protected: %', public.t_watch(); END IF; END $$;

-- One policy gone: that relation only.
DROP POLICY withheld ON public.description_discoveries;
SELECT public.t_is('a dropped policy', 'comment_discoveries: 10/0/0, comment_discoveries: 0/0/0, description_discoveries: 10/10/10, vehicle_notes: 5/0/0, vehicle_observations: 10/0/0, vehicle_observations: 0/0/0');
DO $$ BEGIN IF public.t_watch() !~ 'description_discoveries \[contact-withheld\]' THEN RAISE EXCEPTION 'FAIL: the watch says %', public.t_watch(); END IF; END $$;
CREATE POLICY withheld ON public.description_discoveries AS RESTRICTIVE FOR SELECT USING (NOT public.t_withheld('description_discoveries', id));

-- A listing and a reading that land with a contact and are never listed: the register cannot show them, the rule does.
INSERT INTO public.vehicle_observations (vehicle_id, kind, structured_data) VALUES ((SELECT id FROM public.vehicles WHERE is_public ORDER BY id LIMIT 1), 'listing', '{"trim": "SE CONTACT"}'), ((SELECT id FROM public.vehicles WHERE is_public ORDER BY id LIMIT 1), 'comment', '{"trim": "SE CONTACT"}');
SELECT public.t_is('an unlisted listing', 'comment_discoveries: 10/0/0, comment_discoveries: 0/0/0, description_discoveries: 10/0/0, vehicle_notes: 5/0/0, vehicle_observations: 10/0/0, vehicle_observations: 1/1/1');
INSERT INTO public.comment_discoveries (vehicle_id, raw_extraction) VALUES ((SELECT id FROM public.vehicles WHERE is_public ORDER BY id LIMIT 1), '{"quote": "CONTACT"}');
SELECT public.t_is('and an unlisted reading', 'comment_discoveries: 10/0/0, comment_discoveries: 1/1/1, description_discoveries: 10/0/0, vehicle_notes: 5/0/0, vehicle_observations: 10/0/0, vehicle_observations: 1/1/1');
INSERT INTO public.contact_withheld_rows (relation, row_id)
SELECT 'vehicle_observations', id FROM public.vehicle_observations WHERE structured_data->>'trim' = 'SE CONTACT' AND kind = 'listing'
UNION ALL SELECT 'comment_discoveries', id FROM public.comment_discoveries WHERE raw_extraction::text ~ 'CONTACT' ON CONFLICT DO NOTHING;
SELECT public.t_is('listed, they are kept', 'comment_discoveries: 10/0/0, comment_discoveries: 1/0/0, description_discoveries: 10/0/0, vehicle_notes: 5/0/0, vehicle_observations: 10/0/0, vehicle_observations: 1/0/0');

-- The notes opened to signed-in people only.
CREATE POLICY opened ON public.vehicle_notes FOR SELECT TO authenticated USING (true);
SELECT public.t_is('opened notes', 'comment_discoveries: 10/0/0, comment_discoveries: 1/0/0, description_discoveries: 10/0/0, vehicle_notes: 5/0/5, vehicle_observations: 10/0/0, vehicle_observations: 1/0/0');

\ir ../rollbacks/20261230083000_withheld_rows_probed_down.sql
DO $$ BEGIN IF EXISTS (SELECT 1 FROM public.private_row_probes WHERE active OR owner_lane = 'contact-withheld') THEN RAISE EXCEPTION 'FAIL: undone, the six probes are gone'; END IF; END $$;
