-- The card rule and fold tables are read-only to the API roles.
--
-- Measured 2026-12-04 (information_schema.role_table_grants, pg_policy): ten card_* tables held INSERT, UPDATE and
-- DELETE grants for anon and authenticated (the schema's default privileges), with RLS on and one SELECT policy
-- each, so every write from those roles is already refused by RLS. This removes the grants as well, so a later
-- permissive policy cannot open them by accident. card_state_marks (20261204093000) was made with SELECT only.
-- Writers are migrations and the fold functions, which run as their owner; neither uses these grants.
-- REVERT: GRANT INSERT, UPDATE, DELETE ON <the tables below> TO anon, authenticated;

SET lock_timeout = '5s';
SET statement_timeout = '30s';

REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON
  public.card_claim_state,
  public.card_face_fold_state,
  public.card_foil_inks,
  public.card_foil_parallels,
  public.card_foil_sets,
  public.card_frame_layers,
  public.card_frame_zones,
  public.card_frames,
  public.card_number_families,
  public.card_number_state
FROM anon, authenticated;
