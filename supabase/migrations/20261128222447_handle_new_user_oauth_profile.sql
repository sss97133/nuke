-- The existing auth.users INSERT trigger owns one profile per auth UUID. On 2026-11-28 its live
-- handle_new_user used an email local part without handling profiles_username_lower_uidx, so two
-- signups could collide (including case variants) and roll back Auth's user creation. It also omitted
-- OAuth avatars. Seed optional display fields once; a later login or writer replay must keep edits.
-- Contract: supabase/sql/test_handle_new_user_oauth_profile.sql (disposable PostgreSQL 17 only).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '5s';

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_full_name text := COALESCE(
    NULLIF(btrim(NEW.raw_user_meta_data->>'full_name'), ''),
    NULLIF(btrim(NEW.raw_user_meta_data->>'name'), ''),
    NULLIF(btrim(NEW.phone), ''),
    NULLIF(split_part(NEW.email, '@', 1), ''),
    'User'
  );
  -- These are initial display hints, never identity, ownership or authorization claims. Bound the
  -- generated handle so an unusually long provider value cannot exceed the unique index tuple size.
  v_username text := COALESCE(left(COALESCE(
    NULLIF(btrim(NEW.raw_user_meta_data->>'preferred_username'), ''),
    NULLIF(btrim(NEW.raw_user_meta_data->>'user_name'), ''),
    NULLIF(btrim(split_part(NEW.email, '@', 1)), '')
  ), 64), 'u' || replace(NEW.id::text, '-', ''));
  v_avatar_url text := COALESCE(
    NULLIF(btrim(NEW.raw_user_meta_data->>'avatar_url'), ''),
    NULLIF(btrim(NEW.raw_user_meta_data->>'picture'), '')
  );
  v_attempt integer := 0;
  v_constraint text;
  v_schema text;
  v_table text;
BEGIN
  -- OAuth providers may supply avatar_url or picture as a display hint. An absent or malformed
  -- optional picture must neither block signup nor become an executable URL scheme.
  IF v_avatar_url IS NOT NULL AND v_avatar_url !~ '^https://[^[:space:]]+$' THEN
    v_avatar_url := NULL;
  END IF;

  LOOP
    BEGIN
      INSERT INTO public.profiles (id, email, full_name, username, avatar_url, created_at, updated_at)
      VALUES (NEW.id, NEW.email, v_full_name, v_username, v_avatar_url, now(), now())
      ON CONFLICT (id) DO NOTHING;
      RETURN NEW;
    EXCEPTION WHEN unique_violation THEN
      GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME, v_schema = SCHEMA_NAME, v_table = TABLE_NAME;
      -- Let the actual case-insensitive unique index arbitrate concurrent signups. Do not hide an
      -- unrelated constraint/trigger failure. Even a user-chosen handle equal to the UUID fallback
      -- must not block signup: username is nullable and can be chosen later in profile settings.
      IF v_constraint IS DISTINCT FROM 'profiles_username_lower_uidx'
         OR v_schema IS DISTINCT FROM 'public' OR v_table IS DISTINCT FROM 'profiles'
         OR v_attempt >= 2 THEN
        RAISE;
      END IF;
      v_attempt := v_attempt + 1;
      v_username := CASE WHEN v_attempt = 1 THEN 'u' || replace(NEW.id::text, '-', '') ELSE NULL END;
    END;
  END LOOP;
END;
$function$;

COMMENT ON FUNCTION public.handle_new_user() IS
  'Seed one profile on auth.users INSERT, keyed only by auth UUID. Optional OAuth display fields are copied once; edited profiles are never overwritten. Case-insensitive username collisions retry without blocking signup. Metadata grants no privileges.';

COMMIT;
