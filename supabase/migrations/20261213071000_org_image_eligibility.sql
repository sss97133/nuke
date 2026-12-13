-- A trusted organization link admits ordinary gallery images, not the owner's private evidence.
-- Keep #3969/#3971, existing parent and independent paths, and every function ACL. No storage changes.
-- Rehearsal: scripts/ci/run-db-contracts.sh test_org_image_eligibility.sql (PG17).
BEGIN;
SET LOCAL search_path = public, pg_temp;
-- Keep any shorter caller limits. No media or image-row backfill.
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 900 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $repair$
DECLARE
  org_filter constant text := 'p.policyname = ''Organization members can view org vehicle images''';
  all_filter constant text := 'p.cmd IN (''SELECT'', ''ALL'')';
  org_readers constant text[] := ARRAY['work_order_evidence_image_visible(uuid,uuid)', 'vehicle_card_images(uuid[])',
    'get_vehicle_profile_data(uuid)', 'caller_manages_tied_org_link(uuid)', 'user_associated_vehicle_ids(uuid)'];
  all_readers constant text[] := ARRAY['get_image_deep_analysis(uuid)', 'intake_live_state(integer,integer)',
    'listing_work_plan_read(uuid)', 'vehicle_image_cover_class(uuid)', 'vehicle_image_scan_metadata(uuid)',
    'vehicle_deep_reading_feed(uuid, timestamp with time zone, integer, uuid)'];
  org_hash text;
  all_hash text;
  r record;
  d text;
  done boolean;
BEGIN
  SELECT policy_hash INTO STRICT org_hash FROM public.private_row_policy_hash('vehicle_images',org_filter);
  SELECT policy_hash INTO STRICT all_hash FROM public.private_row_policy_hash('vehicle_images',all_filter);
  done := org_hash = '69f8b51fad498741a67158c979fa1478' AND all_hash = 'a00f03c1d06d68b7ab1dcbd1b6a905e8';
  IF done IS NOT TRUE AND (org_hash IS DISTINCT FROM '5294ed44f4d29e6d2e51225209975cb4'
                       OR all_hash IS DISTINCT FROM 'd00a311fd7235bb19240f3fd812493c4') THEN
    RAISE EXCEPTION 'Vehicle image policies changed. Reconcile before editing.';
  END IF;

  -- Never refresh an unknown, missing or already stale reader registration. Keep the live-hash trigger on.
  PERFORM 1 FROM public.private_row_policy_copies WHERE relation='vehicle_images' AND active FOR UPDATE;
  IF NOT EXISTS (SELECT FROM pg_trigger WHERE tgrelid='public.private_row_policy_copies'::regclass
      AND tgfoid='public.private_row_policy_copy_hash_live()'::regprocedure AND tgenabled IN ('O','A'))
    OR (SELECT count(*) <> cardinality(org_readers)+cardinality(all_readers)
        OR NOT bool_and((policy_filter=org_filter AND reader=ANY(org_readers) AND recorded_hash=org_hash)
                     OR (policy_filter=all_filter AND reader=ANY(all_readers) AND recorded_hash=all_hash))
        FROM public.private_row_policy_copies WHERE relation='vehicle_images' AND active) THEN
    RAISE EXCEPTION 'Review vehicle image copy registry and guard before editing';
  END IF;

  -- Pin the reviewed bodies. A concurrent profile rewrite needs joint review, never a blind splice.
  FOR r IN SELECT * FROM (VALUES
    ('public.vehicle_user_has_access(uuid,uuid)', 'cb229a0066b58aebca64d70c97ccae94', NULL),
    ('public.organization_vehicle_link_grants(uuid,uuid)', 'ed6417e580ada42e9c73c840bbe477df', NULL),
    ('public.vehicle_image_gallery_eligible(public.vehicle_images)', '6789186d57fa52bb4770a2fe3c355647', NULL),
    ('public.work_order_evidence_image_visible(uuid,uuid)', '89ec47f09439c62d0f1791d4135b2415', '0f7a89bf50e56e85527bed82f120fd74'),
    ('public.vehicle_card_images(uuid[])', '6d308290110dfb3256c93048672eb5bd', '6b95fff6b19d9f93793dcb133de8b18a'),
    ('public.get_vehicle_profile_data(uuid)', '8330c522661065be02f8cd65f03c4497', '3f9afafaf04a8ec643667811e5da7150')
  ) t(fn,before_hash,after_hash) LOOP
    IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=r.fn::regprocedure)
      IS DISTINCT FROM (CASE WHEN done THEN coalesce(r.after_hash,r.before_hash) ELSE r.before_hash END) THEN
      RAISE EXCEPTION 'Reconcile changed reader %',r.fn;
    END IF;
  END LOOP;
  IF done THEN RETURN; END IF;

  -- Attach the content check only to the member grant. Preserve the active-member CASE around
  -- the stamp/linker check and avoid running gallery logic for unrelated viewers.
  ALTER POLICY "Organization members can view org vehicle images" ON public.vehicle_images
    USING (CASE WHEN EXISTS (
      SELECT 1 FROM public.organization_vehicles ov
      JOIN public.organization_contributors oc ON oc.organization_id=ov.organization_id
      WHERE ov.vehicle_id=vehicle_images.vehicle_id AND oc.user_id=(SELECT auth.uid()) AND oc.status='active'
        AND CASE WHEN oc.status='active' THEN public.organization_vehicle_link_grants(ov.vehicle_id,ov.linked_by_user_id)
                 ELSE false END
    ) THEN is_sensitive IS NOT TRUE AND public.vehicle_image_gallery_eligible(vehicle_images)
      ELSE false END);

  -- The gallery predicate includes caller-specific privacy. The actual work readers pass auth.uid().
  d := pg_get_functiondef('public.work_order_evidence_image_visible(uuid,uuid)'::regprocedure);
  d := replace(d, 'OR EXISTS (SELECT 1 FROM public.organization_vehicles ov',
    'OR (p_viewer = (SELECT auth.uid()) AND vi.is_sensitive IS NOT TRUE
          AND public.vehicle_image_gallery_eligible(vi)
          AND EXISTS (SELECT 1 FROM public.organization_vehicles ov');
  d := replace(d, '/* org_link_reads_tied_linker_v1 */)', '/* org_link_reads_tied_linker_v1 */))');
  EXECUTE d;

  -- Separate actual vehicle ownership from membership in BOTH primary and fallback branches.
  d := pg_get_functiondef('public.vehicle_card_images(uuid[])'::regprocedure);
  d := replace(d, 'OR v.owner_id = me.uid
              OR EXISTS', 'OR v.owner_id = me.uid
           )) AS mine,
           (me.uid IS NOT NULL AND EXISTS');
  d := replace(d, '/* org_link_reads_tied_linker_v1 */)
           )) AS mine', '/* org_link_reads_tied_linker_v1 */)
           ) AS org_member');
  d := replace(d, 'AND (veh.mine OR i.user_id = veh.uid',
    'AND (veh.mine OR i.user_id = veh.uid
             OR (veh.org_member AND i.is_sensitive IS NOT TRUE AND public.vehicle_image_gallery_eligible(i))');
  EXECUTE d;

  -- v_insider includes an organization arm even if v_org_member is false. Keep the original
  -- parent/redirect gate and every non-image use of v_insider. For images alone, retain its
  -- independent witnesses, including overlapping grants. Derive them once per profile from the
  -- pinned access function above, excluding only its last (organization) EXISTS.
  d := pg_get_functiondef('public.get_vehicle_profile_data(uuid)'::regprocedure);
  d := replace(d, '  v_org_member boolean;', '  v_image_insider boolean := false;
  v_org_member boolean;');
  d := replace(d, '  v_org_member :=', '  IF v_insider THEN
    v_image_insider := v_service OR (' ||
    (SELECT replace(split_part(split_part(prosrc,'RETURN (',2),
                   '    OR EXISTS (SELECT 1 FROM public.organization_vehicles ov',1),'p_user_id','v_uid')
     FROM pg_proc WHERE oid='public.vehicle_user_has_access(uuid,uuid)'::regprocedure) ||
    '    ));
  END IF;

  v_org_member :=');
  d := replace(d, 'AND (v_insider OR v_org_member
               OR COALESCE(is_sensitive, false) = false
               OR user_id = v_uid)',
    'AND (v_image_insider OR user_id = v_uid
               OR (((v_public AND v_redirect IS NULL) OR v_org_member) AND is_sensitive IS NOT TRUE))');
  EXECUTE d;

  -- #3971 registers two other link-only consumers. The six whole-policy copies use
  -- their own viewer-tie rules, not this permissive member grant. Do not change those rules.
  SELECT policy_hash INTO STRICT org_hash FROM public.private_row_policy_hash('vehicle_images',org_filter);
  SELECT policy_hash INTO STRICT all_hash FROM public.private_row_policy_hash('vehicle_images',all_filter);
  IF org_hash IS DISTINCT FROM '69f8b51fad498741a67158c979fa1478' OR all_hash IS DISTINCT FROM 'a00f03c1d06d68b7ab1dcbd1b6a905e8'
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.work_order_evidence_image_visible(uuid,uuid)'::regprocedure)
          IS DISTINCT FROM '0f7a89bf50e56e85527bed82f120fd74'
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.vehicle_card_images(uuid[])'::regprocedure)
          IS DISTINCT FROM '6b95fff6b19d9f93793dcb133de8b18a'
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.get_vehicle_profile_data(uuid)'::regprocedure)
          IS DISTINCT FROM '3f9afafaf04a8ec643667811e5da7150' THEN
    RAISE EXCEPTION 'Unexpected policy or reader edit; rolling back';
  END IF;
  UPDATE public.private_row_policy_copies
    SET recorded_hash=CASE policy_filter WHEN org_filter THEN org_hash ELSE all_hash END,
        recorded_at=now(), note=note || ' | 20261213071000: reviewed organization image eligibility; independent viewer ties unchanged'
    WHERE relation='vehicle_images' AND active
      AND ((policy_filter=org_filter AND reader=ANY(org_readers))
        OR (policy_filter=all_filter AND reader=ANY(all_readers)));
END
$repair$;
COMMIT;
