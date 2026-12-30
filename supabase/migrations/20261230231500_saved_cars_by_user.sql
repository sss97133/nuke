-- What a person saves is theirs (Skylar, 2026-12-30: "the data coming from a user is user source data so it can be rls protected immediately
-- right there").
--
--   user_vehicle_discoveries, discovered_vehicles   each row names the account that saved or found the car. That account reads and changes its
--                                                   own rows, as before. No other account and no visitor reads one.
--   user_discovery_stats                            counts those rows, so it runs as whoever asks and counts only theirs.
--   private_row_probes                              the watch opens ten rows of each every four hours, as a visitor and as another account.
--
-- No row changes, and no page: every page that reads these tables asks for the signed-in person's own rows.
-- Undo: supabase/rollbacks/20261230231500_saved_cars_by_user_down.sql. Contract: supabase/sql/test_saved_cars_by_user.sql.
SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DROP POLICY IF EXISTS "Discoveries are publicly readable" ON public.user_vehicle_discoveries;
DROP POLICY IF EXISTS "Public read access to discovered vehicles" ON public.discovered_vehicles;
ALTER TABLE public.user_vehicle_discoveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.discovered_vehicles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.user_vehicle_discoveries, public.discovered_vehicles, public.user_discovery_stats FROM PUBLIC, anon;
REVOKE ALL ON public.user_discovery_stats FROM authenticated;
GRANT SELECT ON public.user_discovery_stats TO authenticated;
ALTER VIEW public.user_discovery_stats SET (security_invoker = true);
COMMENT ON TABLE public.user_vehicle_discoveries IS
  'A car a person saved or filed, with the page they found it on and their own note. user_id is that person, and row security shows the row to that account only.';
COMMENT ON TABLE public.discovered_vehicles IS
  'What a person has to do with a car they found: interested, previously owned and so on. user_id is that person, and row security shows the row to that account only.';
COMMIT;

INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_size)
SELECT x.rank, x.relation, 'id', 'user', 'user_id', 'saved-cars', x.note, 10
  FROM (VALUES (59, 'user_vehicle_discoveries', 'the cars a person saved are read by that person'), (60, 'discovered_vehicles', 'what a person has to do with a car is read by that person')) x (rank, relation, note)
 WHERE NOT EXISTS (SELECT 1 FROM public.private_row_probes p WHERE p.relation = x.relation);

NOTIFY pgrst, 'reload schema';
RESET statement_timeout;
RESET lock_timeout;
