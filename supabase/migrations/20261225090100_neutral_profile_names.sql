-- A new account's public name and handle no longer come from the email or the phone number.
--
-- Read on production 2026-12-25: every profile is public (32 of 32), and handle_new_user() fills its two names from
-- what the person signs in with. When the sign-in provider gives no name, the phone number or the front of the email
-- becomes the name, and the front of the email the handle: 22 names and 24 handles are the front of the account's own
-- email, readable signed out. Both apps share this sign-in, so a St Barth guest who signs in gets such a profile too.
--
-- After: a name or handle the provider gave stays as the first display hint, unless it is itself the email or the phone
-- number. Otherwise the name is empty and the handle is member-<first 8 of the account id>, the form a closed account
-- already has (deleted-<first 8>). Screens fall back from the name to the handle. The one place that fell back to the
-- email, the note a seller gets when a car sells, now falls back to the handle as well.
--
-- Existing rows: only an account tied to no car whose profile was never edited is corrected (22 of the 25 on
-- 2026-12-25: 20 names, 22 handles). Every other profile is left as it is. The old value is not lost: it is the front
-- of the account's own email, or its phone number, both still in auth.users.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Refuse if a function is neither the version this one was written from nor this one.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT f.sig, f.was, f.becomes, md5(p.prosrc) AS now_md5
      FROM (VALUES ('public.handle_new_user()', '65394a2e6b1b646645ad75e26ed04c2c', '64221a365c9666bc30c3bccfb1855a10'),
                   ('public.notify_sale_completed()', 'dc6ebb23bb840c847af67a01170ababd', 'b510716ad53d9359eca2f5f91c7ebc6e'))
           f(sig, was, becomes)
      LEFT JOIN pg_proc p ON p.oid = to_regprocedure(f.sig)
  LOOP
    IF r.now_md5 IS NULL OR r.now_md5 NOT IN (r.was, r.becomes) THEN
      RAISE EXCEPTION '% changed since 2026-12-25 (md5 %): rebuild this migration on its live body', r.sig, r.now_md5;
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_neutral constant text := 'member-' || left(NEW.id::text, 8);
  v_full_name text;
  v_username text;
  v_avatar_url text := COALESCE(
    NULLIF(btrim(NEW.raw_user_meta_data->>'avatar_url'), ''),
    NULLIF(btrim(NEW.raw_user_meta_data->>'picture'), '')
  );
  v_key text;
  v_hint text;
  v_attempt integer := 0;
  v_constraint text;
  v_schema text;
  v_table text;
BEGIN
  -- Profiles are public, so the email and the phone number never become a name or a handle, not even when the provider
  -- repeats them in its own fields. What it gives beyond that is an initial display hint, never an identity, ownership
  -- or authorization claim. Without a name the column stays empty: the app then uses the name the phone kept from
  -- Apple, and every other screen shows the handle.
  FOREACH v_key IN ARRAY ARRAY['full_name', 'name', 'preferred_username', 'user_name'] LOOP
    v_hint := COALESCE(btrim(NEW.raw_user_meta_data->>v_key), '');
    CONTINUE WHEN v_hint = '' OR position('@' IN v_hint) > 0
      OR lower(v_hint) = lower(split_part(NEW.email, '@', 1))
      OR regexp_replace(v_hint, '\D', '', 'g') = NULLIF(regexp_replace(NEW.phone, '\D', '', 'g'), '');
    IF v_key IN ('full_name', 'name') THEN
      v_full_name := COALESCE(v_full_name, v_hint);
    ELSE
      -- Bounded so an unusually long provider value cannot exceed the unique index tuple size.
      v_username := COALESCE(v_username, left(v_hint, 64));
    END IF;
  END LOOP;
  v_username := COALESCE(v_username, v_neutral);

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
      -- unrelated constraint/trigger failure. Even a user-chosen handle equal to the neutral one
      -- must not block signup: username is nullable and can be chosen later in profile settings.
      IF v_constraint IS DISTINCT FROM 'profiles_username_lower_uidx'
         OR v_schema IS DISTINCT FROM 'public' OR v_table IS DISTINCT FROM 'profiles'
         OR v_attempt >= 2 THEN
        RAISE;
      END IF;
      v_attempt := v_attempt + 1;
      v_username := CASE WHEN v_attempt = 1 THEN v_neutral ELSE NULL END;
    END;
  END LOOP;
END;
$function$;

COMMENT ON FUNCTION public.handle_new_user() IS
  'Seed one profile on auth.users INSERT, keyed only by auth UUID. A name, handle or picture the sign-in provider gave is copied once as a display hint; the email and the phone number never become a name or a handle: the name stays empty and the handle is member-<first 8 of the id>. Edited profiles are never overwritten. Case-insensitive username collisions retry without blocking signup. Metadata grants no privileges.';

CREATE OR REPLACE FUNCTION public.notify_sale_completed()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  buyer_name_var TEXT;
  vehicle_name_var TEXT;
  vehicle_id_var UUID;
  amount_cents BIGINT;
BEGIN
  -- Only create notification when status changes to 'sold'
  IF TG_OP = 'UPDATE' AND OLD.status IS DISTINCT FROM 'sold' AND NEW.status = 'sold' THEN
    -- Get buyer name (the handle when there is none, never the email)
    SELECT COALESCE(NULLIF(btrim(full_name), ''), username, 'Anonymous')
    INTO buyer_name_var
    FROM public.profiles
    WHERE id = NEW.buyer_id;

    -- Get vehicle name and ID
    SELECT CONCAT(v.year, ' ', v.make, ' ', v.model), v.id
    INTO vehicle_name_var, vehicle_id_var
    FROM public.vehicles v
    WHERE v.id = NEW.vehicle_id;

    -- vehicle_listings previously used sold_price_cents; canonical is now final_price_cents.
    -- Use to_jsonb(NEW) to avoid hard references to legacy columns.
    amount_cents := COALESCE(
      NULLIF((to_jsonb(NEW)->>'final_price_cents')::bigint, 0),
      NULLIF((to_jsonb(NEW)->>'sold_price_cents')::bigint, 0),
      NULLIF((to_jsonb(NEW)->>'current_high_bid_cents')::bigint, 0),
      0
    );

    -- Create notification
    INSERT INTO public.user_notifications (
      user_id,
      type,
      title,
      message,
      metadata
    ) VALUES (
      NEW.seller_id,
      'sale_completed',
      'SOLD: ' || COALESCE(vehicle_name_var, 'Vehicle'),
      'Your ' || COALESCE(vehicle_name_var, 'vehicle') || ' sold for $' || (amount_cents / 100)::text || ' to ' || COALESCE(buyer_name_var, 'Anonymous'),
      jsonb_build_object(
        'amount_cents', amount_cents,
        'vehicle_id', vehicle_id_var,
        'vehicle_name', vehicle_name_var,
        'buyer_id', NEW.buyer_id,
        'listing_id', NEW.id,
        'link_url', '/vehicle/' || vehicle_id_var::text
      )
    );
  END IF;

  RETURN NEW;
END;
$function$;

-- The profiles already there. The sign-up writes both times in one statement, so a later updated_at means somebody or
-- something touched the profile since: those stay. Running this again finds nothing.
DO $$
DECLARE
  n_accounts integer;
  n_names integer;
  n_handles integer;
BEGIN
  WITH hit AS (
    SELECT p.id,
           coalesce(lower(btrim(p.full_name)) = e.front OR regexp_replace(p.full_name, '\D', '', 'g') = e.digits, false) AS name_hit,
           coalesce(lower(btrim(p.username)) = e.front OR regexp_replace(p.username, '\D', '', 'g') = e.digits, false) AS handle_hit
      FROM public.profiles p
      JOIN auth.users u ON u.id = p.id
     CROSS JOIN LATERAL (SELECT NULLIF(lower(split_part(u.email, '@', 1)), '') AS front,
                                NULLIF(regexp_replace(u.phone, '\D', '', 'g'), '') AS digits) e
     WHERE p.updated_at <= p.created_at + interval '1 minute'
       AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.uploaded_by = p.id)
       AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.owner_id = p.id)
       AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.created_by_user_id = p.id)
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_ownerships o WHERE o.owner_profile_id = p.id)
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_user_permissions x WHERE x.user_id = p.id)
       AND NOT EXISTS (SELECT 1 FROM public.ownership_verifications t WHERE t.user_id = p.id)
  ), corrected AS (
    UPDATE public.profiles p
       SET full_name = CASE WHEN h.name_hit THEN NULL ELSE p.full_name END,
           username = CASE WHEN h.handle_hit THEN 'member-' || left(p.id::text, 8) ELSE p.username END
      FROM hit h
     WHERE h.id = p.id AND (h.name_hit OR h.handle_hit)
    RETURNING p.id
  )
  SELECT count(*), count(*) FILTER (WHERE h.name_hit), count(*) FILTER (WHERE h.handle_hit)
    INTO n_accounts, n_names, n_handles
    FROM hit h JOIN corrected c ON c.id = h.id;
  RAISE NOTICE 'profiles corrected: % accounts, % names emptied, % handles replaced', n_accounts, n_names, n_handles;
END $$;

COMMIT;
