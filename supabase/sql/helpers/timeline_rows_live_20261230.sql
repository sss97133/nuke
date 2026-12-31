-- Live texts of 2026-12-30 (pg_get_functiondef, pg_get_viewdef, pg_policies) for test_timeline_rows_by_kind.sql, on top of
-- get_vehicle_profile_data_fixture_20261125.sql: the car page's reader and the graph's reader, the read rules of timeline_events and vehicle_timeline, the
-- tie test, the two views and the watch's tables with their checks. Schema only; no production row is copied. Stubs, not under test here:
-- organization_vehicle_link_grants (nobody), private.org_image_custody_allowed (every photo). Load into an empty disposable PG17 database.
CREATE SCHEMA private;
CREATE SCHEMA viewer_text;
GRANT USAGE ON SCHEMA viewer_text TO anon, authenticated, service_role;
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY, slug text, display_name text);
CREATE TABLE public.organizations (id uuid PRIMARY KEY, name text, business_name text, logo_url text, slug text, is_public boolean);
CREATE TABLE public.vehicle_ownerships (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), is_current boolean, verification_id uuid, superseded_at timestamptz);
CREATE TABLE public.vehicle_timeline (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), event_type text, event_date timestamptz, source text,
  confidence_score integer, title text, description text, location text, creator_id uuid, verified boolean, verifier_id uuid, metadata jsonb, inserted_at timestamptz, updated_at timestamptz);
CREATE TABLE public.work_order_labor (id uuid PRIMARY KEY, timeline_event_id uuid REFERENCES public.timeline_events (id), task_name text, hours numeric, hourly_rate numeric,
  reported_rate numeric, calculated_rate numeric, rate_source text, calculation_metadata jsonb);
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
CREATE TABLE public.private_row_probes (
  rank integer NOT NULL, relation text NOT NULL, row_key text NOT NULL DEFAULT 'id', subject_kind text NOT NULL CHECK (subject_kind IN ('image', 'vehicle', 'user', 'flag', 'visibility', 'withheld_column', 'private_column')),
  subject_column text NOT NULL, owner_lane text NOT NULL, note text NOT NULL CHECK (length(btrim(note)) >= 12),
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}' CHECK (audiences <@ '{anon,authenticated}'::text[] AND cardinality(audiences) > 0),
  sample_size integer NOT NULL DEFAULT 50 CHECK (sample_size BETWEEN 1 AND 500), active boolean NOT NULL DEFAULT true, added_at timestamptz NOT NULL DEFAULT now(),
  reader text NOT NULL DEFAULT '', reader_args text, reader_ids text, sample_filter text CHECK (position(';' IN sample_filter) = 0), reader_tail text,
  CHECK (reader ~ '^([a-z_][a-z0-9_]*)?$' AND (reader_ids IS NULL OR (reader <> '' AND reader_ids::jsonpath IS NOT NULL))), PRIMARY KEY (relation, subject_kind, subject_column, reader));
CREATE TABLE public.private_row_policy_copies (reader text NOT NULL, relation text NOT NULL, policy_filter text NOT NULL, recorded_hash text NOT NULL CHECK (recorded_hash ~ '^[0-9a-f]{32}$'),
  note text NOT NULL CHECK (note <> ''), owner_lane text, first_recorded_at timestamptz NOT NULL DEFAULT now(), recorded_at timestamptz NOT NULL DEFAULT now(), active boolean NOT NULL DEFAULT true,
  PRIMARY KEY (reader, relation, policy_filter));

CREATE OR REPLACE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamp with time zone, p_merged_into_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL)
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  -- vehicle_viewer_tie_plpgsql_v1: the reviewed SQL body, unchanged.
  RETURN (
  SELECT CASE
           WHEN (SELECT auth.role()) = 'service_role' THEN true
           WHEN (SELECT auth.uid()) IS NULL THEN false
           ELSE coalesce((SELECT (SELECT auth.uid()) IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                            FROM public.vehicles v WHERE v.id = p_vehicle_id), false)
                OR coalesce(public.vehicle_user_has_access(p_vehicle_id, (SELECT auth.uid())), false)
         END
);
END
$function$;

CREATE OR REPLACE FUNCTION public.private_row_policy_hash(p_relation text, p_policy_filter text)
 RETURNS TABLE(policy_hash text, policies integer)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  IF p_relation !~ '^[a-z_][a-z0-9_]*$' OR position(';' IN p_policy_filter) > 0 THEN
    RAISE EXCEPTION 'private_row_policy_hash: bad relation or filter';
  END IF;
  RETURN QUERY EXECUTE format(
    'SELECT md5(string_agg(p.policyname || '':'' || p.permissive || '':'' || p.cmd || '':'' || p.roles::text || '':'' || coalesce(p.qual, ''''),
                           ''|'' ORDER BY p.policyname)), count(*)::int
       FROM pg_catalog.pg_policies p WHERE p.schemaname = ''public'' AND p.tablename = %L AND (%s)', p_relation, p_policy_filter);
END $function$;

CREATE OR REPLACE FUNCTION public.private_row_policy_copy_hash_live()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE live text; n int;
BEGIN
  IF NOT NEW.active THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND OLD.active
     AND NEW.relation IS NOT DISTINCT FROM OLD.relation
     AND NEW.policy_filter IS NOT DISTINCT FROM OLD.policy_filter
     AND NEW.recorded_hash IS NOT DISTINCT FROM OLD.recorded_hash THEN
    RETURN NEW;
  END IF;
  -- shapes the table's CHECKs refuse never reach the hash (the hash would EXECUTE the filter)
  IF NEW.relation IS NULL OR NEW.relation !~ '^[a-z_][a-z0-9_]*$'
     OR NEW.policy_filter IS NULL OR NEW.policy_filter = '' OR position(';' IN NEW.policy_filter) > 0 THEN
    RETURN NEW;
  END IF;
  BEGIN
    SELECT h.policy_hash, h.policies INTO live, n FROM public.private_row_policy_hash(NEW.relation, NEW.policy_filter) h;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'private_row_policy_copies: policy_filter % on % does not evaluate (%)', NEW.policy_filter, NEW.relation, SQLERRM
      USING ERRCODE = 'check_violation';
  END;
  IF live IS NULL THEN
    RAISE EXCEPTION 'private_row_policy_copies: % copy of %: policy_filter % selects no live policy', NEW.reader, NEW.relation, NEW.policy_filter
      USING ERRCODE = 'check_violation';
  END IF;
  IF NEW.recorded_hash IS DISTINCT FROM live THEN
    RAISE EXCEPTION 'private_row_policy_copies: % copy of % records %, but the live hash is % (% policies); re-read the reader against the live policies, then record the live hash',
      NEW.reader, NEW.relation, NEW.recorded_hash, live, n
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $function$;

CREATE TRIGGER private_row_policy_copy_hash_live BEFORE INSERT OR UPDATE ON public.private_row_policy_copies FOR EACH ROW EXECUTE FUNCTION public.private_row_policy_copy_hash_live();
CREATE FUNCTION public.organization_vehicle_link_grants(uuid, uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION private.org_image_custody_allowed(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;

CREATE VIEW public.vehicle_timeline_events WITH (security_invoker = true) AS
SELECT id,
    vehicle_id,
    user_id,
    event_type,
    source,
    title,
    description,
    event_date,
    image_urls,
    metadata,
    created_at,
    updated_at,
    mileage_at_event,
    cost_amount,
    cost_currency,
    duration_hours,
    location_name,
    location_address,
    location_coordinates,
    service_provider_name,
    service_provider_type,
    invoice_number,
    warranty_info,
    parts_used,
    verification_documents,
    is_insurance_claim,
    insurance_claim_number,
    next_service_due_date,
    next_service_due_mileage,
    data_source,
    confidence_score,
    source_type,
    event_category,
    activity_type,
    automated_tags,
    manual_tags,
    photo_analysis,
    receipt_data,
    parts_mentioned,
    tools_mentioned,
    labor_hours,
    cost_estimate,
    organization_id,
    client_id,
    is_monetized,
    work_started,
    work_completed,
    contract_id,
    applied_labor_rate,
    applied_shop_rate,
    rate_source,
    contextual_analysis_status,
    documented_by,
    primary_technician,
    quality_rating,
    quality_justification,
    value_impact,
    ai_confidence_score,
    concerns,
    industry_standard_comparison,
    search_vector,
    work_order_id
   FROM timeline_events;
CREATE VIEW public.labor_rate_comparison AS
SELECT wol.id,
    wol.timeline_event_id,
    wol.task_name,
    wol.hours,
    wol.hourly_rate AS current_rate,
    wol.reported_rate,
    wol.calculated_rate,
    wol.rate_source,
        CASE
            WHEN wol.reported_rate IS NOT NULL THEN wol.reported_rate * wol.hours
            ELSE wol.hourly_rate * wol.hours
        END AS reported_cost,
        CASE
            WHEN wol.calculated_rate IS NOT NULL THEN wol.calculated_rate * wol.hours
            ELSE wol.hourly_rate * wol.hours
        END AS calculated_cost,
        CASE
            WHEN wol.reported_rate IS NOT NULL AND wol.calculated_rate IS NOT NULL THEN (wol.calculated_rate - wol.reported_rate) * wol.hours
            ELSE NULL::numeric
        END AS cost_difference,
    wol.calculation_metadata,
    te.vehicle_id,
    te.organization_id,
    te.event_date
   FROM work_order_labor wol
     JOIN timeline_events te ON te.id = wol.timeline_event_id;

CREATE OR REPLACE FUNCTION public.get_vehicle_profile_data(p_vehicle_id uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  result json;
  v_uid uuid := auth.uid();
  v_service boolean := COALESCE(auth.jwt() ->> 'role', '') = 'service_role';
  v_public boolean;
  v_insider boolean;     -- same test as vehicles_private_select
  v_image_insider boolean := false;
  v_org_member boolean;  -- same test as "Organization members can view org vehicle images"
  v_redirect uuid;
BEGIN
  -- COALESCE: a NULL owner_id/uploaded_by makes the comparison NULL, and NOT (false OR NULL)
  -- is NULL, which IF treats as false -- that let a signed-in stranger open a private vehicle
  -- in the local test.
  -- profile_deleted_redirect_v1: public means vehicle_publicly_readable (public, and not deleted unless merged); a
  -- deleted merged car answers a non-insider with the redirect only, never its profile.
  SELECT public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id),
         CASE WHEN v.deleted_at IS NOT NULL THEN v.merged_into_vehicle_id END,
         COALESCE(v_service OR (v_uid IS NOT NULL AND (
           v_uid = v.user_id
           OR v_uid = v.owner_id
           OR v_uid = v.uploaded_by
           OR public.vehicle_user_has_access(v.id, v_uid))), false)
    INTO v_public, v_redirect, v_insider
  FROM public.vehicles v
  WHERE v.id = p_vehicle_id;

  IF NOT FOUND OR NOT (v_public OR v_insider) THEN
    RETURN NULL;
  END IF;
  IF v_redirect IS NOT NULL AND NOT v_insider THEN
    -- A redirect to a car that is not publicly readable (private, or deleted and unmerged) would name it to an outsider:
    -- answer as missing (2026-11-25, 2% sample: 194 of 748 public stubs point at one).
    IF NOT EXISTS (SELECT 1 FROM public.vehicles t WHERE t.id = v_redirect
                   AND public.vehicle_publicly_readable(t.is_public, t.deleted_at, t.merged_into_vehicle_id)) THEN
      RETURN NULL;
    END IF;
    RETURN json_build_object('vehicle', json_build_object('id', p_vehicle_id, 'merged_into_vehicle_id', v_redirect));
  END IF;

  IF v_insider THEN
    v_image_insider := v_service OR (
  SELECT v_uid IS NOT NULL AND p_vehicle_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM public.vehicles v
      WHERE v.id = p_vehicle_id AND v_uid IN (v.user_id, v.owner_id, v.uploaded_by))
    OR EXISTS (SELECT 1 FROM public.admin_users au WHERE au.user_id = v_uid AND au.is_active)
    OR EXISTS (SELECT 1 FROM public.ownership_verifications ov
      WHERE ov.vehicle_id = p_vehicle_id AND ov.user_id = v_uid AND ov.status = 'approved')
    OR EXISTS (SELECT 1 FROM public.vehicle_user_permissions vup JOIN public.vehicles v ON v.id = vup.vehicle_id
      WHERE vup.vehicle_id = p_vehicle_id AND vup.user_id = v_uid AND coalesce(vup.is_active, true)
        AND vup.role = ANY (ARRAY['owner', 'co_owner', 'mechanic', 'appraiser', 'moderator', 'contributor', 'photographer',
          'dealer_rep', 'sales_agent', 'restorer', 'consigner', 'board_member'])
        AND vup.granted_by <> vup.user_id AND vup.granted_by IN (v.user_id, v.owner_id, v.uploaded_by))
    OR EXISTS (SELECT 1 FROM public.vehicle_contributors vc
      WHERE vc.vehicle_id = p_vehicle_id AND vc.user_id = v_uid AND coalesce(vc.status, 'active') = 'active'
        AND vc.role = ANY (ARRAY['owner', 'co_owner', 'restorer', 'moderator', 'consigner', 'mechanic', 'appraiser',
          'photographer', 'sales_agent']))
    ));
  END IF;

  v_org_member := v_uid IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.organization_vehicles ov
    JOIN public.organization_contributors oc ON oc.organization_id = ov.organization_id
    WHERE ov.vehicle_id = p_vehicle_id
      AND oc.user_id = v_uid
      AND oc.status = 'active'
      AND public.organization_vehicle_link_grants(ov.vehicle_id, ov.linked_by_user_id) /* org_link_reads_tied_linker_v1 */
  );

  SELECT json_build_object(
    -- The owner's purchase facts reach insiders only (owner rule 2026-09-28): everyone else reads the
    -- row with purchase_price, purchase_date and purchase_location set to null, and money_masked = true.
    'vehicle', (
      SELECT CASE WHEN v_insider THEN row_to_json(v.*)
                  ELSE public.vehicle_row_public_projection(to_jsonb(v.*))::json END
      FROM public.vehicles v
      WHERE v.id = p_vehicle_id
    ),
    'money_masked', NOT v_insider,
    'images', (
      SELECT COALESCE(
        json_agg(
          json_build_object(
            'id', vi.id,
            'vehicle_id', vi.vehicle_id,
            'image_url', vi.image_url,
            'thumbnail_url', vi.thumbnail_url,
            'medium_url', vi.medium_url,
            'large_url', vi.large_url,
            'variants', vi.variants,
            'is_primary', vi.is_primary,
            'is_document', vi.is_document,
            'position', vi.position,
            'created_at', vi.created_at,
            'storage_path', vi.storage_path,
            'caption', vi.caption,
            'image_type', vi.image_type,
            'category', vi.category,
            'file_name', vi.file_name,
            'source', vi.source,
            'has_analysis', (vi.ai_scan_metadata ? 'byok_deep_analysis'),
            'analysis', (
              CASE WHEN vi.ai_scan_metadata ? 'byok_deep_analysis' THEN
                json_build_object(
                  'scene_type',   vi.ai_scan_metadata->'byok_deep_analysis'->>'scene_type',
                  'build_phase',  vi.ai_scan_metadata->'byok_deep_analysis'->>'build_phase_guess',
                  'intent',       vi.ai_scan_metadata->'byok_deep_analysis'->>'intent',
                  'narrative',    vi.ai_scan_metadata->'byok_deep_analysis'->>'narrative_one_line',
                  'confidence',   vi.ai_scan_metadata->'byok_deep_analysis'->>'confidence',
                  'component_count', jsonb_array_length(COALESCE(vi.ai_scan_metadata->'byok_deep_analysis'->'components_seen', '[]'::jsonb))
                )
              ELSE NULL END
            )
          )
        ),
        '[]'::json
      )
      FROM (
        SELECT id, vehicle_id, image_url, thumbnail_url, medium_url, large_url,
               variants, is_primary, is_document, position, created_at,
               storage_path, caption, image_type, category, file_name, source,
               ai_scan_metadata
        FROM public.vehicle_images
        WHERE vehicle_id = p_vehicle_id
          AND public.vehicle_image_gallery_eligible(vehicle_images)
          AND COALESCE(is_document, false) = false
          AND COALESCE(is_duplicate, false) = false
          AND image_url IS NOT NULL
          AND (source IS NULL OR source <> 'e2e_test')
          AND (image_url NOT LIKE 'file://%')
          AND COALESCE(is_superseded, false) = false
          AND (v_image_insider OR user_id = v_uid
               OR (((v_public AND v_redirect IS NULL) OR v_org_member) AND is_sensitive IS NOT TRUE
                   AND (NOT v_insider OR private.org_image_custody_allowed(vehicle_images.id))))
        ORDER BY
          COALESCE(is_primary, false) DESC,
          position ASC NULLS LAST,
          created_at ASC,
          id ASC
        LIMIT 50
      ) vi
    ),
    'timeline_events', (
      SELECT COALESCE(json_agg(te.* ORDER BY te.event_date DESC), '[]'::json)
      FROM (
        -- Every column the page reads. Left out: search_vector (a tsvector the browser cannot use,
        -- 32 KB of the K5's 100 rows), photo_analysis, verification_documents and
        -- location_coordinates (read nowhere in the frontend). Fewer TOAST reads cold, less JSON warm.
        SELECT id, vehicle_id, user_id, event_type, source, title, description, event_date, image_urls,
               metadata, created_at, updated_at, mileage_at_event, cost_amount, cost_currency,
               duration_hours, location_name, location_address, service_provider_name,
               service_provider_type, invoice_number, warranty_info, parts_used, is_insurance_claim,
               insurance_claim_number, next_service_due_date, next_service_due_mileage, data_source,
               confidence_score, source_type, event_category, activity_type, automated_tags, manual_tags,
               receipt_data, parts_mentioned, tools_mentioned, labor_hours, cost_estimate, organization_id,
               client_id, is_monetized, work_started, work_completed, contract_id, applied_labor_rate,
               applied_shop_rate, rate_source, contextual_analysis_status, documented_by,
               primary_technician, quality_rating, quality_justification, value_impact, ai_confidence_score,
               concerns, industry_standard_comparison, work_order_id
        FROM public.timeline_events
        WHERE vehicle_id = p_vehicle_id
          -- profile_timeline_private_sources_v1: timeline_events_private_source_read (RESTRICTIVE, anon and
          -- authenticated) restated; the permissive read policies are implied by the visibility gate above.
          AND (v_service OR source IS NULL OR source <> ALL (ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export']) OR user_id = v_uid)
        ORDER BY event_date DESC
        LIMIT 100
      ) te
    ),
    'work_sessions', (
      SELECT COALESCE(json_agg(
        json_build_object(
          'id', ws.id,
          'session_date', ws.session_date,
          'days', ws.days,
          'title', ws.title,
          'work_type', ws.work_type,
          'image_count', ws.image_count,
          'duration_minutes', ws.duration_minutes,
          'total_parts_cost', ws.total_parts_cost,
          'total_labor_cost', ws.total_labor_cost,
          'total_job_cost', ws.total_job_cost,
          'work_description', ws.work_description,
          'status', ws.status
        )
        ORDER BY ws.session_date DESC
      ), '[]'::json)
      FROM public.work_sessions ws
      WHERE ws.vehicle_id = p_vehicle_id
        AND (v_insider OR ws.user_id = v_uid)
    ),
    'comments', (
      SELECT COALESCE(json_agg(vc.* ORDER BY vc.created_at DESC), '[]'::json)
      FROM (
        SELECT * FROM public.vehicle_comments
        WHERE vehicle_id = p_vehicle_id
        ORDER BY created_at DESC
        LIMIT 50
      ) vc
    ),
    'latest_valuation', (
      SELECT row_to_json(vv.*)
      FROM public.vehicle_valuations vv
      WHERE vv.vehicle_id = p_vehicle_id
      ORDER BY vv.valuation_date DESC
      LIMIT 1
    ),
    'external_listings', CASE WHEN v_insider THEN (
      SELECT COALESCE(json_agg(el.* ORDER BY el.created_at DESC), '[]'::json)
      FROM public.external_listings el
      WHERE el.vehicle_id = p_vehicle_id
    ) ELSE (
      -- profile_external_listings_columns_v1: an insider reads the listing rows exactly as before (above). Anyone else
      -- reads only the external_listings columns the request role may SELECT (grants read at call time; auth.role()
      -- whitelisted, anything but 'authenticated' is anon), never reserve_price, and a listing with no such column is
      -- left out.
      SELECT COALESCE(json_agg(x.j ORDER BY x.created_at DESC), '[]'::json)
      FROM (
        SELECT el.created_at,
               (SELECT jsonb_object_agg(e.key, e.value)
                FROM jsonb_each(to_jsonb(el.*)) e
                JOIN pg_catalog.pg_attribute a
                  ON a.attrelid = 'public.external_listings'::regclass AND a.attname = e.key
                 AND a.attnum > 0 AND NOT a.attisdropped
                WHERE e.key <> 'reserve_price'
                  AND pg_catalog.has_column_privilege(
                        (SELECT CASE auth.role() WHEN 'authenticated' THEN 'authenticated' ELSE 'anon' END),
                        a.attrelid, a.attnum, 'SELECT'))::json AS j
        FROM public.external_listings el
        WHERE el.vehicle_id = p_vehicle_id
      ) x
      WHERE x.j IS NOT NULL
    ) END,
    'stats', json_build_object(
      'image_count', (
        SELECT COUNT(*) FROM public.vehicle_images WHERE vehicle_id = p_vehicle_id AND COALESCE(is_superseded, false) = false
      ),
      'event_count', (SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id
        AND (v_service OR source IS NULL OR source <> ALL (ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export']) OR user_id = v_uid)),
      'comment_count', (
        (SELECT COUNT(*) FROM public.vehicle_comments WHERE vehicle_id = p_vehicle_id) +
        (SELECT COUNT(*) FROM public.auction_comments WHERE vehicle_id = p_vehicle_id
      AND (auction_comments.auction_event_id IS NULL OR EXISTS (SELECT 1 FROM public.auction_events_canonical canonical_event WHERE canonical_event.id = auction_comments.auction_event_id OFFSET 0)))
      ),
      'observation_count', (SELECT COUNT(*) FROM public.vehicle_observations WHERE vehicle_id = p_vehicle_id),
      'document_count', (
        SELECT COUNT(*) FROM public.vehicle_documents d
        WHERE d.vehicle_id = p_vehicle_id
          AND (v_insider OR d.uploaded_by = v_uid OR d.privacy_level = 'public')
      ),
      'last_activity', (SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id
        AND (v_service OR source IS NULL OR source <> ALL (ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export']) OR user_id = v_uid)),
      'total_documented_costs', (
        SELECT COALESCE(SUM(d.amount), 0)
        FROM public.vehicle_documents d
        WHERE d.vehicle_id = p_vehicle_id
          AND d.document_type IN ('receipt', 'invoice')
          AND (v_insider OR d.uploaded_by = v_uid OR d.privacy_level = 'public')
      )
    )
  ) INTO result;

  RETURN result;
EXCEPTION
  WHEN others THEN
    RAISE WARNING 'get_vehicle_profile_data failed for vehicle %: %', p_vehicle_id, SQLERRM;
    RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_graph_edges(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH v AS (
    SELECT id FROM public.vehicles
    WHERE id = p_vehicle_id AND deleted_at IS NULL AND coalesce(is_public, true)
  ),
  src AS (
    SELECT o.source_id, coalesce(s.slug, 'unknown') AS slug, coalesce(s.display_name, s.slug, 'Unknown source') AS name,
           o.kind, count(*) AS n, max(o.observed_at) AS latest
    FROM v JOIN public.vehicle_observations o ON o.vehicle_id = v.id AND o.is_superseded IS NOT TRUE
    LEFT JOIN public.observation_sources s ON s.id = o.source_id
    GROUP BY 1, 2, 3, 4
  ),
  ev AS (
    SELECT e.event_type, count(*) AS n, min(e.event_date) AS first_at, max(e.event_date) AS last_at
    FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id
    GROUP BY 1
  ),
  org AS (
    SELECT o.id, coalesce(o.business_name, o.name) AS name, o.logo_url, o.slug, ov.relationship_type,
           ov.status, ov.sale_date, ov.sale_price
    FROM v JOIN public.organization_vehicles ov ON ov.vehicle_id = v.id AND coalesce(ov.hidden_from_public, false) = false
    JOIN public.organizations o ON o.id = ov.organization_id AND o.is_public
  ),
  own AS (
    SELECT count(*) AS n, count(*) FILTER (WHERE w.is_current) AS current_n,
           count(*) FILTER (WHERE w.verification_id IS NOT NULL) AS verified_n
    FROM v JOIN public.vehicle_ownerships w ON w.vehicle_id = v.id AND w.superseded_at IS NULL
  ),
  con AS (
    SELECT c.author_username AS username, count(*) AS n, max(c.posted_at) AS latest
    FROM v JOIN public.auction_comments c ON c.vehicle_id = v.id
    WHERE nullif(btrim(c.author_username), '') IS NOT NULL
    GROUP BY 1
  )
  SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM v) THEN NULL ELSE jsonb_build_object(
    'sources', (SELECT coalesce(jsonb_agg(to_jsonb(src) ORDER BY n DESC), '[]'::jsonb) FROM src),
    'events', (SELECT coalesce(jsonb_agg(to_jsonb(ev) ORDER BY n DESC), '[]'::jsonb) FROM ev),
    'organizations', (SELECT coalesce(jsonb_agg(to_jsonb(org)), '[]'::jsonb) FROM org),
    'owners', (SELECT to_jsonb(own) FROM own),
    'contributors', jsonb_build_object(
      'n', (SELECT count(*) FROM con),
      'comments', (SELECT coalesce(sum(n), 0) FROM con),
      'top', (SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.n DESC), '[]'::jsonb)
              FROM (SELECT * FROM con ORDER BY n DESC LIMIT 12) t))
  ) END;
$function$;

CREATE OR REPLACE FUNCTION public.search_timeline_events_fulltext(query_text text, limit_count integer DEFAULT 15)
 RETURNS TABLE(id uuid, title text, description text, event_type text, created_at timestamp with time zone, vehicle_id uuid, relevance real)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  RETURN QUERY
  SELECT 
    te.id,
    te.title,
    te.description,
    te.event_type,
    te.created_at,
    te.vehicle_id,
    ts_rank_cd(te.search_vector, to_tsquery('english', query_text)) AS relevance
  FROM timeline_events te
  WHERE te.search_vector @@ to_tsquery('english', query_text)
  ORDER BY relevance DESC, te.created_at DESC
  LIMIT limit_count;
END;
$function$;

ALTER TABLE public.work_sessions ADD COLUMN days date[];
ALTER TABLE public.timeline_events ALTER COLUMN event_type SET NOT NULL, ALTER COLUMN source SET NOT NULL;
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.timeline_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_timeline ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_order_labor ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT USING (is_public AND deleted_at IS NULL);
CREATE POLICY vehicles_private_select ON public.vehicles FOR SELECT TO authenticated USING ((SELECT auth.uid()) IN (user_id, owner_id, uploaded_by) OR public.vehicle_user_has_access(id, (SELECT auth.uid())));
CREATE POLICY work_order_labor_people ON public.work_order_labor FOR SELECT TO authenticated USING (EXISTS (SELECT 1 FROM public.timeline_events te WHERE te.id = timeline_event_id AND public.vehicle_viewer_tied(te.vehicle_id)));
CREATE POLICY "Public vehicle timeline events are viewable" ON public.timeline_events FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT 1 FROM public.vehicles WHERE vehicles.id = timeline_events.vehicle_id AND vehicles.is_public = true));
CREATE POLICY "Timeline events are viewable by everyone" ON public.timeline_events FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles
  WHERE vehicles.id = timeline_events.vehicle_id AND (vehicles.is_public = true OR vehicles.id IN (SELECT vehicle_user_permissions.vehicle_id FROM public.vehicle_user_permissions WHERE vehicle_user_permissions.user_id = (SELECT auth.uid())))));
CREATE POLICY "Users can view timeline events for vehicles they own" ON public.timeline_events FOR SELECT
  USING (EXISTS (SELECT 1 FROM public.vehicles WHERE vehicles.id = timeline_events.vehicle_id AND vehicles.user_id = (SELECT auth.uid())));
CREATE POLICY timeline_events_author_read ON public.timeline_events FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
CREATE POLICY timeline_events_private_source_read ON public.timeline_events AS RESTRICTIVE FOR SELECT TO anon, authenticated USING (source IS NULL
  OR source <> ALL (ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export']) OR user_id = (SELECT auth.uid()));
CREATE POLICY timeline_events_vehicle_reader_read ON public.timeline_events FOR SELECT TO authenticated USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = timeline_events.vehicle_id));
CREATE POLICY vehicle_timeline_public_read ON public.vehicle_timeline FOR SELECT USING (vehicle_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_timeline.vehicle_id));
CREATE POLICY "Authenticated users can create timeline events" ON public.timeline_events FOR INSERT WITH CHECK ((SELECT auth.uid()) = user_id);
CREATE POLICY "Authors can update their own timeline events" ON public.timeline_events FOR UPDATE USING ((SELECT auth.uid()) = user_id) WITH CHECK ((SELECT auth.uid()) = user_id);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.timeline_events, public.vehicle_timeline_events, public.vehicle_timeline, public.labor_rate_comparison, public.work_order_labor TO anon, authenticated, service_role;
GRANT SELECT ON public.vehicle_user_permissions TO anon, authenticated;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;
INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, note, owner_lane)
SELECT 'get_vehicle_profile_data(uuid)', 'timeline_events', f, h.policy_hash, '20261125220000 restates timeline_events_private_source_read (RESTRICTIVE) in the timeline list and stats', 'ta-provenance'
  FROM (VALUES ($q$p.cmd IN ('SELECT', 'ALL')$q$)) x (f), LATERAL public.private_row_policy_hash('timeline_events', x.f) h;
