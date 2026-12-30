-- Contract: 20261230135500 car_rows_follow_the_car. A row about a car is as readable as the car. Empty disposable PG17 only, as a superuser (event triggers).
-- Six kinds of reader (a visitor, somebody signed in, the owner of the private car, the seller, the dealer, the server) read every table before and after:
--   * an open rule gives the rows of cars its reader may open, and of no car; deleted cars are gone, merged public ones stay;
--   * what another rule gives (a seller's own listing, a dealer's own stock) is still given, also where the car is private;
--   * a row that names its reader (a column that points at a person) stays readable to them, and to nobody else for that;
--   * rules that look at the car, a photo, the reader or a function, the server's own, and rules for writing are left as they were, to the letter;
--   * a car named by other columns, also where only the name says so; a vehicle_id that points at another table is left alone;
--   * two open rules on one table; signed-in-only rules, also those that only ask whether somebody is signed in; a rule for every command; the exceptions;
--   * the record of the function that restates a rule moves with it, unless it had drifted;
--   * nothing is done while the links of organizations do not carry their flag yet;
--   * the event trigger: a new table, a rule set back to open, a column added later, a table of another role, an exception made first; it never stops the
--     command, and it leaves alone a table that the policies of vehicles read (a loop) without holding up the next one;
--   * but one command: what would close such a loop is refused as it is written, or no car could be read any more. Work on other tables goes on while there is
--     one, stored views and views that run as their owner close none, and vehicles itself can be renamed;
--   * the watch fails while a rule is open or row security is off, and says which; run twice changes nothing;
--   * each change is on record, before and after; the undo brings every rule back to the letter, but one that somebody has changed since. Where the watch was
--     changed since it stops with the rules back; it can be run again; it keeps what is still needed: what a renamed rule said, the exceptions of others.
\ir test_private_row_reader_probes.sql
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text NOT NULL UNIQUE,
  config_value jsonb NOT NULL, description text, updated_at timestamptz DEFAULT now(), updated_by uuid);
\ir ../migrations/20261125204500_private_row_policy_copy_drift.sql
\ir ../migrations/20261125235500_private_row_watch_budget.sql
\ir ../migrations/20261126013700_private_row_watch_missing_age.sql
SET client_min_messages = warning;

CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT auth.jwt()->>'role' $$;
GRANT EXECUTE ON FUNCTION auth.jwt(), auth.role() TO anon, authenticated, service_role;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE TABLE public.profiles (id uuid PRIMARY KEY REFERENCES auth.users (id));
INSERT INTO auth.users SELECT ('a0000000-0000-0000-0000-00000000000' || n)::uuid FROM unnest(ARRAY[1, 2, 3, 9]) n;
INSERT INTO public.profiles SELECT id FROM auth.users;

-- vehicles with its live read rules
ALTER TABLE public.vehicles ADD COLUMN user_id uuid, ADD COLUMN merged_into_vehicle_id uuid REFERENCES public.vehicles (id);
GRANT SELECT (user_id, merged_into_vehicle_id) ON public.vehicles TO anon, authenticated;
GRANT SELECT ON public.vehicles TO service_role;
CREATE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamptz, p_merged uuid) RETURNS boolean LANGUAGE sql IMMUTABLE AS
$$ SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged IS NOT NULL) $$;
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT USING (public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) OR auth.role() = 'service_role');
CREATE POLICY vehicles_private_select ON public.vehicles FOR SELECT USING (NOT public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) AND user_id = (SELECT auth.uid()));
CREATE POLICY vehicles_anon_public_only ON public.vehicles AS RESTRICTIVE FOR SELECT TO anon USING (is_public = true);
INSERT INTO public.vehicles (id, is_public, deleted_at, user_id, merged_into_vehicle_id) VALUES
  ('c0000000-0000-0000-0000-000000000001', true, NULL, NULL, NULL),                                              -- public
  ('c0000000-0000-0000-0000-000000000002', false, NULL, 'a0000000-0000-0000-0000-000000000001', NULL),           -- private, its owner is a…1
  ('c0000000-0000-0000-0000-000000000003', true, now(), NULL, NULL),                                             -- deleted
  ('c0000000-0000-0000-0000-000000000004', true, now(), NULL, 'c0000000-0000-0000-0000-000000000001');           -- deleted, merged into the public one
-- one row for each car and one that names none; `row` says which
CREATE FUNCTION public.fx_fill(p_table text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE format('INSERT INTO public.%I (row, vehicle_id) VALUES (''public'', ''c0000000-0000-0000-0000-000000000001''), (''private'', ''c0000000-0000-0000-0000-000000000002''),
                  (''deleted'', ''c0000000-0000-0000-0000-000000000003''), (''merged'', ''c0000000-0000-0000-0000-000000000004''), (''none'', NULL)', p_table);
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', p_table);
  EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated, service_role', p_table);
END $$;

ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY fx_images_read ON public.vehicle_images FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_images.vehicle_id));

CREATE TABLE public.fx_open (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_two (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_signed (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_seller (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), status text DEFAULT 'active', seller_id uuid);
CREATE TABLE public.fx_members (dealer text, user_id uuid);
CREATE TABLE public.fx_dealer (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), dealer text DEFAULT 'd1');
CREATE TABLE public.fx_all (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_fold (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_server (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_admin (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_shut (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_already (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_photo (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), image_id uuid REFERENCES public.vehicle_images (id));
CREATE TABLE public.fx_asks (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_inbox (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_pair (row text PRIMARY KEY, kept_id uuid REFERENCES public.vehicles (id), gone_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_nocar (row text PRIMARY KEY, title text);
CREATE TABLE public.fx_note (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), note text DEFAULT 'x', writer uuid REFERENCES auth.users (id), about uuid REFERENCES public.profiles (id));
CREATE TABLE public.fx_models (id uuid PRIMARY KEY);
-- guardrail-allow(center-key-fk): fx_related.related_vehicle_id: a test table; a car that only the name of its column gives away is the case tested
CREATE TABLE public.fx_related (row text PRIMARY KEY, related_vehicle_id uuid);                                         -- names its car, and nothing says what it points at
CREATE TABLE public.fx_model (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.fx_models (id));                  -- names something else
CREATE TABLE public.fx_both (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.fx_models (id), car_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_like (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), like_vehicle_id uuid REFERENCES public.vehicles (id));  -- about the first
CREATE TABLE public.fx_named (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_somebody (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_somebody_too (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.fx_mine (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), writer uuid DEFAULT 'a0000000-0000-0000-0000-000000000009');
CREATE TABLE public.field_evidence (row text PRIMARY KEY, id uuid DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), source_type text DEFAULT 'listing', field_name text DEFAULT 'color');
CREATE TABLE public.business_vehicle_fleet (row text PRIMARY KEY, id uuid DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), business text DEFAULT 'b1');
CREATE TABLE public.vehicle_observations (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), source_id uuid DEFAULT 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4');
CREATE TABLE public.organization_vehicles (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), vehicle_readable boolean);
SELECT public.fx_fill(t) FROM unnest(ARRAY['fx_open', 'fx_two', 'fx_signed', 'fx_seller', 'fx_dealer', 'fx_all', 'fx_fold', 'fx_server', 'fx_admin', 'fx_shut', 'fx_already', 'fx_photo', 'fx_asks',
  'fx_inbox', 'fx_note', 'fx_named', 'fx_somebody', 'fx_somebody_too', 'fx_mine', 'field_evidence', 'business_vehicle_fleet', 'vehicle_observations', 'organization_vehicles']) t;
INSERT INTO public.fx_models VALUES ('d0000000-0000-0000-0000-000000000001');
INSERT INTO public.fx_related SELECT row, vehicle_id FROM public.fx_open;
INSERT INTO public.fx_model VALUES ('model', 'd0000000-0000-0000-0000-000000000001');
INSERT INTO public.fx_both SELECT row, 'd0000000-0000-0000-0000-000000000001', vehicle_id FROM public.fx_open;
INSERT INTO public.fx_like VALUES ('public, like private', 'c0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000002'),
  ('private, like public', 'c0000000-0000-0000-0000-000000000002', 'c0000000-0000-0000-0000-000000000001');
UPDATE public.organization_vehicles SET vehicle_readable = row IN ('public', 'merged');
UPDATE public.fx_note SET writer = 'a0000000-0000-0000-0000-000000000009';  -- somebody signed in wrote them all, one is about the dealer, one is a draft
UPDATE public.fx_note SET about = 'a0000000-0000-0000-0000-000000000003' WHERE row = 'private';
INSERT INTO public.fx_note VALUES ('private, a draft', 'c0000000-0000-0000-0000-000000000002', 'draft', 'a0000000-0000-0000-0000-000000000009', NULL);
UPDATE public.fx_seller SET seller_id = 'a0000000-0000-0000-0000-000000000002', status = 'draft' WHERE row = 'private';  -- the seller is not tied to the car
INSERT INTO public.fx_seller VALUES ('private, on sale', 'c0000000-0000-0000-0000-000000000002', 'active', 'a0000000-0000-0000-0000-000000000002');
INSERT INTO public.fx_members VALUES ('d1', 'a0000000-0000-0000-0000-000000000003');
INSERT INTO public.fx_pair VALUES ('public, merged', 'c0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000004'),
  ('public, private', 'c0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000002'), ('private, none', 'c0000000-0000-0000-0000-000000000002', NULL), ('none', NULL, NULL);
INSERT INTO public.fx_nocar VALUES ('a', 'x'), ('b', 'y');
INSERT INTO public.field_evidence (row, vehicle_id, source_type) VALUES ('private, a receipt', 'c0000000-0000-0000-0000-000000000002', 'receipt');
ALTER TABLE public.fx_pair ENABLE ROW LEVEL SECURITY; ALTER TABLE public.fx_nocar ENABLE ROW LEVEL SECURITY; ALTER TABLE public.fx_related ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fx_model ENABLE ROW LEVEL SECURITY; ALTER TABLE public.fx_both ENABLE ROW LEVEL SECURITY; ALTER TABLE public.fx_like ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.fx_like, public.fx_pair, public.fx_related, public.fx_model, public.fx_both, public.fx_nocar, public.fx_members, public.vehicle_images TO anon, authenticated, service_role;
GRANT INSERT ON public.fx_inbox TO authenticated; GRANT DELETE ON public.fx_all TO authenticated;
CREATE FUNCTION public.fx_asks_shown(p_row text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT p_row <> 'none' $$;
CREATE FUNCTION public.vehicle_listing_viewer_tied(p_vehicle_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS
$$ SELECT auth.uid() IS NOT NULL AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND (v.user_id = auth.uid() OR auth.uid() = 'a0000000-0000-0000-0000-000000000002')) $$;

CREATE POLICY "Anyone can read" ON public.fx_open FOR SELECT USING (true);
CREATE POLICY fx_two_visitors ON public.fx_two FOR SELECT TO anon USING (true);
CREATE POLICY fx_two_signed ON public.fx_two FOR SELECT TO authenticated USING (true);
CREATE POLICY fx_signed_read ON public.fx_signed FOR SELECT USING (auth.role() = 'authenticated' OR auth.role() = 'service_role');
CREATE POLICY fx_seller_active ON public.fx_seller FOR SELECT USING (status = 'active');
CREATE POLICY fx_seller_own ON public.fx_seller FOR SELECT USING (seller_id = (SELECT auth.uid()));
CREATE POLICY fx_dealer_all ON public.fx_dealer FOR SELECT USING (true);
CREATE POLICY fx_dealer_own ON public.fx_dealer USING (EXISTS (SELECT 1 FROM public.fx_members m WHERE m.dealer = fx_dealer.dealer AND m.user_id = (SELECT auth.uid())));
CREATE POLICY fx_all_signed ON public.fx_all TO authenticated USING (true);
CREATE POLICY fx_fold_read ON public.fx_fold FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY fx_server_role ON public.fx_server USING (auth.role() = 'service_role');
CREATE POLICY fx_server_jwt ON public.fx_server USING ((auth.jwt() ->> 'role') = 'service_role');
CREATE POLICY fx_admin_read ON public.fx_admin FOR SELECT USING ((auth.jwt() ->> 'role') = 'admin');
CREATE POLICY fx_shut_read ON public.fx_shut FOR SELECT USING (false);
CREATE POLICY fx_already_read ON public.fx_already FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = fx_already.vehicle_id));
CREATE POLICY fx_photo_read ON public.fx_photo FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicle_images i WHERE i.id = fx_photo.image_id));
CREATE POLICY fx_asks_read ON public.fx_asks FOR SELECT USING (public.fx_asks_shown(row));
CREATE POLICY fx_inbox_write ON public.fx_inbox FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY fx_inbox_edit ON public.fx_inbox FOR UPDATE TO authenticated USING (true);
CREATE POLICY fx_pair_read ON public.fx_pair FOR SELECT USING (true);
CREATE POLICY fx_nocar_read ON public.fx_nocar FOR SELECT USING (true);
CREATE POLICY fx_note_read ON public.fx_note FOR SELECT USING (note <> 'draft');
CREATE POLICY fx_related_read ON public.fx_related FOR SELECT USING (true);
CREATE POLICY fx_model_read ON public.fx_model FOR SELECT USING (true);
CREATE POLICY fx_both_read ON public.fx_both FOR SELECT USING (true);
CREATE POLICY fx_like_read ON public.fx_like FOR SELECT USING (true);
CREATE POLICY fx_named_read ON public.fx_named FOR SELECT USING (vehicle_id IS NOT NULL);
CREATE POLICY fx_somebody_read ON public.fx_somebody FOR SELECT USING (auth.uid() IS NOT NULL);
CREATE POLICY fx_somebody_too_read ON public.fx_somebody_too FOR SELECT USING ((SELECT auth.uid()) IS NOT NULL);
CREATE POLICY fx_mine_read ON public.fx_mine FOR SELECT USING (auth.uid() IS NOT NULL AND writer = auth.uid());
-- the live rules of the three tables handled by name
CREATE POLICY "Anyone can view evidence" ON public.field_evidence FOR SELECT USING (
  (COALESCE(source_type, '') <> ALL (ARRAY['invoice', 'receipt']) AND ((SELECT auth.role()) = 'authenticated' OR COALESCE(field_name, '') <> ALL (ARRAY['seller_name', 'seller_phone'])))
  OR ((SELECT auth.role()) = 'authenticated' AND public.vehicle_listing_viewer_tied(vehicle_id)));
CREATE POLICY "Public can view collection fleet" ON public.business_vehicle_fleet FOR SELECT USING (EXISTS (SELECT 1 FROM public.fx_members m WHERE m.dealer = 'd1'));
CREATE POLICY "Anyone views org-vehicle links" ON public.organization_vehicles FOR SELECT USING (true);
CREATE POLICY vo_public_broadcast_read ON public.vehicle_observations FOR SELECT TO anon, authenticated USING (source_id = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4');
CREATE POLICY vo_own_car ON public.vehicle_observations FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_observations.vehicle_id AND v.user_id = (SELECT auth.uid())));
-- the record of the function that restates the rules of field_evidence: up to date
UPDATE public.private_row_policy_copies c SET recorded_hash = h.policy_hash FROM public.private_row_policy_hash('field_evidence', 'p.cmd IN (''SELECT'', ''ALL'')') h WHERE c.relation = 'field_evidence';
UPDATE public.private_row_policy_copies c SET recorded_hash = repeat('0', 32) WHERE c.relation = 'vehicle_observations';
UPDATE public.private_row_policy_copies c SET active = false;

-- where the links of organizations do not carry their flag yet: run as the deploy runs it, it stops before anything is done
CREATE TABLE public.fx_rules_first AS SELECT polname::text AS p, pg_get_expr(polqual, polrelid) AS q FROM pg_policy;
\set said `"$DB_CONTRACT_PSQL" -X -v ON_ERROR_STOP=1 -d :'DBNAME' -f supabase/migrations/20261230135500_car_rows_follow_the_car.sql 2>&1 | grep ERROR`
CREATE TABLE public.fx_said AS SELECT :'said'::text AS said;
DO $$ BEGIN
  IF (SELECT said !~ 'comes after 20261230141000' FROM public.fx_said) OR to_regclass('public.car_rows_open_on_purpose') IS NOT NULL
     OR EXISTS (SELECT 1 FROM public.fx_rules_first f JOIN pg_policy p ON p.polname = f.p WHERE pg_get_expr(p.polqual, p.polrelid) IS DISTINCT FROM f.q)
  THEN RAISE EXCEPTION 'Contract failed: it did not wait for the links of organizations: %', (SELECT said FROM public.fx_said); END IF; END $$;
ALTER POLICY "Anyone views org-vehicle links" ON public.organization_vehicles RENAME TO organization_vehicles_read_public;
ALTER POLICY organization_vehicles_read_public ON public.organization_vehicles USING (vehicle_readable);

-- what each reader gets from each table
CREATE FUNCTION public.fx_reads(p_table text, p_who text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE out text; v_sub text := CASE p_who WHEN 'owner' THEN 'a0000000-0000-0000-0000-000000000001' WHEN 'seller' THEN 'a0000000-0000-0000-0000-000000000002'
                                         WHEN 'dealer' THEN 'a0000000-0000-0000-0000-000000000003' WHEN 'signed in' THEN 'a0000000-0000-0000-0000-000000000009' END;
        v_role text := CASE p_who WHEN 'visitor' THEN 'anon' WHEN 'server' THEN 'service_role' ELSE 'authenticated' END;
BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('role', v_role, 'sub', v_sub))::text, true), set_config('role', v_role, true);
  EXECUTE format('SELECT string_agg(x.row, '' | '' ORDER BY x.row) FROM public.%I x', p_table) INTO out;
  PERFORM set_config('role', 'none', true), set_config('request.jwt.claims', '', true);
  RETURN coalesce(out, '-');
END $$;
CREATE TABLE public.fx_before AS
  SELECT t.t, w.w, public.fx_reads(t.t, w.w) AS got
    FROM unnest(ARRAY['fx_open', 'fx_two', 'fx_signed', 'fx_seller', 'fx_dealer', 'fx_all', 'fx_fold', 'fx_server', 'fx_admin', 'fx_shut', 'fx_already', 'fx_photo', 'fx_asks', 'fx_inbox', 'fx_pair',
                      'fx_nocar', 'fx_note', 'fx_related', 'fx_model', 'fx_both', 'fx_like', 'fx_named', 'fx_somebody', 'fx_somebody_too', 'fx_mine', 'field_evidence', 'business_vehicle_fleet', 'vehicle_observations', 'organization_vehicles']) t
   CROSS JOIN unnest(ARRAY['visitor', 'signed in', 'owner', 'seller', 'dealer', 'server']) w;
CREATE TABLE public.fx_rules_before AS SELECT polrelid::regclass::text AS t, polname::text AS p, pg_get_expr(polqual, polrelid) AS q, pg_get_expr(polwithcheck, polrelid) AS c, polroles, polcmd, polpermissive FROM pg_policy;

-- the exception is made first, as a migration would
CREATE TABLE public.car_rows_open_on_purpose (table_name text NOT NULL, policy_name text NOT NULL, reason text NOT NULL CHECK (length(btrim(reason)) >= 40),
  added_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (table_name, policy_name));
INSERT INTO public.car_rows_open_on_purpose VALUES ('fx_fold', 'fx_fold_read', 'A fold read whole on every feed; its writer admits public cars only.');

\ir ../migrations/20261230135500_car_rows_follow_the_car.sql
CREATE TABLE public.fx_rules_once AS SELECT polrelid::regclass::text AS t, polname::text AS p, pg_get_expr(polqual, polrelid) AS q FROM pg_policy;
CREATE TABLE public.fx_record_once AS SELECT * FROM public.car_rows_narrowed;
\ir ../migrations/20261230135500_car_rows_follow_the_car.sql
RESET lock_timeout;

CREATE FUNCTION public.fx_ok(p_label text, p_ok boolean, p_saw text DEFAULT '') RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: % %', p_label, p_saw; END IF; END $$;

DO $$
DECLARE r record;
BEGIN
  -- every cell that is not the same as before, and nothing else
  FOR r IN
    WITH want (t, w, got) AS (VALUES
      ('fx_open', 'visitor', 'merged | none | public'), ('fx_open', 'signed in', 'merged | none | public'), ('fx_open', 'owner', 'merged | none | private | public'),
      ('fx_open', 'seller', 'merged | none | public'), ('fx_open', 'dealer', 'merged | none | public'),
      ('fx_two', 'visitor', 'merged | none | public'), ('fx_two', 'signed in', 'merged | none | public'), ('fx_two', 'owner', 'merged | none | private | public'),
      ('fx_two', 'seller', 'merged | none | public'), ('fx_two', 'dealer', 'merged | none | public'),
      ('fx_signed', 'signed in', 'merged | none | public'), ('fx_signed', 'owner', 'merged | none | private | public'), ('fx_signed', 'seller', 'merged | none | public'),
      ('fx_signed', 'dealer', 'merged | none | public'),
      ('fx_seller', 'visitor', 'merged | none | public'), ('fx_seller', 'signed in', 'merged | none | public'), ('fx_seller', 'owner', 'merged | none | private, on sale | public'),
      ('fx_seller', 'seller', 'merged | none | private | private, on sale | public'), ('fx_seller', 'dealer', 'merged | none | public'),
      ('fx_dealer', 'visitor', 'merged | none | public'), ('fx_dealer', 'signed in', 'merged | none | public'), ('fx_dealer', 'owner', 'merged | none | private | public'),
      ('fx_dealer', 'seller', 'merged | none | public'),
      ('fx_all', 'signed in', 'merged | none | public'), ('fx_all', 'owner', 'merged | none | private | public'), ('fx_all', 'seller', 'merged | none | public'), ('fx_all', 'dealer', 'merged | none | public'),
      ('fx_note', 'visitor', 'merged | none | public'), ('fx_note', 'signed in', 'deleted | merged | none | private | public'), ('fx_note', 'owner', 'merged | none | private | public'),
      ('fx_note', 'seller', 'merged | none | public'), ('fx_note', 'dealer', 'merged | none | private | public'),
      ('fx_pair', 'visitor', 'none | public, merged'), ('fx_pair', 'signed in', 'none | public, merged'), ('fx_pair', 'seller', 'none | public, merged'), ('fx_pair', 'dealer', 'none | public, merged'),
      ('fx_related', 'visitor', 'merged | none | public'), ('fx_related', 'signed in', 'merged | none | public'), ('fx_related', 'owner', 'merged | none | private | public'),
      ('fx_related', 'seller', 'merged | none | public'), ('fx_related', 'dealer', 'merged | none | public'),
      ('fx_both', 'visitor', 'merged | none | public'), ('fx_both', 'signed in', 'merged | none | public'), ('fx_both', 'owner', 'merged | none | private | public'),
      ('fx_both', 'seller', 'merged | none | public'), ('fx_both', 'dealer', 'merged | none | public'),
      ('fx_like', 'visitor', 'public, like private'), ('fx_like', 'signed in', 'public, like private'), ('fx_like', 'seller', 'public, like private'), ('fx_like', 'dealer', 'public, like private'),
      ('fx_named', 'visitor', 'merged | public'), ('fx_named', 'signed in', 'merged | public'), ('fx_named', 'owner', 'merged | private | public'), ('fx_named', 'seller', 'merged | public'),
      ('fx_named', 'dealer', 'merged | public'),
      ('fx_somebody', 'signed in', 'merged | none | public'), ('fx_somebody', 'owner', 'merged | none | private | public'), ('fx_somebody', 'seller', 'merged | none | public'),
      ('fx_somebody', 'dealer', 'merged | none | public'), ('fx_somebody_too', 'signed in', 'merged | none | public'), ('fx_somebody_too', 'owner', 'merged | none | private | public'),
      ('fx_somebody_too', 'seller', 'merged | none | public'), ('fx_somebody_too', 'dealer', 'merged | none | public'),
      ('field_evidence', 'visitor', 'merged | none | public'), ('field_evidence', 'signed in', 'merged | none | public'),
      ('field_evidence', 'owner', 'merged | none | private | private, a receipt | public'), ('field_evidence', 'dealer', 'merged | none | public'),
      ('business_vehicle_fleet', 'visitor', 'merged | none | public'), ('business_vehicle_fleet', 'signed in', 'merged | none | public'),
      ('business_vehicle_fleet', 'owner', 'merged | none | private | public'), ('business_vehicle_fleet', 'seller', 'merged | none | public'), ('business_vehicle_fleet', 'dealer', 'merged | none | public'))
    SELECT b.t, b.w, b.got AS before, coalesce(want.got, b.got) AS want, public.fx_reads(b.t, b.w) AS now FROM public.fx_before b LEFT JOIN want USING (t, w)
  LOOP
    PERFORM public.fx_ok(r.t || ' read by ' || r.w, r.now = r.want, format('was "%s", wanted "%s", got "%s"', r.before, r.want, r.now));
  END LOOP;
  -- the fixture itself: before, these gave everything
  PERFORM public.fx_ok('before', (SELECT count(*) FROM public.fx_before WHERE t IN ('fx_open', 'fx_two', 'fx_dealer') AND w = 'visitor' AND got = 'deleted | merged | none | private | public') = 3);
  -- rules that were not open are the same to the letter, and no rule changed its name, command, roles or check
  PERFORM public.fx_ok('other rules', NOT EXISTS (
    SELECT 1 FROM public.fx_rules_before b LEFT JOIN pg_policy p ON p.polrelid = b.t::regclass AND p.polname = b.p
     WHERE p.oid IS NULL OR (p.polroles, p.polcmd, p.polpermissive, pg_get_expr(p.polwithcheck, p.polrelid)) IS DISTINCT FROM (b.polroles, b.polcmd, b.polpermissive, b.c)
        OR (pg_get_expr(p.polqual, p.polrelid) IS DISTINCT FROM b.q
            AND b.p NOT IN ('Anyone can read', 'fx_two_visitors', 'fx_two_signed', 'fx_signed_read', 'fx_seller_active', 'fx_dealer_all', 'fx_all_signed', 'fx_pair_read', 'fx_note_read', 'Anyone can view evidence',
                            'fx_related_read', 'fx_both_read', 'fx_like_read', 'fx_named_read', 'fx_somebody_read', 'fx_somebody_too_read',
                            'Public can view collection fleet'))));
  PERFORM public.fx_ok('no new rule', (SELECT count(*) FROM pg_policy) = (SELECT count(*) FROM public.fx_rules_before));
  PERFORM public.fx_ok('a second run changes nothing', NOT EXISTS (SELECT 1 FROM public.fx_rules_once o JOIN pg_policy p ON p.polrelid = o.t::regclass AND p.polname = o.p WHERE pg_get_expr(p.polqual, p.polrelid) IS DISTINCT FROM o.q));
  PERFORM public.fx_ok('each change is on record, before and after', NOT EXISTS (
    SELECT 1 FROM public.fx_rules_before b JOIN pg_policy p ON p.polrelid = b.t::regclass AND p.polname = b.p
      FULL JOIN public.car_rows_narrowed n ON n.table_name = b.t AND n.policy_name = b.p
     WHERE n.id IS NULL AND pg_get_expr(p.polqual, p.polrelid) IS DISTINCT FROM b.q OR n.id IS NOT NULL AND (n.was, n.became) IS DISTINCT FROM (b.q, pg_get_expr(p.polqual, p.polrelid))));
  PERFORM public.fx_ok('once each', (SELECT count(*) = 17 AND count(DISTINCT (table_name, policy_name)) = 17 FROM public.car_rows_narrowed) AND (SELECT count(*) FROM public.fx_record_once) = 17,
    (SELECT count(*)::text FROM public.car_rows_narrowed));
  PERFORM public.fx_ok('nothing open', NOT EXISTS (SELECT 1 FROM public.car_rows_open()), (SELECT string_agg(o::text, ', ') FROM public.car_rows_open() o));
  PERFORM public.fx_ok('the exceptions', (SELECT string_agg(table_name || '/' || policy_name, ', ' ORDER BY table_name) FROM public.car_rows_open_on_purpose) = 'bat_listings/Anyone can view bat_listings, '
    || 'classified_asks_live/classified_asks_live_read, fx_fold/fx_fold_read, organization_vehicles/organization_vehicles_read_public, record_prices/record_prices_read, '
    || 'scrape_sources/Allow public read access to scrape_sources, vehicle_card_cohort/vehicle_card_cohort_read, vehicle_card_face_fold/vehicle_card_face_fold_read, '
    || 'vehicle_observations/vo_public_broadcast_read', (SELECT string_agg(table_name || '/' || policy_name, ', ' ORDER BY table_name) FROM public.car_rows_open_on_purpose));
  -- records of functions that restate a rule
  PERFORM public.fx_ok('the record moved with the rule', (SELECT c.recorded_hash = h.policy_hash FROM public.private_row_policy_copies c, public.private_row_policy_hash('field_evidence', 'p.cmd IN (''SELECT'', ''ALL'')') h
                                                           WHERE c.relation = 'field_evidence'));
  PERFORM public.fx_ok('the other records are not touched', (SELECT bool_and(recorded_hash = repeat('0', 32)) FROM public.private_row_policy_copies WHERE relation = 'vehicle_observations'));
  -- who may call what
  PERFORM public.fx_ok('nobody outside calls them', NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated']) AS who(name) CROSS JOIN pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.proname LIKE 'car\_rows\_%' AND has_function_privilege(who.name, p.oid, 'EXECUTE')));
  PERFORM public.fx_ok('nobody outside reads or writes the two registers', NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated']) AS who(name) CROSS JOIN unnest(ARRAY['public.car_rows_open_on_purpose', 'public.car_rows_narrowed']) t
    CROSS JOIN unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) AS may(p) WHERE has_table_privilege(who.name, t, may.p)));
END $$;

-- a record that had drifted before stays drifted: the rule put back as it was, and the file once more
DROP EVENT TRIGGER car_rows_follow_the_car;
DO $$ BEGIN EXECUTE format('ALTER POLICY "Anyone can view evidence" ON public.field_evidence USING (%s)', (SELECT q FROM public.fx_rules_before WHERE p = 'Anyone can view evidence')); END $$;
UPDATE public.private_row_policy_copies SET recorded_hash = repeat('1', 32) WHERE relation = 'field_evidence';
-- meanwhile somebody reads one of the tables, for longer than the file waits for it at a time: it gets another turn
ALTER POLICY "Anyone can read" ON public.fx_open USING (true);
CREATE EXTENSION dblink;
SELECT dblink_connect('reader', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
SELECT dblink_exec('reader', 'BEGIN');
SELECT * FROM dblink('reader', 'SELECT count(*) FROM public.fx_open') AS t(n bigint);
SELECT dblink_send_query('reader', 'SELECT pg_sleep(3.5); COMMIT');
\ir ../migrations/20261230135500_car_rows_follow_the_car.sql
RESET lock_timeout;
SELECT public.fx_ok('a table that was being read is done as well', public.fx_reads('fx_open', 'visitor') = 'merged | none | public', public.fx_reads('fx_open', 'visitor'));
SELECT public.fx_ok('and the reader was not thrown out', (SELECT array_agg(s) FROM dblink_get_result('reader', false) AS t(s text)) IS NOT NULL);
SELECT dblink_disconnect('reader');
SELECT public.fx_ok('a drifted record stays drifted', (SELECT recorded_hash = repeat('1', 32) FROM public.private_row_policy_copies WHERE relation = 'field_evidence')
  AND (SELECT pg_get_expr(polqual, polrelid) ~ 'FROM vehicles v' FROM pg_policy WHERE polname = 'Anyone can view evidence'));

-- the event trigger, each case as somebody else's migration would write it
CREATE TABLE public.fx_new (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
SELECT public.fx_fill('fx_new');
CREATE POLICY "Public read" ON public.fx_new FOR SELECT USING (true);
SELECT public.fx_ok('a new table', public.fx_reads('fx_new', 'visitor') = 'merged | none | public' AND public.fx_reads('fx_new', 'owner') = 'merged | none | private | public', public.fx_reads('fx_new', 'visitor'));
ALTER POLICY "Anyone can read" ON public.fx_open USING (true);
SELECT public.fx_ok('a rule set back to open', public.fx_reads('fx_open', 'visitor') = 'merged | none | public', public.fx_reads('fx_open', 'visitor'));
CREATE TABLE public.fx_later (row text PRIMARY KEY);
ALTER TABLE public.fx_later ENABLE ROW LEVEL SECURITY;
CREATE POLICY fx_later_read ON public.fx_later FOR SELECT TO anon USING (true);
SELECT public.fx_ok('a table about no car is left alone', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_later_read') = 'true');
ALTER TABLE public.fx_later ADD COLUMN vehicle_id uuid REFERENCES public.vehicles (id);
SELECT public.fx_ok('a car added later', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_later_read') ~ 'FROM vehicles v');
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dm_contract_maker') THEN CREATE ROLE dm_contract_maker NOLOGIN; END IF; END $$;
GRANT CREATE, USAGE ON SCHEMA public TO dm_contract_maker; GRANT REFERENCES (id), SELECT (id) ON public.vehicles TO dm_contract_maker;
SET ROLE dm_contract_maker;
CREATE TABLE public.fx_theirs (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
ALTER TABLE public.fx_theirs ENABLE ROW LEVEL SECURITY;
CREATE POLICY fx_theirs_read ON public.fx_theirs FOR SELECT USING (true);
RESET ROLE;
SELECT public.fx_ok('a table somebody else makes, who may not call the functions', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_theirs_read') ~ 'FROM vehicles v');
INSERT INTO public.car_rows_open_on_purpose VALUES ('fx_board', 'fx_board_read', 'A board read whole; its writer admits public cars only.');
CREATE TABLE public.fx_board (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
ALTER TABLE public.fx_board ENABLE ROW LEVEL SECURITY;
CREATE POLICY fx_board_read ON public.fx_board FOR SELECT TO anon USING (true);
SELECT public.fx_ok('an exception made first', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_board_read') = 'true');
CREATE POLICY fx_board_other ON public.fx_board FOR SELECT TO authenticated USING (true);
SELECT public.fx_ok('an exception is for one rule, not for the table', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_board_other') ~ 'FROM vehicles v');

-- a command that touches no table is about no table: what is open elsewhere waits for its own command (or the watch)
ALTER EVENT TRIGGER car_rows_follow_the_car DISABLE;
CREATE TABLE public.fx_waits (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
ALTER TABLE public.fx_waits ENABLE ROW LEVEL SECURITY;
CREATE POLICY fx_waits_read ON public.fx_waits FOR SELECT USING (true);
ALTER EVENT TRIGGER car_rows_follow_the_car ENABLE;
ALTER TABLE IF EXISTS public.fx_not_there ADD COLUMN a integer;
SELECT public.fx_ok('a command about no table changes none', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_waits_read') = 'true');
ALTER TABLE public.fx_waits ADD COLUMN a integer;
SELECT public.fx_ok('its own command does', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_waits_read') ~ 'FROM vehicles v');

-- a read rule of vehicles that reads a table whose rule reads vehicles is refused as it is written; through a function it is fine
CREATE FUNCTION public.fx_refusal(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'taken'; EXCEPTION WHEN invalid_object_definition THEN RETURN SQLERRM; END $$;
CREATE VIEW public.fx_open_view WITH (security_invoker = true) AS SELECT o.vehicle_id FROM public.fx_open o;
CREATE FUNCTION public.fx_on_list(p_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT EXISTS (SELECT 1 FROM public.fx_open o WHERE o.vehicle_id = p_id) $$;
SELECT public.fx_ok('a loop through a table is refused', public.fx_refusal('CREATE POLICY fx_v ON public.vehicles FOR SELECT USING (EXISTS (SELECT 1 FROM public.fx_open o WHERE o.vehicle_id = vehicles.id))') LIKE 'this rule would stop every read of vehicles%');
SELECT public.fx_ok('for every command too', public.fx_refusal('CREATE POLICY fx_v ON public.vehicles USING (EXISTS (SELECT 1 FROM public.fx_open o WHERE o.vehicle_id = vehicles.id))') LIKE 'this rule would stop every read of vehicles%');
SELECT public.fx_ok('through a view as well', public.fx_refusal('CREATE POLICY fx_v ON public.vehicles FOR SELECT USING (EXISTS (SELECT 1 FROM public.fx_open_view o WHERE o.vehicle_id = vehicles.id))') LIKE 'this rule would stop every read of vehicles%');
SELECT public.fx_ok('a table that reads no car is fine', public.fx_refusal('CREATE POLICY fx_v ON public.vehicles FOR SELECT USING (EXISTS (SELECT 1 FROM public.fx_nocar n WHERE n.row = ''nobody''))') = 'taken');
SELECT public.fx_ok('until that table does', public.fx_refusal('ALTER POLICY fx_nocar_read ON public.fx_nocar USING (EXISTS (SELECT 1 FROM public.vehicles v))') LIKE 'this rule would stop every read of vehicles%');
DROP POLICY fx_v ON public.vehicles;
SELECT public.fx_ok('a loop that stops deletes only is let through', public.fx_refusal('CREATE POLICY fx_v ON public.vehicles FOR DELETE USING (EXISTS (SELECT 1 FROM public.fx_open o WHERE o.vehicle_id = vehicles.id))') = 'taken');
DROP POLICY fx_v ON public.vehicles;
SELECT public.fx_ok('through a function is fine', public.fx_refusal('CREATE POLICY fx_v ON public.vehicles FOR SELECT USING (public.fx_on_list(id) AND false)') = 'taken');
DROP POLICY fx_v ON public.vehicles;
CREATE MATERIALIZED VIEW public.fx_stored AS SELECT v.id FROM public.vehicles v WHERE v.is_public;
CREATE VIEW public.fx_owners_view AS SELECT o.vehicle_id FROM public.fx_open o;
CREATE VIEW public.fx_readers_view WITH (security_invoker = true) AS SELECT NULL::uuid AS vehicle_id FROM public.fx_nocar n;
GRANT SELECT ON public.fx_stored, public.fx_owners_view, public.fx_readers_view TO anon, authenticated;
SELECT public.fx_ok('a stored view is fine', public.fx_refusal('CREATE POLICY fx_v ON public.vehicles FOR SELECT USING (EXISTS (SELECT 1 FROM public.fx_stored m WHERE m.id = vehicles.id) AND false)') = 'taken');
SELECT public.fx_ok('and cars are read with it', public.fx_reads('fx_open', 'visitor') = 'merged | none | public', public.fx_reads('fx_open', 'visitor'));
DROP POLICY fx_v ON public.vehicles;
SELECT public.fx_ok('a view that runs as its owner is fine', public.fx_refusal('CREATE POLICY fx_v ON public.vehicles FOR SELECT USING (EXISTS (SELECT 1 FROM public.fx_owners_view o WHERE o.vehicle_id = vehicles.id) AND false)') = 'taken');
SELECT public.fx_ok('and cars are read with that', public.fx_reads('fx_open', 'visitor') = 'merged | none | public', public.fx_reads('fx_open', 'visitor'));
SELECT public.fx_ok('until its owner is somebody bound by the rules', public.fx_refusal('ALTER VIEW public.fx_owners_view OWNER TO dm_contract_maker') LIKE 'this rule would stop every read of vehicles%');
SELECT public.fx_ok('until it runs as its reader', public.fx_refusal('ALTER VIEW public.fx_owners_view SET (security_invoker = true)') LIKE 'this rule would stop every read of vehicles%');
DROP POLICY fx_v ON public.vehicles;
CREATE POLICY fx_v ON public.vehicles FOR SELECT USING (EXISTS (SELECT 1 FROM public.fx_readers_view o WHERE o.vehicle_id = vehicles.id));
SELECT public.fx_ok('a view that is made to read such a table', public.fx_refusal('CREATE OR REPLACE VIEW public.fx_readers_view WITH (security_invoker = true) AS SELECT o.vehicle_id FROM public.fx_open o') LIKE 'this rule would stop every read of vehicles%');
DROP POLICY fx_v ON public.vehicles;
SELECT public.fx_ok('and cars are still read', public.fx_reads('fx_open', 'visitor') = 'merged | none | public', public.fx_reads('fx_open', 'visitor'));

-- a loop that is there already (made while the trigger was off) holds up nobody else's work, only the tables in it
ALTER EVENT TRIGGER car_rows_follow_the_car DISABLE;
CREATE POLICY fx_v ON public.vehicles FOR SELECT USING (EXISTS (SELECT 1 FROM public.fx_open o WHERE o.vehicle_id = vehicles.id));
ALTER EVENT TRIGGER car_rows_follow_the_car ENABLE;
CREATE TABLE public.fx_elsewhere (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
SELECT public.fx_ok('work on another table goes on', public.fx_refusal('ALTER TABLE public.fx_elsewhere ENABLE ROW LEVEL SECURITY') = 'taken'
  AND public.fx_refusal('CREATE POLICY fx_elsewhere_read ON public.fx_elsewhere FOR SELECT USING (true)') = 'taken');
SELECT public.fx_ok('and is done as always', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_elsewhere_read') ~ 'FROM vehicles v');
CREATE TEMP TABLE fx_passing (a integer); ALTER TABLE fx_passing ADD COLUMN b integer;
SELECT public.fx_ok('on a table in the loop it does not', public.fx_refusal('ALTER TABLE public.fx_open ADD COLUMN extra integer') LIKE 'this rule would stop every read of vehicles%');
DROP POLICY fx_v ON public.vehicles;

-- vehicles can be renamed, and what is done while it has another name goes through
ALTER TABLE public.vehicles RENAME TO vehicles_before;
ALTER TABLE public.fx_nocar ADD COLUMN extra integer;
ALTER TABLE public.vehicles_before RENAME TO vehicles;
SELECT public.fx_ok('vehicles under its own name again', public.fx_reads('fx_open', 'visitor') = 'merged | none | public' AND NOT EXISTS (SELECT 1 FROM public.car_rows_open()));

-- a table the policies of vehicles read, at one remove and through a view: left as it is, the command goes through, and vehicles is still read and written
CREATE TABLE public.fx_hands (hand uuid PRIMARY KEY);
CREATE TABLE public.fx_loop (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
SELECT public.fx_fill('fx_loop');
ALTER TABLE public.fx_hands ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.fx_hands TO authenticated; GRANT DELETE ON public.vehicles TO authenticated;
CREATE VIEW public.fx_loop_view WITH (security_invoker = true) AS SELECT l.row FROM public.fx_loop l;
GRANT SELECT ON public.fx_loop_view TO authenticated;
CREATE POLICY fx_hands_read ON public.fx_hands FOR SELECT USING (EXISTS (SELECT 1 FROM public.fx_loop_view l WHERE l.row = 'public'));
CREATE POLICY vehicles_delete ON public.vehicles FOR DELETE USING (EXISTS (SELECT 1 FROM public.fx_hands h WHERE h.hand = (SELECT auth.uid())));
SET client_min_messages = error;
CREATE POLICY fx_loop_read ON public.fx_loop FOR SELECT USING (true);
SET client_min_messages = warning;
SELECT public.fx_ok('no loop is made', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_loop_read') = 'true');
CREATE TABLE public.fx_next (row text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
ALTER TABLE public.fx_next ENABLE ROW LEVEL SECURITY;
CREATE POLICY fx_next_read ON public.fx_next FOR SELECT USING (true);
SELECT public.fx_ok('it does not hold up the next table', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_next_read') ~ 'FROM vehicles v');
SELECT public.fx_ok('and it is listed', (SELECT string_agg(o.table_name || '/' || o.policy_name, ', ') FROM public.car_rows_open() o) = 'fx_loop/fx_loop_read');
BEGIN;
SELECT set_config('request.jwt.claims', '{"role":"authenticated","sub":"a0000000-0000-0000-0000-000000000009"}', true);
SET LOCAL ROLE authenticated;
DELETE FROM public.vehicles WHERE id = 'c0000000-0000-0000-0000-000000000003';  -- nobody's: 0 rows, and no error
COMMIT;

-- the watch
CREATE FUNCTION public.fx_watch() RETURNS text LANGUAGE plpgsql AS $$
BEGIN PERFORM public.private_row_exposure_watch(); RETURN 'quiet'; EXCEPTION WHEN raise_exception THEN RETURN SQLERRM; END $$;
UPDATE public.private_row_probes SET active = false WHERE relation NOT IN ('field_evidence', 'business_vehicle_fleet');
SELECT public.fx_ok('the watch names an open rule', public.fx_watch() LIKE '%rule does not look at the car (car_rows_open): fx_loop', public.fx_watch());
DROP POLICY vehicles_delete ON public.vehicles;
SELECT public.car_rows_follow_the_car();
SELECT public.fx_ok('the watch is quiet', public.fx_watch() = 'quiet', public.fx_watch());
ALTER TABLE public.fx_open DISABLE ROW LEVEL SECURITY;
SELECT public.fx_ok('the watch names a table with row security off', public.fx_watch() LIKE '%(car_rows_open): fx_open', public.fx_watch());
ALTER TABLE public.fx_open ENABLE ROW LEVEL SECURITY;
ALTER POLICY "Public can view collection fleet" ON public.business_vehicle_fleet USING (EXISTS (SELECT 1 FROM public.fx_members m WHERE m.dealer = 'd1'));
SELECT public.fx_ok('a rule that looks at something else is caught by its probe', public.fx_watch() LIKE '%business_vehicle_fleet [car-rows]%', public.fx_watch());

-- the undo, where somebody has since changed a rule, renamed another and changed the watch: it stops at the watch, with every other rule as it was
ALTER POLICY fx_next_read ON public.fx_next USING (row = 'public' AND vehicle_id IS NOT NULL AND vehicle_id IN (SELECT v.id FROM public.vehicles v));
ALTER POLICY fx_two_signed ON public.fx_two RENAME TO fx_two_people;
UPDATE public.private_row_policy_copies c SET recorded_hash = h.policy_hash FROM public.private_row_policy_hash('field_evidence', 'p.cmd IN (''SELECT'', ''ALL'')') h WHERE c.relation = 'field_evidence';
CREATE FUNCTION public.fx_watch_text(p_was text, p_now text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d text := pg_get_functiondef('public.private_row_exposure_watch()'::regprocedure);
BEGIN IF strpos(d, p_was) = 0 THEN RAISE EXCEPTION 'Contract failed: the watch has no %', p_was; END IF; EXECUTE replace(d, p_was, p_now); END $$;
SELECT public.fx_watch_text('OR open_rules IS NOT NULL THEN', 'OR length(open_rules) > 0 THEN');
\set undo_said `"$DB_CONTRACT_PSQL" -X -v ON_ERROR_STOP=1 -d :'DBNAME' -f supabase/rollbacks/20261230135500_car_rows_follow_the_car_down.sql 2>&1 | grep ERROR`
SELECT public.fx_ok('the undo says what stops it', :'undo_said' ~ 'the rules are back as they were; private_row_exposure_watch\(\) was changed since', :'undo_said');
SELECT public.fx_ok('with every other rule back', (SELECT string_agg(b.p, ', ') FROM public.fx_rules_before b LEFT JOIN pg_policy p ON p.polrelid = b.t::regclass AND p.polname = b.p
  WHERE pg_get_expr(p.polqual, p.polrelid) IS DISTINCT FROM b.q) = 'fx_two_signed');
SELECT public.fx_ok('and the watch still runs', public.fx_watch() LIKE '%rule does not look at the car (car_rows_open): %', public.fx_watch());
-- the watch as it was: the rest goes, but what the renamed rule said and the exceptions of others
SELECT public.fx_watch_text('OR length(open_rules) > 0 THEN', 'OR open_rules IS NOT NULL THEN');
SET client_min_messages = error;
\ir ../rollbacks/20261230135500_car_rows_follow_the_car_down.sql
SET client_min_messages = warning;
SELECT public.fx_ok('what the renamed rule said is kept', (SELECT n.was FROM public.car_rows_narrowed n WHERE n.policy_name = 'fx_two_signed') = 'true'
  AND (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_two_people') ~ 'FROM vehicles v');
SELECT public.fx_ok('the exceptions of others are kept, and only those', (SELECT string_agg(table_name, ', ' ORDER BY table_name) FROM public.car_rows_open_on_purpose) = 'fx_board, fx_fold');
-- under its old name again: that rule goes back too. The rule that somebody has changed is dropped by them, and the exceptions with their tables
ALTER POLICY fx_two_people ON public.fx_two RENAME TO fx_two_signed;
SET client_min_messages = error;
\ir ../rollbacks/20261230135500_car_rows_follow_the_car_down.sql
SET client_min_messages = warning;
SELECT public.fx_ok('undone', NOT EXISTS (SELECT 1 FROM public.fx_rules_before b LEFT JOIN pg_policy p ON p.polrelid = b.t::regclass AND p.polname = b.p WHERE pg_get_expr(p.polqual, p.polrelid) IS DISTINCT FROM b.q),
  (SELECT string_agg(b.t || '/' || b.p || ': ' || coalesce(pg_get_expr(p.polqual, p.polrelid), 'gone'), '; ') FROM public.fx_rules_before b LEFT JOIN pg_policy p ON p.polrelid = b.t::regclass AND p.polname = b.p
    WHERE pg_get_expr(p.polqual, p.polrelid) IS DISTINCT FROM b.q));
SELECT public.fx_ok('the record moves back with the rule', (SELECT c.recorded_hash = h.policy_hash FROM public.private_row_policy_copies c, public.private_row_policy_hash('field_evidence', 'p.cmd IN (''SELECT'', ''ALL'')') h
  WHERE c.relation = 'field_evidence'));
SELECT public.fx_ok('a rule changed since is left, and what it said is kept', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_next_read') ~ 'vehicle_id IN'
  AND (SELECT string_agg(DISTINCT n.was, ', ') FROM public.car_rows_narrowed n WHERE n.policy_name = 'fx_next_read') = 'true', (SELECT pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polname = 'fx_next_read'));
ALTER POLICY fx_next_read ON public.fx_next USING (true); DELETE FROM public.car_rows_open_on_purpose;
\ir ../rollbacks/20261230135500_car_rows_follow_the_car_down.sql
SELECT public.fx_ok('a rule made later is as it was written', (SELECT bool_and(pg_get_expr(polqual, polrelid) = 'true') FROM pg_policy WHERE polname IN ('Public read', 'fx_theirs_read', 'fx_waits_read', 'fx_board_other')));
SELECT public.fx_ok('nothing left', NOT EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname LIKE 'car\_rows\_%') AND to_regclass('public.car_rows_open_on_purpose') IS NULL AND to_regclass('public.car_rows_narrowed') IS NULL
  AND NOT EXISTS (SELECT 1 FROM pg_event_trigger WHERE evtname = 'car_rows_follow_the_car') AND pg_get_functiondef('public.private_row_exposure_watch()'::regprocedure) !~ 'car_rows'
  AND NOT EXISTS (SELECT 1 FROM public.private_row_probes WHERE owner_lane = 'car-rows'));
SELECT 'car_rows_follow_the_car: ok';
