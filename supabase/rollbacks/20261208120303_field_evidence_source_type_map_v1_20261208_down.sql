-- Rollback of 20261208120303. The map is reference data only (no user data); dropping it loses only the mapping rows.
DROP FUNCTION IF EXISTS public.field_evidence_unmapped_source_types();
DROP TABLE IF EXISTS public.field_evidence_source_type_map;
