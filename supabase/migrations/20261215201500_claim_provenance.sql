-- Rule 2: every field_evidence claim carries its place in a provenance chain.
--   provenance_role  observed | asserted | copied | inferred (claim_provenance_role)
--   derived_from     the field_evidence claim a copied/inferred claim came from (existence checked at write time)
--   derived_from_source  or the artifact/source it came from when it is not a claim (vehicle_images:<id>, a URL, an observation_sources slug)
-- Write-time, new rows only (no scan, no VALIDATE of the 11M existing rows):
--   * every source_type has a field_evidence_source_type_map row. An unknown type is registered as a provisional
--     map row (mapped_by = field_evidence_provenance_guard) instead of failing the writer, because auto_collect_field_evidence
--     writes from a trigger on vehicles and would otherwise fail vehicle updates. field_evidence_unmapped_source_types()
--     now reports provisional rows, so the hourly assay (cron 870) keeps failing until a person or agent maps them.
--   * provenance_role defaults from the map; a copied/inferred default needs a derivable source or stays NULL (never guessed).
--   * an explicit copied/inferred row without derived_from or derived_from_source is rejected.
-- field_evidence_independent_confirmations() counts distinct origins, not rows, and resolves unbackfilled rows from the map
-- at read time, so it is correct before the backfill finishes. The backfill (cron field-evidence-provenance-backfill) walks
-- the heap by ctid page range, one small batch a minute, skips ticks under load, and unschedules itself when done.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

DO $$ BEGIN
  IF to_regtype('public.claim_provenance_role') IS NULL THEN
    CREATE TYPE public.claim_provenance_role AS ENUM ('observed', 'asserted', 'copied', 'inferred');
  END IF;
END $$;
COMMENT ON TYPE public.claim_provenance_role IS
  'observed: the writer read the artifact itself (a photo, a plate). asserted: a publisher stated it (listing, document, user). copied: repeated from another source (copied_via). inferred: computed from other claims or artifacts (decode, rule, AI). Copies and inferences are never independent confirmations.';

ALTER TABLE public.field_evidence
  ADD COLUMN IF NOT EXISTS provenance_role public.claim_provenance_role,
  ADD COLUMN IF NOT EXISTS derived_from uuid,
  ADD COLUMN IF NOT EXISTS derived_from_source text;
COMMENT ON COLUMN public.field_evidence.provenance_role IS 'Rule 2. NULL = not yet classified (pre-backfill, or a system/test source). Set by the writer or defaulted from field_evidence_source_type_map.provenance_role by trg field_evidence_provenance.';
COMMENT ON COLUMN public.field_evidence.derived_from IS 'Rule 2. The field_evidence.id this copied/inferred claim was derived from. Checked to exist at write time (no FK, so no validation scan).';
COMMENT ON COLUMN public.field_evidence.derived_from_source IS 'Rule 2. The non-claim origin of a copied/inferred claim: vehicle_images:<id>, vehicle_documents:<id>, a URL, or an observation_sources slug.';

ALTER TABLE public.field_evidence_source_type_map ADD COLUMN IF NOT EXISTS provenance_role public.claim_provenance_role;
COMMENT ON COLUMN public.field_evidence_source_type_map.provenance_role IS 'Rule 2. Default provenance_role for new claims of this source_type. NULL for system/test/provisional types.';
UPDATE public.field_evidence_source_type_map SET provenance_role = CASE
    WHEN copied_via IS NOT NULL THEN 'copied'
    WHEN method IN ('listing_page', 'structured_feed', 'user_input', 'document_read') THEN 'asserted'
    WHEN method = 'image_read' THEN 'observed'
    WHEN method IN ('ai_extraction', 'rule_parse', 'derived', 'decode') THEN 'inferred'
  END::public.claim_provenance_role
WHERE provenance_role IS NULL AND mapped_by IS DISTINCT FROM 'field_evidence_provenance_guard';

-- The artifact a claim points at, read from its own row. Shared by the write trigger, the backfill and the read function.
CREATE OR REPLACE FUNCTION public.field_evidence_artifact_ref(p_document_id uuid, p_qb_transaction_id uuid, p_build_manifest_id uuid, p_raw jsonb)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT coalesce(
    'vehicle_documents:' || p_document_id::text,
    'qb_transactions:' || p_qb_transaction_id::text,
    'build_manifests:' || p_build_manifest_id::text,
    'vehicle_images:' || coalesce(nullif(p_raw ->> 'image_id', ''), nullif(p_raw ->> 'photo_id', '')),
    nullif(coalesce(p_raw ->> 'source_url', p_raw ->> 'listing_url'), ''))
$f$;

-- The role a claim gets when its writer did not set one: the map default, except that copied/inferred needs a derivable origin.
CREATE OR REPLACE FUNCTION public.field_evidence_default_role(p_map_role public.claim_provenance_role, p_artifact_ref text)
RETURNS public.claim_provenance_role LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT CASE WHEN p_map_role IN ('copied', 'inferred') AND p_artifact_ref IS NULL THEN NULL ELSE p_map_role END
$f$;

CREATE OR REPLACE FUNCTION public.field_evidence_provenance()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $f$
DECLARE
  v_map_role public.claim_provenance_role;
  v_ref text;
BEGIN
  SELECT m.provenance_role INTO v_map_role FROM public.field_evidence_source_type_map m WHERE m.raw_source_type = NEW.source_type;
  IF NOT FOUND THEN
    INSERT INTO public.field_evidence_source_type_map (raw_source_type, method, artifact_kind, basis, mapped_by)
    VALUES (NEW.source_type,
            CASE WHEN NEW.source_type ~ '_listing$' THEN 'listing_page' ELSE 'unknown' END,
            CASE WHEN NEW.source_type ~ '_listing$' THEN 'listing' ELSE 'internal' END,
            'provisional: registered at write time by field_evidence_provenance; map observation_source_slug, method, artifact_kind and provenance_role, then set mapped_by',
            'field_evidence_provenance_guard')
    ON CONFLICT (raw_source_type) DO NOTHING;
  END IF;
  IF TG_OP = 'UPDATE' THEN RETURN NEW; END IF;

  IF NEW.provenance_role IS NULL THEN
    v_ref := public.field_evidence_artifact_ref(NEW.document_id, NEW.qb_transaction_id, NEW.build_manifest_id, NEW.raw_extraction_data);
    NEW.provenance_role := public.field_evidence_default_role(v_map_role, v_ref);
    IF NEW.provenance_role IN ('copied', 'inferred') AND NEW.derived_from IS NULL THEN
      NEW.derived_from_source := coalesce(NEW.derived_from_source, v_ref);
    END IF;
  ELSIF NEW.provenance_role IN ('copied', 'inferred') AND NEW.derived_from IS NULL AND NEW.derived_from_source IS NULL THEN
    RAISE EXCEPTION 'field_evidence: a % claim needs derived_from (the source claim) or derived_from_source (the source artifact or slug)', NEW.provenance_role
      USING ERRCODE = 'check_violation';
  END IF;

  IF NEW.derived_from IS NOT NULL THEN
    IF NEW.derived_from = NEW.id OR NOT EXISTS (SELECT 1 FROM public.field_evidence s WHERE s.id = NEW.derived_from) THEN
      RAISE EXCEPTION 'field_evidence.derived_from % is not an existing other claim', NEW.derived_from USING ERRCODE = 'foreign_key_violation';
    END IF;
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION public.field_evidence_provenance() FROM PUBLIC;

DROP TRIGGER IF EXISTS field_evidence_provenance ON public.field_evidence;
CREATE TRIGGER field_evidence_provenance BEFORE INSERT OR UPDATE OF source_type ON public.field_evidence
  FOR EACH ROW EXECUTE FUNCTION public.field_evidence_provenance();

-- Provisional map rows count as unmapped, so cron 870 keeps alerting until they are reviewed.
CREATE OR REPLACE FUNCTION public.field_evidence_unmapped_source_types()
 RETURNS TABLE(raw_source_type text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  with recursive t as (
    select min(source_type) s from field_evidence
    union all
    select (select min(source_type) from field_evidence where source_type > t.s) from t where t.s is not null)
  select s from t where s is not null
    and not exists (select 1 from field_evidence_source_type_map m where m.raw_source_type = t.s
                    and m.mapped_by is distinct from 'field_evidence_provenance_guard');
$function$;

-- Where a claim ultimately comes from. Copies and inferences resolve through derived_from (up to 8 hops) to the claim or
-- artifact they came from; observations resolve to the artifact they read; assertions to their publisher. NULL = unknown.
CREATE OR REPLACE FUNCTION public.field_evidence_origin_key(p_id uuid)
RETURNS text LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $f$
DECLARE
  r record;
  v_role public.claim_provenance_role;
  v_ref text;
  v_src text;
  v_hops int := 0;
BEGIN
  LOOP
    SELECT fe.source_type, fe.provenance_role, fe.derived_from, fe.derived_from_source,
           public.field_evidence_artifact_ref(fe.document_id, fe.qb_transaction_id, fe.build_manifest_id, fe.raw_extraction_data) AS ref,
           m.provenance_role AS map_role, m.observation_source_slug AS slug
      INTO r
      FROM public.field_evidence fe LEFT JOIN public.field_evidence_source_type_map m ON m.raw_source_type = fe.source_type
     WHERE fe.id = p_id;
    IF NOT FOUND THEN RETURN NULL; END IF;
    v_ref := r.ref;
    v_role := coalesce(r.provenance_role, public.field_evidence_default_role(r.map_role, v_ref));
    IF v_role = 'observed' THEN RETURN coalesce(v_ref, 'source:' || coalesce(r.slug, r.source_type)); END IF;
    IF v_role IS NULL OR v_role = 'asserted' THEN RETURN 'source:' || coalesce(r.slug, r.source_type); END IF;
    IF r.derived_from IS NOT NULL AND v_hops < 8 THEN
      p_id := r.derived_from; v_hops := v_hops + 1; CONTINUE;
    END IF;
    v_src := coalesce(r.derived_from_source, v_ref);
    IF v_src IS NULL THEN RETURN NULL; END IF;
    IF EXISTS (SELECT 1 FROM public.observation_sources o WHERE o.slug = v_src) THEN RETURN 'source:' || v_src; END IF;
    RETURN v_src;
  END LOOP;
END $f$;

CREATE OR REPLACE FUNCTION public.field_evidence_independent_confirmations(p_vehicle_id uuid, p_field_name text DEFAULT NULL)
RETURNS TABLE(field_name text, proposed_value text, claim_rows bigint, independent_origins bigint, unknown_origin_rows bigint, origins text[])
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $f$
  WITH c AS (
    SELECT fe.field_name, fe.proposed_value, public.field_evidence_origin_key(fe.id) AS origin
      FROM public.field_evidence fe
     WHERE fe.vehicle_id = p_vehicle_id AND (p_field_name IS NULL OR fe.field_name = p_field_name)
       AND fe.status IS DISTINCT FROM 'rejected')
  SELECT c.field_name, c.proposed_value, count(*), count(DISTINCT c.origin), count(*) FILTER (WHERE c.origin IS NULL),
         array_agg(DISTINCT c.origin ORDER BY c.origin) FILTER (WHERE c.origin IS NOT NULL)
    FROM c GROUP BY c.field_name, c.proposed_value
    ORDER BY c.field_name, count(DISTINCT c.origin) DESC, c.proposed_value
$f$;
COMMENT ON FUNCTION public.field_evidence_independent_confirmations(uuid, text) IS
  'Rule 2. Per (field, value): claim rows vs distinct origins. Copies and inferences collapse onto what they came from; repeated copies of one claim are one confirmation.';

-- Backfill: provenance_role (and derived_from_source for copied/inferred) on existing rows, one ctid page range per tick.
-- end_block is fixed at migration time: rows updated by the backfill that move past it are already done, and new rows
-- get their role from the trigger. The job deletes its cursor and unschedules itself when it reaches end_block.
INSERT INTO public.platform_config (config_key, config_value, description)
SELECT 'field_evidence_provenance_backfill',
       jsonb_build_object('next_block', 0,
                          'end_block', pg_relation_size('public.field_evidence') / current_setting('block_size')::bigint,
                          'blocks', 150, 'max_active', 25, 'rows', 0, 'ticks', 0, 'skipped', 0, 'started_at', now()),
       'Cursor for the rule-2 provenance_role backfill (20261215201500_claim_provenance). Removed by the job when done.'
WHERE NOT EXISTS (SELECT 1 FROM public.platform_config WHERE config_key = 'field_evidence_provenance_backfill');

CREATE OR REPLACE FUNCTION public.field_evidence_provenance_backfill_tick()
RETURNS jsonb LANGUAGE plpgsql SET search_path = public, pg_temp AS $f$
DECLARE
  c jsonb; b0 bigint; b1 bigint; n bigint;
BEGIN
  SELECT config_value INTO c FROM public.platform_config WHERE config_key = 'field_evidence_provenance_backfill' FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN NULL; END IF;
  b0 := (c ->> 'next_block')::bigint;
  IF b0 >= (c ->> 'end_block')::bigint THEN
    DELETE FROM public.platform_config WHERE config_key = 'field_evidence_provenance_backfill';
    IF to_regnamespace('cron') IS NOT NULL THEN
      PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'field-evidence-provenance-backfill';
    END IF;
    RETURN c || jsonb_build_object('done_at', now());
  END IF;
  IF (SELECT count(*) FROM pg_stat_activity WHERE state = 'active' AND pid <> pg_backend_pid()) > (c ->> 'max_active')::int THEN
    UPDATE public.platform_config SET config_value = c || jsonb_build_object('skipped', (c ->> 'skipped')::bigint + 1, 'last_at', now()),
           updated_at = now() WHERE config_key = 'field_evidence_provenance_backfill';
    RETURN c;
  END IF;
  b1 := least(b0 + (c ->> 'blocks')::bigint, (c ->> 'end_block')::bigint);
  UPDATE public.field_evidence fe
     SET provenance_role = public.field_evidence_default_role(m.provenance_role,
           public.field_evidence_artifact_ref(fe.document_id, fe.qb_transaction_id, fe.build_manifest_id, fe.raw_extraction_data)),
         derived_from_source = CASE WHEN m.provenance_role IN ('copied', 'inferred') THEN coalesce(fe.derived_from_source,
           public.field_evidence_artifact_ref(fe.document_id, fe.qb_transaction_id, fe.build_manifest_id, fe.raw_extraction_data)) END
    FROM public.field_evidence_source_type_map m
   WHERE fe.ctid >= format('(%s,0)', b0)::tid AND fe.ctid < format('(%s,0)', b1)::tid
     AND fe.provenance_role IS NULL
     AND m.raw_source_type = fe.source_type AND m.provenance_role IS NOT NULL
     AND public.field_evidence_default_role(m.provenance_role,
           public.field_evidence_artifact_ref(fe.document_id, fe.qb_transaction_id, fe.build_manifest_id, fe.raw_extraction_data)) IS NOT NULL;
  GET DIAGNOSTICS n = ROW_COUNT;
  c := c || jsonb_build_object('next_block', b1, 'rows', (c ->> 'rows')::bigint + n, 'ticks', (c ->> 'ticks')::bigint + 1, 'last_at', now());
  UPDATE public.platform_config SET config_value = c, updated_at = now() WHERE config_key = 'field_evidence_provenance_backfill';
  RETURN c;
END $f$;
REVOKE ALL ON FUNCTION public.field_evidence_provenance_backfill_tick() FROM PUBLIC, anon, authenticated;

DO $$ BEGIN
  IF to_regnamespace('cron') IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.platform_config WHERE config_key = 'field_evidence_provenance_backfill') THEN
    RETURN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'field-evidence-provenance-backfill') THEN
    PERFORM cron.schedule('field-evidence-provenance-backfill', '* * * * *',
      $cmd$SET statement_timeout = '40s'; SET lock_timeout = '2s'; SELECT public.field_evidence_provenance_backfill_tick();$cmd$);
  END IF;
END $$;

COMMIT;
