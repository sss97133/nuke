-- Extend the original ledger contract's deliberately small dependency fixture to
-- the live legacy catalogue shape. Values remain synthetic, not vehicle facts.
ALTER TABLE public.vehicle_identity_marks
 ADD COLUMN series_code text, ADD COLUMN trim_package text, ADD COLUMN body_style text,
 ADD COLUMN sub_label text, ADD COLUMN rpo_code text, ADD COLUMN fender_placement text,
 ADD COLUMN typography_style text NOT NULL DEFAULT 'block_sans',
 ADD COLUMN border_treatment text NOT NULL DEFAULT 'chrome_bezel',
 ADD COLUMN primary_color text NOT NULL DEFAULT '#111111',
 ADD COLUMN secondary_color text NOT NULL DEFAULT '#d4af37', ADD COLUMN accent_color text,
 ADD COLUMN svg_markup text NOT NULL DEFAULT '<svg/>',
 ADD COLUMN provenance_note text NOT NULL DEFAULT 'Synthetic legacy catalogue fixture',
 ADD COLUMN unique_identity_mark_idx text GENERATED ALWAYS AS (
   lower(brand) || '|' || lower(COALESCE(family, '')) || '|' ||
   lower(COALESCE(series_code, '')) || '|' || lower(COALESCE(trim_package, '')) || '|' ||
   lower(COALESCE(body_style, '')) || '|' || year_start::text || '|' || year_end::text || '|' || mark_kind
 ) STORED UNIQUE, ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),
 ALTER COLUMN brand SET NOT NULL, ALTER COLUMN year_start SET NOT NULL, ALTER COLUMN year_end SET NOT NULL,
 ALTER COLUMN mark_kind SET NOT NULL, ALTER COLUMN display_label SET NOT NULL, ALTER COLUMN vetted SET NOT NULL,
 ADD CONSTRAINT vehicle_identity_marks_mark_kind_check CHECK
   (mark_kind IN ('marque_emblem','series_badge','trim_badge','model_wordmark','body_silhouette'));
ALTER TABLE public.vehicle_identity_marks ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Public read access to vetted vehicle identity marks" ON public.vehicle_identity_marks
 FOR SELECT TO public USING (vetted=true);
GRANT SELECT,INSERT,UPDATE,DELETE ON public.vehicle_identity_marks TO anon,authenticated,service_role;
