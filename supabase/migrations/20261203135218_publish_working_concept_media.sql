-- A builder explicitly publishes one immutable edition of each illustration or booklet
-- on their current concept revision. Uploads in the private document bucket stay private
-- until the author binds the exact object. Revising or withdrawing the concept hides them.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '10s';

DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM storage.buckets WHERE id='user-documents' AND public IS FALSE) THEN
    RAISE EXCEPTION 'Expected the private user-documents bucket';
  END IF;
END $$;

CREATE TABLE public.vehicle_working_concept_media_publications (
  revision_id uuid NOT NULL REFERENCES public.vehicle_working_concept_revisions(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('exterior','diagram','booklet')),
  object_id uuid NOT NULL,
  object_version text,
  sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  byte_count integer NOT NULL CHECK (byte_count BETWEEN 1 AND 16777216),
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (revision_id,role)
);
ALTER TABLE public.vehicle_working_concept_media_publications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.vehicle_working_concept_media_publications FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.publish_vehicle_working_concept_media(p_vehicle_id uuid, p_revision_id uuid, p_role text, p_sha256 text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  author uuid := auth.uid();
  src storage.objects%ROWTYPE;
  content_type text;
  extension text;
  bytes integer;
BEGIN
  IF author IS NULL OR coalesce((auth.jwt()->>'is_anonymous')::boolean,false)
     OR NOT EXISTS (SELECT FROM public.vehicle_working_concept_revisions r
         WHERE r.id=p_revision_id AND r.vehicle_id=p_vehicle_id AND r.author_id=author)
     OR NOT ((public.vehicle_working_concepts(p_vehicle_id,true)->'proposals')
                @> jsonb_build_array(jsonb_build_object('id',p_revision_id))) THEN
    RAISE EXCEPTION 'Sign in as the author of the current public concept' USING ERRCODE='42501';
  END IF;
  IF p_role IS NULL OR p_role NOT IN ('exterior','diagram','booklet')
     OR p_sha256 IS NULL OR p_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Invalid concept media role or SHA-256' USING ERRCODE='22023';
  END IF;
  content_type := CASE WHEN p_role='booklet' THEN 'application/pdf' ELSE 'image/png' END;
  extension := CASE WHEN p_role='booklet' THEN '.pdf' ELSE '.png' END;
  SELECT o.* INTO src FROM storage.objects o
    WHERE o.bucket_id='user-documents' AND o.archived_at IS NULL AND o.is_delete_marker IS NOT TRUE
      AND o.name COLLATE "C" = (author::text||'/working-concepts/'||p_vehicle_id||'/'||p_revision_id||'/'||p_role||extension)
      AND o.owner_id=author::text AND o.metadata->>'mimetype'=content_type;
  IF src.id IS NULL OR (src.metadata->>'size') IS NULL OR (src.metadata->>'size') !~ '^[1-9][0-9]{0,7}$' THEN
    RAISE EXCEPTION 'Upload the matching PNG or PDF from your own account first' USING ERRCODE='22023';
  END IF;
  bytes := (src.metadata->>'size')::integer;
  IF bytes > 16777216 THEN RAISE EXCEPTION 'Concept media exceeds 16 MiB' USING ERRCODE='22023'; END IF;

  INSERT INTO public.vehicle_working_concept_media_publications (revision_id,role,object_id,object_version,sha256,byte_count)
    VALUES (p_revision_id,p_role,src.id,src.version,p_sha256,bytes)
    ON CONFLICT (revision_id,role) DO NOTHING;
  IF NOT EXISTS (SELECT FROM public.vehicle_working_concept_media_publications m
     WHERE m.revision_id=p_revision_id AND m.role=p_role AND m.object_id=src.id
       AND m.object_version IS NOT DISTINCT FROM src.version AND m.sha256=p_sha256 AND m.byte_count=bytes) THEN
    RAISE EXCEPTION 'Publish a new concept revision to replace an existing attachment' USING ERRCODE='40001';
  END IF;
  RETURN true;
END $$;
REVOKE ALL ON FUNCTION public.publish_vehicle_working_concept_media(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.publish_vehicle_working_concept_media(uuid,uuid,text,text) TO authenticated;

-- Only the server may resolve the private object path. The same current-head
-- check runs for the public manifest and for every uncached byte request.
CREATE FUNCTION public.vehicle_working_concept_media_sources(p_vehicle_id uuid,p_revision_id uuid)
RETURNS TABLE(role text,sha256 text,byte_count integer,content_type text,object_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT m.role,m.sha256,m.byte_count,o.metadata->>'mimetype',o.name
  FROM public.vehicle_working_concept_revisions r
  JOIN public.vehicle_working_concept_media_publications m ON m.revision_id=r.id
  JOIN storage.objects o ON o.id=m.object_id
  WHERE r.vehicle_id=p_vehicle_id AND r.id=p_revision_id
    AND (public.vehicle_working_concepts(p_vehicle_id,true)->'proposals')
        @> jsonb_build_array(jsonb_build_object('id',p_revision_id))
    AND o.bucket_id='user-documents' AND o.owner_id=r.author_id::text
    AND o.archived_at IS NULL AND o.is_delete_marker IS NOT TRUE
    AND o.version IS NOT DISTINCT FROM m.object_version
    AND o.metadata->>'size'=m.byte_count::text
    AND o.metadata->>'mimetype'=CASE WHEN m.role='booklet' THEN 'application/pdf' ELSE 'image/png' END
    AND o.name=r.author_id::text||'/working-concepts/'||r.vehicle_id||'/'||r.id||'/'||m.role||
          CASE WHEN m.role='booklet' THEN '.pdf' ELSE '.png' END
$$;
REVOKE ALL ON FUNCTION public.vehicle_working_concept_media_sources(uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_working_concept_media_sources(uuid,uuid) TO service_role;

CREATE FUNCTION public.vehicle_working_concept_media(p_vehicle_id uuid,p_revision_id uuid)
RETURNS TABLE(role text,sha256 text,byte_count integer,content_type text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT m.role,m.sha256,m.byte_count,m.content_type
  FROM public.vehicle_working_concept_media_sources(p_vehicle_id,p_revision_id) m
  ORDER BY CASE m.role WHEN 'exterior' THEN 1 WHEN 'diagram' THEN 2 ELSE 3 END
$$;
REVOKE ALL ON FUNCTION public.vehicle_working_concept_media(uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_working_concept_media(uuid,uuid) TO anon, authenticated;
COMMIT;
