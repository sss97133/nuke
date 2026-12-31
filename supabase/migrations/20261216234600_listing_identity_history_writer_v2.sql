-- trg_vehicle_listing_identity_history v2: record the watchdog's prod-only change in the repo (2026-12-16 ~19:24 AST).
--
-- WHY. PostgREST writers never set app.writer, so every listing_url/listing_title overwrite row read
-- 'overwrite:PostgREST 14.5' (252 of 252 in 24 h). v2 falls back to the request context PostgREST exposes
-- (x-nuke-writer header, else jwt role and client header, with jwt sub in the text). The watchdog applied
-- nuke-strategy/migration_20261216_listing_identity_history_writer_v2.sql on prod by hand, outside the repo.
-- WHAT. The function body as it reads on prod now (pg_get_functiondef md5 092e383a2074dcc25cdeca0490df3296) and its
-- comment. CREATE OR REPLACE with the same body is idempotent, so applying it on prod changes nothing.
-- Note: v1 had SET search_path TO 'public'; the v2 body on prod does not. Recorded as applied, not changed here.
-- Revert: supabase/rollbacks/20261216234600_listing_identity_history_writer_v2_down.sql (the v1 body from
-- nuke-strategy/backup_trg_vehicle_listing_identity_history_v1_20261216.json).
SET lock_timeout = '20s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.trg_vehicle_listing_identity_history()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
  src text;
  hdr json;
  jwt json;
BEGIN
  -- listing_identity_overwrite_history_v1_20261215: vehicles.listing_url / listing_title had no provenance, and importers
  -- overwrote them with other vehicles' listings (B-J Mustang 7R02C132610 holding a Craigslist F100 URL+title), which then fed
  -- identity evidence and taxonomy. Record every overwrite of a non-null value so cross-vehicle copies are traceable to a writer.
  -- v2 20261216: PostgREST writers never set app.writer, so every row read 'overwrite:PostgREST 14.5' (252/252 in 24 h).
  -- Fall back to the request context PostgREST exposes: x-nuke-writer header, else jwt role + client header; jwt sub kept in the text (correction_user_id has an FK to auth.users, so it is not set here).
  BEGIN
    BEGIN
      hdr := nullif(current_setting('request.headers', true), '')::json;
      jwt := nullif(current_setting('request.jwt.claims', true), '')::json;
    EXCEPTION WHEN OTHERS THEN hdr := NULL; jwt := NULL;
    END;
    src := coalesce(
      nullif(current_setting('app.writer', true), ''),
      CASE WHEN hdr IS NOT NULL OR jwt IS NOT NULL THEN
        'postgrest:' || coalesce(nullif(hdr->>'x-nuke-writer', ''), coalesce(jwt->>'role', 'anon') || coalesce(' sub=' || (jwt->>'sub'), ''))
        || coalesce(' client=' || left(coalesce(nullif(hdr->>'x-client-info', ''), hdr->>'user-agent'), 60), '')
        || coalesce(' ' || nullif(current_setting('request.method', true), '') || ' ' || nullif(current_setting('request.path', true), ''), '')
      END,
      nullif(current_setting('application_name', true), ''), 'unknown');
    IF OLD.listing_url IS NOT NULL AND OLD.listing_url IS DISTINCT FROM NEW.listing_url THEN
      INSERT INTO public.vehicle_data_history(vehicle_id, field_name, old_value, new_value, correction_source)
      VALUES (NEW.id, 'listing_url', OLD.listing_url, NEW.listing_url, 'overwrite:' || src);
    END IF;
    IF OLD.listing_title IS NOT NULL AND OLD.listing_title IS DISTINCT FROM NEW.listing_title THEN
      INSERT INTO public.vehicle_data_history(vehicle_id, field_name, old_value, new_value, correction_source)
      VALUES (NEW.id, 'listing_title', OLD.listing_title, NEW.listing_title, 'overwrite:' || src);
    END IF;
  EXCEPTION WHEN OTHERS THEN RAISE WARNING 'listing identity history not recorded: %', SQLERRM;
  END;
  RETURN NULL;
END $function$;
comment on function public.trg_vehicle_listing_identity_history() is 'listing_url/listing_title overwrite provenance; writer = app.writer, else PostgREST request context (x-nuke-writer header, jwt role/sub, client header, method/path), else application_name. v2 20261216.';
