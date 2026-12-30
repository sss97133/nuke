-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_user_rows -f this-file.sql
-- Proves 20261230235800: a row that carries a person's key is read by that person, by the car's people or the company's, and by the service role, and by everyone
-- only when its source is labelled as shown, directly and through every reader that runs as its owner; a row without a key reads as before; a person's row never
-- takes a car's public value away; the two pictures an owner picks are read by everyone; a label is one UPDATE; a photo note lands with its writer's key; the
-- watch has a line for such rows and one for what is drawn from them; the file runs twice; the undo file puts the text back.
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

CREATE TYPE public.observation_kind AS ENUM ('listing', 'sale_result', 'comment', 'bid', 'specification', 'condition', 'media', 'splice', 'work_record');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid, created_by_user_id uuid);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid);
CREATE TABLE public.vehicle_ownerships (vehicle_id uuid, owner_profile_id uuid, is_current boolean);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL, display_name text, category text,
  base_trust_score numeric(3,2), supported_observations public.observation_kind[], notes text);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid);
CREATE TABLE public.vehicle_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), kind public.observation_kind NOT NULL,
  source_id uuid REFERENCES public.observation_sources (id), submitted_by_user_id uuid, structured_data jsonb NOT NULL DEFAULT '{}', extraction_method text,
  source_observation_id uuid REFERENCES public.vehicle_observations (id), subject_type text NOT NULL DEFAULT 'vehicle', subject_id uuid,
  observed_at timestamptz DEFAULT now(), content_text text, content_hash text UNIQUE, confidence text, confidence_score numeric, observer_raw jsonb,
  ingested_at timestamptz DEFAULT now(), source_url text, is_superseded boolean DEFAULT false, superseded_at timestamptz);
CREATE TABLE public.vehicle_field_consensus (
  vehicle_id uuid NOT NULL, field_name text NOT NULL, consensus_value text, consensus_confidence numeric(4,3), resolution_method text NOT NULL DEFAULT 'unresolved',
  supporting_count integer, conflicting_count integer, supporting_observation_ids uuid[] DEFAULT '{}', conflicting_observation_ids uuid[] DEFAULT '{}',
  all_values jsonb DEFAULT '[]', updated_at timestamptz DEFAULT now(), source_observation_id uuid, as_of_at timestamptz, PRIMARY KEY (vehicle_id, field_name));
CREATE TABLE public.business_ownership (business_id uuid, owner_id uuid, status text);
CREATE TABLE public.organization_contributors (organization_id uuid, user_id uuid, status text, role text);
CREATE TABLE public.organization_ownership_verifications (organization_id uuid, user_id uuid, status text);
CREATE TABLE public.private_row_probes (
  rank integer, relation text NOT NULL, row_key text, subject_kind text NOT NULL, subject_column text NOT NULL, reader text NOT NULL DEFAULT '', owner_lane text,
  note text CHECK (length(btrim(note)) >= 12), sample_filter text, sample_size integer, PRIMARY KEY (relation, subject_kind, subject_column, reader));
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
CREATE TABLE public.t_once AS SELECT p.oid::regprocedure::text AS f, pg_get_functiondef(p.oid) AS def FROM pg_proc p
 WHERE p.pronamespace IN ('public'::regnamespace, 'viewer_text'::regnamespace) AND p.prokind = 'f' AND p.proname !~ '^t_';
\ir ../migrations/20261230235800_user_rows_by_sender.sql
SET statement_timeout = '30s';
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_once b WHERE pg_get_functiondef(b.f::regprocedure) <> b.def), 'applied again, the file changes no function');

SELECT public.t_assert((SELECT h FROM public.t_rows) = (SELECT md5(string_agg(o::text, '|' ORDER BY id)) FROM public.vehicle_observations o), 'the migration changes no row');
SELECT public.t_assert((SELECT string_agg(slug, ' ' ORDER BY slug) FROM public.observation_sources WHERE user_row_visibility = 'shown')
  = 'k5_cut_list_v2 k5_landmark_estimate_2026_05_22 k5_milspec_termination_inference k5_splice_design k5_wire_closure_receipts k5_wire_labels_md k5_wire_paths_yaml nuke-vision owner-shown'
  AND (SELECT count(*) FROM public.observation_sources WHERE user_row_visibility IS NULL) = 5, 'nine sources are labelled, the others are not');

-- Who reads what, from the table. 113 has no key: the table shows it as before.
SELECT public.t_assert(public.t_seen(w) = '101 102 111 112 113 141 202', w || ' reads the rows nobody signed and the ones of a shown source') FROM unnest(ARRAY['anon']) w;
SELECT public.t_assert(public.t_seen('stranger') = '101 102 111 112 113 141 202', 'a signed-in stranger reads what a visitor reads');
SELECT public.t_assert(public.t_seen('sender') = '101 102 111 112 113 141 201 202 203 204 205 241 302 303', 'the sender reads their own rows, whichever car they are about, not somebody else''s on another car');
SELECT public.t_assert(public.t_seen('owner') = '101 102 111 112 113 141 201 202 203 204 241 301', 'the car''s owner reads every row on the car but the statement, and their own on another');
SELECT public.t_assert(public.t_seen('contributor') = '101 102 111 112 113 141 201 202 203 204 241', 'so does a contributor');
SELECT public.t_assert(public.t_seen('service_role') = (SELECT seen FROM public.t_was WHERE who = 'service_role'), 'the service role reads every row');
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
 ('20000000-0000-0000-0000-000000000406', NULL, 'condition', '30000000-0000-0000-0000-000000000003', '90000000-0000-0000-0000-000000000004', 'user', '90000000-0000-0000-0000-000000000003');
SELECT public.t_assert(public.t_as(w, 'SELECT coalesce(string_agg(right(id::text, 3), '' '' ORDER BY id), ''-'') FROM public.vehicle_observations WHERE right(id::text, 3) BETWEEN ''400'' AND ''499''') = seen, 'rows about another car and about a company, for ' || w)
  FROM (VALUES ('anon', '404'), ('stranger', '404'), ('sender', '401 402 403 404 405 406'), ('contributor', '402 404 405'), ('owner', '404 405')) x(w, seen);
SELECT public.t_assert(public.t_as('anon', 'SELECT viewer_text.user_row_open(NULL, NULL, NULL)') = 'true'
  AND public.t_as('anon', 'SELECT viewer_text.user_row_open(gen_random_uuid(), NULL, NULL)') = 'false', 'asked by itself, the test opens nobody''s row and no other');
DELETE FROM public.vehicle_observations WHERE right(id::text, 3) BETWEEN '400' AND '499';

-- The public build log of car 1: what nobody signed and what a shown source holds, and to the sender and the car's people the rest.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, structured_data) VALUES
 ('20000000-0000-0000-0000-000000000151', '10000000-0000-0000-0000-000000000001', 'work_record', '30000000-0000-0000-0000-000000000001', NULL, '{"item": "Oil change"}'),
 ('20000000-0000-0000-0000-000000000251', '10000000-0000-0000-0000-000000000001', 'work_record', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000004', '{"item": "Welded the floor", "labor_minutes": "90"}'),
 ('20000000-0000-0000-0000-000000000252', '10000000-0000-0000-0000-000000000001', 'work_record', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000004', '{"item": "New carpet"}');
SELECT public.t_assert(public.t_as(w, 'SELECT string_agg(right(observation_id::text, 3), '' '' ORDER BY observation_id) FROM public.vehicle_build_log_public(''10000000-0000-0000-0000-000000000001'')') = seen, 'the public build log, for ' || w)
  FROM (VALUES ('anon', '151 252'), ('stranger', '151 252'), ('sender', '151 251 252'), ('owner', '151 251 252'), ('contributor', '151 251 252'), ('service_role', '151 251 252')) x(w, seen);
DELETE FROM public.vehicle_observations WHERE kind = 'work_record';

-- A stranger's newer listing does not become the value everyone reads, nor stand beside it; one filed under a shown source does. Before, it won and carried off
-- the advert's colour.
INSERT INTO public.vehicles (id, is_public, user_id) VALUES ('10000000-0000-0000-0000-000000000004', true, '90000000-0000-0000-0000-000000000009');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, submitted_by_user_id, observed_at, structured_data) VALUES
 ('20000000-0000-0000-0000-000000000161', '10000000-0000-0000-0000-000000000004', 'listing', '30000000-0000-0000-0000-000000000001', NULL, now() - interval '9 days', '{"color": "Red", "mileage": "41000"}'),
 ('20000000-0000-0000-0000-000000000261', '10000000-0000-0000-0000-000000000004', 'listing', '30000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000004', now() - interval '1 day', '{"color": "Blue", "transmission": "Automatic"}'),
 ('20000000-0000-0000-0000-000000000262', '10000000-0000-0000-0000-000000000004', 'listing', '30000000-0000-0000-0000-000000000004', '90000000-0000-0000-0000-000000000004', now() - interval '2 days', '{"mileage": "41200"}'),
 ('20000000-0000-0000-0000-000000000162', '10000000-0000-0000-0000-000000000004', 'listing', NULL, NULL, now() - interval '3 days', '{"fuel_type": "Gas"}');
CREATE FUNCTION public.t_fold() RETURNS text LANGUAGE sql AS $$ SELECT string_agg(concat_ws(' ', c.field_name, c.consensus_value, right(c.source_observation_id::text, 3), jsonb_array_length(c.all_values)), ', ' ORDER BY c.field_name)
  FROM public.vehicle_field_consensus c WHERE c.vehicle_id = '10000000-0000-0000-0000-000000000004' $$;
SELECT public.t_assert(public.detect_field_conflicts('10000000-0000-0000-0000-000000000004') = 0, 'no conflict comes from a row that is closed');
SELECT public.t_assert(public.t_fold() = 'color Red 161 1, fuel_type Gas 162 1, mileage 41200 262 2', 'the fold takes the rows everyone may read: ' || public.t_fold());
DO $$ BEGIN EXECUTE (SELECT def FROM public.t_before WHERE reader ~ 'detect_field_conflicts'); PERFORM public.detect_field_conflicts('10000000-0000-0000-0000-000000000004'); END $$;
SELECT public.t_assert(public.t_fold() = 'color Blue 261 2, fuel_type Gas 162 1, mileage 41200 262 2, transmission Automatic 261 1', 'as it was, the stranger''s row won: ' || public.t_fold());
\ir ../migrations/20261230235800_user_rows_by_sender.sql
SELECT public.t_assert(public.detect_field_conflicts('10000000-0000-0000-0000-000000000004') = 0 AND public.t_fold() = 'color Red 161 1, fuel_type Gas 162 1, mileage 41200 262 2', 'folded again, the advert has its colour back');
DELETE FROM public.vehicle_observations WHERE vehicle_id = '10000000-0000-0000-0000-000000000004';
DELETE FROM public.vehicle_field_consensus;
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

-- The watch's two lines find a closed row and a value drawn from one, and nothing of a shown source.
CREATE FUNCTION public.t_sample(p_column text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  EXECUTE (SELECT format('SELECT string_agg(right(x.id::text, 3), '' '' ORDER BY x.id) FROM public.vehicle_observations x WHERE x.%I IS NOT NULL AND (%s)', p.subject_column, p.sample_filter)
             FROM public.private_row_probes p WHERE p.relation = 'vehicle_observations' AND p.subject_kind = 'user' AND p.subject_column = p_column) INTO v; RETURN v; END $$;
SELECT public.t_assert(public.t_sample('submitted_by_user_id') = '201 203 204 241 301' AND public.t_sample('source_observation_id') = '113'
  AND (SELECT count(*) FROM public.private_row_probes) = 2, 'the watch samples the rows that are closed: ' || public.t_sample('submitted_by_user_id'));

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
SELECT public.t_assert((SELECT count(*) = 2 AND bool_and(c.recorded_hash = h.policy_hash AND c.note ~ 'as recorded before . 20261230235800 adds vo_user_row_private_read and vo_own_row_read$')
  FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h), 'the register records the policies that are live, once');
SELECT public.t_assert((SELECT bool_and(p.proacl::text IS NOT DISTINCT FROM b.acl) FROM public.t_before b JOIN pg_proc p ON p.oid = b.reader::regprocedure), 'no reader changed who may call it');

-- The undo file, twice: everything reads as before, the text is what it was, nothing of it is left.
\ir ../rollbacks/20261230235800_user_rows_by_sender_down.sql
\ir ../rollbacks/20261230235800_user_rows_by_sender_down.sql
SET statement_timeout = '30s';
SELECT public.t_assert(public.t_seen(who) = seen, 'undone, ' || who || ' reads as before') FROM public.t_was;
SELECT public.t_assert((SELECT bool_and(pg_get_functiondef(reader::regprocedure) = def) FROM public.t_before), 'the text is what it was');
SELECT public.t_assert(to_regprocedure('viewer_text.user_row_open(uuid,uuid,uuid)') IS NULL AND NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname ~ 'user_row|own_row')
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE column_name = 'user_row_visibility') AND NOT EXISTS (SELECT 1 FROM public.private_row_probes)
  AND (SELECT count(*) FROM public.observation_sources WHERE slug = 'owner-shown') = 1, 'nothing of it is left but the source its rows may name');
SELECT public.t_assert((SELECT bool_and(c.recorded_hash = h.policy_hash) FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h), 'the register names what is live');

-- What the file does not know, it refuses, and changes nothing (each try is one transaction, as an error ends the file): a reader that holds the line once too few,
-- a source that is gone, a policy nobody recorded.
CREATE FUNCTION public.t_nothing(p_what text) RETURNS void LANGUAGE sql AS $$ SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname IN ('vo_user_row_private_read', 'vo_own_row_read'))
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
