-- Era-dated make marks, batch 2: Honda 2010-2022, Ram 2010-2011.
-- Additive: new evidenced rows in the existing make-mark catalogue (vehicle_visual_assets, catalogue 'vehicle-identities'),
-- read by brand_marks -> card_zone_readiness. Each range is backed by dated manufacturer documents listed in
-- nuke_frontend/public/stacks/makes/vehicle-identities.json (evidenceDocuments) and SOURCES.md. No existing row changes.
-- Make-wide marks have no model family, so they cannot be vehicle_identity_marks reference rows (that CHECK requires a
-- family and a vehicle_identity_mark_assets source); the Ford/Porsche/Chevrolet evidenced make marks follow the same path.
BEGIN;
INSERT INTO public.vehicle_visual_assets
  (catalogue, make, models, variants, role, year_start, year_end, era_basis, file_path, mime, tone, viewport,
   source_width, source_height, headline, label, source_url, evidence_url, license, sha256_base64, notes)
VALUES
  ('vehicle-identities', 'Honda', '{}'::text[], '{}'::text[], 'make', 2010, 2022, 'evidenced', '/stacks/makes/honda-wordmark.svg', 'image/svg+xml', 'monochrome', '1.55 1.14 411.06 49.91', 414, 52, true, 'honda-wordmark', 'https://github.com/cardog-ai/icons/blob/05c4001e83a0/core/optimized/Honda%20Wordmark.svg', 'https://archive.org/details/2010-Honda-Odyssey-brochure', 'MIT (CARDOG-LICENSE.txt)', '4Rcobfut5+AH281VVOAQcqFt3YiFFbcpHaDIlu2YcE8=', 'Continues the 2002-2009 range: the serif HONDA corporate lettering as printed in dated Honda brochures 2010-2022 (ink IoU 0.87-0.96; overlays inspected). Best bold system font within the aspect stays at or below 0.67 (Coustard Black), margin >= 0.22. The 2013-2016 brochures checked show only the H emblem, so the largest gap between documents is 2012-2017. Nothing after 2022 was found.'),
  ('vehicle-identities', 'Ram', '{}'::text[], '{}'::text[], 'make', 2010, 2011, 'evidenced', '/stacks/makes/ram-wordmark-2009-commons.svg', 'image/svg+xml', 'monochrome', '0.00 0.00 85.09 12.61', 85, 13, true, 'ram-wordmark-2009-commons', 'https://commons.wikimedia.org/wiki/File:Ram_Trucks_2009_wordmark.svg', 'https://archive.org/details/2010-Ram-1500-brochure', 'Public domain (Wikimedia Commons; author FCA US LLC); trademark', 'fF/rob5w12V5Nx3USHrfdmgwBTeZ2A0LOJnkGqY52xQ=', 'The 2009 RAM wordmark on the first Ram-brand brochures, 2010-2011 (ink IoU 0.87-0.92). 2012-2020 Ram brochures were not found in the archive sweep, so this range and the 2021-2025 site-evidenced range are not joined.')
ON CONFLICT (catalogue, file_path, role, make, year_start) DO NOTHING;
COMMIT;
