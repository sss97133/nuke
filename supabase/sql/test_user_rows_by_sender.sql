-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_user_rows -f this-file.sql
-- Proves 20261230235800: a row that carries a person's key is read by that person, by the car's people or the company's, and by the service role, and by everyone
-- only when its source is labelled as shown, one of the car's own people filed it and it was not read off a photo of a document, directly and through every reader
-- that runs as its owner; a row without a key reads as before, but under a source that holds a person's papers it is closed the same way; the public build log keeps
-- the lines the car's own people filed; a person's row never takes a car's public value away; the two pictures an owner picks are read by everyone; a label is one
-- UPDATE; a photo note lands with its writer's key; the watch has a line for such rows, for what is drawn from them, for papers and for what stays closed under a
-- shown source; a daily count finds a function that lost its patch; no step of the file or of its undo shows more, or less, than the state before or after; the file
-- runs twice; the undo file puts the text back.
-- Every name and id here is invented. The policies are the live ones of 2026-12-30; seven readers are stand-ins with the live bodies' lines around the patch,
-- which is all the patch relies on; vehicle_build_log_public, detect_field_conflicts, the two writers of a build's pictures and add_photo_comment are the live
-- bodies.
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

CREATE TYPE public.source_species AS ENUM ('classifieds', 'owner_private');
CREATE TYPE public.observation_kind AS ENUM ('listing', 'sale_result', 'comment', 'bid', 'specification', 'condition', 'media', 'splice', 'work_record');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid, created_by_user_id uuid);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid);
CREATE TABLE public.vehicle_ownerships (vehicle_id uuid REFERENCES public.vehicles (id), owner_profile_id uuid, is_current boolean);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL, display_name text, category text,
  base_trust_score numeric(3,2), supported_observations public.observation_kind[], notes text, species public.source_species, species_set public.source_species[], species_evidence jsonb,
  CONSTRAINT observation_sources_species_evidenced CHECK (species IS NULL OR coalesce(species = ANY (species_set) AND jsonb_typeof(species_evidence) = 'object'
    AND jsonb_typeof(species_evidence -> 'examined') = 'array' AND jsonb_array_length(species_evidence -> 'examined') > 0 AND length(coalesce(species_evidence ->> 'seen', '')) > 0
    AND length(coalesce(species_evidence ->> 'doc', '')) > 0, false)));
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, is_document boolean, is_sensitive boolean);
CREATE TABLE public.admin_users (user_id uuid, is_active boolean);
CREATE TABLE public.vehicle_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), kind public.observation_kind NOT NULL,
  source_id uuid REFERENCES public.observation_sources (id), submitted_by_user_id uuid, structured_data jsonb NOT NULL DEFAULT '{}', extraction_method text,
  source_observation_id uuid REFERENCES public.vehicle_observations (id), subject_type text NOT NULL DEFAULT 'vehicle', subject_id uuid,
  observed_at timestamptz DEFAULT now(), content_text text, content_hash text UNIQUE, confidence text, confidence_score numeric, observer_raw jsonb,
  ingested_at timestamptz DEFAULT now(), source_url text, extracted_by text, is_superseded boolean DEFAULT false, superseded_at timestamptz);
CREATE TABLE public.vehicle_field_consensus (
  vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), field_name text NOT NULL, consensus_value text, consensus_confidence numeric(4,3), resolution_method text NOT NULL DEFAULT 'unresolved',
  supporting_count integer, conflicting_count integer, supporting_observation_ids uuid[] DEFAULT '{}', conflicting_observation_ids uuid[] DEFAULT '{}',
  all_values jsonb DEFAULT '[]', updated_at timestamptz DEFAULT now(), source_observation_id uuid REFERENCES public.vehicle_observations (id), as_of_at timestamptz,
  PRIMARY KEY (vehicle_id, field_name));
CREATE TABLE public.business_ownership (business_id uuid, owner_id uuid, status text);
CREATE TABLE public.organization_contributors (organization_id uuid, user_id uuid, status text, role text);
CREATE TABLE public.organization_ownership_verifications (organization_id uuid, user_id uuid, status text);
CREATE TABLE public.private_row_probes (
  rank integer, relation text NOT NULL, row_key text, subject_kind text NOT NULL, subject_column text NOT NULL, reader text NOT NULL DEFAULT '', owner_lane text,
  note text CHECK (length(btrim(note)) >= 12), sample_filter text, sample_size integer, PRIMARY KEY (relation, subject_kind, subject_column, reader));
CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0), said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30));
CREATE TABLE public.done_check_runs (key text NOT NULL REFERENCES public.done_checks (key), run_day date NOT NULL, left_n bigint, of_n bigint);
CREATE INDEX idx_observations_vehicle ON public.vehicle_observations (vehicle_id) WHERE vehicle_id IS NOT NULL;
CREATE TABLE public.vehicle_observation_private_shapes (shape_key text PRIMARY KEY, structured_match jsonb NOT NULL, reader text NOT NULL, reason text NOT NULL, active boolean NOT NULL DEFAULT true);
CREATE FUNCTION public.vehicle_build_reconstruction(uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
CREATE TABLE public.contact_withheld_rows (relation text NOT NULL, row_id uuid NOT NULL, PRIMARY KEY (relation, row_id));
REVOKE ALL ON public.contact_withheld_rows, public.observation_sources FROM anon, authenticated;
GRANT SELECT (id, slug, display_name) ON public.observation_sources TO anon, authenticated;  -- as live: by column, and row security below
CREATE FUNCTION viewer_text.contact_withheld(p_relation text, p_row_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.relation = p_relation AND w.row_id = p_row_id) $$;

-- Live it also counts approved ownerships, permissions and the owning company's people; who created the car's row is not in it.
CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  RETURN (SELECT p_user_id IS NOT NULL AND p_vehicle_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND p_user_id IN (v.user_id, v.owner_id, v.uploaded_by))
    OR EXISTS (SELECT 1 FROM public.admin_users au WHERE au.user_id = p_user_id AND au.is_active)
    OR EXISTS (SELECT 1 FROM public.vehicle_contributors c WHERE c.vehicle_id = p_vehicle_id AND c.user_id = p_user_id)));
END $$;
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
CREATE POLICY vo_subject_owner_read ON public.vehicle_observations FOR SELECT TO authenticated USING (vehicle_id IS NULL
  AND ((subject_type = 'user' AND subject_id = (SELECT auth.uid())) OR (subject_type = 'organization' AND (
    EXISTS (SELECT 1 FROM public.business_ownership bo WHERE bo.business_id = vehicle_observations.subject_id AND bo.owner_id = (SELECT auth.uid()) AND bo.status = 'active')
    OR EXISTS (SELECT 1 FROM public.organization_contributors oc WHERE oc.organization_id = vehicle_observations.subject_id AND oc.user_id = (SELECT auth.uid())
                  AND oc.status = 'active' AND oc.role = ANY (ARRAY['owner', 'co_founder', 'board_member', 'manager']))
    OR EXISTS (SELECT 1 FROM public.organization_ownership_verifications ov WHERE ov.organization_id = vehicle_observations.subject_id AND ov.user_id = (SELECT auth.uid())
                  AND ov.status = 'approved')))));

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
                        where w.relation = 'vehicle_observations' and w.row_id in (o.id, a.id) and viewer_text.contact_withheld(w.relation, w.row_id)))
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
                      WHERE w.relation = 'vehicle_observations' AND w.row_id IN (p.id, o.id) AND viewer_text.contact_withheld(w.relation, w.row_id))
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
CREATE FUNCTION public.public_text(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT left(btrim(p), 300) $$;
CREATE OR REPLACE FUNCTION public.vehicle_build_log_public(p_vehicle_id uuid)
 RETURNS TABLE(observation_id uuid, done_on date, item text, category text, supplier text, labor_minutes numeric, build_stage text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
SELECT o.id,
         COALESCE(CASE WHEN o.structured_data->>'transaction_date' ~ '^\d{4}-\d{2}-\d{2}'
                       THEN left(o.structured_data->>'transaction_date', 10)::date END,
                  o.observed_at::date),
         public.public_text(COALESCE(o.structured_data->>'item', o.structured_data->>'task',
                                     o.structured_data->>'title', o.structured_data->>'work_performed')),
         public.public_text(o.structured_data->>'category'),
         public.public_text(o.structured_data->>'supplier'),
         CASE WHEN o.structured_data->>'labor_minutes' ~ '^\d+(\.\d+)?$'
              THEN (o.structured_data->>'labor_minutes')::numeric END,
         public.public_text(COALESCE(o.structured_data->>'build_stage', o.structured_data->>'phase'))
  FROM public.vehicle_observations o
  JOIN public.vehicles v ON v.id = o.vehicle_id
  WHERE o.vehicle_id = p_vehicle_id
    AND o.kind = 'work_record'
    AND o.is_superseded IS NOT TRUE
    AND COALESCE(o.structured_data->>'contract','') <> 'visual_work_v1'
    AND jsonb_typeof(o.structured_data) = 'object'
    AND NOT (o.structured_data ?| ARRAY['receipt_id', 'invoice_number', 'file_url'])
    AND COALESCE(o.structured_data->>'subject', '') <> 'client_invoice'
    AND COALESCE(o.structured_data->>'item', o.structured_data->>'task', o.structured_data->>'title',
                 o.structured_data->>'work_performed', o.structured_data->>'category') IS NOT NULL
    AND v.deleted_at IS NULL
    AND (v.is_public = true
         OR v.user_id = (SELECT auth.uid())
         OR v.owner_id = (SELECT auth.uid())
         OR v.uploaded_by = (SELECT auth.uid()))
  ORDER BY 2 DESC NULLS LAST, 1;
END;
$function$;
CREATE OR REPLACE FUNCTION public.detect_field_conflicts(p_vehicle_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_as_of timestamptz := statement_timestamp();
  -- Mechanical grammar is a disclosure guard, never an architecture decoder.
  v_engine_grammar text := $engine$^((replacement|rebuilt|refurbished|modified|supercharged|turbocharged|turbo|fuel[ -]injected|carbureted|numbers[ -]matching|matching[ -]numbers|dohc|sohc|ohv|ohc|flathead|big[ -]block|small[ -]block|hi[ -]po|high[ -]performance|a[ -]code)[ -]+)*([0-9]{1,4}([.][0-9]{1,3})?[ -]?(ci|cc|l|liters?|litres?|cubic[ -](inch|inches))([ -]+(hi[ -]po|high[ -]performance|coyote))?([ -]+(v[ -]?(2|4|6|8|10|12|16)|inline[ -]?(3|4|5|6|three|four|five|six)|flat[ -]?(2|4|6|two|four|six)|straight[ -]?(4|6|8|four|six|eight)|single[ -]cylinder|twin[ -]cylinder|v[ -]twin))?|(v[ -]?(2|4|6|8|10|12|16)|inline[ -]?(3|4|5|6|three|four|five|six)|flat[ -]?(2|4|6|two|four|six)|straight[ -]?(4|6|8|four|six|eight)|single[ -]cylinder|twin[ -]cylinder|v[ -]twin))([ -]+engine)?$$engine$;
  v_conflicts integer := 0;
  v_changing_fields text[] := ARRAY['mileage','reported_mileage','color','exterior_color',
    'interior_color','engine','engine_type','engine_size','fuel_type','transmission','drivetrain',
    'title_status','title_text','condition_rating','condition_class','body_style',
    'asking_price','currency','location_token','listing_status'];
  v_fields text[] := ARRAY['year','make','model','vin','mileage','reported_mileage',
    'color','exterior_color','interior_color','engine','engine_type','engine_size','fuel_type',
    'transmission','drivetrain','title_status','title_text','condition_rating',
    'condition_class','body_style','asking_price','currency','location_token','listing_status'];
BEGIN
  IF p_vehicle_id IS NULL THEN
    RAISE EXCEPTION 'detect_field_conflicts requires one vehicle' USING ERRCODE = '22023';
  END IF;
  -- Serialize a direct replay with this vehicle's scheduled replay. The metric
  -- drain already holds this parent lock; repeat acquisition is harmless.
  PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR NO KEY UPDATE;
  IF NOT FOUND THEN RETURN 0; END IF;

  WITH obs AS MATERIALIZED (
    SELECT o.id, o.source_id, o.kind, o.confidence_score, o.observed_at, o.ingested_at,
           o.source_url, o.structured_data, s.id AS src_id, s.slug
    FROM public.vehicle_observations o
    LEFT JOIN public.observation_sources s ON s.id = o.source_id
    WHERE o.vehicle_id = p_vehicle_id
      AND o.kind IN ('listing','sale_result','specification')
      AND (o.kind = 'listing' OR (o.structured_data -> 'engine_size') IS NOT NULL)
      AND o.subject_type = 'vehicle' AND o.is_superseded IS NOT TRUE
      AND public.observation_is_public(o.kind, o.structured_data)
      AND jsonb_typeof(o.structured_data) = 'object'
      AND (o.observed_at + interval '0') <= v_as_of AND o.ingested_at <= v_as_of
  ), ranked AS (
    SELECT
      r.field_name, r.id, r.field_value, r.confidence_score, r.observed_at, r.ingested_at, r.slug,
      row_number() OVER w AS position,
      first_value(r.id) OVER w AS best_id,
      first_value(r.field_value) OVER w AS best_value,
      first_value(r.confidence_score) OVER w AS best_confidence,
      first_value(r.observed_at) OVER w AS best_observed_at
    FROM (
      SELECT o.id, o.confidence_score, o.observed_at, o.ingested_at,
             o.slug, kv.key AS field_name, kv.value #>> '{}' AS field_value
      FROM obs o
      CROSS JOIN LATERAL (
        SELECT key, value FROM jsonb_each(o.structured_data) WHERE o.kind = 'listing'
        UNION ALL
        SELECT 'engine_size', o.structured_data -> 'engine_size' WHERE o.kind <> 'listing'
      ) kv
      WHERE kv.key = ANY(v_fields)
        AND jsonb_typeof(kv.value) IN ('string','number','boolean')
        AND nullif(btrim(kv.value #>> '{}'), '') IS NOT NULL
        AND (kv.key <> 'engine_size' OR (jsonb_typeof(kv.value) = 'string'
          AND length(btrim(kv.value #>> '{}')) BETWEEN 1 AND 120
          AND btrim(kv.value #>> '{}') ~* v_engine_grammar
          AND o.src_id IS NOT NULL AND o.source_url ~ '^https?://[^[:space:]]+$'))
    ) r
    WINDOW w AS (PARTITION BY r.field_name
      ORDER BY CASE WHEN r.field_name = ANY(v_changing_fields) THEN r.observed_at END DESC NULLS LAST,
               r.confidence_score DESC NULLS LAST, r.observed_at DESC,
               r.ingested_at DESC, r.id)
  ), computed AS MATERIALIZED (
    SELECT r.field_name, r.best_id AS id, r.best_value AS field_value, r.best_confidence AS confidence_score,
      CASE WHEN r.field_name = ANY(v_changing_fields)
            AND count(*) FILTER (WHERE r.field_value <> r.best_value AND r.observed_at = r.best_observed_at) = 0
           THEN 'most_recent'
           WHEN count(*) FILTER (WHERE r.field_value <> r.best_value) = 0 THEN 'unanimous'
           ELSE 'unresolved' END AS resolution_method,
      count(*) FILTER (WHERE r.field_value = r.best_value)::integer AS supporting,
      count(*) FILTER (WHERE r.field_value <> r.best_value)::integer AS conflicting,
      array_agg(r.id order by r.id) filter (where r.field_value = r.best_value) as agreeing_ids,
      coalesce(array_agg(r.id order by r.id) filter (where r.field_value <> r.best_value),'{}'::uuid[]) as dissenting_ids,
      count(*) FILTER (WHERE r.field_value <> r.best_value
        AND r.observed_at = r.best_observed_at)::integer AS latest_conflicting,
      jsonb_agg(jsonb_build_object('value',r.field_value,
        'confidence',r.confidence_score,'source',r.slug,
        'observed_at',r.observed_at,'ingested_at',r.ingested_at)
        ORDER BY r.position) AS all_values
    FROM ranked r
    GROUP BY r.field_name, r.best_id, r.best_value, r.best_confidence, r.best_observed_at
  ), upserted AS (
    INSERT INTO public.vehicle_field_consensus
      (vehicle_id,field_name,consensus_value,consensus_confidence,resolution_method,
       supporting_count,conflicting_count,all_values,source_observation_id,as_of_at,supporting_observation_ids,conflicting_observation_ids)
    SELECT p_vehicle_id, field_name, field_value, confidence_score, resolution_method,
           supporting, conflicting, all_values, id, v_as_of, agreeing_ids, dissenting_ids
    FROM computed
    ON CONFLICT (vehicle_id, field_name) DO UPDATE SET
      consensus_value = EXCLUDED.consensus_value,
      consensus_confidence = EXCLUDED.consensus_confidence,
      resolution_method = EXCLUDED.resolution_method,
      supporting_count = EXCLUDED.supporting_count,
      conflicting_count = EXCLUDED.conflicting_count,
      supporting_observation_ids = EXCLUDED.supporting_observation_ids,
      conflicting_observation_ids = EXCLUDED.conflicting_observation_ids,
      all_values = EXCLUDED.all_values,
      source_observation_id = EXCLUDED.source_observation_id,
      as_of_at = EXCLUDED.as_of_at,
      updated_at = v_as_of
    WHERE vehicle_field_consensus.resolution_method <> 'manual'
      AND (
        vehicle_field_consensus.consensus_value IS DISTINCT FROM EXCLUDED.consensus_value
        OR vehicle_field_consensus.consensus_confidence IS DISTINCT FROM EXCLUDED.consensus_confidence
        OR vehicle_field_consensus.resolution_method IS DISTINCT FROM EXCLUDED.resolution_method
        OR vehicle_field_consensus.supporting_count IS DISTINCT FROM EXCLUDED.supporting_count
        OR vehicle_field_consensus.conflicting_count IS DISTINCT FROM EXCLUDED.conflicting_count
        OR vehicle_field_consensus.all_values IS DISTINCT FROM EXCLUDED.all_values
        OR (cardinality(vehicle_field_consensus.supporting_observation_ids) > 0 AND
          (vehicle_field_consensus.supporting_observation_ids,vehicle_field_consensus.conflicting_observation_ids)
          IS DISTINCT FROM (EXCLUDED.supporting_observation_ids,EXCLUDED.conflicting_observation_ids))
        OR vehicle_field_consensus.source_observation_id IS DISTINCT FROM EXCLUDED.source_observation_id
      )
  ), retired AS (
    -- Retire derived state whose last eligible testimony was superseded/relinked.
    -- Original testimony and manual decisions remain untouched.
    DELETE FROM public.vehicle_field_consensus c
    WHERE c.vehicle_id = p_vehicle_id AND c.resolution_method <> 'manual'
      AND c.field_name = ANY(v_fields)
      AND NOT EXISTS (SELECT 1 FROM computed k WHERE k.field_name = c.field_name)
  )
  SELECT coalesce(count(*) FILTER (WHERE
    (field_name = ANY(v_changing_fields) AND latest_conflicting > 0)
    OR (NOT (field_name = ANY(v_changing_fields)) AND conflicting > 0)
  ), 0)::integer INTO v_conflicts
  FROM computed;

  RETURN coalesce(v_conflicts, 0);
END;
$function$;
CREATE OR REPLACE FUNCTION public.set_vehicle_before_image(p_vehicle_id uuid, p_image_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_uid uuid := auth.uid(); v_owns boolean; v_source uuid; v_obs uuid;
BEGIN
  IF v_uid IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'auth_required'); END IF;
  SELECT (
    EXISTS(SELECT 1 FROM vehicle_ownerships WHERE vehicle_id=p_vehicle_id AND owner_profile_id=v_uid AND is_current=true)
    OR EXISTS(SELECT 1 FROM vehicles WHERE id=p_vehicle_id AND (user_id=v_uid OR owner_id=v_uid))
  ) INTO v_owns;
  IF NOT coalesce(v_owns,false) THEN RETURN jsonb_build_object('ok', false, 'error', 'not_owner'); END IF;
  IF NOT EXISTS(SELECT 1 FROM vehicle_images WHERE id=p_image_id AND vehicle_id=p_vehicle_id) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'image_mismatch');
  END IF;
  -- Supersede any prior owner-designated "before" (testimony is never deleted).
  UPDATE vehicle_observations SET is_superseded=true, superseded_at=now()
   WHERE vehicle_id=p_vehicle_id AND kind='media'
     AND structured_data->>'role'='before_image' AND is_superseded IS NOT TRUE;
  SELECT id INTO v_source FROM observation_sources WHERE slug='owner-input';
  INSERT INTO vehicle_observations (
    vehicle_id, observed_at, source_id, kind, content_hash, structured_data,
    confidence, confidence_score, submitted_by_user_id, observer_raw
  ) VALUES (
    p_vehicle_id, now(), v_source, 'media',
    md5('before_image|'||p_vehicle_id::text||'|'||p_image_id::text||'|'||clock_timestamp()::text),
    jsonb_build_object('role','before_image','image_id',p_image_id::text,'authored','user_interaction'),
    'high', 0.95, v_uid, jsonb_build_object('user_id', v_uid)
  ) RETURNING id INTO v_obs;
  RETURN jsonb_build_object('ok', true, 'observation_id', v_obs, 'image_id', p_image_id);
END;
$function$;
CREATE OR REPLACE FUNCTION public.set_vehicle_build_image(p_vehicle_id uuid, p_image_id uuid, p_role text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_uid uuid := auth.uid(); v_owns boolean; v_source uuid; v_obs uuid;
begin
  if v_uid is null then return jsonb_build_object('ok', false, 'error', 'auth_required'); end if;
  if p_role not in ('before_image','after_image') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  select (
    exists(select 1 from vehicle_ownerships where vehicle_id=p_vehicle_id and owner_profile_id=v_uid and is_current=true)
    or exists(select 1 from vehicles where id=p_vehicle_id and (user_id=v_uid or owner_id=v_uid))
  ) into v_owns;
  if not coalesce(v_owns,false) then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  if not exists(select 1 from vehicle_images where id=p_image_id and vehicle_id=p_vehicle_id) then
    return jsonb_build_object('ok', false, 'error', 'image_mismatch');
  end if;
  update vehicle_observations set is_superseded=true, superseded_at=now()
   where vehicle_id=p_vehicle_id and kind='media'
     and structured_data->>'role'=p_role and is_superseded is not true;
  select id into v_source from observation_sources where slug='owner-input';
  insert into vehicle_observations (
    vehicle_id, observed_at, source_id, kind, content_hash, structured_data,
    confidence, confidence_score, submitted_by_user_id, observer_raw
  ) values (
    p_vehicle_id, now(), v_source, 'media',
    md5(p_role||'|'||p_vehicle_id::text||'|'||p_image_id::text||'|'||clock_timestamp()::text),
    jsonb_build_object('role',p_role,'image_id',p_image_id::text,'authored','user_interaction'),
    'high', 0.95, v_uid, jsonb_build_object('user_id', v_uid)
  ) returning id into v_obs;
  return jsonb_build_object('ok', true, 'observation_id', v_obs, 'image_id', p_image_id, 'role', p_role);
end;
$function$;
REVOKE ALL ON FUNCTION public.add_photo_comment(uuid, text), public.detect_field_conflicts(uuid), public.set_vehicle_before_image(uuid, uuid),
  public.set_vehicle_build_image(uuid, uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.add_photo_comment(uuid, text), public.set_vehicle_before_image(uuid, uuid), public.set_vehicle_build_image(uuid, uuid, text) TO authenticated, service_role;
-- The page test, as live: a visitor may not call it, and no policy asks it yet.
CREATE FUNCTION public.is_public_page(p_url text) RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
  SELECT coalesce(p_url ~* '^https?://[^/\s]+\.[a-z]{2,}([/:?#]|$)'
    AND p_url !~* '^https?://([^/]*[.@])?(supabase\.(co|in)|nuke\.ag|(mail|drive|docs)\.google\.com|outlook\.[a-z.]+|facebook\.com/(groups|messages))([/:?#]|$)', false)
$f$;
REVOKE ALL ON FUNCTION public.is_public_page(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_public_page(text) TO service_role;
-- The pick of one row per property: its list of candidates is the live text; the rest of the view, which holds the rules for retained listings, is left out.
CREATE TYPE public.vfc_rank AS ENUM ('preferred', 'normal', 'deprecated');
CREATE TABLE public.observation_properties (id uuid PRIMARY KEY, property_key text, discriminator_key text);
ALTER TABLE public.vehicle_observations ADD COLUMN property_id uuid REFERENCES public.observation_properties (id), ADD COLUMN rank public.vfc_rank DEFAULT 'normal', ADD COLUMN agent_tier text;
CREATE FUNCTION public.vehicle_observation_readable(p_observation_id uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public' AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.vehicle_observations x
     WHERE x.id = p_observation_id
       AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id AND v.deleted_at IS NOT NULL))
$function$;
CREATE VIEW public.vehicle_canonical WITH (security_barrier = false) AS  -- live it has no option; this one is here so that a lost one shows
 WITH candidates AS (
         SELECT o.vehicle_id,
            o.property_id,
                CASE
                    WHEN (op.discriminator_key IS NOT NULL) THEN (o.structured_data ->> op.discriminator_key)
                    ELSE '__single__'::text
                END AS discriminator_value,
            array_agg(o.id ORDER BY
                CASE (o.rank)::text
                    WHEN 'preferred'::text THEN 0
                    WHEN 'normal'::text THEN 1
                    WHEN 'deprecated'::text THEN 2
                    ELSE 3
                END, COALESCE(o.confidence_score, (0)::numeric) DESC, o.observed_at DESC, o.id) AS ranked_ids
           FROM (vehicle_observations o
             JOIN observation_properties op ON ((op.id = o.property_id)))
          WHERE ((o.property_id IS NOT NULL) AND (o.is_superseded = false) AND (( SELECT (NOT row_security_active('public.vehicle_observations'::text))) OR vehicle_observation_readable(o.id)) AND ((o.rank)::text <> 'deprecated'::text) AND (o.extraction_method IS DISTINCT FROM 'garage_owner_correction_v1'::text) AND (o.agent_tier IS DISTINCT FROM 'subscription automatic'::text))
          GROUP BY o.vehicle_id, o.property_id,
                CASE
                    WHEN (op.discriminator_key IS NOT NULL) THEN (o.structured_data ->> op.discriminator_key)
                    ELSE '__single__'::text
                END
        )
 SELECT g.vehicle_id, g.property_id, w.id AS observation_id, w.structured_data, g.discriminator_value
   FROM candidates g JOIN vehicle_observations w ON w.id = g.ranked_ids[1];
COMMENT ON VIEW public.vehicle_canonical IS 'the current value';
GRANT SELECT ON public.vehicle_canonical TO anon, authenticated, service_role;
CREATE TABLE public.t_view AS SELECT pg_get_viewdef(c.oid) AS def, concat_ws('|', c.relacl, c.reloptions, c.relowner, obj_description(c.oid, 'pg_class')) AS shape FROM pg_class c WHERE c.oid = 'public.vehicle_canonical'::regclass;
-- As live: a reader that runs as its owner picks through the view.
CREATE FUNCTION public.t_pick() RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce(string_agg(right(c.observation_id::text, 3), ' ' ORDER BY c.property_id), '-') FROM public.vehicle_canonical c WHERE c.vehicle_id = '10000000-0000-0000-0000-000000000001' $$;
GRANT EXECUTE ON FUNCTION public.t_pick() TO anon, authenticated, service_role;
CREATE TABLE public.t_before AS SELECT p.oid::regprocedure::text AS reader, pg_get_functiondef(p.oid) AS def, p.proacl::text AS acl FROM pg_proc p
 WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('get_field_provenance', 'retained_projection_verdicts_for', 'get_vehicle_specs', 'listing_work_plan_read', 'treemap_family_models', 'add_photo_comment',
                     'vehicle_build_log_public', 'detect_field_conflicts', 'set_vehicle_before_image', 'set_vehicle_build_image');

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
INSERT INTO public.admin_users VALUES ('90000000-0000-0000-0000-000000000007', true), ('90000000-0000-0000-0000-000000000008', false);
INSERT INTO public.vehicle_images VALUES ('50000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000004');
INSERT INTO public.observation_sources (id, slug) VALUES
 ('30000000-0000-0000-0000-000000000001', 'hagerty'), ('30000000-0000-0000-0000-000000000002', 'user-input'), ('30000000-0000-0000-0000-000000000003', 'owner-input'),
 ('30000000-0000-0000-0000-000000000004', 'nuke-vision'), ('e980c7bd-404f-41f6-8a17-1c7cabd1d8a4', 'broadcast');
INSERT INTO public.observation_sources (slug) SELECT unnest(ARRAY['k5_cut_list_v2', 'k5_milspec_termination_inference', 'k5_wire_paths_yaml', 'k5_wire_labels_md',
  'k5_landmark_estimate_2026_05_22', 'k5_wire_closure_receipts', 'k5_splice_design', 'k5_owner_email_provenance', 'numbers-spreadsheet', 'deal-jacket-ocr', 'receipt-scan',
  'receipt_ocr', 'email_receipt', 'imessage', 'bank_statement', 'card_statement', 'stripe', 'title-document', 'manual_upload', 'desktop_archive', 'bat', 'iphoto']);
-- 1xx carry no key; 2xx carry the sender's, who is tied to no car, but 202: the photo reading is the car owner's. 14x and 24x are listings, the rest specifications
-- unless they say otherwise.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, structured_data, extraction_method) VALUES
 ('20000000-0000-0000-0000-000000000101', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000001', NULL, '{"color": "Red"}', NULL),
 ('20000000-0000-0000-0000-000000000102', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000002', NULL, '{"color": "Red"}', NULL),
 ('20000000-0000-0000-0000-000000000141', '10000000-0000-0000-0000-000000000001', 'listing', '30000000-0000-0000-0000-000000000001', NULL, '{"color": "Red"}', NULL),
 ('20000000-0000-0000-0000-000000000201', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000004', '{"color": "Blue"}', NULL),
 ('20000000-0000-0000-0000-000000000202', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000001', '{"color": "Blue"}', NULL),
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
-- 107: an agent wrote it and names neither a source nor a page. It stands there while the file is applied and while it is undone.
CREATE FUNCTION public.t_no_origin() RETURNS void LANGUAGE sql AS $$ INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_url, extracted_by, structured_data)
  VALUES ('20000000-0000-0000-0000-000000000107', '10000000-0000-0000-0000-000000000001', 'specification', 'obs://agent/7', 'agent-test', '{}') $$;
SELECT public.t_no_origin();
CREATE TABLE public.t_rows AS SELECT md5(string_agg(o::text, '|' ORDER BY id)) AS h FROM public.vehicle_observations o;
CREATE TABLE public.t_was AS SELECT w AS who, public.t_seen(w) AS seen FROM unnest(ARRAY['anon', 'stranger', 'sender', 'owner', 'contributor', 'service_role']) w;
SELECT public.t_assert((SELECT seen FROM public.t_was WHERE who = 'anon') = '101 102 107 111 112 113 141 201 202 203 204 241 301', 'before: a visitor reads every public kind on a public car');

-- Each statement of the file commits by itself. After every one of them, here and in the undo, a visitor reads the table as it was before or as it is after and
-- nothing between, every reader answers, the fold runs, and the picture an owner picks is seen.
CREATE TABLE public.t_steps (n integer GENERATED ALWAYS AS IDENTITY, tag text);
CREATE FUNCTION public.t_step() RETURNS event_trigger LANGUAGE plpgsql AS $$
DECLARE c text; v text;
BEGIN
  v := public.t_seen('anon');
  PERFORM public.t_assert(v IN ('101 102 107 111 112 113 141 201 202 203 204 241 301', '101 102 111 112 113 141 202'), 'after ' || tg_tag || ' a visitor reads ' || v);
  FOREACH c IN ARRAY ARRAY['public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')', 'public.get_vehicle_specs(''10000000-0000-0000-0000-000000000001''::uuid)',
    'SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true)', 'SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true, ''{}'')',
    'public.listing_work_plan_read(''10000000-0000-0000-0000-000000000001'')', 'public.treemap_family_models(NULL, NULL, true, ''10000000-0000-0000-0000-000000000001'')',
    'SELECT to_jsonb(count(*)) FROM public.vehicle_build_log_public(''10000000-0000-0000-0000-000000000001'')',
    'SELECT to_jsonb(count(*)) FROM public.retained_projection_verdicts_for(ARRAY[''20000000-0000-0000-0000-000000000111'']::uuid[])', 'SELECT to_jsonb(public.t_pick())',
    'SELECT to_jsonb(count(*)) FROM public.vehicle_canonical'] LOOP
    PERFORM public.t_assert(public.t_read('anon', c) IS NOT NULL, 'after ' || tg_tag || ' a reader has no answer: ' || c);
  END LOOP;
  PERFORM public.detect_field_conflicts('10000000-0000-0000-0000-000000000001');
  PERFORM public.t_as('owner', $q$SELECT public.set_vehicle_before_image('10000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001')::text$q$);
  PERFORM public.t_as('owner', $q$SELECT public.set_vehicle_build_image('10000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', 'after_image')::text$q$);
  PERFORM public.t_assert(public.t_as('anon', 'SELECT count(*)::text FROM public.vehicle_observations WHERE kind = ''media''') = '2', 'after ' || tg_tag || ' the pictures an owner picks are not seen');
  DELETE FROM public.vehicle_observations WHERE kind = 'media';
  INSERT INTO public.t_steps (tag) VALUES (tg_tag);
END $$;
CREATE EVENT TRIGGER t_every_step ON ddl_command_end EXECUTE FUNCTION public.t_step();
\ir ../migrations/20261230235800_user_rows_by_sender.sql
DROP EVENT TRIGGER t_every_step;
SET statement_timeout = '30s';
SELECT public.t_assert((SELECT count(*) FILTER (WHERE tag = 'CREATE FUNCTION') > 0 AND count(*) FILTER (WHERE tag = 'CREATE POLICY') = 2 FROM public.t_steps), 'the steps were looked at: ' || (SELECT count(*) FROM public.t_steps));
DELETE FROM public.t_steps;
DELETE FROM public.vehicle_field_consensus;
CREATE TABLE public.t_once AS SELECT p.oid::regprocedure::text AS f, pg_get_functiondef(p.oid) AS def FROM pg_proc p
 WHERE p.pronamespace IN ('public'::regnamespace, 'viewer_text'::regnamespace) AND p.prokind = 'f' AND p.proname !~ '^t_';
\ir ../migrations/20261230235800_user_rows_by_sender.sql
SET statement_timeout = '30s';
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_once b WHERE pg_get_functiondef(b.f::regprocedure) <> b.def), 'applied again, the file changes no function');
CREATE FUNCTION public.t_shape() RETURNS text LANGUAGE sql AS $$ SELECT concat_ws('|', c.relacl, c.reloptions, c.relowner, obj_description(c.oid, 'pg_class')) FROM pg_class c WHERE c.oid = 'public.vehicle_canonical'::regclass $$;
SELECT public.t_assert((SELECT shape FROM public.t_view) = public.t_shape() AND has_function_privilege('anon', 'public.is_public_page(text)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.is_public_page(text)', 'EXECUTE'),
  'the view keeps its grants, option, owner and note, and a visitor may ask what a public page is');

SELECT public.t_assert((SELECT h FROM public.t_rows) = (SELECT md5(string_agg(o::text, '|' ORDER BY id)) FROM public.vehicle_observations o), 'the migration changes no row');
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) = '107';
SELECT public.t_assert((SELECT string_agg(slug, ' ' ORDER BY slug) FROM public.observation_sources WHERE user_row_visibility = 'shown')
  = 'k5_cut_list_v2 k5_landmark_estimate_2026_05_22 k5_milspec_termination_inference k5_splice_design k5_wire_closure_receipts k5_wire_labels_md k5_wire_paths_yaml nuke-vision owner-shown'
  AND (SELECT string_agg(slug, ' ' ORDER BY slug COLLATE "C") FROM public.observation_sources WHERE user_row_visibility = 'hidden')
  = 'bank_statement card_statement deal-jacket-ocr desktop_archive email_receipt imessage k5_owner_email_provenance manual_upload numbers-spreadsheet receipt-scan stripe title-document'
  AND (SELECT count(*) FROM public.observation_sources WHERE user_row_visibility IS NULL) = 7, 'nine sources are labelled shown, the twelve that hold papers hidden, the others are not labelled');
SELECT public.t_assert((SELECT species = 'owner_private' AND species_set = '{owner_private}' AND category = 'owner' FROM public.observation_sources WHERE slug = 'owner-shown'), 'the new source says what kind of source it is');

-- Who reads what, from the table. 113 has no key: the table shows it as before.
SELECT public.t_assert(public.t_seen(w) = '101 102 111 112 113 141 202', w || ' reads the rows nobody signed and the ones of a shown source') FROM unnest(ARRAY['anon']) w;
SELECT public.t_assert(public.t_seen('stranger') = '101 102 111 112 113 141 202', 'a signed-in stranger reads what a visitor reads');
SELECT public.t_assert(public.t_seen('sender') = '101 102 111 112 113 141 201 202 203 204 205 241 302 303', 'the sender reads their own rows, whichever car they are about, not somebody else''s on another car');
SELECT public.t_assert(public.t_seen('owner') = '101 102 111 112 113 141 201 202 203 204 241 301', 'the car''s owner reads every row on the car but the statement, and their own on another');
SELECT public.t_assert(public.t_seen('contributor') = '101 102 111 112 113 141 201 202 203 204 241', 'so does a contributor');
SELECT public.t_assert(public.t_seen('service_role') = (SELECT replace(seen, '107 ', '') FROM public.t_was WHERE who = 'service_role'), 'the service role reads every row');
SELECT public.t_assert((SELECT string_agg(w.who || ' ' || i, ', ' ORDER BY i) FROM public.t_was w, regexp_split_to_table(public.t_seen(w.who), ' ') i WHERE position(i IN w.seen) = 0) = 'sender 302, sender 303',
  'nobody reads a row they did not read before, but a sender their own');

-- A person reads back what they sent about somebody else's car, of a kind visitors never read. A row about a company is read by those who run it, whoever of them
-- sent it, and by nobody else: also not under the source everyone reads, nor when it is about a car. What one person says of another is the first one's.
INSERT INTO public.organization_contributors VALUES ('60000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000002', 'active', 'manager');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, subject_type, subject_id) VALUES
 ('20000000-0000-0000-0000-000000000401', '10000000-0000-0000-0000-000000000002', 'work_record', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000004', 'vehicle', NULL),
 ('20000000-0000-0000-0000-000000000402', NULL, 'condition', '30000000-0000-0000-0000-000000000003', '90000000-0000-0000-0000-000000000004', 'organization', '60000000-0000-0000-0000-000000000001'),
 ('20000000-0000-0000-0000-000000000403', NULL, 'condition', 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4', '90000000-0000-0000-0000-000000000004', 'organization', '60000000-0000-0000-0000-000000000002'),
 ('20000000-0000-0000-0000-000000000404', NULL, 'condition', 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4', NULL, 'organization', '60000000-0000-0000-0000-000000000002'),
 ('20000000-0000-0000-0000-000000000405', '10000000-0000-0000-0000-000000000001', 'condition', '30000000-0000-0000-0000-000000000003', '90000000-0000-0000-0000-000000000004', 'organization', '60000000-0000-0000-0000-000000000001'),
 ('20000000-0000-0000-0000-000000000406', NULL, 'condition', '30000000-0000-0000-0000-000000000003', '90000000-0000-0000-0000-000000000004', 'user', '90000000-0000-0000-0000-000000000003'),
 ('20000000-0000-0000-0000-000000000407', NULL, 'condition', NULL, '90000000-0000-0000-0000-000000000004', 'organization', '60000000-0000-0000-0000-000000000001');
SELECT public.t_assert(public.t_as(w, 'SELECT coalesce(string_agg(right(id::text, 3), '' '' ORDER BY id), ''-'') FROM public.vehicle_observations WHERE right(id::text, 3) BETWEEN ''400'' AND ''499''') = seen, 'rows about another car and about a company, for ' || w)
  FROM (VALUES ('anon', '404'), ('stranger', '404'), ('sender', '401 402 403 404 405 406 407'), ('contributor', '402 404 405 407'), ('owner', '404 405')) x(w, seen);
SELECT public.t_assert(public.t_as('anon', 'SELECT viewer_text.user_row_open(NULL, ''30000000-0000-0000-0000-000000000001'', NULL, NULL)') = 'true'
  AND public.t_as('anon', 'SELECT viewer_text.user_row_open(NULL, NULL, NULL, NULL)') = 'false' AND public.t_as('anon', 'SELECT viewer_text.user_row_open(NULL, gen_random_uuid(), NULL, NULL)') = 'false'
  AND public.t_as('anon', 'SELECT viewer_text.user_row_open(gen_random_uuid(), ''30000000-0000-0000-0000-000000000001'', NULL, NULL)') = 'false', 'asked by itself, the test opens nobody''s row under a source it knows and no other');
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) BETWEEN '400' AND '499';

-- Shown is what the car's own people file, an admin's among them, and not what was read off a document. Under the same source a stranger's row, and a reading of a
-- document's photo, of one marked sensitive, of one that is gone and of one whose id is no id, are read by their sender and the car's people alone: from the table
-- and through every reader. A photo nobody has sorted yet is an ordinary one.
INSERT INTO public.vehicle_images (id, vehicle_id, user_id, is_document, is_sensitive) VALUES
 ('5a000000-0000-0000-0000-00000000000d', '10000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000001', true, NULL), ('5a000000-0000-0000-0000-00000000000e', '10000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000001', false, true),
 ('5a000000-0000-0000-0000-00000000000f', '10000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000001', false, false);
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, structured_data)
SELECT ('20000000-0000-0000-0000-000000000' || x.id)::uuid, '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000004', ('90000000-0000-0000-0000-00000000000' || x.who)::uuid,
       jsonb_strip_nulls(jsonb_build_object('color', 'Teal', 'image_id', x.image))
  FROM (VALUES ('211', '4', NULL), ('212', '2', NULL), ('213', '1', '5A000000-0000-0000-0000-00000000000F'), ('214', '1', '50000000-0000-0000-0000-000000000001'),
               ('215', '1', '5a000000-0000-0000-0000-00000000000d'), ('216', '1', '5a000000-0000-0000-0000-00000000000e'), ('217', '1', '5a000000-0000-0000-0000-0000000000ff'),
               ('218', '1', 'no id'), ('219', '7', NULL), ('220', '8', NULL)) x(id, who, image);
-- Two values without a key: 116 drawn from the reading of the document, 117 from the one of an ordinary photo.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, structured_data, source_observation_id)
SELECT ('20000000-0000-0000-0000-000000000' || x.id)::uuid, '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000001',
       jsonb_build_object('color', 'Teal', 'source_observation_id', '20000000-0000-0000-0000-000000000' || x.src), ('20000000-0000-0000-0000-000000000' || x.src)::uuid FROM (VALUES ('116', '215'), ('117', '213')) x(id, src);
CREATE FUNCTION public.t_photos(p_seen text) RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(i, ' ' ORDER BY i), '-') FROM regexp_split_to_table(p_seen, '[ /]+') i WHERE i BETWEEN '211' AND '220' $$;
SELECT public.t_assert(public.t_photos(CASE c WHEN 'the table' THEN public.t_seen(w) ELSE public.t_read(w, c) END) = x.seen, 'under a shown source, through ' || c || ', for ' || w)
  FROM (VALUES ('anon', '212 213 214 219'), ('stranger', '212 213 214 219'), ('sender', '211 212 213 214 219'), ('owner', '211 212 213 214 215 216 217 218 219 220'),
               ('contributor', '211 212 213 214 215 216 217 218 219 220'), ('service_role', '211 212 213 214 215 216 217 218 219 220')) x(w, seen),
       unnest(ARRAY['the table', 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')', 'public.get_vehicle_specs(''10000000-0000-0000-0000-000000000001''::uuid)',
                    'SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true)', 'SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true, ''{}'')',
                    'public.listing_work_plan_read(''10000000-0000-0000-0000-000000000001'')', 'public.treemap_family_models(NULL, NULL, true, ''10000000-0000-0000-0000-000000000001'')']) c;
SELECT public.t_assert((public.t_read(w, 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')') ~ '116') = (w = 'owner')
  AND public.t_read(w, 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')') ~ '117', 'a value drawn from a document''s reading goes with it, for ' || w) FROM unnest(ARRAY['anon', 'stranger', 'owner']) w;
-- 118 is the owner's own reading of the document, drawn from a public page; 119 the same of an ordinary photo; 120 a stranger's, under the same source.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, structured_data, source_observation_id)
SELECT ('20000000-0000-0000-0000-000000000' || x.id)::uuid, '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000004', ('90000000-0000-0000-0000-00000000000' || x.who)::uuid, jsonb_strip_nulls(jsonb_build_object('image_id', x.image)),
       '20000000-0000-0000-0000-000000000101' FROM (VALUES ('118', '1', '5a000000-0000-0000-0000-00000000000d'), ('119', '1', '5a000000-0000-0000-0000-00000000000f'), ('120', '4', NULL)) x(id, who, image);
SELECT public.t_assert(public.t_as(w, 'SELECT string_agg(right(projection_id::text, 3), '' '' ORDER BY projection_id) FROM public.retained_projection_verdicts_for(ARRAY(SELECT (''20000000-0000-0000-0000-0000000001'' || n)::uuid FROM generate_series(16, 20) n))')
  = '117 119', 'nor does a verdict state one, asked by ' || w) FROM unnest(ARRAY['anon', 'owner', 'service_role']) w;
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) BETWEEN '116' AND '120';

-- The public build log of car 1: what nobody signed, and what the car's own people filed under any source but papers; to the sender and the car's people the rest.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, structured_data) VALUES
 ('20000000-0000-0000-0000-000000000151', '10000000-0000-0000-0000-000000000001', 'work_record', '30000000-0000-0000-0000-000000000001', NULL, '{"item": "Oil change"}'),
 ('20000000-0000-0000-0000-000000000251', '10000000-0000-0000-0000-000000000001', 'work_record', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000004', '{"item": "Welded the floor", "labor_minutes": "90"}'),
 ('20000000-0000-0000-0000-000000000252', '10000000-0000-0000-0000-000000000001', 'work_record', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000001', '{"item": "New carpet"}'),
 ('20000000-0000-0000-0000-000000000253', '10000000-0000-0000-0000-000000000001', 'work_record', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000001', '{"item": "Rebuilt the carburetor"}'),
 ('20000000-0000-0000-0000-000000000254', '10000000-0000-0000-0000-000000000001', 'work_record', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000002', '{"item": "Set the timing"}'),
 ('20000000-0000-0000-0000-000000000257', '10000000-0000-0000-0000-000000000001', 'work_record', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000004', '{"item": "Polished the trim"}');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, structured_data)
SELECT ('20000000-0000-0000-0000-000000000' || x.id)::uuid, '10000000-0000-0000-0000-000000000001', 'work_record', s.id, x.who::uuid, '{"item": "New seats"}'
  FROM (VALUES ('255', '90000000-0000-0000-0000-000000000001'), ('256', NULL)) x(id, who), public.observation_sources s WHERE s.slug = 'receipt-scan';
SELECT public.t_assert(public.t_as(w, 'SELECT string_agg(right(observation_id::text, 3), '' '' ORDER BY observation_id) FROM public.vehicle_build_log_public(''10000000-0000-0000-0000-000000000001'')') = seen, 'the public build log, for ' || w)
  FROM (VALUES ('anon', '151 252 253 254'), ('stranger', '151 252 253 254'), ('sender', '151 251 252 253 254 257'), ('owner', '151 251 252 253 254 255 256 257'),
               ('contributor', '151 251 252 253 254 255 256 257'), ('service_role', '151 251 252 253 254 255 256 257')) x(w, seen);
DELETE FROM public.vehicle_observations WHERE kind = 'work_record';

-- A stranger's newer listing does not become the value everyone reads, nor stand beside it, whatever its source; nor does a reading of a document's photo. What the
-- car's owner files under a shown source does. Before, the stranger's won and carried off the advert's colour.
INSERT INTO public.vehicles (id, is_public, user_id) VALUES ('10000000-0000-0000-0000-000000000004', true, '90000000-0000-0000-0000-000000000009');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, observed_at, structured_data) VALUES
 ('20000000-0000-0000-0000-000000000161', '10000000-0000-0000-0000-000000000004', 'listing', '30000000-0000-0000-0000-000000000001', NULL, now() - interval '9 days', '{"color": "Red", "mileage": "41000"}'),
 ('20000000-0000-0000-0000-000000000261', '10000000-0000-0000-0000-000000000004', 'listing', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000004', now() - interval '1 day', '{"color": "Blue", "transmission": "Automatic"}'),
 ('20000000-0000-0000-0000-000000000262', '10000000-0000-0000-0000-000000000004', 'listing', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000009', now() - interval '2 days', '{"mileage": "41200"}'),
 ('20000000-0000-0000-0000-000000000263', '10000000-0000-0000-0000-000000000004', 'listing', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000004', now() - interval '1 day', '{"mileage": "9"}'),
 ('20000000-0000-0000-0000-000000000264', '10000000-0000-0000-0000-000000000004', 'listing', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000009', now() - interval '1 day', '{"title_status": "Salvage", "image_id": "5a000000-0000-0000-0000-00000000000d"}'),
 ('20000000-0000-0000-0000-000000000162', '10000000-0000-0000-0000-000000000004', 'listing', NULL, NULL, now() - interval '3 days', '{"fuel_type": "Gas"}');
CREATE FUNCTION public.t_fold() RETURNS text LANGUAGE sql AS $$ SELECT string_agg(concat_ws(' ', c.field_name, c.consensus_value, right(c.source_observation_id::text, 3), jsonb_array_length(c.all_values)), ', ' ORDER BY c.field_name)
  FROM public.vehicle_field_consensus c WHERE c.vehicle_id = '10000000-0000-0000-0000-000000000004' $$;
SELECT public.t_assert(public.detect_field_conflicts('10000000-0000-0000-0000-000000000004') = 0, 'no conflict comes from a row that is closed');
SELECT public.t_assert(public.t_fold() = 'color Red 161 1, fuel_type Gas 162 1, mileage 41200 262 2', 'the fold takes the rows everyone may read: ' || public.t_fold());
DO $$ BEGIN EXECUTE (SELECT def FROM public.t_before WHERE reader ~ 'detect_field_conflicts'); PERFORM public.detect_field_conflicts('10000000-0000-0000-0000-000000000004'); END $$;
SELECT public.t_assert(public.t_fold() = 'color Blue 261 2, fuel_type Gas 162 1, mileage 9 263 3, title_status Salvage 264 1, transmission Automatic 261 1', 'as it was, the stranger''s row won: ' || public.t_fold());
-- The function that lost its patch is counted; with all of them in place the count is zero.
CREATE FUNCTION public.t_done() RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  EXECUTE (SELECT 'SELECT left_n || '' of '' || of_n FROM (' || count_sql || ') q' FROM public.done_checks WHERE key = 'user-rows-patches-in-place' AND stall_days = 0) INTO v; RETURN v; END $$;
SELECT public.t_assert(public.t_done() = '1 of 12', 'the daily count finds the function that was put back: ' || public.t_done());
\ir ../migrations/20261230235800_user_rows_by_sender.sql
SELECT public.t_assert(public.detect_field_conflicts('10000000-0000-0000-0000-000000000004') = 0 AND public.t_fold() = 'color Red 161 1, fuel_type Gas 162 1, mileage 41200 262 2', 'folded again, the advert has its colour back');
SELECT public.t_assert(public.t_done() = '0 of 12', 'and the file, applied again, leaves none: ' || public.t_done());
BEGIN;
DROP FUNCTION public.vehicle_build_log_public(uuid);
DROP VIEW public.vehicle_canonical;
SELECT public.t_assert(public.t_done() = '2 of 12', 'a function or a view that is gone is counted: ' || public.t_done());
ROLLBACK;
DELETE FROM public.vehicle_field_consensus;
DELETE FROM public.vehicle_observations WHERE vehicle_id = '10000000-0000-0000-0000-000000000004';
DELETE FROM public.vehicles WHERE id = '10000000-0000-0000-0000-000000000004';

-- The two pictures of a build: picked by the car's owner alone, theirs by key, read by everyone, the last pick standing.
INSERT INTO public.vehicle_images VALUES ('50000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000004');
SELECT public.t_assert(public.t_as('owner', $q$SELECT public.set_vehicle_before_image('10000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000002') ->> 'ok'$q$) = 'true'
  AND public.t_as('owner', $q$SELECT public.set_vehicle_build_image('10000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', 'before_image') ->> 'ok'$q$) = 'true'
  AND public.t_as('owner', $q$SELECT public.set_vehicle_build_image('10000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000002', 'after_image') ->> 'ok'$q$) = 'true'
  AND public.t_as('stranger', $q$SELECT public.set_vehicle_build_image('10000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000002', 'after_image') ->> 'error'$q$) = 'not_owner', 'the owner picks, nobody else');
SELECT public.t_assert(public.t_as(w, $q$SELECT string_agg((structured_data ->> 'role') || ' ' || right(structured_data ->> 'image_id', 1), ', ' ORDER BY structured_data ->> 'role')
  FROM public.vehicle_observations WHERE kind = 'media' AND NOT is_superseded$q$) = 'after_image 2, before_image 1', w || ' sees the pair') FROM unnest(ARRAY['anon', 'stranger', 'owner']) w;
SELECT public.t_assert((SELECT count(*) = 3 AND bool_and(o.submitted_by_user_id = '90000000-0000-0000-0000-000000000001' AND s.slug = 'owner-shown') FROM public.vehicle_observations o
  JOIN public.observation_sources s ON s.id = o.source_id WHERE o.kind = 'media'), 'filed with the owner''s key, as shown on purpose');
DELETE FROM public.vehicle_observations WHERE kind = 'media';

-- The watch's lines find a closed row, a value drawn from one, a person's paper, and what stays closed under a shown source, and nothing everyone reads. The line on
-- values looks at one car a run and comes round to each: 113 is about car 1, 312 about car 2.
CREATE FUNCTION public.t_sample(p_column text, p_at text DEFAULT '1970-01-01 00:00Z') RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  EXECUTE (SELECT format('SELECT string_agg(right(x.%I::text, 3), '' '' ORDER BY x.%I) FROM public.vehicle_observations x WHERE x.%I IS NOT NULL AND (%s)', p.row_key, p.row_key, p.subject_column,
                         replace(p.sample_filter, 'now()', quote_literal(p_at) || '::timestamptz'))
             FROM public.private_row_probes p WHERE p.relation = 'vehicle_observations' AND p.subject_kind = 'user' AND p.subject_column = p_column) INTO v; RETURN v; END $$;
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_observation_id) VALUES
 ('20000000-0000-0000-0000-000000000312', '10000000-0000-0000-0000-000000000002', 'specification', '30000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000301');
SELECT public.t_assert(public.t_sample('submitted_by_user_id') = '201 203 204 241 301' AND public.t_sample('source_id') IS NULL, 'the watch samples the rows that are closed: ' || public.t_sample('submitted_by_user_id'));
SELECT public.t_assert(public.t_sample('source_observation_id', at) = drawn, 'the values drawn from them, a car at a time: ' || at)
  FROM (VALUES ('1970-01-01 00:00Z', '113'), ('1970-01-01 03:59Z', '113'), ('1970-01-01 04:00Z', '312'), ('1970-01-01 08:00Z', '113'), ('2026-12-31 00:15Z', '113'), ('2026-12-31 04:15Z', '312')) x(at, drawn);
SELECT public.t_assert(public.t_sample('kind') = '205 211 215 216 220', 'and under a shown source a stranger''s rows and a document''s: ' || public.t_sample('kind'));
SELECT public.t_assert((SELECT count(*) = 5 AND bool_and(row_key = 'id' AND sample_size = 10 AND owner_lane = 'user-rows' AND position(';' IN sample_filter) = 0) FROM public.private_row_probes), 'five lines, ten rows each');
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) = '312' OR right(id::text, 3) BETWEEN '211' AND '220';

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
  FROM (VALUES ('anon', '101 102 111 112 113 141 202'), ('stranger', '101 102 111 112 113 141 202'), ('sender', '101 102 111 112 113 141 201 202 203 204 205 241'),
               ('contributor', '101 102 111 112 113 141 201 202 203 204 205 241')) x(w, seen),
       unnest(ARRAY['SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true)',
                    'SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true, ''{}'')',
                    'public.listing_work_plan_read(''10000000-0000-0000-0000-000000000001'')']) c;
-- It states what a visitor reads, whoever asks: a value from a public page or from a shown source, not one from a person's row, and none that is itself one.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, source_observation_id) VALUES
 ('20000000-0000-0000-0000-000000000114', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000101'),
 ('20000000-0000-0000-0000-000000000115', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000101');
SELECT public.t_assert(public.t_as(w, 'SELECT string_agg(right(projection_id::text, 3), '' '' ORDER BY projection_id) FROM public.retained_projection_verdicts_for(ARRAY(SELECT (''20000000-0000-0000-0000-0000000001'' || n)::uuid FROM generate_series(11, 15) n))')
  = '111 112 115', 'retained_projection_verdicts_for, asked by ' || w) FROM unnest(ARRAY['anon', 'owner', 'service_role']) w;
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) IN ('114', '115');

-- Papers. A row under a source that holds a person's papers is a person's whether or not it names them: the car's people read it, and nobody else, from the table
-- and through every reader. One that names its sender is read by them too. A paper without a car or a key is read by the person it is about, or by those who run
-- the company it is about; a paper about a person that somebody else filed under their own key is that sender's, and one about a car (425) is the car's people's,
-- whomever it names. 124 is a value drawn from a paper without a key: the table and the readers of values show it as before, provenance and verdicts do not.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, structured_data, subject_type, subject_id)
SELECT ('20000000-0000-0000-0000-000000000' || x.id)::uuid, CASE WHEN x.car THEN '10000000-0000-0000-0000-000000000001'::uuid END, x.kind::public.observation_kind, s.id,
       CASE WHEN x.keyed THEN '90000000-0000-0000-0000-000000000004'::uuid END, x.data::jsonb, x.about, x.about_id::uuid
  FROM (VALUES ('121', true, 'specification', 'receipt-scan', false, '{"color": "Green"}', 'vehicle', NULL), ('122', true, 'listing', 'numbers-spreadsheet', false, '{"color": "Green"}', 'vehicle', NULL),
               ('123', true, 'work_record', 'email_receipt', false, '{"item": "New floor"}', 'vehicle', NULL), ('221', true, 'specification', 'deal-jacket-ocr', true, '{"color": "Green"}', 'vehicle', NULL),
               ('421', false, 'condition', 'bank_statement', false, '{}', 'user', '90000000-0000-0000-0000-000000000003'), ('422', false, 'condition', 'receipt-scan', false, '{}', 'organization', '60000000-0000-0000-0000-000000000001'),
               ('423', false, 'condition', 'bank_statement', true, '{}', 'user', '90000000-0000-0000-0000-000000000003'), ('425', true, 'condition', 'bank_statement', false, '{}', 'user', '90000000-0000-0000-0000-000000000003')) x(id, car, kind, slug, keyed, data, about, about_id)
  JOIN public.observation_sources s ON s.slug = x.slug;
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, structured_data, source_observation_id) VALUES
 ('20000000-0000-0000-0000-000000000124', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000001', '{"color": "Green", "source_observation_id": "20000000-0000-0000-0000-000000000121"}', '20000000-0000-0000-0000-000000000121');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_observation_id)
SELECT '20000000-0000-0000-0000-000000000125', '10000000-0000-0000-0000-000000000001', 'specification', s.id, '20000000-0000-0000-0000-000000000101' FROM public.observation_sources s WHERE s.slug = 'receipt-scan';
CREATE FUNCTION public.t_papers(p_seen text) RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(i, ' ' ORDER BY i), '-') FROM regexp_split_to_table(p_seen, '[ /]+') i WHERE i IN ('121', '122', '123', '124', '125', '221', '421', '422', '423', '425') $$;
SELECT public.t_assert(public.t_papers(public.t_seen(w)) = x.seen, 'papers in the table, for ' || w || ': ' || public.t_papers(public.t_seen(w)))
  FROM (VALUES ('anon', '124'), ('stranger', '124 421'), ('sender', '124 221 423'), ('owner', '121 122 123 124 125 221 425'), ('contributor', '121 122 124 125 221 422 425'),
               ('service_role', '121 122 123 124 125 221 421 422 423 425')) x(w, seen);
SELECT public.t_assert(public.t_papers(public.t_read(w, c)) = CASE WHEN w IN ('anon', 'stranger') THEN '124' WHEN w = 'sender' THEN '124 221' ELSE x.seen END, 'papers through ' || c || ', for ' || w || ': ' || public.t_papers(public.t_read(w, c)))
  FROM (VALUES ('public.get_vehicle_specs(''10000000-0000-0000-0000-000000000001''::uuid)', '121 122 124 125 221'),
               ('public.treemap_family_models(NULL, NULL, true, ''10000000-0000-0000-0000-000000000001'')', '121 122 124 125 221'),
               ('SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true)', '121 122 124 125 221 425'),
               ('SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true, ''{}'')', '121 122 124 125 221 425'),
               ('public.listing_work_plan_read(''10000000-0000-0000-0000-000000000001'')', '121 122 124 125 221 425')) x(c, seen),
       unnest(ARRAY['anon', 'stranger', 'sender', 'owner', 'contributor', 'service_role']) w;
SELECT public.t_assert(public.t_read(w, 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')') = x.seen, 'get_field_provenance leaves out papers and what was drawn from one, for ' || w)
  FROM (VALUES ('anon', '101 102 111 112 141 202'), ('stranger', '101 102 111 112 141 202'), ('sender', '101 102 111 112 113 141 201 202 203 204 205 221 241'),
               ('owner', '101 102 111 112 113 121 122 124 141 201 202 203 204 221 241')) x(w, seen);
SELECT public.t_assert(public.t_as(w, 'SELECT string_agg(right(projection_id::text, 3), '' '' ORDER BY projection_id) FROM public.retained_projection_verdicts_for(ARRAY(SELECT (''20000000-0000-0000-0000-0000000001'' || n)::uuid FROM generate_series(11, 25) n))')
  = '111 112', 'no verdict states a paper, nor a value drawn from one, asked by ' || w) FROM unnest(ARRAY['anon', 'owner']) w;
SELECT public.t_assert(public.t_as(w, 'SELECT coalesce(string_agg(right(observation_id::text, 3), '' ''), ''-'') FROM public.vehicle_build_log_public(''10000000-0000-0000-0000-000000000001'')') = x.seen, 'papers in the public build log, for ' || w)
  FROM (VALUES ('anon', '-'), ('stranger', '-'), ('sender', '-'), ('owner', '123'), ('contributor', '123')) x(w, seen);
SELECT public.t_assert(public.detect_field_conflicts('10000000-0000-0000-0000-000000000001') = 0, 'a paper makes no conflict');
SELECT public.t_assert((SELECT consensus_value = 'Red' AND supporting_count = 1 AND jsonb_array_length(all_values) = 1 FROM public.vehicle_field_consensus WHERE field_name = 'color'),
  'a paper is not among the values everyone reads');
SELECT public.t_assert(public.t_sample('source_id') = '121 122 125 425', 'the watch samples papers about a public car: ' || public.t_sample('source_id'));
-- A label that was emptied opens the papers under it, and the watch still samples them; one that says shown was somebody's choice.
UPDATE public.observation_sources SET user_row_visibility = NULL WHERE slug = 'receipt-scan';
SELECT public.t_assert(public.t_papers(public.t_seen('anon')) = '121 124 125' AND public.t_sample('source_id') = '121 122 125 425', 'an emptied label does not empty the sample');
UPDATE public.observation_sources SET user_row_visibility = 'shown' WHERE slug = 'receipt-scan';
SELECT public.t_assert(public.t_sample('source_id') = '122 425', 'a source somebody chose to show is no paper');
UPDATE public.observation_sources SET user_row_visibility = 'hidden' WHERE slug = 'receipt-scan';
-- If the list or the test goes wrong, a visitor reads papers and the watch still samples them.
BEGIN;
CREATE OR REPLACE FUNCTION viewer_text.closed_sources() RETURNS uuid[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$ SELECT '{}'::uuid[] $$;
SELECT public.t_assert(public.t_papers(public.t_seen('anon')) = '121 122 124 125 425' AND public.t_sample('source_id') = '121 122 125 425', 'the watch does not depend on the list it checks');
ROLLBACK;
BEGIN;
CREATE OR REPLACE FUNCTION viewer_text.user_row_open(p_submitted_by uuid, p_source_id uuid, p_vehicle_id uuid, p_image_id text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$ SELECT true $$;
SELECT public.t_assert(public.t_papers(public.t_seen('anon')) = '121 122 124 125 221 425' AND public.t_sample('source_id') = '121 122 125 425' AND public.t_sample('submitted_by_user_id') ~ '201' AND public.t_sample('kind') = '205', 'nor on the test');
ROLLBACK;
SELECT public.t_assert(public.t_as('anon', format('SELECT viewer_text.user_row_open(NULL, %L, %L, NULL)', s.id, '10000000-0000-0000-0000-000000000001')) = CASE s.slug WHEN 'receipt-scan' THEN 'false' ELSE 'true' END
  AND public.t_as('owner', format('SELECT viewer_text.user_row_open(NULL, %L, %L, NULL)', s.id, '10000000-0000-0000-0000-000000000001')) = 'true', 'asked by itself, the test closes a paper without a key: ' || s.slug)
  FROM public.observation_sources s WHERE s.slug IN ('receipt-scan', 'hagerty', 'nuke-vision');
SELECT public.t_assert((SELECT cardinality(viewer_text.closed_sources()) = 12 AND bool_and(s.user_row_visibility = 'hidden') FROM public.observation_sources s WHERE s.id = ANY (viewer_text.closed_sources())), 'the list holds the hidden sources and no other');
-- A row that names neither a person nor a source is nobody's: everyone reads it, as before.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, structured_data) VALUES ('20000000-0000-0000-0000-000000000126', '10000000-0000-0000-0000-000000000001', 'specification', '{"color": "Red"}');
SELECT public.t_assert(public.t_as(w, 'SELECT count(*)::text FROM public.vehicle_observations WHERE right(id::text, 3) = ''126''') = '1' AND public.t_read(w, 'public.get_vehicle_specs(''10000000-0000-0000-0000-000000000001''::uuid)') ~ '126'
  AND public.t_read(w, 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')') ~ '126', w || ' reads a row without a source') FROM unnest(ARRAY['anon', 'stranger', 'owner']) w;
-- One an agent wrote that names neither a source nor a page is read by the car's people: from the table (127), through every reader, as a line of the build log (129),
-- as the row a value was drawn from (131) and as the value itself (132), and it wins no fold (133). With a page (128), or without a writer (126, 130), it is as before.
-- What is no page is none: a pointer at another row (135, 137, and 138 drawn from it), a file in our own storage (136).
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, extracted_by, structured_data, source_observation_id, observed_at)
SELECT ('20000000-0000-0000-0000-000000000' || x.id)::uuid, '10000000-0000-0000-0000-000000000001', x.kind::public.observation_kind, x.source::uuid, x.page, x.writer, x.data::jsonb,
       ('20000000-0000-0000-0000-000000000' || x.src)::uuid, now()
  FROM (VALUES ('127', 'specification', NULL, NULL, 'agent-test', '{"color": "Green"}', NULL), ('128', 'specification', NULL, 'https://cars.test/ad', 'agent-test', '{"color": "Red"}', NULL),
               ('129', 'work_record', NULL, NULL, 'agent-test', '{"item": "Settled with the owner"}', NULL), ('130', 'work_record', NULL, NULL, NULL, '{"item": "Oil change"}', NULL),
               ('131', 'specification', '30000000-0000-0000-0000-000000000001', NULL, 'agent-test', '{"color": "Green", "source_observation_id": "20000000-0000-0000-0000-000000000127"}', '127'),
               ('132', 'specification', NULL, NULL, 'agent-test', '{"color": "Red", "source_observation_id": "20000000-0000-0000-0000-000000000101"}', '101'),
               ('133', 'listing', NULL, NULL, 'agent-test', '{"color": "Green"}', NULL), ('134', 'specification', NULL, 'https://cars.test/ad', 'agent-test', '{"color": "Red"}', '101'),
               ('135', 'specification', NULL, 'obs://agent/7', 'agent-test', '{"color": "Red", "source_observation_id": "20000000-0000-0000-0000-000000000101"}', '101'),
               ('136', 'listing', NULL, 'https://project.supabase.co/storage/v1/object/public/notes/a.txt', 'agent-test', '{"color": "Green"}', NULL),
               ('137', 'work_record', NULL, 'obs://agent/7', 'agent-test', '{"item": "Settled again"}', NULL),
               ('138', 'specification', '30000000-0000-0000-0000-000000000001', NULL, 'agent-test', '{"color": "Green", "source_observation_id": "20000000-0000-0000-0000-000000000135"}', '135')) x(id, kind, source, page, writer, data, src);
CREATE FUNCTION public.t_origin(p_seen text) RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(i, ' ' ORDER BY i), '-') FROM regexp_split_to_table(p_seen, '[ /]+') i WHERE i BETWEEN '126' AND '138' $$;
SELECT public.t_assert(public.t_origin(public.t_seen(w)) = x.seen, 'rows without an origin in the table, for ' || w || ': ' || public.t_origin(public.t_seen(w)))
  FROM (VALUES ('anon', '126 128 131 134 138'), ('stranger', '126 128 131 134 138'), ('sender', '126 128 131 134 138'), ('owner', '126 127 128 129 130 131 132 133 134 135 136 137 138'),
               ('service_role', '126 127 128 129 130 131 132 133 134 135 136 137 138')) x(w, seen);
SELECT public.t_assert(public.t_origin(public.t_read(w, c)) = CASE WHEN w IN ('anon', 'stranger') THEN '126 128 131 134 138' ELSE '126 127 128 131 132 133 134 135 136 138' END, 'the same through ' || c || ', for ' || w || ': ' || public.t_origin(public.t_read(w, c)))
  FROM unnest(ARRAY['public.get_vehicle_specs(''10000000-0000-0000-0000-000000000001''::uuid)', 'public.treemap_family_models(NULL, NULL, true, ''10000000-0000-0000-0000-000000000001'')',
                    'SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true)', 'SELECT public.get_vehicle_specs(ARRAY[''10000000-0000-0000-0000-000000000001'']::uuid[], true, ''{}'')',
                    'public.listing_work_plan_read(''10000000-0000-0000-0000-000000000001'')']) c, unnest(ARRAY['anon', 'stranger', 'owner', 'contributor']) w;
SELECT public.t_assert(public.t_origin(public.t_read(w, 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')')) = x.seen, 'provenance leaves out such a row and what was drawn from it, for ' || w)
  FROM (VALUES ('anon', '126 128 134'), ('owner', '126 127 128 131 132 133 134 135 136 138')) x(w, seen);
SELECT public.t_assert(public.t_as(w, 'SELECT string_agg(right(projection_id::text, 3), '' '' ORDER BY projection_id) FROM public.retained_projection_verdicts_for(ARRAY(SELECT (''20000000-0000-0000-0000-0000000001'' || n)::uuid FROM generate_series(31, 38) n))')
  = '134', 'no verdict states one, or a value drawn from one, asked by ' || w) FROM unnest(ARRAY['anon', 'owner']) w;
SELECT public.t_assert(public.t_origin(public.t_as(w, 'SELECT string_agg(right(observation_id::text, 3), '' '') FROM public.vehicle_build_log_public(''10000000-0000-0000-0000-000000000001'')')) = x.seen, 'in the public build log, for ' || w)
  FROM (VALUES ('anon', '130'), ('stranger', '130'), ('owner', '129 130 137')) x(w, seen);
SELECT public.t_assert(public.detect_field_conflicts('10000000-0000-0000-0000-000000000001') = 0, 'a listing without an origin makes no conflict');
SELECT public.t_assert((SELECT consensus_value = 'Red' AND jsonb_array_length(all_values) = 1 AND right(source_observation_id::text, 3) = '141' FROM public.vehicle_field_consensus WHERE field_name = 'color'),
  'nor is it, though the newest, the value everyone reads');
SELECT public.t_assert(public.t_sample('extracted_by') = '127 132 133 135', 'the watch samples such rows, but those whose address is a file of ours: ' || coalesce(public.t_sample('extracted_by'), '-'));
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) IN ('131', '132', '134', '138'); DELETE FROM public.vehicle_observations WHERE right(id::text, 3) BETWEEN '127' AND '137';
-- The pick of one value per property, inside a reader that runs as its owner and read directly. The surest row wins for those who may read it; everyone else gets the
-- next one they may read: a page's (601, 603, 605) beside a person's (602), a paper's (604) and one without an origin (606). A paper alone (607) leaves nothing; what
-- the car's people file under a shown source (609) wins for all.
INSERT INTO public.observation_properties (id, property_key) SELECT ('40000000-0000-0000-0000-00000000000' || n)::uuid, 'property_' || n FROM generate_series(1, 5) n;
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, source_url, extracted_by, property_id, confidence_score)
SELECT ('20000000-0000-0000-0000-000000000' || x.id)::uuid, '10000000-0000-0000-0000-000000000001', 'specification', (SELECT s.id FROM public.observation_sources s WHERE s.slug = x.source),
       ('90000000-0000-0000-0000-00000000000' || x.sender)::uuid, x.page, x.writer, ('40000000-0000-0000-0000-00000000000' || x.property)::uuid, x.sure
  FROM (VALUES ('601', 'hagerty', NULL, NULL, NULL, 1, 0.5), ('602', 'user-input', '4', NULL, NULL, 1, 0.9), ('603', 'hagerty', NULL, NULL, NULL, 2, 0.5), ('604', 'receipt-scan', NULL, NULL, NULL, 2, 0.9),
               ('605', 'hagerty', NULL, NULL, NULL, 3, 0.5), ('606', NULL, NULL, 'obs://agent/7', 'agent-test', 3, 0.9), ('607', 'receipt-scan', NULL, NULL, NULL, 4, 0.9),
               ('608', 'hagerty', NULL, NULL, NULL, 5, 0.5), ('609', 'nuke-vision', '1', NULL, NULL, 5, 0.9)) x(id, source, sender, page, writer, property, sure);
SELECT public.t_assert(public.t_as(w, c) = x.picked, 'the pick for ' || w || ' (' || c || '): ' || public.t_as(w, c))
  FROM (VALUES ('anon', '601 603 605 609'), ('stranger', '601 603 605 609'), ('sender', '602 603 605 609'), ('owner', '602 604 606 607 609'), ('contributor', '602 604 606 607 609'),
               ('service_role', '602 604 606 607 609')) x(w, picked),
       unnest(ARRAY['SELECT public.t_pick()', 'SELECT string_agg(right(observation_id::text, 3), '' '' ORDER BY property_id) FROM public.vehicle_canonical']) c;
DO $$ BEGIN EXECUTE (SELECT 'CREATE OR REPLACE VIEW public.vehicle_canonical WITH (security_barrier = false) AS ' || def FROM public.t_view); END $$;
SELECT public.t_assert(public.t_as('anon', 'SELECT public.t_pick()') = '602 604 606 607 609' AND public.t_done() = '1 of 12', 'as it was, the closed rows won for a visitor too, and the daily count finds the view');
\ir ../migrations/20261230235800_user_rows_by_sender.sql
SET statement_timeout = '30s';
SELECT public.t_assert(public.t_as('anon', 'SELECT public.t_pick()') = '601 603 605 609' AND public.t_done() = '0 of 12', 'and the file, applied again, puts the test back');
DELETE FROM public.vehicle_observations WHERE property_id IS NOT NULL;
-- Under the source everyone reads, labelled hidden, a row about a person is that person's.
INSERT INTO public.vehicle_observations (id, kind, source_id, subject_type, subject_id) VALUES ('20000000-0000-0000-0000-000000000424', 'condition', 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4', 'user', '90000000-0000-0000-0000-000000000003');
UPDATE public.observation_sources SET user_row_visibility = 'hidden' WHERE slug = 'broadcast';
SELECT public.t_assert(public.t_as(w, 'SELECT count(*)::text FROM public.vehicle_observations WHERE right(id::text, 3) = ''424''') = n, 'a hidden row about a person, for ' || w) FROM (VALUES ('anon', '0'), ('owner', '0'), ('stranger', '1')) x(w, n);
UPDATE public.observation_sources SET user_row_visibility = NULL WHERE slug = 'broadcast';
-- Lines a batch read off receipts, under the source that files what photos show: closed by their rule row, the source's other rows are not.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, structured_data)
SELECT ('20000000-0000-0000-0000-000000000' || x.id)::uuid, '10000000-0000-0000-0000-000000000001', 'specification', s.id, x.data::jsonb
  FROM (VALUES ('127', '{"color": "Red", "extraction_method": "batch_line_item_extraction_2026-05-23"}'), ('128', '{"color": "Red", "image_id": "50000000-0000-0000-0000-000000000001"}')) x(id, data),
       public.observation_sources s WHERE s.slug = 'receipt_ocr';
SELECT public.t_assert(public.t_as(w, 'SELECT string_agg(right(id::text, 3), '' '' ORDER BY id) FROM public.vehicle_observations WHERE right(id::text, 3) IN (''127'', ''128'')') = x.seen, 'a receipt''s lines among what photos show, for ' || w)
  FROM (VALUES ('anon', '128'), ('stranger', '128'), ('owner', '127 128'), ('contributor', '127 128')) x(w, seen);
-- A label is what makes them papers: labelled shown, everyone reads them.
UPDATE public.observation_sources SET user_row_visibility = 'shown' WHERE slug = 'receipt-scan';
SELECT public.t_assert(public.t_papers(public.t_seen('anon')) = '121 124 125' AND public.t_papers(public.t_read('anon', 'public.get_vehicle_specs(''10000000-0000-0000-0000-000000000001''::uuid)')) = '121 124 125', 'one UPDATE shows a source of papers');
UPDATE public.observation_sources SET user_row_visibility = 'hidden' WHERE slug = 'receipt-scan';
DELETE FROM public.vehicle_field_consensus;
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) IN ('124', '125');
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) IN ('121', '122', '123', '126', '127', '128', '221', '421', '422', '423', '424', '425');

-- The label is one UPDATE, both ways; no other word is a label; a visitor neither reads nor sets it. Shown opens what the car's owner filed under the source (206),
-- not what somebody else did (201, and 301 on another car).
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, structured_data) VALUES
 ('20000000-0000-0000-0000-000000000206', '10000000-0000-0000-0000-000000000001', 'specification', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000001', '{"color": "Blue"}');
SELECT public.t_assert(public.t_seen('anon') = '101 102 111 112 113 141 202', 'without a label the owner''s row is closed too');
UPDATE public.observation_sources SET user_row_visibility = 'shown' WHERE slug = 'user-input';
SELECT public.t_assert(public.t_seen('anon') = '101 102 111 112 113 141 202 206' AND public.t_read('anon', 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')') = '101 102 111 112 141 202 206',
  'a source labelled shown opens what the car''s people filed under it, and nothing else');
UPDATE public.observation_sources SET user_row_visibility = 'hidden' WHERE slug IN ('user-input', 'nuke-vision');
SELECT public.t_assert(public.t_seen('anon') = '101 111 112 113 141' AND public.t_read('anon', 'public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', ''color'')') = '101 111 141',
  'hidden closes them, with a key or without, with what was drawn from them');
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) = '206';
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

-- A row without a key is settled by its own two columns, also when it names no source: the test runs for the keyed rows alone, and the car's index still leads.
SET track_functions = 'all';
INSERT INTO public.vehicle_observations (vehicle_id, kind, source_id, structured_data)
  SELECT CASE WHEN n % 100 = 0 THEN '10000000-0000-0000-0000-000000000002' ELSE '10000000-0000-0000-0000-000000000001' END::uuid, 'sale_result',
         CASE WHEN n % 10 > 0 THEN '30000000-0000-0000-0000-000000000001'::uuid END, '{}' FROM generate_series(1, 5000) n;
ANALYZE public.vehicle_observations;
CREATE FUNCTION public.t_plan(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v json; BEGIN EXECUTE 'EXPLAIN (FORMAT JSON) ' || p_sql INTO v; RETURN v::text; END $$;
GRANT EXECUTE ON FUNCTION public.t_plan(text) TO anon;
SELECT public.t_assert(public.t_as('anon', $q$SELECT public.t_plan('SELECT id FROM public.vehicle_observations WHERE vehicle_id = ''10000000-0000-0000-0000-000000000002''')$q$) ~ 'idx_observations_vehicle', 'one car''s rows are read by the car''s index');
BEGIN;
SELECT public.t_assert(public.t_as('anon', 'SELECT count(*)::text FROM public.vehicle_observations') = '5007', 'a visitor counts every row without a key');
SELECT public.t_assert((SELECT calls FROM pg_stat_xact_user_functions WHERE funcname = 'user_row_open') = (SELECT count(*) FROM public.vehicle_observations WHERE submitted_by_user_id IS NOT NULL AND extraction_method IS NULL),
  'the test is called for the rows with a key alone');
SELECT public.t_assert((SELECT calls FROM pg_stat_xact_user_functions WHERE funcname = 'closed_sources') = 1, 'the closed sources are listed once a query');
COMMIT;
RESET track_functions;
DELETE FROM public.vehicle_observations WHERE kind = 'sale_result';

-- The test answers yes or no, in the schema the API does not expose; the register names the policies that are live.
SELECT public.t_assert((SELECT count(*) = 1 AND bool_and(p.prorettype = 'boolean'::regtype AND NOT p.proretset AND p.prosecdef AND p.pronamespace = 'viewer_text'::regnamespace AND p.proconfig @> ARRAY['search_path=""'])
  FROM pg_proc p WHERE p.proname = 'user_row_open') AND NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) a WHERE p.proname IN ('user_row_open', 'user_row_shown', 'closed_sources') AND a.grantee = 0)
  AND (SELECT count(*) = 2 AND bool_and(p.prosecdef AND p.pronamespace = 'viewer_text'::regnamespace AND p.proconfig @> ARRAY['search_path=""']) FROM pg_proc p WHERE p.proname IN ('closed_sources', 'user_row_shown')), 'the one test, its middle part and the list');
SELECT public.t_assert(public.t_as(w, 'SELECT viewer_text.user_row_shown(NULL, NULL, NULL, NULL)::text') = CASE w WHEN 'service_role' THEN 'false' ELSE 'refused' END, 'whether everyone reads a row is asked by jobs, not by ' || w) FROM unnest(ARRAY['anon', 'owner', 'service_role']) w;
SELECT public.t_assert((SELECT count(*) = 2 AND bool_and(c.recorded_hash = h.policy_hash AND c.note ~ 'as recorded before . 20261230235800 adds vo_user_row_private_read and vo_own_row_read$')
  FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h), 'the register records the policies that are live, once');
SELECT public.t_assert((SELECT bool_and(p.proacl::text IS NOT DISTINCT FROM b.acl) FROM public.t_before b JOIN pg_proc p ON p.oid = b.reader::regprocedure), 'no reader changed who may call it');

-- The undo file, twice: everything reads as before, the text is what it was, nothing of it is left.
SELECT public.t_no_origin();
INSERT INTO public.done_check_runs VALUES ('user-rows-patches-in-place', current_date, 0, 12);
CREATE EVENT TRIGGER t_every_step ON ddl_command_end EXECUTE FUNCTION public.t_step();
\ir ../rollbacks/20261230235800_user_rows_by_sender_down.sql
DROP EVENT TRIGGER t_every_step;
SELECT public.t_assert((SELECT count(*) FILTER (WHERE tag = 'DROP FUNCTION') > 0 AND count(*) FILTER (WHERE tag = 'CREATE FUNCTION') > 0 FROM public.t_steps), 'the steps of the undo were looked at: ' || (SELECT string_agg(tag, ', ' ORDER BY n) FROM public.t_steps));
DELETE FROM public.vehicle_field_consensus;
\ir ../rollbacks/20261230235800_user_rows_by_sender_down.sql
SET statement_timeout = '30s';
SELECT public.t_assert(public.t_seen(who) = seen, 'undone, ' || who || ' reads as before') FROM public.t_was;
SELECT public.t_assert((SELECT bool_and(pg_get_functiondef(reader::regprocedure) = def) FROM public.t_before), 'the text is what it was');
SELECT public.t_assert((SELECT def = pg_get_viewdef('public.vehicle_canonical'::regclass) AND shape = public.t_shape() FROM public.t_view) AND NOT has_function_privilege('anon', 'public.is_public_page(text)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.is_public_page(text)', 'EXECUTE') AND has_function_privilege('service_role', 'public.is_public_page(text)', 'EXECUTE'), 'so is the view, and the page test is closed again');
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname IN ('user_row_open', 'user_row_shown', 'closed_sources')) AND NOT EXISTS (SELECT 1 FROM public.done_checks) AND NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname ~ 'user_row|own_row')
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE column_name = 'user_row_visibility') AND NOT EXISTS (SELECT 1 FROM public.private_row_probes)
  AND NOT EXISTS (SELECT 1 FROM public.vehicle_observation_private_shapes WHERE shape_key ~ '^receipt_lines_') AND (SELECT count(*) FROM public.observation_sources WHERE slug = 'owner-shown') = 1, 'nothing of it is left but the source its rows may name');
SELECT public.t_assert((SELECT bool_and(c.recorded_hash = h.policy_hash) FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h), 'the register names what is live');

-- What the file does not know, it refuses, before its first change (each statement of it commits by itself; a sequence keeps its count when a try is rolled back):
-- a reader that holds the line once too few, a view that changed, a source that is gone, a policy nobody recorded, a third reader on the register.
CREATE SEQUENCE public.t_ddl;
CREATE FUNCTION public.t_count_ddl() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM nextval('public.t_ddl'); END $$;
CREATE FUNCTION public.t_nothing(p_what text) RETURNS void LANGUAGE sql AS $$ SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname IN ('vo_user_row_private_read', 'vo_own_row_read'))
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname IN ('user_row_open', 'user_row_shown', 'closed_sources')) AND NOT EXISTS (SELECT 1 FROM public.done_checks) AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE prosrc ~ 'user_rows_v1' AND proname !~ '^t_')
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE column_name = 'user_row_visibility') AND position('user_row_open' IN pg_get_viewdef('public.vehicle_canonical'::regclass)) = 0
  AND NOT has_function_privilege('anon', 'public.is_public_page(text)', 'EXECUTE') AND NOT (SELECT is_called FROM public.t_ddl), p_what) $$;
CREATE EVENT TRIGGER t_any_ddl ON ddl_command_start EXECUTE FUNCTION public.t_count_ddl();
\set VERBOSITY terse
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.treemap_family_models(text,text,boolean,uuid,integer)'::regprocedure), 'AND o.subject_id IS NULL AND public.observation_is_public(o.kind,o.structured_data)', 'AND o.subject_id IS NULL'); PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230235800_user_rows_by_sender.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a reader that changed');
BEGIN;
DO $$ BEGIN EXECUTE (SELECT 'CREATE OR REPLACE VIEW public.vehicle_canonical AS ' || replace(def, 'vehicle_observation_readable(o.id)', 'true') FROM public.t_view); PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230235800_user_rows_by_sender.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a view that changed');
BEGIN;
UPDATE public.observation_sources SET slug = 'renamed' WHERE slug = 'k5_splice_design';
\set ON_ERROR_STOP off
\ir ../migrations/20261230235800_user_rows_by_sender.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a source that is gone');
BEGIN;
CREATE POLICY someone_elses ON public.vehicle_observations AS RESTRICTIVE FOR SELECT USING (true);
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230235800_user_rows_by_sender.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a policy nobody recorded');
BEGIN;
UPDATE public.private_row_policy_copies SET reader = 'somebody_else(uuid)' WHERE reader = 'get_field_provenance(uuid,text)';
\set ON_ERROR_STOP off
\ir ../migrations/20261230235800_user_rows_by_sender.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a third reader');
\set VERBOSITY default
DROP EVENT TRIGGER t_any_ddl;

\ir ../migrations/20261230235800_user_rows_by_sender.sql
SELECT public.t_assert(public.t_seen('anon') = '101 102 111 112 113 141 202', 'and it applies again');
-- What was built on the file since would break without a word: the undo names it and changes nothing.
CREATE FUNCTION public.built_on_it() RETURNS boolean LANGUAGE sql AS $$ SELECT viewer_text.user_row_shown(NULL, NULL, NULL, NULL) $$;
\set VERBOSITY terse
BEGIN;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261230235800_user_rows_by_sender_down.sql
COMMIT;
\set ON_ERROR_STOP on
\set VERBOSITY default
SELECT public.t_assert(public.t_seen('anon') = '101 102 111 112 113 141 202' AND public.t_done() = '0 of 12', 'the undo refuses while a function outside the file asks its test');
SELECT 'PASS user_rows_by_sender' AS result;
