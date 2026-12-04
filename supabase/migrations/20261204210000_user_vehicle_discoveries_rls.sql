-- Saved vehicles on the user profile: guarantee the owner read/write path
-- on user_vehicle_discoveries.
--
-- The profile's Saved Vehicles card reads user_vehicle_discoveries
-- (interaction_status = 'saved') through PostgREST with the anon key, so
-- the rows are only visible if RLS is enabled AND an owner policy exists.
-- The table predates the repo migration history (no CREATE TABLE in the
-- tree), so this migration is deliberately additive and idempotent: it
-- enables RLS and creates the four owner policies only when missing. It
-- narrows nothing — any broader policy already in place keeps working,
-- and it touches no other table.
--
-- Tables touched: user_vehicle_discoveries (RLS flag, 4 policies, 1 index).

SET statement_timeout = '30s';
SET lock_timeout = '10s';

ALTER TABLE public.user_vehicle_discoveries ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'user_vehicle_discoveries'
      AND policyname = 'view_own_discoveries'
  ) THEN
    CREATE POLICY "view_own_discoveries" ON public.user_vehicle_discoveries
      FOR SELECT USING (user_id = auth.uid());
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'user_vehicle_discoveries'
      AND policyname = 'create_own_discoveries'
  ) THEN
    CREATE POLICY "create_own_discoveries" ON public.user_vehicle_discoveries
      FOR INSERT WITH CHECK (user_id = auth.uid());
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'user_vehicle_discoveries'
      AND policyname = 'update_own_discoveries'
  ) THEN
    CREATE POLICY "update_own_discoveries" ON public.user_vehicle_discoveries
      FOR UPDATE USING (user_id = auth.uid());
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'user_vehicle_discoveries'
      AND policyname = 'delete_own_discoveries'
  ) THEN
    CREATE POLICY "delete_own_discoveries" ON public.user_vehicle_discoveries
      FOR DELETE USING (user_id = auth.uid());
  END IF;
END $$;

-- The card's read: one user's saves, newest first.
CREATE INDEX IF NOT EXISTS idx_user_vehicle_discoveries_user_saved
  ON public.user_vehicle_discoveries (user_id, interaction_status, discovered_at DESC);

COMMENT ON POLICY "view_own_discoveries" ON public.user_vehicle_discoveries
  IS 'Owner reads own discoveries — backs the profile Saved Vehicles card (2026-12-04).';
