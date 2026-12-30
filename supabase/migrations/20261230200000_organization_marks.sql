-- feat(organizations): an organization's logo set, and which logo each place on screen may use.
--
-- Before: one file per house (organizations.logo_url; card_venue_marks maps a label to the same file) and nothing said
-- what the file is for, so each surface picked its own. The iPhone app typed in Bring a Trailer's app icon, a black tile,
-- and drew it inside buttons. Of the 45 hosted files, 15 have black ink that disappears on a dark screen and 7 are
-- app-icon tiles (measured 2026-12-30 by scripts/brand/build-org-marks.mjs).
--
-- After: organization_marks holds each organization's marks, one per ground (light, dark, or any), measured from the
-- pixels. organization_mark_placements says what a place accepts. organization_mark_choice joins the two: the one file for
-- an organization, a place and a colour scheme. No row means no fit mark, and the surface prints the organization's name.
-- The rule is a constraint: a control, a row or a photo can never accept a mark that brings its own background.
--
-- Files: nuke_frontend/public/org-marks (nuke.ag/org-marks/...). Writer: migrations, from org-marks.json.
-- organizations.logo_url, card_venue_marks and card_venue_inks are unchanged. Replay changes nothing.
-- Contract: supabase/sql/test_organization_marks.sql.
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.organization_marks (
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  mark_key text NOT NULL CHECK (mark_key ~ '^[a-z0-9_-]+$'),
  ground text NOT NULL CHECK (ground IN ('light', 'dark', 'any')),
  file_path text NOT NULL CHECK (file_path ~ '^/org-marks/[a-z0-9_-]+\.(svg|png)$'),
  is_vector boolean NOT NULL,
  aspect numeric NOT NULL CHECK (aspect > 0),
  dark_share numeric NOT NULL CHECK (dark_share BETWEEN 0 AND 1),
  light_share numeric NOT NULL CHECK (light_share BETWEEN 0 AND 1),
  edge_share numeric NOT NULL CHECK (edge_share BETWEEN 0 AND 1),
  own_ground boolean NOT NULL,
  published_at_url text,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (organization_id, ground),
  UNIQUE (file_path),
  CONSTRAINT organization_marks_vector_is_svg CHECK (is_vector = (file_path LIKE '%.svg')),
  CONSTRAINT organization_marks_tile_is_measured CHECK (own_ground = (aspect < 1.5 AND edge_share >= 0.7))
);
CREATE INDEX IF NOT EXISTS organization_marks_mark_key ON public.organization_marks (mark_key);

COMMENT ON TABLE public.organization_marks IS
  'An organization''s logo files (grain: one organization and ground). Measured from the artwork by scripts/brand/build-org-marks.mjs. Read organization_mark_choice to pick one; it applies organization_mark_placements.';
COMMENT ON COLUMN public.organization_marks.organization_id IS 'The organization whose mark this is.';
COMMENT ON COLUMN public.organization_marks.mark_key IS 'The mark''s file name without extension; card_venue_marks.mark_file and card_venue_inks.mark_file use the same key.';
COMMENT ON COLUMN public.organization_marks.ground IS 'The background it reads on: light, dark, or any (one file for both).';
COMMENT ON COLUMN public.organization_marks.file_path IS 'Path under https://nuke.ag. Empty margin is trimmed off, so the drawn height is the mark''s own height.';
COMMENT ON COLUMN public.organization_marks.is_vector IS 'True for the house''s own published vector (SVG).';
COMMENT ON COLUMN public.organization_marks.aspect IS 'Width over height of the trimmed mark.';
COMMENT ON COLUMN public.organization_marks.dark_share IS 'Share of the published mark''s opaque pixels in near-black, unsaturated ink.';
COMMENT ON COLUMN public.organization_marks.light_share IS 'Share of the published mark''s opaque pixels in near-white ink.';
COMMENT ON COLUMN public.organization_marks.edge_share IS 'Share of probes just inside the mark''s four edges that hit opaque pixels: near 1 for a tile.';
COMMENT ON COLUMN public.organization_marks.own_ground IS 'True for a tile (an app icon): squarish and opaque to its edges. It is already a button-shaped picture, so it never goes in a control.';
COMMENT ON COLUMN public.organization_marks.published_at_url IS 'Where the house publishes the artwork, when recorded.';
COMMENT ON COLUMN public.organization_marks.recorded_at IS 'When the row was written.';

CREATE TABLE IF NOT EXISTS public.organization_mark_placements (
  placement text PRIMARY KEY CHECK (placement IN ('control', 'row', 'photo', 'avatar')),
  accepts_own_ground boolean NOT NULL,
  forced_ground text CHECK (forced_ground IN ('light', 'dark')),
  rule text NOT NULL,
  CONSTRAINT organization_mark_placements_no_tile_outside_avatar CHECK (placement = 'avatar' OR NOT accepts_own_ground)
);
COMMENT ON TABLE public.organization_mark_placements IS
  'What each place on screen accepts as an organization''s mark (grain: one place). The check constraint keeps app-icon tiles out of controls, rows and photos.';
COMMENT ON COLUMN public.organization_mark_placements.placement IS 'control = inside a button or chip; row = in a list row or header; photo = over a photo; avatar = the organization''s own picture.';
COMMENT ON COLUMN public.organization_mark_placements.accepts_own_ground IS 'Whether a mark with its own background may be used here.';
COMMENT ON COLUMN public.organization_mark_placements.forced_ground IS 'The ground this place always has, whatever the colour scheme; null follows the scheme.';
COMMENT ON COLUMN public.organization_mark_placements.rule IS 'How the mark is drawn here, in one sentence.';

INSERT INTO public.organization_mark_placements (placement, accepts_own_ground, forced_ground, rule) VALUES
  ('control', false, NULL, 'The mark floats in the control''s own glass with clear space on every side: no plate, fill or border of its own.'),
  ('row', false, NULL, 'The mark sits straight on the row: no plate, fill or border.'),
  ('photo', false, 'dark', 'The white version over the photo''s dark plate, which it shares with the text beside it.'),
  ('avatar', true, NULL, 'The organization''s own picture; a tile may be used.')
ON CONFLICT (placement) DO NOTHING;

CREATE TEMP TABLE built_marks ON COMMIT DROP AS
  SELECT * FROM (VALUES
    ('1600veloce', 'light', '/org-marks/1600veloce.png', false, 5.575, 1, 0, 0.02, false),
    ('1600veloce', 'dark', '/org-marks/1600veloce-on-dark.png', false, 5.575, 1, 0, 0.02, false),
    ('aeg-motorsports', 'any', '/org-marks/aeg-motorsports.png', false, 1.425, 0, 0, 0.1, false),
    ('autotrader-classics', 'any', '/org-marks/autotrader-classics.png', false, 1, 0.01, 0.07, 0.83, true),
    ('avant-garde-collection', 'light', '/org-marks/avant-garde-collection.png', false, 3.862, 0.47, 0, 0.09, false),
    ('avant-garde-collection', 'dark', '/org-marks/avant-garde-collection-on-dark.png', false, 3.862, 0.47, 0, 0.09, false),
    ('barnfinds', 'any', '/org-marks/barnfinds.png', false, 1.15, 0, 0.38, 0.28, false),
    ('barrett-jackson', 'any', '/org-marks/barrett-jackson.png', false, 3.982, 0, 0, 0.05, false),
    ('bat', 'light', '/org-marks/bat.svg', true, 4.989, 1, 0, 0.24, false),
    ('bat', 'dark', '/org-marks/bat-on-dark.svg', true, 4.989, 1, 0, 0.24, false),
    ('beverlyhillscarclub', 'any', '/org-marks/beverlyhillscarclub.png', false, 0.85, 0, 0.05, 0.34, false),
    ('bonhams', 'light', '/org-marks/bonhams.png', false, 4.392, 1, 0, 0.62, false),
    ('bonhams', 'dark', '/org-marks/bonhams-on-dark.png', false, 4.392, 1, 0, 0.62, false),
    ('broad-arrow', 'light', '/org-marks/broad-arrow.png', false, 8.296, 0.94, 0, 0.45, false),
    ('broad-arrow', 'dark', '/org-marks/broad-arrow-on-dark.png', false, 8.296, 0.94, 0, 0.45, false),
    ('bullet-motorsports', 'any', '/org-marks/bullet-motorsports.png', false, 1, 0.29, 0.38, 0.98, true),
    ('carandclassic', 'any', '/org-marks/carandclassic.png', false, 1, 0.63, 0.3, 0.88, true),
    ('cars-and-bids', 'light', '/org-marks/cars-and-bids.png', false, 5.209, 0.84, 0, 0.48, false),
    ('cars-and-bids', 'dark', '/org-marks/cars-and-bids-on-dark.png', false, 5.209, 0.84, 0, 0.48, false),
    ('classic-com', 'light', '/org-marks/classic-com.png', false, 6.222, 0.94, 0, 0.35, false),
    ('classic-com', 'dark', '/org-marks/classic-com-on-dark.png', false, 6.222, 0.94, 0, 0.35, false),
    ('classic-industries', 'any', '/org-marks/classic-industries.png', false, 1, 0.17, 0.24, 0.85, true),
    ('classiccars-com', 'any', '/org-marks/classiccars-com.png', false, 3.186, 0, 0.17, 0.41, false),
    ('classicdriver', 'any', '/org-marks/classicdriver.png', false, 1, 0, 0.14, 0.05, false),
    ('collecting-cars', 'any', '/org-marks/collecting-cars.png', false, 1.152, 0, 0, 0.17, false),
    ('conceptcarz', 'any', '/org-marks/conceptcarz.png', false, 1.012, 0, 0.79, 0.34, false),
    ('craigslist', 'any', '/org-marks/craigslist.png', false, 1, 0, 0, 0.27, false),
    ('ebay-motors', 'any', '/org-marks/ebay-motors.png', false, 2.462, 0, 0, 0.14, false),
    ('facebook_marketplace', 'any', '/org-marks/facebook_marketplace.png', false, 1, 0, 0.25, 0.33, false),
    ('fantasy-junction', 'any', '/org-marks/fantasy-junction.png', false, 0.775, 0.12, 0.55, 0.4, false),
    ('gaa-classic-cars', 'any', '/org-marks/gaa-classic-cars.png', false, 1.089, 0.32, 0.1, 0.65, false),
    ('gateway-classic-cars', 'any', '/org-marks/gateway-classic-cars.png', false, 1.013, 0, 0, 0.09, false),
    ('gooding', 'light', '/org-marks/gooding.png', false, 5.895, 1, 0, 0.51, false),
    ('gooding', 'dark', '/org-marks/gooding-on-dark.png', false, 5.895, 1, 0, 0.51, false),
    ('gr-auto-gallery', 'light', '/org-marks/gr-auto-gallery.png', false, 1.633, 0.67, 0, 0.3, false),
    ('gr-auto-gallery', 'dark', '/org-marks/gr-auto-gallery-on-dark.png', false, 1.633, 0.67, 0, 0.3, false),
    ('grand-prix-classics', 'light', '/org-marks/grand-prix-classics.png', false, 1.921, 1, 0, 0.09, false),
    ('grand-prix-classics', 'dark', '/org-marks/grand-prix-classics-on-dark.png', false, 1.921, 1, 0, 0.09, false),
    ('hagerty-marketplace', 'any', '/org-marks/hagerty-marketplace.png', false, 1.05, 0.44, 0.06, 0.34, false),
    ('hemmings', 'any', '/org-marks/hemmings.png', false, 1, 0, 0.12, 0.86, true),
    ('jamesedition', 'any', '/org-marks/jamesedition.png', false, 1, 0.87, 0.11, 0.99, true),
    ('ksl', 'any', '/org-marks/ksl.png', false, 1, 0, 0.14, 0.33, false),
    ('mecum', 'any', '/org-marks/mecum.png', false, 5.209, 0, 0, 0.87, false),
    ('mohr-imports', 'light', '/org-marks/mohr-imports.png', false, 1.173, 1, 0, 0.03, false),
    ('mohr-imports', 'dark', '/org-marks/mohr-imports-on-dark.png', false, 1.173, 1, 0, 0.03, false),
    ('motorious', 'light', '/org-marks/motorious.png', false, 5.895, 0.42, 0, 0.3, false),
    ('motorious', 'dark', '/org-marks/motorious-on-dark.png', false, 5.895, 0.42, 0, 0.3, false),
    ('pcarmarket', 'light', '/org-marks/pcarmarket.png', false, 5.091, 0.74, 0, 0.19, false),
    ('pcarmarket', 'dark', '/org-marks/pcarmarket-on-dark.png', false, 5.091, 0.74, 0, 0.19, false),
    ('private-collection-motors', 'any', '/org-marks/private-collection-motors.png', false, 0.924, 0.28, 0.65, 0.19, false),
    ('rm-sothebys', 'light', '/org-marks/rm-sothebys.png', false, 5.744, 1, 0, 0.16, false),
    ('rm-sothebys', 'dark', '/org-marks/rm-sothebys-on-dark.png', false, 5.744, 1, 0, 0.16, false),
    ('sbx-cars', 'light', '/org-marks/sbx-cars.png', false, 2.75, 1, 0, 0.51, false),
    ('sbx-cars', 'dark', '/org-marks/sbx-cars-on-dark.png', false, 2.75, 1, 0, 0.51, false),
    ('streetside-classics', 'any', '/org-marks/streetside-classics.png', false, 0.963, 0, 0, 0.4, false),
    ('vanguard-motor-sales', 'any', '/org-marks/vanguard-motor-sales.png', false, 1.575, 0.32, 0.06, 0.13, false),
    ('vantage-auto', 'any', '/org-marks/vantage-auto.png', false, 1, 0.06, 0.03, 0.28, false),
    ('velocity-restorations', 'any', '/org-marks/velocity-restorations.png', false, 1, 0.91, 0, 1, true)
  ) AS v(mark_key, ground, file_path, is_vector, aspect, dark_share, light_share, edge_share, own_ground);

-- A mark belongs to the organization its market source is linked to; with no source, to the only organization that
-- records the file. More than one candidate is left out rather than guessed: two linked organizations never fall
-- through to an unlinked one.
INSERT INTO public.organization_marks
  (organization_id, mark_key, ground, file_path, is_vector, aspect, dark_share, light_share, edge_share, own_ground, published_at_url)
SELECT o.id, b.mark_key, b.ground, b.file_path, b.is_vector, b.aspect, b.dark_share, b.light_share, b.edge_share, b.own_ground,
       CASE WHEN b.mark_key = 'bat' THEN 'https://bringatrailer.com/wp-content/themes/bringatrailer/assets/img/logo.svg'
            ELSE o.metadata #>> '{logo,source_url}' END
FROM built_marks b
CROSS JOIN LATERAL (
  SELECT (array_agg(c.id))[1] AS id, count(*) AS candidates FROM (
    SELECT x.id, EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.business_id = x.id) AS sourced
    FROM public.organizations x
    WHERE x.logo_url IN ('https://nuke.ag/source-logos/' || b.mark_key || '.png',
                         'https://nuke.ag/source-logos/' || replace(b.mark_key, '-', '_') || '.png')
  ) c
  GROUP BY c.sourced ORDER BY c.sourced DESC LIMIT 1
) pick
JOIN public.organizations o ON o.id = pick.id AND pick.candidates = 1
ON CONFLICT (organization_id, ground) DO NOTHING;

CREATE OR REPLACE VIEW public.organization_mark_choice WITH (security_invoker = true) AS
SELECT DISTINCT ON (m.organization_id, p.placement, s.scheme)
       m.organization_id, m.mark_key, p.placement, s.scheme, m.file_path, m.is_vector, m.aspect, p.rule
FROM public.organization_marks m
CROSS JOIN public.organization_mark_placements p
CROSS JOIN (VALUES ('light'), ('dark')) AS s(scheme)
WHERE m.ground IN ('any', COALESCE(p.forced_ground, s.scheme))
  AND (p.accepts_own_ground OR NOT m.own_ground)
ORDER BY m.organization_id, p.placement, s.scheme, (m.ground = 'any');
COMMENT ON VIEW public.organization_mark_choice IS
  'The one logo file for an organization, a place (organization_mark_placements) and a colour scheme. No row: print the organization''s name.';

ALTER TABLE public.organization_marks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_mark_placements ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS organization_marks_read ON public.organization_marks;
CREATE POLICY organization_marks_read ON public.organization_marks FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS organization_mark_placements_read ON public.organization_mark_placements;
CREATE POLICY organization_mark_placements_read ON public.organization_mark_placements FOR SELECT TO anon, authenticated USING (true);
REVOKE ALL ON public.organization_marks, public.organization_mark_placements, public.organization_mark_choice FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.organization_marks, public.organization_mark_placements, public.organization_mark_choice TO anon, authenticated, service_role;

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
SELECT t.n, NULL, 'supabase/migrations', t.d, true, 'Migrations, from nuke_frontend/public/org-marks/org-marks.json (scripts/brand/build-org-marks.mjs).'
FROM (VALUES ('organization_marks', 'An organization''s logo files, one per ground.'),
             ('organization_mark_placements', 'What each place on screen accepts as a logo.')) AS t(n, d)
WHERE NOT EXISTS (SELECT 1 FROM public.pipeline_registry r WHERE r.table_name = t.n);

COMMIT;
