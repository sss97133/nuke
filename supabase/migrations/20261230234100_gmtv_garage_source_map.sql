-- Say what field_evidence rows from GMTV Garage are: a dealer's own listing page.
--
-- field-evidence-source-type-assay has failed every hour since 2026-12-26 10:35Z (102 runs in a row on 2026-12-30). The dealer
-- was registered on 12-25 (20261225143000_gmtv_garage_source) without a row here, so the write guard field_evidence_provenance()
-- made a provisional one at the first write: no source, method 'unknown'. 2 claims on 2 cars carry the type.
--
-- Rows written: one, in field_evidence_source_type_map, and only while it is still the guard's provisional row. The values are
-- those of the other dealers (beverlyhillscarclub). field_evidence itself is not touched.
-- Undo: supabase/sql/revert_20261230234100_gmtv_garage_source_map.sql
SET lock_timeout = '5s';
SET statement_timeout = '15s';

INSERT INTO public.field_evidence_source_type_map AS m
  (raw_source_type, observation_source_slug, method, artifact_kind, provenance_role, basis, mapped_by)
SELECT 'gmtv_garage', s.slug, 'listing_page', 'listing', 'asserted',
       'observation_sources gmtv-garage (dealer); written by extractor dealer_motors_v1 since 2026-12-26',
       'migration 20261230234100_gmtv_garage_source_map'
  FROM public.observation_sources s
 WHERE s.slug = 'gmtv-garage' AND s.species = 'dealer'
ON CONFLICT (raw_source_type) DO UPDATE
   SET observation_source_slug = EXCLUDED.observation_source_slug, method = EXCLUDED.method, artifact_kind = EXCLUDED.artifact_kind,
       provenance_role = EXCLUDED.provenance_role, basis = EXCLUDED.basis, mapped_by = EXCLUDED.mapped_by, mapped_at = now()
 WHERE m.mapped_by = 'field_evidence_provenance_guard';

DO $check$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.field_evidence_source_type_map
                  WHERE raw_source_type = 'gmtv_garage' AND observation_source_slug IS NOT NULL
                    AND mapped_by <> 'field_evidence_provenance_guard') THEN
    RAISE EXCEPTION 'gmtv_garage is still unmapped: observation_sources has no dealer gmtv-garage';
  END IF;
END $check$;

RESET lock_timeout;
RESET statement_timeout;
