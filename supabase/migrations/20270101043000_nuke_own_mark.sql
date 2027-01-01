-- Nuke's own logo is the marble, recorded where every other company's logo is recorded.
--
-- Before: organization_marks had no row for Nuke, both of its records (one is marked a duplicate) named the old Squarespace
-- file, and brand_design_language.logos said "to be uploaded separately".
-- After: one mark, good on light and dark, measured by scripts/brand/build-org-marks.mjs from source-logos/nuke.png. A control,
-- a row, a photo and an avatar can all use it (organization_mark_choice). The logo each record had before stays on the row.
--
-- Rows changed: one added in organization_marks, two in organizations. Replay changes nothing.
-- Undo: supabase/rollbacks/20270101043000_nuke_own_mark_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.organization_marks
  (organization_id, mark_key, ground, file_path, is_vector, aspect, dark_share, light_share, edge_share, own_ground, published_at_url)
SELECT o.id, 'nuke', 'any', '/org-marks/nuke.png', false, 1, 0.17, 0.12, 0.27, false, 'https://nuke.ag/nuke.png'
FROM public.organizations o WHERE o.id = 'f32ea08c-c2c5-4ca9-896d-cb99ce6c7bfb'
ON CONFLICT (organization_id, ground) DO NOTHING;

UPDATE public.organizations o
   SET logo_url = 'https://nuke.ag/source-logos/nuke.png',
       metadata = coalesce(o.metadata, '{}') || jsonb_build_object('logo_changed', jsonb_build_object('was', o.logo_url,
         'now', 'https://nuke.ag/source-logos/nuke.png', 'why', 'the owner made the marble the logo everywhere', 'seen', '2026-12-31')),
       brand_design_language = CASE WHEN o.brand_design_language IS NULL THEN NULL ELSE o.brand_design_language || jsonb_build_object('logos', jsonb_build_object(
         'icon', '/org-marks/nuke.png', 'primary_light', '/org-marks/nuke.png', 'primary_dark', '/org-marks/nuke.png', 'svg', NULL,
         'note', 'A clear glass marble with one line of light bent inside it. Where a screen can draw, it is drawn live (MarbleMark) and the still stands in. The line moves with each auction bid. It turns red only for a bid in an auction''s last two minutes.')) END,
       updated_at = now()
 WHERE o.id IN ('f32ea08c-c2c5-4ca9-896d-cb99ce6c7bfb', 'cb4b2f15-7557-4382-8b04-a1192e1a6249')
   AND o.logo_url IS DISTINCT FROM 'https://nuke.ag/source-logos/nuke.png';
COMMIT;
