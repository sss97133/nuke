-- Takes 20261230193000_photo_album_cars.sql away: the fold, its readers, its rule rows and its name in the writers' list.
-- The rows it wrote stay. evidence_links and evidence_runs are append-only, and nothing reads them once the view is gone.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DROP VIEW IF EXISTS public.v_photo_album_cars;
DROP FUNCTION IF EXISTS public.fold_photo_evidence(uuid);
DROP FUNCTION IF EXISTS public.fold_photo_album_cars(uuid);
DROP FUNCTION IF EXISTS public.photo_album_cars(uuid);
DROP FUNCTION IF EXISTS public.photo_album_members(uuid);
DROP FUNCTION IF EXISTS public.photo_library_items(uuid);

-- The body of 20261126074500, byte for byte.
CREATE OR REPLACE FUNCTION public.evidence_writer_names() RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
  SELECT ARRAY[
    -- M1w: runs, proposals, answers
    'evidence_open_run','evidence_close_run','evidence_record_answers','propose_image_candidates',
    'propose_capture_time_claims','confirm_capture_times_by_rule','propose_evidence_links','propose_account_entities',
    'propose_change_claim','propose_claim_support','record_day_context',
    -- M1p: promotion path
    'evidence_record_reverts','evidence_probe_write','promote_image','record_promotion_failure',
    'evidence_repin_after_merge','publish_image']::text[]
$$;

DELETE FROM public.photo_adjacency_rules WHERE rule_key IN ('album_least_filings', 'album_share', 'album_year_within', 'album_same_make', 'album_own_signals');
COMMENT ON TABLE public.photo_adjacency_rules IS
  'Rules of the album-adjacent photo filer (photo_adjacency_score): thresholds (num_value), trusted anchor signals and sources, and system:<key> keyword patterns (text_values, case-insensitive regex; num_value = priority, lower first). Read by photo_adjacency_score; changed by migration.';
COMMIT;
