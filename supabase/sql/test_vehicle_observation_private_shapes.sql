-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_vehicle_observation_private_shapes.sql
-- Proves 20261126105000_vehicle_observation_private_shapes.sql, on the fixtures and copies of
-- test_deep_reading_feed.sql (run first, whole; its revert is undone by re-applying the feed):
--   * before: anon and a signed-in stranger read the 9 deep-reading copies on public car A straight from
--     vehicle_observations (the live vo_authenticated_read), 9 with the place.
--   * after: anon, a stranger and an untied uploader read 0 of them directly; the condition row that is not a deep
--     reading stays readable; the owner, a tied mechanic and an active admin tied to no car (the fleet dashboard) read
--     all 9; the feed answers anon exactly as before.
--   * the predicate comes from the rule rows: the row set inactive gives anon the 9 back; a second row (shape
--     {"domain": "paint"}) hides the paint row from anon and not from the owner. anon cannot write the rule table.
--   * the revert drops the policy and the table: anon reads the 9 again.
-- Which assertion fails if the fix is removed (scratchpad obspol_mut.py, 5 of 5 killed): the policy PERMISSIVE -> the
-- migration's verify block; the tied term dropped -> "an active admin" (and "owner and mechanic"); the shapes as a
-- literal in the policy -> "rule row inactive"; the policy left to anon only -> "after: stranger"; the reader trigger
-- disabled -> "a rule row naming a missing reader".
-- Fixture rows only, in a disposable database. -- ALLOW_RAW_TESTIMONY_WRITE
\ir test_deep_reading_feed.sql
\ir ../migrations/20261126103500_deep_reading_feed.sql

-- An active admin with no tie to any fixture car (admin_users is read by the live vehicle_user_has_access).
INSERT INTO public.admin_users VALUES ('00000000-0000-0000-0000-000000000009', true);
\set A 'a0000000-0000-0000-0000-00000000000a'
\set shown '''shown_a[|tag [withheld] on the bumper]'''
-- Direct reads of car A's rows as one caller: deep copies, deep copies with a place, the paint row.
CREATE FUNCTION public.t_direct(p_uid text, p_role text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r text;
BEGIN
  PERFORM public.t_claims(p_uid);
  EXECUTE format('SET LOCAL ROLE %I', p_role);
  SELECT count(*) FILTER (WHERE structured_data @> '{"analysis_kind": "image_deep_byok"}') || '/'
      || count(*) FILTER (WHERE structured_data #> '{presence,place_hint}' IS NOT NULL) || '/'
      || count(*) FILTER (WHERE structured_data @> '{"domain": "paint"}')
    INTO r FROM public.vehicle_observations WHERE vehicle_id = 'a0000000-0000-0000-0000-00000000000a';
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);
  RETURN r;
END $$;
CREATE FUNCTION public.t_direct_all(p_phase text) RETURNS TABLE (caller text, seen text) LANGUAGE plpgsql AS $$
BEGIN
  RETURN QUERY SELECT x.c, public.t_direct(x.u, x.r) FROM (VALUES
    ('anon', '', 'anon'), ('stranger', '00000000-0000-0000-0000-000000000002', 'authenticated'),
    ('owner', '00000000-0000-0000-0000-000000000001', 'authenticated'),
    ('mechanic', '00000000-0000-0000-0000-000000000004', 'authenticated'),
    ('photog', '00000000-0000-0000-0000-000000000003', 'authenticated'),
    ('admin', '00000000-0000-0000-0000-000000000009', 'authenticated')) x(c, u, r);
END $$;
CREATE FUNCTION public.t_seen(p_caller text) RETURNS text LANGUAGE sql AS $$
  SELECT seen FROM public.t_direct_all('') WHERE caller = p_caller $$;

BEGIN;
SELECT public.t_seen('anon') AS b_anon, public.t_seen('stranger') AS b_stranger, public.t_seen('owner') AS b_owner \gset
COMMIT;
SELECT public.t_assert(:'b_anon' = '9/9/1' AND :'b_stranger' = '9/9/1' AND :'b_owner' = '9/9/1',
  format('before: anon (%s) and a stranger (%s) read the 9 deep copies directly', :'b_anon', :'b_stranger'));

\ir ../migrations/20261126105000_vehicle_observation_private_shapes.sql
\ir ../migrations/20261126105000_vehicle_observation_private_shapes.sql

BEGIN;
SELECT public.t_seen('anon') AS a_anon, public.t_seen('stranger') AS a_stranger, public.t_seen('owner') AS a_owner,
       public.t_seen('mechanic') AS a_mech, public.t_seen('photog') AS a_photog \gset
COMMIT;
SELECT public.t_assert(:'a_anon' = '0/0/1', format('after: anon reads no deep copy directly, the paint row still (%s)', :'a_anon'));
SELECT public.t_assert(:'a_stranger' = '0/0/1' AND :'a_photog' = '0/0/1',
  format('after: stranger (%s) and untied uploader (%s) read no deep copy directly', :'a_stranger', :'a_photog'));
SELECT public.t_seen('admin') AS a_admin \gset
SELECT public.t_assert(:'a_admin' = '9/9/1', format('an active admin, tied to no car, reads every row directly (the fleet dashboard) (%s)', :'a_admin'));
SELECT public.t_assert(:'a_owner' = '9/9/1' AND :'a_mech' = '9/9/1',
  format('owner and mechanic (tied) read every row directly (%s, %s)', :'a_owner', :'a_mech'));
SELECT public.t_claims(''); SET ROLE anon;
SELECT public.t_feed(:'A') AS feed_anon \gset
RESET ROLE;
SELECT public.t_assert(:'feed_anon' = :shown || ' ' || :shown, 'the feed answers anon as before (' || :'feed_anon' || ')');
SELECT public.t_assert((SELECT count(*) FROM public.vehicle_observation_private_shapes) = 1, 'second apply: one rule row');

-- The predicate is the rule rows.
UPDATE public.vehicle_observation_private_shapes SET active = false WHERE shape_key = 'image_deep_byok';
BEGIN; SELECT public.t_seen('anon') AS off_anon \gset
COMMIT;
SELECT public.t_assert(:'off_anon' = '9/9/1', format('rule row inactive: anon reads the 9 again (%s)', :'off_anon'));
UPDATE public.vehicle_observation_private_shapes SET active = true WHERE shape_key = 'image_deep_byok';
INSERT INTO public.vehicle_observation_private_shapes (shape_key, structured_match, reader, reason)
  VALUES ('paint_test', '{"domain": "paint"}', 'public.vehicle_deep_reading_feed(uuid, timestamp with time zone, integer, uuid)', 'fixture second shape');
BEGIN; SELECT public.t_seen('anon') AS two_anon, public.t_seen('owner') AS two_owner \gset
COMMIT;
SELECT public.t_assert(:'two_anon' = '0/0/0' AND :'two_owner' = '9/9/1',
  format('a second rule row hides its shape from anon (%s), not from the owner (%s)', :'two_anon', :'two_owner'));
DELETE FROM public.vehicle_observation_private_shapes WHERE shape_key = 'paint_test';
SELECT public.t_assert(NOT has_table_privilege('anon', 'public.vehicle_observation_private_shapes', 'INSERT')
  AND NOT has_table_privilege('authenticated', 'public.vehicle_observation_private_shapes', 'UPDATE')
  AND has_table_privilege('anon', 'public.vehicle_observation_private_shapes', 'SELECT'),
  'anon and authenticated read the rule rows and cannot write them');
DO $$ BEGIN
  BEGIN
    INSERT INTO public.vehicle_observation_private_shapes (shape_key, structured_match, reader, reason)
      VALUES ('bad_reader', '{"a": 1}', 'public.no_such_reader(uuid)', 'a reader that does not exist');
    RAISE EXCEPTION 'FAIL: a rule row naming a missing reader was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END $$;

\ir revert_20261126105000_vehicle_observation_private_shapes.sql
BEGIN; SELECT public.t_seen('anon') AS r_anon \gset
COMMIT;
SELECT public.t_assert(:'r_anon' = '9/9/1' AND to_regclass('public.vehicle_observation_private_shapes') IS NULL,
  format('revert: policy and table gone, anon reads the 9 again (%s)', :'r_anon'));

SELECT 'vehicle_observation_private_shapes contract: PASS' AS result;
