-- Undo of 20261230083500: the default returns, and every empty start is given its entry day again.
SET lock_timeout = '5s';
ALTER TABLE public.organization_contributors ALTER COLUMN start_date SET DEFAULT CURRENT_DATE;
UPDATE public.organization_contributors SET start_date = (created_at AT TIME ZONE 'UTC')::date WHERE start_date IS NULL;
COMMENT ON COLUMN public.organization_contributors.start_date IS NULL;
ANALYZE public.organization_contributors;
RESET lock_timeout;
