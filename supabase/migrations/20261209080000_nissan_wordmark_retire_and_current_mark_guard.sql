-- 1) The cardog 'nissan-wordmark' row (current_at_pin, 2025 onward) is the pre-2020 heavy lettering. It matched a dated
--    Nissan document only at 2015 (Qashqai accessories brochure, IoU 0.956) and 0.38 against nissanusa.com's current
--    header logo (every 2023-2026 capture). Dated Nissan documents 2010-2012 and 2016-2022 score 0.47-0.85 (no pass).
--    A single document is below the evidence bar used for the other era ranges (>=2 documents), so no era is recorded:
--    the row is retired (retired_at) rather than deleted, and the Commons 2020 logo row (2023-2026) is the only live Nissan mark.
-- 2) Guard: a current_at_pin make mark must be checked against current brand evidence before it can be live.
--    Additive: new table + trigger + view; the 32 other existing current_at_pin make rows are not modified and are listed
--    in vehicle_mark_current_unverified for follow-up.
BEGIN;

UPDATE public.vehicle_visual_assets
SET retired_at = now(),
    notes = coalesce(notes, '') || ' RETIRED 2026-12-09: this is the pre-2020 Nissan lettering (0.956 on a 2015 Nissan brochure, 0.38 against nissanusa.com 2023-2026 header logo); it is not Nissan''s current mark.'
WHERE catalogue = 'cardog-wordmarks' AND role = 'make' AND make = 'Nissan'
  AND file_path = '/stacks/makes/nissan-wordmark.svg' AND era_basis = 'current_at_pin' AND retired_at IS NULL;

CREATE TABLE IF NOT EXISTS public.vehicle_mark_current_checks (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  make           text NOT NULL,
  file_path      text NOT NULL,
  sha256_base64  text NOT NULL,
  source_url     text NOT NULL,           -- the brand's own current document (e.g. a dated web.archive.org capture of its site logo)
  captured_on    date NOT NULL,           -- date of that brand document
  iou            numeric NOT NULL CHECK (iou >= 0.85),
  font_iou       numeric NOT NULL,
  method         text NOT NULL DEFAULT 'ink IoU, shifted +-2px, vs best of ~450 bold system fonts',
  checked_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT vehicle_mark_current_checks_margin CHECK (iou - font_iou >= 0.10)
);
ALTER TABLE public.vehicle_mark_current_checks ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.vehicle_mark_current_checks IS
  'Evidence that a current_at_pin make mark matches the brand''s current logo. Required by trigger vehicle_visual_assets_current_mark_guard.';

CREATE OR REPLACE FUNCTION public.vehicle_visual_assets_current_mark_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $f$
BEGIN
  IF NEW.role = 'make' AND NEW.era_basis = 'current_at_pin' AND NEW.retired_at IS NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.vehicle_mark_current_checks c
      WHERE lower(c.make) = lower(NEW.make) AND c.file_path = NEW.file_path
        AND c.sha256_base64 = NEW.sha256_base64
        AND c.captured_on >= (current_date - interval '400 days')::date
    ) THEN
      RAISE EXCEPTION 'current_at_pin make mark % (%) has no recent brand-evidence check in vehicle_mark_current_checks',
        NEW.make, NEW.file_path USING ERRCODE = 'check_violation';
    END IF;
  END IF;
  RETURN NEW;
END $f$;

DROP TRIGGER IF EXISTS vehicle_visual_assets_current_mark_guard ON public.vehicle_visual_assets;
CREATE TRIGGER vehicle_visual_assets_current_mark_guard
  BEFORE INSERT OR UPDATE ON public.vehicle_visual_assets
  FOR EACH ROW EXECUTE FUNCTION public.vehicle_visual_assets_current_mark_guard();

CREATE OR REPLACE VIEW public.vehicle_mark_current_unverified WITH (security_invoker = true) AS
SELECT a.id, a.catalogue, a.make, a.file_path, a.year_start
FROM public.vehicle_visual_assets a
WHERE a.role = 'make' AND a.era_basis = 'current_at_pin' AND a.retired_at IS NULL
  AND NOT EXISTS (SELECT 1 FROM public.vehicle_mark_current_checks c
                  WHERE lower(c.make) = lower(a.make) AND c.file_path = a.file_path AND c.sha256_base64 = a.sha256_base64);
COMMENT ON VIEW public.vehicle_mark_current_unverified IS 'Live current_at_pin make marks with no brand-evidence check yet (follow-up list).';
COMMIT;
