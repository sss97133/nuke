-- Undo of 20261231183500_field_provenance_many.sql. First return the website's hook (useFieldProvenance.ts) to get_field_provenance.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
DROP FUNCTION IF EXISTS public.get_field_provenance_many(uuid, text[]);
