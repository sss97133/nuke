-- v_island_tonight: tonight's parties and events for the concierge app.
--
-- public.concierge_pulse has RLS on and no policy, so anon reads nothing from it; the app's
-- Tonight list was empty while the map (v_island_pin, owner-run) showed the same events as pins.
-- This owner-run view exposes the event fields only: what, where (the organization's public
-- name and town), when, the public page it was read from, and its fit tags. No author, trust
-- or internal columns. Window: still running, starting before 06:00 tomorrow island time.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW public.v_island_tonight AS
SELECT p.id,
       p.org_id,
       p.headline,
       p.note,
       o.name AS venue,
       o.city AS area,
       p.starts_at,
       p.ends_at,
       p.source,
       p.fits
  FROM public.concierge_pulse p
  LEFT JOIN public.organizations o ON o.id = p.org_id
 WHERE p.ends_at > now()
   AND p.starts_at < (((now() AT TIME ZONE 'America/St_Barthelemy')::date + 1)::timestamp + interval '6 hours')
                     AT TIME ZONE 'America/St_Barthelemy';

COMMENT ON VIEW public.v_island_tonight IS
  'Concierge app: concierge_pulse events still running that start before 06:00 tomorrow island time, with the organization''s public name and town. No author or trust columns.';

REVOKE ALL ON public.v_island_tonight FROM anon, authenticated;
GRANT SELECT ON public.v_island_tonight TO anon, authenticated;
