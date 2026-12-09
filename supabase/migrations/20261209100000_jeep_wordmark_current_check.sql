-- Jeep wordmark: first of the 32 current_at_pin marks to pass the brand-evidence bar.
-- Evidence: jeep.com header logo, fetched live 2026-12-09 (sha256 3f8a33cf6fdef3421b140bf24a02753abacea38996cf9f926d2301334d29a26a).
-- Ink IoU 0.973 against the cardog wordmark; best of ~450 bold system fonts 0.388 (Poppins-BlackItalic); margin 0.585 >= 0.10.
-- The other 31 marks stay unchanged: no comparable current brand document could be fetched (see PR body).
BEGIN;
INSERT INTO public.vehicle_mark_current_checks (make, file_path, sha256_base64, source_url, captured_on, iou, font_iou, method)
SELECT 'Jeep', a.file_path, a.sha256_base64,
       'https://www.jeep.com/content/dam/fca-brands/na/jeep/en_us/global/header/logo-jeep-shared.png',
       DATE '2026-12-09', 0.973, 0.388,
       'ink IoU, shifted +-2px, vs best of ~450 bold system fonts; evidence = live fetch of jeep.com header logo 2026-12-09, sha256 3f8a33cf6fdef3421b140bf24a02753abacea38996cf9f926d2301334d29a26a'
FROM public.vehicle_visual_assets a
WHERE a.catalogue = 'cardog-wordmarks' AND a.role = 'make' AND a.make = 'Jeep'
  AND a.file_path = '/stacks/makes/jeep-wordmark.svg' AND a.era_basis = 'current_at_pin' AND a.retired_at IS NULL
  AND NOT EXISTS (SELECT 1 FROM public.vehicle_mark_current_checks c WHERE c.make='Jeep' AND c.file_path=a.file_path AND c.sha256_base64=a.sha256_base64);
COMMIT;
