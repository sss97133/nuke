-- A builder's explicit publication on one vehicle, including each replacement and withdrawal.
-- vehicle_builds is the private project ledger. This relation contains only the text the
-- builder chose to publish. A local draft, source documents, and financials never enter it.
BEGIN;
SET LOCAL lock_timeout = '3s';

-- The vehicles foreign key needs SHARE ROW EXCLUSIVE on vehicles, and writers there hold row locks for up to ~45 s
-- (2026-12-03 01:45Z and 02:17Z deploys refused at this statement on the 3 s lock_timeout). Retry the 3 s wait in a
-- subtransaction, 20 times 1 s apart (~80 s, inside the 120 s deploy budget), so it lands between long writes instead of
-- queueing every writer behind one long wait.
DO $retry$
DECLARE
  attempt integer;
BEGIN
  FOR attempt IN 1..20 LOOP
    BEGIN
      EXECUTE $ddl$
CREATE TABLE public.vehicle_working_concept_revisions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  author_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  previous_revision_id uuid,
  title text,
  brief text,
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT concept_revision_shape CHECK (
    (title IS NULL AND brief IS NULL AND previous_revision_id IS NOT NULL)
    OR (title IS NOT NULL AND brief IS NOT NULL AND length(btrim(title)) BETWEEN 1 AND 160
        AND brief ~ '[^[:space:]]' AND octet_length(brief) <= 65536)
  ),
  UNIQUE (vehicle_id, author_id, id),
  FOREIGN KEY (vehicle_id, author_id, previous_revision_id)
    REFERENCES public.vehicle_working_concept_revisions(vehicle_id, author_id, id),
  UNIQUE NULLS NOT DISTINCT (vehicle_id, author_id, previous_revision_id)
)
$ddl$;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      RAISE NOTICE 'vehicle_working_concept_revisions: lock wait % of 20 timed out', attempt;
      PERFORM pg_sleep(1);
    END;
  END LOOP;
  RAISE EXCEPTION 'vehicle_working_concept_revisions: no 3 s gap in writes on vehicles after 20 tries' USING ERRCODE = '55P03';
END
$retry$;

COMMENT ON TABLE public.vehicle_working_concept_revisions IS
  'One immutable, signed-in publication action per vehicle and builder. A successor replaces its predecessor; an empty successor withdraws. Only current public proposals are readable through vehicle_working_concepts.';
ALTER TABLE public.vehicle_working_concept_revisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_working_concept_revisions FROM PUBLIC, anon, authenticated, service_role;

-- Roles here establish the right to present one's own proposal, not to edit the vehicle.
-- An ordinary account can request a pending contributor role but cannot grant itself an
-- active role on another person's vehicle (insert_self_contributor/update_self_contributor).
CREATE FUNCTION public.vehicle_working_concept_author(p_vehicle_id uuid, p_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
  SELECT p_user_id IS NOT NULL AND (
    public.vehicle_verified_owner(p_user_id, p_vehicle_id)
    OR EXISTS (
      SELECT 1 FROM public.vehicle_contributors c
      WHERE c.vehicle_id = p_vehicle_id AND c.user_id = p_user_id AND c.status = 'active'
        AND c.role IN ('owner', 'co_owner', 'restorer')
        AND (c.start_date IS NULL OR c.start_date <= CURRENT_DATE)
        AND (c.end_date IS NULL OR c.end_date >= CURRENT_DATE)
    )
  )
$$;
REVOKE ALL ON FUNCTION public.vehicle_working_concept_author(uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.vehicle_working_concepts(p_vehicle_id uuid, p_summary_only boolean DEFAULT false)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  WITH subject AS (
    SELECT v.id FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.is_public IS TRUE
      AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND coalesce(v.status, '') NOT IN ('deleted','merged','rejected','duplicate')
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), heads AS (
    SELECT r.* FROM public.vehicle_working_concept_revisions r
    WHERE r.vehicle_id = p_vehicle_id AND NOT EXISTS (
      SELECT 1 FROM public.vehicle_working_concept_revisions n
      WHERE n.vehicle_id = r.vehicle_id AND n.author_id = r.author_id AND n.previous_revision_id = r.id
    )
  ), viewer AS (
    SELECT auth.uid() AS id WHERE NOT coalesce((auth.jwt()->>'is_anonymous')::boolean, false)
  )
  SELECT jsonb_build_object(
    'can_publish', EXISTS (SELECT 1 FROM subject, viewer WHERE public.vehicle_working_concept_author(subject.id, viewer.id)),
    'own_head', (SELECT jsonb_build_object('id', h.id, 'published', h.brief IS NOT NULL)
                 FROM heads h JOIN viewer ON viewer.id = h.author_id),
    'proposals', coalesce((
      SELECT jsonb_agg(jsonb_build_object('id', h.id, 'title', h.title)
        || CASE WHEN p_summary_only THEN '{}'::jsonb ELSE jsonb_build_object(
          'brief', h.brief, 'published_at', h.recorded_at,
          'brief_sha256', encode(sha256(convert_to(h.brief, 'UTF8')), 'hex'),
          'public_author_id', profile.id, 'public_author_name', profile.username
        ) END ORDER BY h.recorded_at DESC, h.id)
      FROM heads h JOIN subject ON subject.id = h.vehicle_id
      LEFT JOIN public.profiles profile ON profile.id = h.author_id AND profile.is_public IS TRUE
      WHERE h.brief IS NOT NULL AND public.vehicle_working_concept_author(h.vehicle_id, h.author_id)
    ), '[]'::jsonb)
  )
$$;
REVOKE ALL ON FUNCTION public.vehicle_working_concepts(uuid,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_working_concepts(uuid,boolean) TO anon, authenticated;

CREATE FUNCTION public.publish_vehicle_working_concept(
  p_vehicle_id uuid, p_expected_author uuid, p_expected_revision uuid, p_title text, p_brief text, p_withdraw boolean
) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  author uuid := auth.uid();
  current_head public.vehicle_working_concept_revisions%ROWTYPE;
  written uuid;
BEGIN
  IF author IS NULL OR author IS DISTINCT FROM p_expected_author OR coalesce((auth.jwt()->>'is_anonymous')::boolean, false) THEN
    RAISE EXCEPTION 'Sign in to publish a working concept' USING ERRCODE = '42501';
  END IF;
  IF p_withdraw IS NULL OR (p_withdraw AND (p_title IS NOT NULL OR p_brief IS NOT NULL))
     OR (NOT p_withdraw AND (p_title IS NULL OR p_brief IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 160
         OR p_brief !~ '[^[:space:]]' OR octet_length(p_brief) > 65536)) THEN
    RAISE EXCEPTION 'Provide a title and a brief up to 64 KiB, or withdraw the existing proposal' USING ERRCODE = '22023';
  END IF;
  IF NOT p_withdraw AND NOT EXISTS (
    SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL
      AND coalesce(v.status, '') NOT IN ('deleted','merged','rejected','duplicate')
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item' AND public.vehicle_working_concept_author(v.id, author)
  ) THEN RAISE EXCEPTION 'Publication unavailable for this vehicle' USING ERRCODE = '42501'; END IF;

  SELECT r.* INTO current_head FROM public.vehicle_working_concept_revisions r
  WHERE r.vehicle_id = p_vehicle_id AND r.author_id = author AND NOT EXISTS (
    SELECT 1 FROM public.vehicle_working_concept_revisions n
    WHERE n.vehicle_id = r.vehicle_id AND n.author_id = r.author_id AND n.previous_revision_id = r.id
  );
  IF current_head.id IS NOT NULL AND current_head.previous_revision_id IS NOT DISTINCT FROM p_expected_revision
     AND current_head.title IS NOT DISTINCT FROM p_title AND current_head.brief IS NOT DISTINCT FROM p_brief THEN
    RETURN current_head.id; -- safe retry after a lost response
  END IF;
  IF current_head.id IS DISTINCT FROM p_expected_revision THEN
    RAISE EXCEPTION 'The concept changed; reload the current revision' USING ERRCODE = '40001';
  END IF;
  IF p_withdraw AND current_head.brief IS NULL THEN
    RAISE EXCEPTION 'There is no published proposal to withdraw' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.vehicle_working_concept_revisions(vehicle_id,author_id,previous_revision_id,title,brief)
    VALUES (p_vehicle_id,author,p_expected_revision,p_title,p_brief) RETURNING id INTO written;
  RETURN written;
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'The concept changed; reload the current revision' USING ERRCODE = '40001';
END
$$;
REVOKE ALL ON FUNCTION public.publish_vehicle_working_concept(uuid,uuid,uuid,text,text,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.publish_vehicle_working_concept(uuid,uuid,uuid,text,text,boolean) TO authenticated;

COMMIT;
