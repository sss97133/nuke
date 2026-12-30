-- Undo of 20261230234100_gmtv_garage_source_map.sql: back to the write guard's provisional row.
UPDATE public.field_evidence_source_type_map
   SET observation_source_slug = NULL, method = 'unknown', artifact_kind = 'internal', provenance_role = NULL,
       basis = 'provisional: registered at write time by field_evidence_provenance; map observation_source_slug, method, artifact_kind and provenance_role, then set mapped_by',
       mapped_by = 'field_evidence_provenance_guard', mapped_at = now()
 WHERE raw_source_type = 'gmtv_garage' AND mapped_by = 'migration 20261230234100_gmtv_garage_source_map';
