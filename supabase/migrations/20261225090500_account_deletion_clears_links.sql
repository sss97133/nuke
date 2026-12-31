-- Delete Account also clears the links and the business name on the profile, and takes the account off St Barth requests.
--
-- Read on production 2026-12-25: request_account_deletion() replaces the name and the handle and clears the picture,
-- city, state, location and bio. It left business_name, website, website_url, github_url and linkedin_url, which anyone
-- can read signed out (all 32 profiles are public). It also left the account on concierge_inquiries.user_id, whose key
-- clears itself only when a login is deleted (process-account-deletions bans it and keeps the row), and the email and
-- the account on concierge_quotes (guest_email and brief->>'client_user_id', written for a signed-in guest).
--
-- After: the same call clears those too, for the caller only. The requests and quotes themselves stay, as the St Barth
-- app says they do. Vehicles, photos and everyone else's rows are not touched. Name, arguments, result, settings and
-- grants are unchanged. The one earlier request left none of the five columns filled, so no row needs correcting.
-- The email and the phone number on the profile, which only the server can read, and the login itself stay: erasing
-- those is the owner's decision.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Refuse if the function is neither the version this one was written from nor this one.
DO $$
DECLARE
  v_now text;
BEGIN
  SELECT md5(prosrc) INTO v_now FROM pg_proc WHERE oid = to_regprocedure('public.request_account_deletion()');
  IF v_now IS NULL OR v_now NOT IN ('0710f7435bcaecdfdff89e27fac52bc3', '2a8dfdef910e7c81da9377c0451a3a63') THEN
    RAISE EXCEPTION 'request_account_deletion changed since 2026-12-25 (md5 %): rebuild this migration on its live body', v_now;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.request_account_deletion()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  owner uuid := auth.uid();
BEGIN
  IF owner IS NULL THEN
    RAISE EXCEPTION 'request_account_deletion: no authenticated user'
      USING ERRCODE = '42501';
  END IF;

  -- 1. Enqueue (idempotent — repeat taps of Delete Account are no-ops).
  INSERT INTO public.account_deletion_requests (user_id)
  VALUES (owner)
  ON CONFLICT (user_id) DO NOTHING;

  -- 2. Immediately anonymize public identity. Columns verified to exist on
  --    public.profiles via information_schema on 2026-06-10: username,
  --    full_name, avatar_url, city, state, location, bio (all nullable;
  --    username_lower is GENERATED from username); on 2026-12-25: website,
  --    website_url, github_url, linkedin_url, business_name (all nullable).
  UPDATE public.profiles
  SET username      = 'deleted-' || left(id::text, 8),
      full_name     = 'Deleted User',
      avatar_url    = NULL,
      city          = NULL,
      state         = NULL,
      location      = NULL,
      bio           = NULL,
      website       = NULL,
      website_url   = NULL,
      github_url    = NULL,
      linkedin_url  = NULL,
      business_name = NULL
  WHERE id = owner;

  -- 3. Take the account off the person's St Barth requests and quotes; the
  --    rows stay. A quote is matched by account only: the same email on
  --    another quote does not prove it is this person's.
  UPDATE public.concierge_inquiries
  SET user_id = NULL
  WHERE user_id = owner;

  UPDATE public.concierge_quotes
  SET guest_email = NULL,
      brief       = brief - 'client_user_id'
  WHERE brief->>'client_user_id' = owner::text;

  RETURN jsonb_build_object(
    'status', 'requested',
    'note', 'identity anonymized; sign-in disabled within 24h; contributed vehicle data is retained in anonymized form per privacy policy'
  );
END;
$function$;

COMMENT ON FUNCTION public.request_account_deletion() IS
  'App Store 5.1.1(v) in-app account deletion. Immediately anonymizes the caller''s profiles row (name, handle, picture, places, bio, links, business name), takes the account off the caller''s concierge_inquiries and concierge_quotes, and enqueues a pending row in account_deletion_requests. Sign-in disablement cannot be done safely from SQL (auth.users is off-limits); the process-account-deletions edge function (service role, cron/manual) drains pending rows via supabase.auth.admin.updateUserById(user_id, { ban_duration: ''876000h'' }) and stamps processed_at. Testimony tables are never touched — deletion anonymizes identity, never destroys substrate.';

COMMIT;
