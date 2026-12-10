-- Current-brand evidence checks (headless Chrome, 2026-12-09) for three cardog wordmarks that were unverified:
--   Honda   0.975 vs best bold font 0.781 (Neuton-ExtraBold)  evidence: honda.com header logo SVG, sha256 66994037...3bc2
--   Porsche 0.883 vs 0.631 (Tomorrow-Bold)                    evidence: porsche.com/usa header inline SVG, sha256 33e207a0...3268
--   Jaguar  0.986 vs 0.390 (Poppins-Bold)                     evidence: jaguar.com/en-us header inline SVG, sha256 73710860...5b60
-- Method: ink-mask IoU, evidence and reference scaled to the same box, +-2px shift, aspect within 20%, against ~1,400 bold system font renders.
-- Evidence is the element's own SVG rendered at 1200px; each sha256 is of that source file / inline markup.
BEGIN;
INSERT INTO public.vehicle_mark_current_checks (make, file_path, sha256_base64, source_url, captured_on, iou, font_iou, method)
SELECT a.make, a.file_path, a.sha256_base64, v.source_url, DATE '2026-12-09', v.iou, v.font_iou,
       'ink IoU, shifted +-2px, vs best of bold system fonts; evidence rendered in headless Chrome from the brand site element, evidence sha256 ' || v.ev_sha
FROM (VALUES
  ('Honda',   'https://corporate.honda.com/-/media/Honda-Homepage/Images/Logos/svg/Honda_logo_v2.svg', 0.975, 0.781, '66994037c9d86d8d548276b039c1bf8ee04e9b653087f76f387aadadd09b3bc2'),
  ('Porsche', 'https://www.porsche.com/usa/ (header inline svg)',                                         0.883, 0.631, '33e207a0687805243e17624a7875fcbf33980173c4de5517f70ec22af8fb3268'),
  ('Jaguar',  'https://www.jaguar.com/en-us/index.html (header inline svg)',                              0.986, 0.390, '7371086083ca00c46762dfa093d36e2d3b7bf19bc99f998490b3ef47cb335b60')
) AS v(make, source_url, iou, font_iou, ev_sha)
JOIN public.vehicle_visual_assets a
  ON a.catalogue = 'cardog-wordmarks' AND a.role = 'make' AND a.make = v.make
 AND a.era_basis = 'current_at_pin' AND a.retired_at IS NULL
WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_mark_current_checks c
                  WHERE c.make = a.make AND c.file_path = a.file_path AND c.sha256_base64 = a.sha256_base64);
COMMIT;
