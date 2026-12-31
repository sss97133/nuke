BEGIN;
DELETE FROM public.organization_marks WHERE organization_id = 'f32ea08c-c2c5-4ca9-896d-cb99ce6c7bfb' AND mark_key = 'nuke';
UPDATE public.organizations SET logo_url = metadata -> 'logo_changed' ->> 'was', metadata = metadata - 'logo_changed', updated_at = now()
 WHERE id IN ('f32ea08c-c2c5-4ca9-896d-cb99ce6c7bfb', 'cb4b2f15-7557-4382-8b04-a1192e1a6249') AND metadata ? 'logo_changed';
COMMIT;
