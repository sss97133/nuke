-- Live texts of 2026-12-30 (pg_get_functiondef, pg_get_viewdef, pg_policies) for test_timeline_rows_by_kind.sql, on top of
-- get_vehicle_profile_data_fixture_20261125.sql: the car page's reader and the graph's reader, the read rules of timeline_events and vehicle_timeline, the
-- tie test, the two views and the watch's tables with their checks. Schema only; no production row is copied. Stubs, not under test here:
-- organization_vehicle_link_grants (nobody), private.org_image_custody_allowed (every photo). vehicle_profile_read stands here with its live header and its
-- timeline part alone, word for word: the rest of its 1,963 lines reads sixty other relations and is not touched. Load into an empty disposable PG17 database.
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
CREATE POLICY vehicles_anon_public_only ON public.vehicles AS RESTRICTIVE FOR SELECT TO anon USING (is_public = true);
CREATE POLICY vehicles_private_select ON public.vehicles FOR SELECT USING ((NOT vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id)) AND (( SELECT auth.uid() AS uid) IS NOT NULL) AND ((( SELECT auth.uid() AS uid) = user_id) OR (( SELECT auth.uid() AS uid) = owner_id) OR (( SELECT auth.uid() AS uid) = uploaded_by) OR vehicle_user_has_access(id, ( SELECT auth.uid() AS uid))));
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT USING (vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) OR (auth.role() = 'service_role'::text));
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

CREATE OR REPLACE FUNCTION public.get_vehicle_mileage_history(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  result jsonb;
BEGIN
  SELECT coalesce(
    jsonb_agg(
      jsonb_build_object(
        'date', te.event_date,
        'mileage', te.mileage_at_event,
        'type', coalesce(te.event_type, 'unknown'),
        'title', coalesce(te.title, '')
      ) ORDER BY te.event_date ASC
    ),
    '[]'::jsonb
  ) INTO result
  FROM timeline_events te
  WHERE te.vehicle_id = p_vehicle_id
    AND te.mileage_at_event IS NOT NULL;

  RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_service_vehicles_for_org(p_organization_id uuid)
 RETURNS TABLE(vehicle_id uuid, vehicle_info jsonb, receipts jsonb, total_investment numeric, total_days integer, total_labor_hours numeric, job_count bigint, current_status text, primary_image_url text, photo_count bigint, first_photo_at timestamp with time zone, last_photo_at timestamp with time zone, recent_image_urls text[], work_types text[])
 LANGUAGE plpgsql
AS $function$
BEGIN
  RETURN QUERY
  WITH service_vehicles AS (
    SELECT DISTINCT ov.vehicle_id
    FROM organization_vehicles ov
    WHERE ov.organization_id = p_organization_id
      AND ov.relationship_type IN ('service_provider', 'work_location')
      AND ov.status = 'active'
  ),
  vehicle_events AS (
    SELECT
      te.vehicle_id,
      te.id         AS event_id,
      te.event_date,
      te.title,
      COALESCE(
        NULLIF(
          CASE WHEN te.metadata->>'duration_hours' ~ '^[+-]?[0-9]*\.?[0-9]+$'
               THEN (te.metadata->>'duration_hours')::numeric
          END, 0),
        NULLIF(te.duration_hours, 0),
        te.labor_hours,
        0
      ) AS duration_hours,
      CASE WHEN te.metadata->>'image_count' ~ '^[0-9]+(\.[0-9]+)?$'
           THEN floor((te.metadata->>'image_count')::numeric)::integer
           ELSE COALESCE(array_length(te.image_urls, 1), 0)
      END AS image_count
    FROM timeline_events te
    JOIN service_vehicles sv ON sv.vehicle_id = te.vehicle_id
    WHERE te.organization_id = p_organization_id
  ),
  event_rollup AS (
    SELECT
      ve.vehicle_id,
      jsonb_agg(
        jsonb_build_object(
          'id',                  ve.event_id,
          'date',                ve.event_date,
          'title',               ve.title,
          'work_description',    ve.title,
          'duration_hours',      ve.duration_hours,
          'labor_hours',         ve.duration_hours,
          'hours_are_estimated', true,
          'image_count',         ve.image_count
        )
        ORDER BY ve.event_date DESC, ve.event_id DESC
      )                            AS receipts,
      COUNT(*)                     AS job_count,
      SUM(ve.duration_hours)       AS total_labor_hours,
      MIN(ve.event_date)           AS first_event_date,
      MAX(ve.event_date)           AS last_event_date,
      ARRAY_REMOVE(ARRAY[
        CASE WHEN bool_or(ve.title ILIKE '%paint%')      THEN 'Paint'      END,
        CASE WHEN bool_or(ve.title ILIKE '%body%')       THEN 'Body Work'  END,
        CASE WHEN bool_or(ve.title ILIKE '%interior%')   THEN 'Interior'   END,
        CASE WHEN bool_or(ve.title ILIKE '%engine%')     THEN 'Mechanical' END,
        CASE WHEN bool_or(ve.title ILIKE '%upholster%')  THEN 'Upholstery' END
      ]::text[], NULL::text)       AS work_types
    FROM vehicle_events ve
    GROUP BY ve.vehicle_id
  )
  SELECT
    v.id,
    jsonb_build_object('year', v.year, 'make', v.make, 'model', v.model, 'vin', v.vin),
    COALESCE(er.receipts, '[]'::jsonb),
    NULL::numeric,
    COALESCE((er.last_event_date - er.first_event_date), 0),
    COALESCE(er.total_labor_hours, 0)::numeric,
    COALESCE(er.job_count, 0)::bigint,
    CASE
      WHEN er.job_count IS NULL OR er.job_count = 0               THEN 'pending'
      WHEN er.last_event_date > CURRENT_DATE - INTERVAL '30 days' THEN 'in_progress'
      ELSE 'on_hold'
    END,
    pri.image_url,
    COALESCE(ph.photo_count, 0)::bigint,
    ph.first_photo_at,
    ph.last_photo_at,
    COALESCE(rec.recent_image_urls, '{}'::text[]),
    COALESCE(er.work_types, '{}'::text[])
  FROM service_vehicles sv
  JOIN vehicles v ON v.id = sv.vehicle_id
  LEFT JOIN event_rollup er ON er.vehicle_id = v.id
  -- hero image: same document + duplicate guard as the strip
  LEFT JOIN LATERAL (
    SELECT m.image_url
    FROM (
      SELECT vi.image_url, vi.taken_at, vi.created_at, vi.id,
             bool_or(
               COALESCE(vi.is_document, false) OR COALESCE(vi.doc_flag, false)
               OR vi.apple_ml_labels && ARRAY['Document','Handwriting','Receipt','Text','Paperwork','Menu']::text[]
             ) OVER (PARTITION BY vi.taken_at) AS moment_is_document
      FROM vehicle_images vi
      WHERE vi.vehicle_id = v.id
    ) m
    WHERE NOT m.moment_is_document
    ORDER BY m.taken_at DESC NULLS LAST, m.created_at DESC, m.id DESC
    LIMIT 1
  ) pri ON TRUE
  LEFT JOIN LATERAL (
    SELECT COUNT(*)         AS photo_count,
           MIN(vi.taken_at) AS first_photo_at,
           MAX(vi.taken_at) AS last_photo_at
    FROM vehicle_images vi
    WHERE vi.vehicle_id = v.id AND vi.taken_at IS NOT NULL
  ) ph ON TRUE
  LEFT JOIN LATERAL (
    SELECT array_agg(s.url ORDER BY s.taken_at DESC, s.id DESC) AS recent_image_urls
    FROM (
      SELECT DISTINCT ON (m.taken_at) m.url, m.taken_at, m.id
      FROM (
        SELECT COALESCE(NULLIF(vi.thumbnail_url, ''), vi.image_url) AS url,
               vi.taken_at, vi.id,
               bool_or(
                 COALESCE(vi.is_document, false) OR COALESCE(vi.doc_flag, false)
                 OR vi.apple_ml_labels && ARRAY['Document','Handwriting','Receipt','Text','Paperwork','Menu']::text[]
               ) OVER (PARTITION BY vi.taken_at) AS moment_is_document
        FROM vehicle_images vi
        WHERE vi.vehicle_id = v.id AND vi.taken_at IS NOT NULL
      ) m
      WHERE NOT m.moment_is_document
      ORDER BY m.taken_at DESC, m.id DESC
      LIMIT 6
    ) s
  ) rec ON TRUE;
END;
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
WITH
-- timeline_read_once_v1: the viewer's rows, read once; each scan of this table plans fourteen row policies.
timeline_rows AS MATERIALIZED (
  SELECT event_date, event_type, created_at FROM public.timeline_events WHERE vehicle_id = p_vehicle_id
),
timeline_days AS (
  SELECT d.day, d.kinds, d.n
  FROM (
    SELECT k.event_date AS day, jsonb_object_agg(k.kind, k.n ORDER BY k.kind) AS kinds, sum(k.n) AS n
    FROM (SELECT event_date, CASE WHEN event_type = 'pending_analysis' THEN 'photo_upload' /* profile_timeline_photo_upload_v1 */
                    ELSE coalesce(nullif(btrim(event_type), ''), 'event') END AS kind, count(*) AS n
          FROM timeline_rows
          WHERE event_date IS NOT NULL
          GROUP BY 1, 2) k
    GROUP BY k.event_date
    ORDER BY k.event_date DESC
    LIMIT 1000) d
),
timeline AS (
  SELECT (SELECT count(*) FROM timeline_rows) AS total,
         (SELECT max(created_at) FROM timeline_rows) AS as_of,
         (SELECT coalesce(sum(n), 0) FROM timeline_days) AS dated,
         (SELECT coalesce(jsonb_agg(jsonb_build_object('day', day, 'kinds', kinds) ORDER BY day DESC), '[]'::jsonb) FROM timeline_days) AS days
)
SELECT jsonb_build_object('timeline', to_jsonb(t)) FROM timeline t);
END $function$;

CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0), said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30));
CREATE TABLE public.done_check_runs (key text NOT NULL REFERENCES public.done_checks (key), run_day date NOT NULL, left_n bigint, of_n bigint);
GRANT EXECUTE ON FUNCTION public.get_vehicle_mileage_history(uuid), public.get_service_vehicles_for_org(uuid), public.vehicle_profile_read(uuid) TO anon, authenticated, service_role;
GRANT SELECT (vehicle_id, organization_id, relationship_type, status) ON public.organization_vehicles TO anon, authenticated;
GRANT SELECT (id, vehicle_id, image_url, thumbnail_url, taken_at, created_at, is_document, doc_flag, apple_ml_labels) ON public.vehicle_images TO anon, authenticated;
-- As on production: a new table in public is open to visitors until somebody closes it (pg_default_acl).
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;

-- The proof of a sale on a shop's page. The view is the live text of 2026-12-31; the table of checks it also joins and the two functions it asks are stand-ins.
CREATE TABLE public.data_validations (id uuid PRIMARY KEY, entity_type text, entity_id uuid, field_name text, field_value text, validation_source text, confidence_score integer, source_url text);
CREATE FUNCTION public.caller_manages_organization(p_organization_id uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT coalesce(auth.role() = 'service_role', false) $$;
CREATE FUNCTION public.caller_manages_tied_org_link(p_link_id uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT coalesce(auth.role() = 'service_role', false) $$;
CREATE VIEW public.sold_vehicle_proof WITH (security_barrier = true) AS
SELECT ov.id AS org_vehicle_id,
    ov.vehicle_id,
    ov.organization_id,
    ov.listing_status,
    ov.sale_date,
        CASE
            WHEN caller_manages_organization(ov.organization_id) THEN ov.sale_price
            ELSE NULL::numeric
        END AS sale_price,
    ov.relationship_type,
    ov.created_at AS marked_sold_at,
    ov.notes AS org_vehicle_notes,
    v.year,
    v.make,
    v.model,
    v.vin,
    COALESCE(el.listing_url, v.bat_auction_url, (te.metadata ->> 'bat_url'::text), v.discovery_url) AS proof_url,
    COALESCE(el.platform,
        CASE
            WHEN ((v.bat_auction_url IS NOT NULL) OR ((te.metadata ->> 'bat_url'::text) IS NOT NULL)) THEN 'bat'::text
            WHEN (v.discovery_url ~~ '%bringatrailer%'::text) THEN 'bat'::text
            WHEN (v.discovery_url ~~ '%carsandbids%'::text) THEN 'cars_and_bids'::text
            WHEN (v.discovery_url ~~ '%ebay%'::text) THEN 'ebay_motors'::text
            ELSE 'unknown'::text
        END) AS proof_platform,
    el.id AS external_listing_id,
    el.listing_status AS external_listing_status,
    el.final_price AS external_final_price,
    el.sold_at AS external_sold_at,
    el.end_date AS external_end_date,
    te.id AS timeline_event_id,
    te.event_date AS timeline_sale_date,
    te.title AS timeline_title,
    te.description AS timeline_description,
    te.cost_amount AS timeline_sale_price,
    (te.metadata ->> 'source'::text) AS timeline_source,
    (te.metadata ->> 'bat_url'::text) AS timeline_bat_url,
    (te.metadata ->> 'lot_number'::text) AS lot_number,
    ( SELECT json_agg(json_build_object('field', dv.field_name, 'value', dv.field_value, 'source', dv.validation_source, 'confidence', dv.confidence_score, 'url', dv.source_url)) AS json_agg
           FROM data_validations dv
          WHERE ((dv.entity_type = 'vehicle'::text) AND (dv.entity_id = ov.vehicle_id) AND (dv.field_name = ANY (ARRAY['sale_price'::text, 'sale_date'::text])) AND (dv.validation_source ~~ '%bat%'::text))) AS validation_proof,
        CASE
            WHEN (el.id IS NOT NULL) THEN 'external_listing'::text
            WHEN ((te.id IS NOT NULL) AND ((te.metadata ->> 'source'::text) = 'bat_import'::text)) THEN 'timeline_bat_import'::text
            WHEN (v.bat_auction_url IS NOT NULL) THEN 'vehicle_bat_url'::text
            WHEN (te.id IS NOT NULL) THEN 'timeline_event'::text
            WHEN ((ov.notes ~~ '%BaT%'::text) OR (ov.notes ~~ '%bringatrailer%'::text)) THEN 'notes_reference'::text
            ELSE 'manual_mark'::text
        END AS proof_type,
        CASE
            WHEN ((el.id IS NOT NULL) AND (el.listing_status = 'sold'::text) AND (el.final_price IS NOT NULL)) THEN 100
            WHEN ((te.id IS NOT NULL) AND ((te.metadata ->> 'source'::text) = 'bat_import'::text) AND (te.cost_amount IS NOT NULL)) THEN 90
            WHEN ((v.bat_auction_url IS NOT NULL) AND (ov.sale_price IS NOT NULL)) THEN 80
            WHEN ((te.id IS NOT NULL) AND (te.event_type = 'sale'::text)) THEN 70
            WHEN ((ov.notes ~~ '%BaT%'::text) OR (ov.notes ~~ '%bringatrailer%'::text)) THEN 60
            ELSE 50
        END AS proof_confidence
   FROM (((organization_vehicles ov
     JOIN vehicles v ON ((v.id = ov.vehicle_id)))
     LEFT JOIN external_listings el ON (((el.vehicle_id = ov.vehicle_id) AND (el.organization_id = ov.organization_id) AND (el.listing_status = 'sold'::text))))
     LEFT JOIN timeline_events te ON (((te.vehicle_id = ov.vehicle_id) AND (te.event_type = 'sale'::text))))
  WHERE ((ov.listing_status = 'sold'::text) AND (vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id) OR caller_manages_tied_org_link(ov.id)));
GRANT SELECT ON public.sold_vehicle_proof TO anon, authenticated, service_role;

-- The readers of a shop's page (get_org_page, org_vehicle_contact, user_org_relations and what they ask), of a car's work days (get_vehicle_work_sessions) and of its price
-- (vehicle_price_signal): the live texts of 2026-12-31. The tables they also read, the two map functions and the tests of a photo and of a price are stand-ins.
ALTER TABLE public.organizations ADD COLUMN latitude numeric, ADD COLUMN longitude numeric;
CREATE TABLE public.contractor_work_contributions (organization_id uuid, vehicle_id uuid REFERENCES public.vehicles (id), work_date date, contractor_user_id uuid);
CREATE TABLE public.organization_locations (organization_id uuid, latitude numeric, longitude numeric);
CREATE TABLE public.businesses (id uuid PRIMARY KEY, business_name text, business_type text, city text, state text);
CREATE TABLE public.organization_images (organization_id uuid, user_id uuid, taken_at timestamptz, created_at timestamptz);
CREATE TABLE public.image_tags (image_id uuid REFERENCES public.vehicle_images (id), tag_name text, metadata jsonb);
CREATE VIEW public.vehicle_images_public WITH (security_invoker = true) AS SELECT id, vehicle_id, image_url, taken_at, created_at FROM public.vehicle_images;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images_public) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE FUNCTION public.st_makepoint(double precision, double precision) RETURNS point LANGUAGE sql IMMUTABLE AS $$ SELECT point($1, $2) $$;
CREATE FUNCTION public.st_distancesphere(point, point) RETURNS double precision LANGUAGE sql IMMUTABLE AS $$ SELECT 111320 * sqrt(power($1[1] - $2[1], 2) + power(($1[0] - $2[0]) * cos(radians($1[1])), 2)) $$;
CREATE FUNCTION public.vehicle_sale_price_untrusted(uuid, numeric) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
GRANT SELECT (id, latitude, longitude) ON public.organizations TO anon, authenticated;
GRANT SELECT ON public.organizations TO service_role;
GRANT SELECT (id, listing_status, user_rejected, hidden_from_public, created_at) ON public.organization_vehicles TO anon, authenticated;
GRANT SELECT ON public.organization_contributors TO anon, authenticated;
GRANT SELECT (is_superseded) ON public.vehicle_images TO anon;
GRANT SELECT (is_superseded, user_id, latitude, longitude) ON public.vehicle_images TO authenticated;

CREATE OR REPLACE FUNCTION public.relation_weight(p_last timestamp with time zone, p_at timestamp with time zone DEFAULT now(), p_half_life interval DEFAULT '06:00:00'::interval)
 RETURNS double precision
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  SELECT CASE
    WHEN p_last IS NULL OR p_at IS NULL OR p_last > p_at THEN 0::double precision
    WHEN extract(epoch FROM (p_at - p_last)) / extract(epoch FROM p_half_life) > 50 THEN 0::double precision
    ELSE power(2::double precision, -extract(epoch FROM (p_at - p_last)) / extract(epoch FROM p_half_life))
  END
$function$;

CREATE OR REPLACE FUNCTION public.relation_state(p_weight double precision)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  SELECT CASE WHEN p_weight >= 0.5 THEN 'live' WHEN p_weight >= 0.0625 THEN 'stalling' ELSE 'dormant' END
$function$;

CREATE OR REPLACE FUNCTION public.org_site_photos(p_org_id uuid, p_user_id uuid, p_from timestamp with time zone, p_to timestamp with time zone, p_radius_m double precision DEFAULT 150)
 RETURNS TABLE(image_id uuid, vehicle_id uuid, taken_at timestamp with time zone, shared_with integer, vehicle_linked boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH here AS (
    SELECT ol.latitude::float8 AS lat, ol.longitude::float8 AS lon
    FROM organization_locations ol
    WHERE ol.organization_id = p_org_id AND ol.latitude IS NOT NULL AND ol.longitude IS NOT NULL
  ),
  -- other organizations' locations close enough to share a photo with this one
  others AS (
    SELECT DISTINCT o.organization_id, o.latitude::float8 AS lat, o.longitude::float8 AS lon
    FROM organization_locations o
    JOIN here h ON o.latitude BETWEEN (h.lat - 3 * p_radius_m / 111320.0)::numeric AND (h.lat + 3 * p_radius_m / 111320.0)::numeric
               AND o.longitude BETWEEN (h.lon - 3 * p_radius_m / (111320.0 * cos(radians(h.lat))))::numeric
                                   AND (h.lon + 3 * p_radius_m / (111320.0 * cos(radians(h.lat))))::numeric
    WHERE o.organization_id <> p_org_id
  ),
  -- ordered and capped so the planner walks (user_id, taken_at), never the partial GPS index
  mine AS (
    SELECT vi.id, vi.vehicle_id, vi.taken_at, vi.latitude::float8 AS lat, vi.longitude::float8 AS lon
    FROM vehicle_images vi
    WHERE vi.user_id = p_user_id AND vi.taken_at > p_from AND vi.taken_at <= p_to
      AND coalesce(vi.is_superseded, false) = false
    ORDER BY vi.taken_at DESC
    LIMIT 5000
  ),
  near AS (
    SELECT DISTINCT ON (m.id) m.*
    FROM mine m
    JOIN here h ON st_distancesphere(st_makepoint(h.lon, h.lat), st_makepoint(m.lon, m.lat)) <= p_radius_m
  )
  SELECT n.id, n.vehicle_id, n.taken_at,
         (SELECT count(DISTINCT o.organization_id)::int FROM others o
           WHERE st_distancesphere(st_makepoint(o.lon, o.lat), st_makepoint(n.lon, n.lat)) <= p_radius_m),
         n.vehicle_id IS NOT NULL AND EXISTS (
           SELECT 1 FROM organization_vehicles ov
           WHERE ov.organization_id = p_org_id AND ov.vehicle_id = n.vehicle_id
             AND coalesce(ov.user_rejected, false) = false)
  FROM near n
$function$;

CREATE OR REPLACE FUNCTION public.user_org_relations(p_user_id uuid, p_at timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH m AS (
    SELECT oc.organization_id, oc.role, oc.status, oc.start_date, oc.end_date, b.business_name, b.business_type
    FROM organization_contributors oc
    LEFT JOIN businesses b ON b.id = oc.organization_id
    WHERE oc.user_id = p_user_id
  ),
  photos AS (
    SELECT m.organization_id, sp.vehicle_id, sp.taken_at, sp.shared_with, sp.vehicle_linked
    FROM m, LATERAL org_site_photos(m.organization_id, p_user_id, p_at - interval '10 years', p_at) sp
  ),
  ev AS (
    SELECT organization_id, 'site_photo'::text AS source, taken_at AS at
    FROM photos
    WHERE shared_with = 0 OR vehicle_linked OR vehicle_id IS NULL
    UNION ALL
    SELECT oi.organization_id, 'org_image', coalesce(oi.taken_at, oi.created_at)
    FROM organization_images oi
    JOIN m USING (organization_id)
    WHERE oi.user_id = p_user_id
      AND coalesce(oi.taken_at, oi.created_at) <= p_at
    UNION ALL
    SELECT te.organization_id, 'timeline_event', (te.event_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC'
    FROM timeline_events te
    JOIN m USING (organization_id)
    WHERE te.user_id = p_user_id
      AND (te.event_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' <= p_at
    UNION ALL
    SELECT cw.organization_id, 'work', (cw.work_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC'
    FROM contractor_work_contributions cw
    JOIN m USING (organization_id)
    WHERE cw.contractor_user_id = p_user_id
      AND (cw.work_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' <= p_at
  ),
  per_source AS (
    SELECT organization_id, jsonb_object_agg(source, last_at) AS last_by_source
    FROM (SELECT organization_id, source, max(at) AS last_at FROM ev GROUP BY 1, 2) s
    GROUP BY organization_id
  ),
  per_org AS (
    SELECT
      ev.organization_id,
      max(ev.at) AS last_at,
      count(DISTINCT date_trunc('hour', ev.at)) FILTER (WHERE ev.at > p_at - interval '24 hours') AS hours_24h,
      ps.last_by_source
    FROM ev
    JOIN per_source ps USING (organization_id)
    GROUP BY ev.organization_id, ps.last_by_source
  ),
  unresolved AS (
    SELECT organization_id, count(*) AS n
    FROM photos
    WHERE shared_with > 0
      AND vehicle_id IS NOT NULL
      AND NOT vehicle_linked
      AND taken_at > p_at - interval '24 hours'
    GROUP BY organization_id
  ),
  rel AS (
    SELECT
      m.*,
      p.last_at,
      coalesce(p.hours_24h, 0) AS hours_24h,
      coalesce(p.last_by_source, '{}'::jsonb) AS last_by_source,
      coalesce(u.n, 0) AS unresolved_24h,
      relation_weight(p.last_at, p_at) AS weight
    FROM m
    LEFT JOIN per_org p USING (organization_id)
    LEFT JOIN unresolved u USING (organization_id)
  )
  SELECT jsonb_build_object(
    'as_of', p_at,
    'half_life_hours', 6,
    'dormant_below', 0.0625,
    'window_hours', 48,
    'relations', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'organization_id', r.organization_id,
        'name', r.business_name,
        'type', r.business_type,
        'role', r.role,
        'membership_status', r.status,
        'start_date', r.start_date,
        'end_date', r.end_date,
        'relation', jsonb_build_object(
          'weight', r.weight,
          'state', relation_state(r.weight),
          'last_contribution_at', r.last_at,
          'contributions_24h', r.hours_24h,
          'last_by_source', r.last_by_source,
          'unresolved_shared_site_photos_24h', r.unresolved_24h))
        ORDER BY r.weight DESC, r.last_at DESC NULLS LAST, r.start_date DESC NULLS LAST)
      FROM rel r), '[]'::jsonb))
$function$;

CREATE OR REPLACE FUNCTION public.org_vehicle_contact(p_org_id uuid, p_at timestamp with time zone DEFAULT now(), p_radius_m double precision DEFAULT 150, p_max_links integer DEFAULT 2000)
 RETURNS TABLE(vehicle_id uuid, last_at timestamp with time zone, hours_24h integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH RECURSIVE here AS (
    SELECT ol.latitude::float8 AS lat, ol.longitude::float8 AS lon
    FROM organization_locations ol
    WHERE ol.organization_id = p_org_id
      AND ol.latitude IS NOT NULL
      AND ol.longitude IS NOT NULL
    UNION
    SELECT o.latitude::float8 AS lat, o.longitude::float8 AS lon
    FROM organizations o
    WHERE o.id = p_org_id
      AND o.latitude IS NOT NULL
      AND o.longitude IS NOT NULL
  ),
  st(s) AS (
    -- each listing_status this organization uses; no location, no photo can count
    (SELECT ov.listing_status FROM organization_vehicles ov
     WHERE EXISTS (SELECT 1 FROM here) AND ov.organization_id = p_org_id AND ov.listing_status IS NOT NULL
     ORDER BY ov.listing_status LIMIT 1)
    UNION ALL
    SELECT (SELECT ov.listing_status FROM organization_vehicles ov
            WHERE ov.organization_id = p_org_id AND ov.listing_status > st.s
            ORDER BY ov.listing_status LIMIT 1)
    FROM st WHERE st.s IS NOT NULL
  ),
  links AS (
    SELECT DISTINCT l.vehicle_id
    FROM (
      SELECT n.vehicle_id
      FROM (
        SELECT x.vehicle_id, x.created_at
        FROM st CROSS JOIN LATERAL (
          SELECT ov.vehicle_id, ov.created_at
          FROM organization_vehicles ov
          WHERE ov.organization_id = p_org_id AND ov.listing_status = st.s
            AND coalesce(ov.user_rejected, false) = false
            AND ov.vehicle_id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
          ORDER BY ov.created_at DESC
          LIMIT p_max_links) x
        UNION ALL
        (SELECT ov.vehicle_id, ov.created_at
         FROM organization_vehicles ov
         WHERE EXISTS (SELECT 1 FROM here)
           AND ov.organization_id = p_org_id AND ov.listing_status IS NULL
           AND coalesce(ov.user_rejected, false) = false
           AND ov.vehicle_id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
         ORDER BY ov.created_at DESC
         LIMIT p_max_links)
      ) n
      ORDER BY n.created_at DESC
      LIMIT p_max_links
    ) l
  ),
  photos AS (
    SELECT l.vehicle_id, vi.taken_at AS at
    FROM links l
    JOIN LATERAL (
      SELECT x.taken_at, x.latitude::float8 AS lat, x.longitude::float8 AS lon
      FROM vehicle_images x
      WHERE x.vehicle_id = l.vehicle_id
        AND x.taken_at IS NOT NULL
        AND x.taken_at <= p_at
        AND coalesce(x.is_superseded, false) = false
      ORDER BY x.taken_at DESC
      LIMIT 50
    ) vi ON true
    WHERE vi.lat IS NOT NULL
      AND vi.lon IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM here h
        WHERE st_distancesphere(st_makepoint(h.lon, h.lat), st_makepoint(vi.lon, vi.lat)) <= p_radius_m
      )
  ),
  events AS (
    SELECT te.vehicle_id, (te.event_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' AS at
    FROM timeline_events te
    WHERE te.organization_id = p_org_id
      AND te.vehicle_id IS NOT NULL
      AND (te.event_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' <= p_at
    UNION ALL
    SELECT cw.vehicle_id, (cw.work_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' AS at
    FROM contractor_work_contributions cw
    WHERE cw.organization_id = p_org_id
      AND cw.vehicle_id IS NOT NULL
      AND (cw.work_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' <= p_at
  )
  SELECT
    e.vehicle_id,
    max(e.at) AS last_at,
    count(DISTINCT date_trunc('hour', e.at)) FILTER (WHERE e.at > p_at - interval '24 hours')::int AS hours_24h
  FROM (SELECT * FROM photos UNION ALL SELECT * FROM events) e
  GROUP BY e.vehicle_id
$function$;

CREATE OR REPLACE FUNCTION public.get_org_page(p_org_id uuid, p_at timestamp with time zone DEFAULT now(), p_limit integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  -- Visitors hold no grant on photo coordinates: for them contact is events plus the newest photo they may see.
  v_gps boolean := has_column_privilege('public.vehicle_images', 'latitude', 'SELECT')
                   AND has_column_privilege('public.vehicle_images', 'longitude', 'SELECT');
  v_contact jsonb;
  v_top jsonb;
  v_considered bigint;
  v_total bigint;
  v_total_is_floor boolean;
  v_near jsonb := '{}'::jsonb;
  _res jsonb;
BEGIN
  -- Two statements, not one with a switch: a statement that names a coordinate column is refused for visitors
  -- even when that part never runs.
  IF v_gps THEN
    SELECT coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) INTO v_contact
    FROM org_vehicle_contact(p_org_id, p_at) c;
  ELSE
    SELECT coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) INTO v_contact
    FROM (
      SELECT e.vehicle_id, max(e.at) AS last_at,
             count(DISTINCT date_trunc('hour', e.at)) FILTER (WHERE e.at > p_at - interval '24 hours')::int AS hours_24h
      FROM (
        SELECT te.vehicle_id, (te.event_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC' AS at
        FROM timeline_events te
        WHERE te.organization_id = p_org_id AND te.vehicle_id IS NOT NULL
        UNION ALL
        SELECT cw.vehicle_id, (cw.work_date::timestamp + interval '12 hours') AT TIME ZONE 'UTC'
        FROM contractor_work_contributions cw
        WHERE cw.organization_id = p_org_id AND cw.vehicle_id IS NOT NULL
      ) e
      WHERE e.at <= p_at
      GROUP BY e.vehicle_id
    ) c;
  END IF;

  WITH RECURSIVE st(s) AS (
    -- each listing_status this organization uses, one index probe apiece
    (SELECT ov.listing_status FROM organization_vehicles ov
     WHERE ov.organization_id = p_org_id AND ov.listing_status IS NOT NULL
     ORDER BY ov.listing_status LIMIT 1)
    UNION ALL
    SELECT (SELECT ov.listing_status FROM organization_vehicles ov
            WHERE ov.organization_id = p_org_id AND ov.listing_status > st.s
            ORDER BY ov.listing_status LIMIT 1)
    FROM st WHERE st.s IS NOT NULL
  ),
  links AS MATERIALIZED (
    SELECT n.vehicle_id, n.relationship_type, n.created_at
    FROM (
      SELECT x.* FROM st CROSS JOIN LATERAL (
        SELECT ov.vehicle_id, ov.relationship_type, ov.created_at
        FROM organization_vehicles ov
        WHERE ov.organization_id = p_org_id AND ov.listing_status = st.s
          AND coalesce(ov.user_rejected, false) = false
          AND coalesce(ov.hidden_from_public, false) = false
          AND ov.vehicle_id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
        ORDER BY ov.created_at DESC
        LIMIT 2000) x
      UNION ALL
      (SELECT ov.vehicle_id, ov.relationship_type, ov.created_at
       FROM organization_vehicles ov
       WHERE ov.organization_id = p_org_id AND ov.listing_status IS NULL
         AND coalesce(ov.user_rejected, false) = false
         AND coalesce(ov.hidden_from_public, false) = false
         AND ov.vehicle_id <> '14447ecd-293e-4203-9045-90102559c904'::uuid
       ORDER BY ov.created_at DESC
       LIMIT 2000)
    ) n
    ORDER BY n.created_at DESC
    LIMIT 2000
  ),
  shown AS MATERIALIZED (
    -- the vehicles this caller may see, before any photo is read
    SELECT DISTINCT ON (l.vehicle_id)
      l.vehicle_id, l.relationship_type, l.created_at, v.year, v.make, v.model, v.primary_image_url
    FROM links l
    JOIN vehicles v ON v.id = l.vehicle_id
    WHERE upper(coalesce(v.make, '')) <> 'UNRESOLVED'
    ORDER BY l.vehicle_id, l.created_at DESC, l.relationship_type
  ),
  contact AS MATERIALIZED (
    SELECT c.vehicle_id, c.last_at, c.hours_24h
    FROM jsonb_to_recordset(v_contact) AS c(vehicle_id uuid, last_at timestamptz, hours_24h integer)
  ),
  ranked AS MATERIALIZED (  -- otherwise the photo lookup runs once per sort key
    SELECT s.*,
      coalesce(
        c.last_at,
        (SELECT vi.taken_at
         FROM vehicle_images_public vi
         WHERE vi.vehicle_id = s.vehicle_id
           AND vi.taken_at IS NOT NULL
           AND vi.taken_at <= p_at
           AND vehicle_image_gallery_eligible(vi)
         ORDER BY vi.taken_at DESC
         LIMIT 1)
      ) AS last_at,
      coalesce(c.hours_24h, 0) AS hours_24h
    FROM shown s
    LEFT JOIN contact c ON c.vehicle_id = s.vehicle_id
  ),
  top AS (
    SELECT r.*,
      row_number() OVER (ORDER BY relation_weight(r.last_at, p_at) DESC, r.last_at DESC NULLS LAST,
                                  r.created_at DESC, r.vehicle_id) AS pos
    FROM ranked r
    ORDER BY pos
    LIMIT greatest(1, least(p_limit, 200))
  )
  SELECT
    (SELECT jsonb_agg(to_jsonb(t) ORDER BY t.pos) FROM top t),
    (SELECT count(DISTINCT l.vehicle_id) FROM links l),
    -- every vehicle this caller may see among those links; with 2,000 links there may be more behind them
    (SELECT count(*) FROM shown),
    (SELECT count(*) >= 2000 FROM links)
  INTO v_top, v_considered, v_total, v_total_is_floor;

  IF v_gps AND v_top IS NOT NULL AND EXISTS (
    SELECT 1 FROM organization_locations ol
    WHERE ol.organization_id = p_org_id AND ol.latitude IS NOT NULL AND ol.longitude IS NOT NULL
  ) THEN
    -- a cover taken at the organization's own location comes before any newer photo
    SELECT coalesce(jsonb_object_agg(t.vehicle_id, n.image_url), '{}'::jsonb) INTO v_near
    FROM (SELECT (e->>'vehicle_id')::uuid AS vehicle_id FROM jsonb_array_elements(v_top) e) t
    CROSS JOIN LATERAL (
      SELECT vi.image_url
      FROM vehicle_images vi
      WHERE vi.vehicle_id = t.vehicle_id
        AND vi.taken_at IS NOT NULL
        AND vi.latitude IS NOT NULL AND vi.longitude IS NOT NULL
        AND nullif(btrim(vi.image_url), '') IS NOT NULL
        AND vehicle_image_gallery_eligible(vi)
        AND EXISTS (
          SELECT 1 FROM organization_locations h
          WHERE h.organization_id = p_org_id
            AND abs(vi.latitude::float8 - h.latitude::float8) < 0.003
            AND abs(vi.longitude::float8 - h.longitude::float8) < 0.003)
      ORDER BY vi.taken_at DESC
      LIMIT 1
    ) n;
  END IF;

  SELECT jsonb_build_object(
    'org', (
      SELECT jsonb_build_object(
        'id', b.id,
        'name', b.business_name,
        'type', b.business_type,
        'city', b.city,
        'state', b.state)
      FROM businesses b
      WHERE b.id = p_org_id
    ),
    'as_of', p_at,
    'half_life_hours', 6,
    'dormant_below', 0.0625,
    'basis', CASE WHEN v_gps THEN jsonb_build_array('photos within 150 m of the organization''s locations') ELSE '[]'::jsonb END
      || jsonb_build_array('organization images', 'timeline events', 'contractor work'),
    'you', (
      SELECT jsonb_build_object('role', r->>'role', 'relation', r->'relation')
      FROM jsonb_array_elements(user_org_relations(auth.uid(), p_at)->'relations') r
      WHERE auth.uid() IS NOT NULL AND r->>'organization_id' = p_org_id::text
      LIMIT 1
    ),
    'vehicles', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'vehicle_id', t.vehicle_id,
        'year', t.year,
        'make', t.make,
        'model', t.model,
        'relationship_type', t.relationship_type,
        'image_url', coalesce(
          v_near->>t.vehicle_id::text,
          -- an import stamps a whole batch with one time: find the newest time, then take the batch's first photo
          (SELECT vi.image_url
           FROM vehicle_images_public vi
           WHERE vi.vehicle_id = t.vehicle_id
             AND vi.taken_at = (
               SELECT n.taken_at
               FROM vehicle_images_public n
               WHERE n.vehicle_id = t.vehicle_id
                 AND n.taken_at IS NOT NULL
                 AND vehicle_image_gallery_eligible(n)
               ORDER BY n.taken_at DESC
               LIMIT 1)
             AND vehicle_image_gallery_eligible(vi)
           LIMIT 1),
          (SELECT vi.image_url
           FROM vehicle_images_public vi
           WHERE vi.vehicle_id = t.vehicle_id
             AND vehicle_image_gallery_eligible(vi)
           ORDER BY vi.created_at DESC
           LIMIT 1),
          -- the vehicle's stored cover may be a photo the gate withholds, and a visitor's read cannot tell
          CASE WHEN v_gps THEN t.primary_image_url END
        ),
        'relation', jsonb_build_object(
          'weight', relation_weight(t.last_at, p_at),
          'state', relation_state(relation_weight(t.last_at, p_at)),
          'last_contribution_at', t.last_at,
          'contributions_24h', t.hours_24h
        )
      ) ORDER BY t.pos)
      FROM jsonb_to_recordset(v_top) AS t(vehicle_id uuid, year integer, make text, model text, relationship_type text,
        primary_image_url text, last_at timestamptz, hours_24h integer, pos bigint)
    ), '[]'::jsonb),
    'vehicles_considered', v_considered,
    'vehicles_total', v_total,
    'vehicles_total_is_floor', v_total_is_floor
  ) INTO _res;
  RETURN _res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_vehicle_work_sessions(p_vehicle_id uuid)
 RETURNS TABLE(work_date date, image_count integer, detected_work text, labor_hours numeric)
 LANGUAGE plpgsql
AS $function$
BEGIN
  RETURN QUERY
  WITH work_sessions AS (
    SELECT
      DATE(vi.taken_at) as work_date,
      COUNT(*)::integer as image_count,
      STRING_AGG(DISTINCT it.tag_name, ', ' ORDER BY it.tag_name) as detected_work
    FROM vehicle_images vi
    LEFT JOIN image_tags it ON vi.id = it.image_id
    WHERE vi.vehicle_id = p_vehicle_id
      AND vi.taken_at IS NOT NULL
      AND (it.tag_name IS NULL OR it.metadata->>'category' IN (
        'engine', 'body_panel', 'body', 'suspension', 'paint', 'interior',
        'electrical', 'brake_system', 'transmission', 'drivetrain',
        'cooling', 'fuel_system', 'exhaust', 'axle'
      ))
    GROUP BY DATE(vi.taken_at)
    HAVING COUNT(*) > 2  -- Only sessions with multiple images
  ),
  session_labor AS (
    SELECT
      ws.work_date,
      ws.image_count,
      ws.detected_work,
      COALESCE(
        (SELECT SUM(te.labor_hours)
         FROM timeline_events te
         WHERE te.vehicle_id = p_vehicle_id
           AND DATE(te.event_date) = ws.work_date
           AND te.labor_hours IS NOT NULL),
        0
      ) as labor_hours
    FROM work_sessions ws
  )
  SELECT * FROM session_labor ORDER BY work_date;
END;
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_price_signal(vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, primary_label text, primary_value numeric, anchor_label text, anchor_value numeric, delta_amount numeric, delta_pct numeric, confidence integer, sources text[], missing_fields text[], updated_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH caller AS (
  SELECT auth.uid() AS uid
),
v AS (
  -- The owner's purchase price reaches the owner only (owner rule 2026-09-28): the owner, user, creator,
  -- uploader or a contributor with access. For everyone else it is absent from the signal (no PAID label,
  -- no PURCHASE anchor, no delta or confidence from it, not listed as missing), and a private vehicle
  -- returns no row.
  SELECT
    vh.id AS vehicle_id,
    NULLIF(vh.msrp, 0) AS msrp,
    NULLIF(vh.current_value, 0) AS current_value,
    CASE WHEN ins.insider THEN NULLIF(vh.purchase_price, 0) END AS purchase_price,
    NOT ins.insider AS purchase_masked,
    NULLIF(vh.asking_price, 0) AS asking_price,
    CASE WHEN public.vehicle_sale_price_untrusted(vh.id, vh.sale_price) THEN NULL ELSE NULLIF(coalesce(vh.sale_price_usd, vh.sale_price), 0) END AS sale_price,
    vh.is_for_sale,
    vh.updated_at
  FROM vehicles vh
  CROSS JOIN caller c
  CROSS JOIN LATERAL (
    SELECT CASE WHEN c.uid IS NULL THEN false
                ELSE coalesce(c.uid IN (vh.owner_id, vh.user_id, vh.created_by_user_id, vh.uploaded_by), false)
                     OR public.vehicle_user_has_access(vh.id, c.uid) END AS insider
  ) ins
  WHERE vh.id = ANY(vehicle_ids)
    AND (coalesce(vh.is_public, false) OR ins.insider)
),
sale AS (
  SELECT DISTINCT ON (vehicle_id)
    vehicle_id,
    COALESCE(
      NULLIF(NULLIF((metadata->'what'->>'sold_price')::numeric, 0), NULL),
      NULLIF(NULLIF((metadata->'what'->>'sale_price')::numeric, 0), NULL)
    ) AS sold_price,
    event_date::timestamptz AS sold_date
  FROM vehicle_timeline_events
  WHERE vehicle_id = ANY(vehicle_ids)
    AND (event_type IN ('ownership_transfer','auction_sale','sold') OR title ILIKE 'Sold%')
    AND ((metadata->'what' ? 'sold_price') OR (metadata->'what' ? 'sale_price'))
  ORDER BY vehicle_id, event_date DESC
),
live AS (
  SELECT DISTINCT ON (vehicle_id)
    vehicle_id,
    platform,
    listing_url,
    current_bid,
    end_date,
    COALESCE(updated_at, created_at) AS ts
  FROM external_listings
  WHERE vehicle_id = ANY(vehicle_ids)
    AND listing_status = 'active'
    AND current_bid IS NOT NULL
    AND current_bid > 0
    AND (end_date IS NULL OR end_date > NOW())
  ORDER BY
    vehicle_id,
    COALESCE(end_date, 'infinity'::timestamptz) ASC,
    COALESCE(updated_at, created_at) DESC
),
base AS (
  SELECT
    v.vehicle_id,
    v.msrp,
    v.current_value,
    v.purchase_price,
    v.asking_price,
    COALESCE(v.sale_price, sale.sold_price) AS sale_price,
    v.is_for_sale,
    sale.sold_date,
    live.current_bid AS live_bid,
    live.platform AS live_platform,
    live.listing_url AS live_listing_url,
    (v.sale_price IS NOT NULL) AS vehicle_sale_exists,
    (sale.sold_price IS NOT NULL) AS event_sale_exists,
    (live.current_bid IS NOT NULL) AS live_bid_exists,
    v.purchase_masked,
    v.updated_at
  FROM v
  LEFT JOIN sale ON sale.vehicle_id = v.vehicle_id
  LEFT JOIN live ON live.vehicle_id = v.vehicle_id
),
picked AS (
  SELECT
    b.*,
    CASE
      WHEN b.sale_price IS NOT NULL THEN 'SOLD'
      WHEN b.live_bid IS NOT NULL THEN 'BID'
      WHEN b.is_for_sale IS TRUE AND b.asking_price IS NOT NULL THEN 'ASK'
      WHEN b.current_value IS NOT NULL THEN 'EST'
      WHEN b.purchase_price IS NOT NULL THEN 'PAID'
      WHEN b.msrp IS NOT NULL THEN 'MSRP'
      ELSE NULL
    END AS primary_label,
    CASE
      WHEN b.sale_price IS NOT NULL THEN b.sale_price
      WHEN b.live_bid IS NOT NULL THEN b.live_bid
      WHEN b.is_for_sale IS TRUE AND b.asking_price IS NOT NULL THEN b.asking_price
      WHEN b.current_value IS NOT NULL THEN b.current_value
      WHEN b.purchase_price IS NOT NULL THEN b.purchase_price
      WHEN b.msrp IS NOT NULL THEN b.msrp
      ELSE NULL
    END AS primary_value,
    CASE
      WHEN b.purchase_price IS NOT NULL THEN 'PURCHASE'
      WHEN b.msrp IS NOT NULL THEN 'MSRP'
      ELSE NULL
    END AS anchor_label,
    CASE
      WHEN b.purchase_price IS NOT NULL THEN b.purchase_price
      WHEN b.msrp IS NOT NULL THEN b.msrp
      ELSE NULL
    END AS anchor_value
  FROM base b
)
SELECT
  p.vehicle_id,
  p.primary_label,
  p.primary_value,
  p.anchor_label,
  p.anchor_value,
  CASE WHEN p.primary_value IS NOT NULL AND p.anchor_value IS NOT NULL THEN p.primary_value - p.anchor_value END AS delta_amount,
  CASE WHEN p.primary_value IS NOT NULL AND p.anchor_value IS NOT NULL AND p.anchor_value <> 0 THEN ((p.primary_value - p.anchor_value)/p.anchor_value)*100 END AS delta_pct,
  GREATEST(
    0,
    (CASE
      WHEN p.primary_label = 'SOLD' THEN 40
      WHEN p.primary_label = 'BID' THEN 30
      WHEN p.primary_label IN ('ASK','EST') THEN 25
      ELSE 0
    END)
    + (CASE WHEN p.purchase_price IS NOT NULL THEN 10 ELSE 0 END)
    + (CASE WHEN p.msrp IS NOT NULL THEN 5 ELSE 0 END)
    + (CASE WHEN p.sold_date IS NOT NULL AND p.sold_date > NOW() - INTERVAL '365 days' THEN 10 ELSE 0 END)
  ) AS confidence,
  ARRAY_REMOVE(ARRAY[
    CASE WHEN p.vehicle_sale_exists THEN 'vehicles.sale_price'::text END,
    CASE WHEN p.event_sale_exists THEN 'vehicle_timeline_events.sale'::text END,
    CASE WHEN p.live_bid_exists THEN 'external_listings.current_bid'::text END,
    CASE WHEN p.is_for_sale IS TRUE AND p.asking_price IS NOT NULL THEN 'vehicles.asking_price'::text END,
    CASE WHEN p.current_value IS NOT NULL THEN 'vehicles.current_value'::text END,
    CASE WHEN p.purchase_price IS NOT NULL THEN 'vehicles.purchase_price'::text END,
    CASE WHEN p.msrp IS NOT NULL THEN 'vehicles.msrp'::text END
  ], NULL) AS sources,
  ARRAY_REMOVE(ARRAY[
    CASE WHEN p.purchase_price IS NULL AND NOT p.purchase_masked THEN 'purchase_price'::text END,
    CASE WHEN p.msrp IS NULL THEN 'msrp'::text END,
    CASE WHEN p.live_bid IS NULL THEN 'live_bid'::text END,
    CASE WHEN p.is_for_sale IS TRUE AND p.asking_price IS NULL THEN 'asking_price'::text END,
    CASE WHEN p.current_value IS NULL THEN 'current_value'::text END
  ], NULL) AS missing_fields,
  COALESCE(p.updated_at, NOW()) AS updated_at
FROM picked p;
END;
$function$;

REVOKE ALL ON FUNCTION public.vehicle_price_signal(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_price_signal(uuid[]) TO anon, authenticated, service_role;
