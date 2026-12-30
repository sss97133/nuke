-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_user_rows -f this-file.sql
-- Proves 20261230235800: a row that carries a person's key is read by that person, by the car's people and by the service role, and by everyone only when its
-- source is labelled as shown, directly and through every reader that runs as its owner; a row without a key reads as before; a label is one UPDATE; a photo
-- note lands with its writer's key; the file runs twice; the undo file puts the text back.
-- Every name and id here is invented. The policies are the live ones of 2026-12-30; the readers are stand-ins with the live bodies' lines around the patch,
-- which is all the patch relies on; add_photo_comment is the live body.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;
CREATE SCHEMA auth;
CREATE SCHEMA viewer_text;
GRANT USAGE ON SCHEMA auth, viewer_text TO anon, authenticated, service_role;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT auth.jwt() ->> 'role' $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (auth.jwt() ->> 'sub')::uuid $$;

CREATE TYPE public.observation_kind AS ENUM ('listing', 'sale_result', 'comment', 'bid', 'specification', 'condition', 'media', 'splice', 'work_record');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid, created_by_user_id uuid);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL, display_name text);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid);
CREATE TABLE public.vehicle_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), kind public.observation_kind NOT NULL,
  source_id uuid REFERENCES public.observation_sources (id), submitted_by_user_id uuid, structured_data jsonb NOT NULL DEFAULT '{}', extraction_method text,
  source_observation_id uuid REFERENCES public.vehicle_observations (id), subject_type text NOT NULL DEFAULT 'vehicle', subject_id uuid,
  observed_at timestamptz DEFAULT now(), content_text text, content_hash text UNIQUE, confidence text, confidence_score numeric, observer_raw jsonb);
CREATE INDEX idx_observations_vehicle ON public.vehicle_observations (vehicle_id) WHERE vehicle_id IS NOT NULL;
CREATE TABLE public.vehicle_observation_private_shapes (shape_key text PRIMARY KEY, structured_match jsonb NOT NULL, active boolean NOT NULL DEFAULT true);
CREATE TABLE public.contact_withheld_rows (relation text NOT NULL, row_id uuid NOT NULL, PRIMARY KEY (relation, row_id));
REVOKE ALL ON public.contact_withheld_rows, public.observation_sources FROM anon, authenticated;
GRANT SELECT (id, slug, display_name) ON public.observation_sources TO anon, authenticated;  -- as live: by column, and row security below
CREATE FUNCTION viewer_text.contact_withheld(p_relation text, p_row_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.relation = p_relation AND w.row_id = p_row_id) $$;

CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT EXISTS (SELECT 1 FROM public.vehicle_contributors c WHERE c.vehicle_id = p_vehicle_id AND c.user_id = p_user_id) $$;
CREATE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  RETURN (SELECT CASE WHEN (SELECT auth.role()) = 'service_role' THEN true
                      WHEN (SELECT auth.uid()) IS NULL THEN false
                      ELSE coalesce((SELECT (SELECT auth.uid()) IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                                       FROM public.vehicles v WHERE v.id = p_vehicle_id), false)
                           OR coalesce(public.vehicle_user_has_access(p_vehicle_id, (SELECT auth.uid())), false) END);
END $$;
CREATE FUNCTION public.observation_is_public(p_kind public.observation_kind, p_data jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT p_kind <> 'work_record' $$;

ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_observations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.observation_sources ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_select ON public.vehicles FOR SELECT USING (is_public OR user_id = (SELECT auth.uid()));
CREATE POLICY allow_authenticated_read_observation_sources ON public.observation_sources FOR SELECT TO authenticated USING (true);
CREATE POLICY garage_correction_private_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (extraction_method IS DISTINCT FROM 'garage_owner_correction_v1' OR submitted_by_user_id = auth.uid());
CREATE POLICY garage_correction_speaker_read ON public.vehicle_observations FOR SELECT TO authenticated
  USING (extraction_method = 'garage_owner_correction_v1' AND subject_type = 'user' AND subject_id = auth.uid() AND submitted_by_user_id = auth.uid());
CREATE POLICY owner_statement_private_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (extraction_method IS NULL OR extraction_method <> ALL (ARRAY['owner_statement_v1', 'owner_statement_org_link_v1']) OR submitted_by_user_id = (SELECT auth.uid()));
CREATE POLICY owner_statement_speaker_read ON public.vehicle_observations FOR SELECT TO authenticated
  USING (extraction_method = ANY (ARRAY['owner_statement_v1', 'owner_statement_org_link_v1']) AND submitted_by_user_id = (SELECT auth.uid()));
CREATE POLICY vehicle_statement_private_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (extraction_method IS DISTINCT FROM 'vehicle_statement_v1' OR submitted_by_user_id = (SELECT auth.uid()));
CREATE POLICY work_order_payment_witness_private_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (extraction_method IS DISTINCT FROM 'work_order_payment_witness_sign_v1' OR submitted_by_user_id = auth.uid());
CREATE POLICY vo_authenticated_read ON public.vehicle_observations FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v
  WHERE v.id = vehicle_observations.vehicle_id AND (v.user_id = (SELECT auth.uid()) OR v.owner_id = (SELECT auth.uid()) OR v.uploaded_by = (SELECT auth.uid())
    OR (v.is_public = true AND public.observation_is_public(vehicle_observations.kind, vehicle_observations.structured_data)))));
CREATE POLICY vo_contact_withheld_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (CASE WHEN kind = 'listing' AND viewer_text.contact_withheld('vehicle_observations', id) THEN coalesce(public.vehicle_viewer_tied(vehicle_id), false) ELSE true END);
CREATE POLICY vo_private_shape_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (NOT (coalesce(structured_data, '{}') @> ANY (ARRAY(SELECT s.structured_match FROM public.vehicle_observation_private_shapes s WHERE s.active)))
         OR coalesce(public.vehicle_viewer_tied(vehicle_id), false));
CREATE POLICY vo_public_broadcast_read ON public.vehicle_observations FOR SELECT TO anon, authenticated USING (source_id = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4');
CREATE POLICY vo_service_role_all ON public.vehicle_observations USING (auth.jwt() ->> 'role' = 'service_role');

-- The register of readers that restate these policies, with its hash and its guard as live.
CREATE TABLE public.private_row_policy_copies (
  reader text NOT NULL, relation text NOT NULL, policy_filter text NOT NULL, recorded_hash text NOT NULL, note text NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(), active boolean NOT NULL DEFAULT true, PRIMARY KEY (reader, relation, policy_filter));
CREATE FUNCTION public.private_row_policy_hash(p_relation text, p_policy_filter text) RETURNS TABLE (policy_hash text, policies int)
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, public AS $f$
BEGIN
  IF p_relation !~ '^[a-z_][a-z0-9_]*$' OR position(';' IN p_policy_filter) > 0 THEN RAISE EXCEPTION 'private_row_policy_hash: bad relation or filter'; END IF;
  RETURN QUERY EXECUTE format(
    'SELECT md5(string_agg(p.policyname || '':'' || p.permissive || '':'' || p.cmd || '':'' || p.roles::text || '':'' || coalesce(p.qual, ''''),
                           ''|'' ORDER BY p.policyname)), count(*)::int
       FROM pg_catalog.pg_policies p WHERE p.schemaname = ''public'' AND p.tablename = %L AND (%s)', p_relation, p_policy_filter);
END $f$;
CREATE FUNCTION public.private_row_policy_copy_hash_live() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN
  IF NEW.active AND NEW.recorded_hash IS DISTINCT FROM (SELECT h.policy_hash FROM public.private_row_policy_hash(NEW.relation, NEW.policy_filter) h) THEN
    RAISE EXCEPTION 'a copy records only the live hash' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER private_row_policy_copy_hash_live BEFORE INSERT OR UPDATE ON public.private_row_policy_copies FOR EACH ROW EXECUTE FUNCTION public.private_row_policy_copy_hash_live();
INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, note)
SELECT r, 'vehicle_observations', 'p.cmd IN (''SELECT'', ''ALL'')', h.policy_hash, 'as recorded before'
  FROM unnest(ARRAY['get_field_provenance(uuid,text)', 'retained_projection_verdicts_for(uuid[])']) r,
       LATERAL public.private_row_policy_hash('vehicle_observations', 'p.cmd IN (''SELECT'', ''ALL'')') h;

-- The readers. Each stand-in answers with the last three digits of the rows it lets through.
CREATE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' SET plan_cache_mode TO 'force_generic_plan' AS $function$
BEGIN
  RETURN (
  with req as materialized (
    select case auth.role() when 'service_role' then 'service_role' when 'authenticated' then 'authenticated' else 'anon' end as role_name
  ), viewer as materialized (
    select r.role_name, (r.role_name = 'service_role' or (auth.uid() is not null and coalesce(public.vehicle_viewer_tied(p_vehicle_id), false))) as privileged
    from req r
  ), fo_candidates as materialized (
    select o.id
    from public.vehicle_observations o
    left join public.vehicle_observations a on a.id = case
      when o.structured_data->>'source_observation_id'
        ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then (o.structured_data->>'source_observation_id')::uuid end
    where o.vehicle_id = p_vehicle_id
      and o.structured_data->p_field is not null
      and ((select privileged from viewer)
        or not exists (select 1 from public.contact_withheld_rows w
                        where w.relation = 'vehicle_observations' and w.row_id in (o.id, a.id)))
      and (public.observation_is_public(o.kind,o.structured_data)
           or (select privileged from viewer))
      and ((select role_name from req) = 'service_role'
        or o.extraction_method is null
        or o.extraction_method not in ('garage_owner_correction_v1','owner_statement_v1','owner_statement_org_link_v1',
             'vehicle_statement_v1','work_order_payment_witness_sign_v1')
        or o.submitted_by_user_id = auth.uid())
  )
  select to_jsonb(coalesce(string_agg(right(c.id::text, 3), ' ' order by c.id), '-')) from fo_candidates c
  );
END;
$function$;
CREATE FUNCTION public.retained_projection_verdicts_for(p_ids uuid[]) RETURNS TABLE (projection_id uuid, admitted boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' SET plan_cache_mode TO 'force_generic_plan' AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  SELECT o.id, true
    FROM public.vehicle_observations o
    JOIN public.vehicle_observations p ON p.id = o.source_observation_id
   WHERE o.id = ANY (p_ids)
     AND NOT EXISTS (SELECT 1 FROM public.contact_withheld_rows w
                      WHERE w.relation = 'vehicle_observations' AND w.row_id IN (p.id, o.id))
     AND coalesce(p.extraction_method, '') <> ALL (ARRAY['garage_owner_correction_v1', 'owner_statement_v1',
           'owner_statement_org_link_v1', 'vehicle_statement_v1', 'work_order_payment_witness_sign_v1']);
END
$function$;
CREATE FUNCTION public.get_vehicle_specs(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' SET plan_cache_mode TO 'force_generic_plan' AS $function$
BEGIN
  RETURN to_jsonb(concat_ws(' / ', (SELECT coalesce(string_agg(right(o.id::text, 3), ' ' ORDER BY o.id), '-') FROM public.vehicle_observations o
    WHERE o.vehicle_id = p_vehicle_id AND o.kind = 'specification'
      AND public.observation_is_public(o.kind,o.structured_data)
      AND o.observed_at <= statement_timestamp()),
   (SELECT coalesce(string_agg(right(o.id::text, 3), ' ' ORDER BY o.id), '-') FROM public.vehicle_observations o
    WHERE o.vehicle_id = p_vehicle_id AND o.kind = 'listing'
      AND public.observation_is_public(o.kind,o.structured_data)
      AND o.observed_at <= statement_timestamp())));
END;
$function$;
CREATE FUNCTION public.get_vehicle_specs(p_vehicle_ids uuid[], p_include_typed_claims boolean DEFAULT false) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' SET statement_timeout TO '10s' SET plan_cache_mode TO 'force_generic_plan' AS $function$
BEGIN
 RETURN QUERY SELECT to_jsonb(coalesce(string_agg(right(o.id::text, 3), ' ' ORDER BY o.id), '-')) FROM unnest(p_vehicle_ids) g(id)
   JOIN public.vehicle_observations o ON o.vehicle_id=g.id AND public.observation_is_public(o.kind,o.structured_data);
END $function$;
CREATE FUNCTION public.get_vehicle_specs(p_vehicle_ids uuid[], p_include_typed_claims boolean, p_claim_cursor jsonb) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' SET plan_cache_mode TO 'force_generic_plan' AS $function$
BEGIN
 RETURN QUERY SELECT to_jsonb(coalesce(string_agg(right(o.id::text, 3), ' ' ORDER BY o.id), '-')) FROM unnest(p_vehicle_ids) g(id)
  JOIN public.vehicle_observations o ON o.vehicle_id=g.id AND o.observed_at<=statement_timestamp()
   AND public.observation_is_public(o.kind,o.structured_data)
  LEFT JOIN public.observation_sources source ON source.id=o.source_id;
END $function$;
CREATE FUNCTION public.listing_work_plan_read(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' SET plan_cache_mode TO 'force_generic_plan' AS $function$
BEGIN
  RETURN (SELECT to_jsonb(coalesce(string_agg(right(o.id::text, 3), ' ' ORDER BY o.id), '-'))
    FROM (SELECT c.id FROM public.vehicle_observations c WHERE c.vehicle_id = p_vehicle_id ORDER BY c.id LIMIT 500) cand
    JOIN public.vehicle_observations o ON o.id = cand.id AND public.observation_is_public(o.kind, o.structured_data)
    LEFT JOIN LATERAL (SELECT 1) w ON true);
END;
$function$;
CREATE FUNCTION public.treemap_family_models(p_brand text, p_family_key text, p_members boolean, p_after uuid DEFAULT NULL::uuid, p_partition integer DEFAULT NULL::integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE result jsonb;
BEGIN
 EXECUTE $read$
WITH reports AS MATERIALIZED (
 SELECT o.id FROM public.vehicle_observations o
 WHERE o.vehicle_id=$4::uuid AND o.kind='listing'
 AND public.observation_is_public(o.kind,o.structured_data)
 AND o.observed_at<=statement_timestamp()
), typed_reports AS MATERIALIZED (
 SELECT o.id FROM public.vehicle_observations o
 WHERE o.vehicle_id=$4::uuid AND o.kind='specification'
  AND o.subject_id IS NULL AND public.observation_is_public(o.kind,o.structured_data)
)
SELECT to_jsonb(concat_ws(' / ', (SELECT coalesce(string_agg(right(id::text, 3), ' ' ORDER BY id), '-') FROM typed_reports),
 (SELECT coalesce(string_agg(right(id::text, 3), ' ' ORDER BY id), '-') FROM reports)))
 $read$ INTO result USING p_brand,p_family_key,p_members,p_after,p_partition;
 RETURN result;
END $function$;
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
    structured_data, confidence, confidence_score, observer_raw
  ) VALUES (
    v_vehicle, now(), v_source, 'comment', v_text, v_hash,
    jsonb_build_object(
      'analysis_kind', 'owner_comment',
      'image_id', p_image_id::text,
      'needs_distill', true
    ),
    'high', 0.95,
    jsonb_build_object('owner_user_id', auth.uid(), 'authored', 'owner_free_text')
  )
  RETURNING id INTO v_obs_id;

  RETURN jsonb_build_object('ok', true, 'observation_id', v_obs_id, 'image_id', p_image_id);
END;
$function$;
REVOKE ALL ON FUNCTION public.add_photo_comment(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.add_photo_comment(uuid, text) TO authenticated, service_role;
CREATE TABLE public.t_before AS SELECT p.oid::regprocedure::text AS reader, pg_get_functiondef(p.oid) AS def, p.proacl::text AS acl FROM pg_proc p
 WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('get_field_provenance', 'retained_projection_verdicts_for', 'get_vehicle_specs', 'listing_work_plan_read', 'treemap_family_models', 'add_photo_comment');

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_error(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN NULL; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
-- Runs a query as a visitor, as car 1's owner, as a contributor to car 1, as a signed-in stranger, as the sender of the rows or as the service role.
CREATE FUNCTION public.t_as(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE p_who WHEN 'anon' THEN '{"role":"anon"}' WHEN 'service_role' THEN '{"role":"service_role"}'
    ELSE jsonb_build_object('role', 'authenticated', 'sub', '90000000-0000-0000-0000-00000000000' ||
      CASE p_who WHEN 'owner' THEN '1' WHEN 'contributor' THEN '2' WHEN 'sender' THEN '4' ELSE '3' END)::text END, true);
  PERFORM set_config('role', CASE WHEN p_who IN ('anon', 'service_role') THEN p_who ELSE 'authenticated' END, true);
  BEGIN
    EXECUTE p_sql INTO v;
  EXCEPTION WHEN insufficient_privilege THEN v := 'refused';
  END;
  PERFORM set_config('role', 'none', true), set_config('request.jwt.claims', '', true);
  RETURN v;
END $$;
-- The last three digits of the observations a viewer reads.
CREATE FUNCTION public.t_seen(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT public.t_as(p_who, 'SELECT coalesce(string_agg(right(id::text, 3), '' '' ORDER BY id), ''-'') FROM public.vehicle_observations') $$;
-- The same through one reader, about car 1.
CREATE FUNCTION public.t_read(p_who text, p_call text) RETURNS text LANGUAGE sql AS $$ SELECT public.t_as(p_who, 'SELECT (' || p_call || ') #>> ''{}''') $$;

-- Car 1 is public, with an owner and a contributor; car 2 is public and nobody here is tied to it; car 3 is private.
INSERT INTO public.vehicles (id, is_public, user_id) VALUES
 ('10000000-0000-0000-0000-000000000001', true, '90000000-0000-0000-0000-000000000001'),
 ('10000000-0000-0000-0000-000000000002', true, '90000000-0000-0000-0000-000000000009'),
 ('10000000-0000-0000-0000-000000000003', false, '90000000-0000-0000-0000-000000000009');
INSERT INTO public.vehicle_contributors VALUES ('10000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000002');
INSERT INTO public.vehicle_images VALUES ('50000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000004');
INSERT INTO public.observation_sources (id, slug) VALUES
 ('30000000-0000-0000-0000-000000000001', 'hagerty'), ('30000000-0000-0000-0000-000000000002', 'user-input'), ('30000000-0000-0000-0000-000000000003', 'owner-input'),
 ('30000000-0000-0000-0000-000000000004', 'nuke-vision'), ('e980c7bd-404f-41f6-8a17-1c7cabd1d8a4', 'broadcast');
INSERT INTO public.observation_sources (slug) SELECT unnest(ARRAY['k5_cut_list_v2', 'k5_milspec_termination_inference', 'k5_wire_paths_yaml', 'k5_wire_labels_md',
  'k5_landmark_estimate_2026_05_22', 'k5_wire_closure_receipts', 'k5_splice_design', 'k5_owner_email_provenance']);
-- 1xx carry no key; 2xx carry the sender's; the sender is tied to no car. 14x and 24x are listings, the rest specifications unless they say otherwise.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, structured_data, extraction_method) VALUES
 ('20000000-0000-0000-0000-000000000101', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000001', NULL, '{"color": "Red"}', NULL),
 ('20000000-0000-0000-0000-000000000102', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000002', NULL, '{"color": "Red"}', NULL),
 ('20000000-0000-0000-0000-000000000141', '10000000-0000-0000-0000-000000000001', 'listing', '30000000-0000-0000-0000-000000000001', NULL, '{"color": "Red"}', NULL),
 ('20000000-0000-0000-0000-000000000201', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000004', '{"color": "Blue"}', NULL),
 ('20000000-0000-0000-0000-000000000202', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000004', '{"color": "Blue"}', NULL),
 ('20000000-0000-0000-0000-000000000203', '10000000-0000-0000-0000-000000000001', 'specification', NULL, '90000000-0000-0000-0000-000000000004', '{"color": "Blue"}', NULL),
 ('20000000-0000-0000-0000-000000000204', '10000000-0000-0000-0000-000000000001', 'specification', 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4', '90000000-0000-0000-0000-000000000004', '{"color": "Blue"}', NULL),
 ('20000000-0000-0000-0000-000000000205', '10000000-0000-0000-0000-000000000001', 'comment', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000004', '{"color": "Blue"}', 'owner_statement_v1'),
 ('20000000-0000-0000-0000-000000000241', '10000000-0000-0000-0000-000000000001', 'listing', '30000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000004', '{"color": "Blue"}', NULL),
 ('20000000-0000-0000-0000-000000000301', '10000000-0000-0000-0000-000000000002', 'specification', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000001', '{"color": "Blue"}', NULL),
 ('20000000-0000-0000-0000-000000000302', '10000000-0000-0000-0000-000000000003', 'specification', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000004', '{"color": "Blue"}', NULL),
 ('20000000-0000-0000-0000-000000000303', NULL, 'specification', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000004', '{"color": "Blue"}', NULL);
-- Values drawn from another row, without a key of their own: 111 from a public page, 112 from a row people file under a shown source, 113 from a person's row.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, structured_data, source_observation_id)
SELECT ('20000000-0000-0000-0000-000000000' || x.id)::uuid, '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000001',
       jsonb_build_object('color', 'Blue', 'source_observation_id', '20000000-0000-0000-0000-000000000' || x.src), ('20000000-0000-0000-0000-000000000' || x.src)::uuid
  FROM (VALUES ('111', '101'), ('112', '202'), ('113', '241')) x(id, src);
CREATE TABLE public.t_rows AS SELECT md5(string_agg(o::text, '|' ORDER BY id)) AS h FROM public.vehicle_observations o;
CREATE TABLE public.t_was AS SELECT w AS who, public.t_seen(w) AS seen FROM unnest(ARRAY['anon', 'stranger', 'sender', 'owner', 'contributor', 'service_role']) w;
SELECT public.t_assert((SELECT seen FROM public.t_was WHERE who = 'anon') = '101 102 111 112 113 141 201 202 203 204 241 301', 'before: a visitor reads every public kind on a public car');

\ir ../migrations/20261230235800_user_rows_by_sender.sql
\ir ../migrations/20261230235800_user_rows_by_sender.sql
SET statement_timeout = '30s';

SELECT public.t_assert((SELECT h FROM public.t_rows) = (SELECT md5(string_agg(o::text, '|' ORDER BY id)) FROM public.vehicle_observations o), 'the migration changes no row');
SELECT public.t_assert((SELECT string_agg(slug, ' ' ORDER BY slug) FROM public.observation_sources WHERE user_row_visibility = 'shown')
  = 'k5_cut_list_v2 k5_landmark_estimate_2026_05_22 k5_milspec_termination_inference k5_owner_email_provenance k5_splice_design k5_wire_closure_receipts k5_wire_labels_md k5_wire_paths_yaml nuke-vision'
  AND (SELECT count(*) FROM public.observation_sources WHERE user_row_visibility IS NULL) = 4, 'nine sources are labelled, the others are not');

-- Who reads what, from the table. 113 has no key: the table shows it as before.
SELECT public.t_assert(public.t_seen(w) = '101 102 111 112 113 141 202', w || ' reads the rows nobody signed and the ones of a shown source') FROM unnest(ARRAY['anon']) w;
SELECT public.t_assert(public.t_seen('stranger') = '101 102 111 112 113 141 202', 'a signed-in stranger reads what a visitor reads');
SELECT public.t_assert(public.t_seen('sender') = '101 102 111 112 113 141 201 202 203 204 205 241', 'the sender reads their own rows, not somebody else''s on another car');
SELECT public.t_assert(public.t_seen('owner') = '101 102 111 112 113 141 201 202 203 204 241 301', 'the car''s owner reads every row on the car but the statement, and their own on another');
SELECT public.t_assert(public.t_seen('contributor') = '101 102 111 112 113 141 201 202 203 204 241', 'so does a contributor');
SELECT public.t_assert(public.t_seen('service_role') = (SELECT seen FROM public.t_was WHERE who = 'service_role'), 'the service role reads every row');
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_was w, regexp_split_to_table(public.t_seen(w.who), ' ') i WHERE position(i IN w.seen) = 0), 'nobody reads a row they did not read before');

-- The same through the readers that run as their owner. A value drawn from a person's row (113) goes with that row.
SELECT public.t_assert(public.t_read(w, 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')') = x.seen, 'get_field_provenance for ' || w)
  FROM (VALUES ('anon', '101 102 111 112 141 202'), ('stranger', '101 102 111 112 141 202'), ('sender', '101 102 111 112 113 141 201 202 203 204 205 241'),
               ('owner', '101 102 111 112 113 141 201 202 203 204 241'), ('contributor', '101 102 111 112 113 141 201 202 203 204 241'),
               ('service_role', '101 102 111 112 113 141 201 202 203 204 205 241')) x(w, seen);
SELECT public.t_assert(public.t_read(w, 'public.get_vehicle_specs(''10000000-0000-0000-0000-000000000001''::uuid)') = x.seen
  AND public.t_read(w, 'public.treemap_family_models(NULL, NULL, true, ''10000000-0000-0000-0000-000000000001'')') = x.seen, 'both places of get_vehicle_specs(uuid) and of treemap_family_models for ' || w)
  FROM (VALUES ('anon', '101 102 111 112 113 202 / 141'), ('stranger', '101 102 111 112 113 202 / 141'), ('sender', '101 102 111 112 113 201 202 203 204 / 141 241'),
               ('owner', '101 102 111 112 113 201 202 203 204 / 141 241'), ('service_role', '101 102 111 112 113 201 202 203 204 / 141 241')) x(w, seen);
SELECT public.t_assert(public.t_read(w, c) = x.seen, c || ' for ' || w)
  FROM (VALUES ('anon', '101 102 111 112 113 141 202 205'), ('stranger', '101 102 111 112 113 141 202 205'), ('sender', '101 102 111 112 113 141 201 202 203 204 205 241'),
               ('contributor', '101 102 111 112 113 141 201 202 203 204 205 241')) x(w, seen),
       unnest(ARRAY['SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true)',
                    'SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true, ''{}'')',
                    'public.listing_work_plan_read(''10000000-0000-0000-0000-000000000001'')']) c;
-- It states what a visitor reads, whoever asks: a value from a public page or from a shown source, not one from a person's row, and none that is itself one.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, source_observation_id) VALUES
 ('20000000-0000-0000-0000-000000000114', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000101'),
 ('20000000-0000-0000-0000-000000000115', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000101');
SELECT public.t_assert(public.t_as(w, 'SELECT string_agg(right(projection_id::text, 3), '' '' ORDER BY projection_id) FROM public.retained_projection_verdicts_for(ARRAY(SELECT (''20000000-0000-0000-0000-0000000001'' || n)::uuid FROM generate_series(11, 15) n))')
  = '111 112 115', 'retained_projection_verdicts_for, asked by ' || w) FROM unnest(ARRAY['anon', 'owner', 'service_role']) w;
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) IN ('114', '115');

-- The label is one UPDATE, both ways; no other word is a label; a visitor neither reads nor sets it; a statement stays its speaker's under a shown source.
UPDATE public.observation_sources SET user_row_visibility = 'shown' WHERE slug = 'user-input';
SELECT public.t_assert(public.t_seen('anon') = '101 102 111 112 113 141 201 202 301' AND public.t_read('anon', 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')') = '101 102 111 112 141 201 202',
  'a source labelled shown opens its rows on public cars, and only its rows');
UPDATE public.observation_sources SET user_row_visibility = 'hidden' WHERE slug IN ('user-input', 'nuke-vision');
SELECT public.t_assert(public.t_seen('anon') = '101 102 111 112 113 141' AND public.t_read('anon', 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')') = '101 102 111 141',
  'hidden closes them, with what was drawn from them');
SELECT public.t_assert(public.t_error('UPDATE public.observation_sources SET user_row_visibility = ''open''') ~ 'user_row_visibility_check', 'no other word is a label');
SELECT public.t_assert(public.t_as(w, 'SELECT user_row_visibility FROM public.observation_sources LIMIT 1') = 'refused'
  AND public.t_as(w, 'UPDATE public.observation_sources SET user_row_visibility = ''shown'' RETURNING slug') = 'refused', w || ' neither reads nor sets a label') FROM unnest(ARRAY['anon', 'owner']) w;
\ir ../migrations/20261230235800_user_rows_by_sender.sql
SELECT public.t_assert((SELECT user_row_visibility FROM public.observation_sources WHERE slug = 'nuke-vision') = 'hidden', 'applied again, the file leaves a label somebody set');
UPDATE public.observation_sources SET user_row_visibility = CASE slug WHEN 'nuke-vision' THEN 'shown' END WHERE slug IN ('user-input', 'nuke-vision');

-- A photo's owner writes a note: it lands with their key, so the car's people and they read it, and a visitor does not.
SELECT public.t_assert(public.t_as('sender', 'SELECT public.add_photo_comment(''50000000-0000-0000-0000-000000000001'', '' Rust under the mat '') ->> ''ok''') = 'true', 'the note lands');
SELECT public.t_assert((SELECT count(*) = 1 AND bool_and(submitted_by_user_id = '90000000-0000-0000-0000-000000000004' AND observer_raw ->> 'owner_user_id' = submitted_by_user_id::text
  AND kind = 'comment' AND source_id = '30000000-0000-0000-0000-000000000003' AND confidence_score = 0.95) FROM public.vehicle_observations WHERE content_text = 'Rust under the mat'), 'with its writer''s key, and otherwise as before');
SELECT public.t_assert(public.t_as(w, 'SELECT count(*)::text FROM public.vehicle_observations WHERE content_text IS NOT NULL') = n, w || ' and the note')
  FROM (VALUES ('anon', '0'), ('stranger', '0'), ('sender', '1'), ('owner', '1'), ('contributor', '1')) x(w, n);
SELECT public.t_assert(public.t_as('sender', 'SELECT public.add_photo_comment(''50000000-0000-0000-0000-000000000001'', ''Rust under the mat'') ->> ''duplicate''') = 'true'
  AND public.t_as('owner', 'SELECT public.add_photo_comment(''50000000-0000-0000-0000-000000000001'', ''Mine'') ->> ''error''') = 'not_authorized'
  AND public.t_as('anon', 'SELECT public.add_photo_comment(''50000000-0000-0000-0000-000000000001'', ''Mine'')::text') = 'refused', 'the same words once, and only from the photo''s owner');
DELETE FROM public.vehicle_observations WHERE content_text IS NOT NULL;

-- A row without a key costs one comparison: the test runs for the keyed rows alone, and the car's index still leads.
SET track_functions = 'all';
INSERT INTO public.vehicle_observations (vehicle_id, kind, source_id, structured_data)
  SELECT CASE WHEN n % 100 = 0 THEN '10000000-0000-0000-0000-000000000002' ELSE '10000000-0000-0000-0000-000000000001' END::uuid, 'sale_result', '30000000-0000-0000-0000-000000000001', '{}' FROM generate_series(1, 5000) n;
ANALYZE public.vehicle_observations;
CREATE FUNCTION public.t_plan(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v json; BEGIN EXECUTE 'EXPLAIN (FORMAT JSON) ' || p_sql INTO v; RETURN v::text; END $$;
GRANT EXECUTE ON FUNCTION public.t_plan(text) TO anon;
SELECT public.t_assert(public.t_as('anon', $q$SELECT public.t_plan('SELECT id FROM public.vehicle_observations WHERE vehicle_id = ''10000000-0000-0000-0000-000000000002''')$q$) ~ 'idx_observations_vehicle', 'one car''s rows are read by the car''s index');
BEGIN;
SELECT public.t_assert(public.t_as('anon', 'SELECT count(*)::text FROM public.vehicle_observations') = '5007', 'a visitor counts every row without a key');
SELECT public.t_assert((SELECT calls FROM pg_stat_xact_user_functions WHERE funcname = 'user_row_open') = (SELECT count(*) FROM public.vehicle_observations WHERE submitted_by_user_id IS NOT NULL AND extraction_method IS NULL),
  'the test is called for the rows with a key alone');
COMMIT;
RESET track_functions;
DELETE FROM public.vehicle_observations WHERE kind = 'sale_result';

-- The test answers yes or no, in the schema the API does not expose; the register names the policies that are live.
SELECT public.t_assert((SELECT count(*) = 1 AND bool_and(p.prorettype = 'boolean'::regtype AND NOT p.proretset AND p.prosecdef AND p.pronamespace = 'viewer_text'::regnamespace AND p.proconfig @> ARRAY['search_path=""'])
  FROM pg_proc p WHERE p.proname = 'user_row_open') AND NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) a WHERE p.proname = 'user_row_open' AND a.grantee = 0), 'the one test');
SELECT public.t_assert((SELECT count(*) = 2 AND bool_and(c.recorded_hash = h.policy_hash AND c.note ~ 'as recorded before . 20261230235800 adds vo_user_row_private_read$')
  FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h), 'the register records the policies that are live, once');
SELECT public.t_assert((SELECT bool_and(p.proacl::text IS NOT DISTINCT FROM b.acl) FROM public.t_before b JOIN pg_proc p ON p.oid = b.reader::regprocedure), 'no reader changed who may call it');

-- The undo file, twice: everything reads as before, the text is what it was, nothing of it is left.
\ir ../rollbacks/20261230235800_user_rows_by_sender_down.sql
\ir ../rollbacks/20261230235800_user_rows_by_sender_down.sql
SET statement_timeout = '30s';
SELECT public.t_assert(public.t_seen(who) = seen, 'undone, ' || who || ' reads as before') FROM public.t_was;
SELECT public.t_assert((SELECT bool_and(pg_get_functiondef(reader::regprocedure) = def) FROM public.t_before), 'the text is what it was');
SELECT public.t_assert(to_regprocedure('viewer_text.user_row_open(uuid,uuid,uuid)') IS NULL AND NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname ~ 'user_row')
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE column_name = 'user_row_visibility'), 'nothing of it is left');
SELECT public.t_assert((SELECT bool_and(c.recorded_hash = h.policy_hash) FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h), 'the register names what is live');

-- What the file does not know, it refuses, and changes nothing (each try is one transaction, as an error ends the file): a reader that holds the line once too few,
-- a source that is gone, a policy nobody recorded.
CREATE FUNCTION public.t_nothing(p_what text) RETURNS void LANGUAGE sql AS $$ SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname = 'vo_user_row_private_read')
  AND to_regprocedure('viewer_text.user_row_open(uuid,uuid,uuid)') IS NULL AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE prosrc ~ 'user_rows_v1' AND proname !~ '^t_')
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE column_name = 'user_row_visibility'), p_what) $$;
\set VERBOSITY terse
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.treemap_family_models(text,text,boolean,uuid,integer)'::regprocedure), 'AND o.subject_id IS NULL AND public.observation_is_public(o.kind,o.structured_data)', 'AND o.subject_id IS NULL'); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230235800_user_rows_by_sender.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a reader that changed');
BEGIN;
UPDATE public.observation_sources SET slug = 'renamed' WHERE slug = 'k5_splice_design';
\set ON_ERROR_STOP off
\ir ../migrations/20261230235800_user_rows_by_sender.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a source that is gone');
BEGIN;
CREATE POLICY someone_elses ON public.vehicle_observations AS RESTRICTIVE FOR SELECT USING (true);
\set ON_ERROR_STOP off
\ir ../migrations/20261230235800_user_rows_by_sender.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a policy nobody recorded');
\set VERBOSITY default

\ir ../migrations/20261230235800_user_rows_by_sender.sql
SELECT public.t_assert(public.t_seen('anon') = '101 102 111 112 113 141 202', 'and it applies again');
SELECT 'PASS user_rows_by_sender' AS result;
