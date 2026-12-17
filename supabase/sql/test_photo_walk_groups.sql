-- Contract for 20261217183000_photo_walk_groups.sql. Only synthetic keys, places and times; the harness creates a fresh
-- database. One account's run of frames goes through every boundary kind and every member basis; other accounts, anon,
-- an over-long window and an over-full window are refused.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_photo_walk_groups%'
   OR to_regclass('public.vehicle_images') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires empty dm_refinement_photo_walk_groups database';
 END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.account', true), '')::uuid $$;
CREATE FUNCTION k(i int) RETURNS uuid IMMUTABLE LANGUAGE sql AS $$ SELECT md5('walk-'||i)::uuid $$;
CREATE TABLE vehicle_images (id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid, taken_at timestamptz, latitude numeric, longitude numeric,
  is_duplicate boolean, is_superseded boolean, superseded_by uuid, is_sensitive boolean, vision_gate_status text, ai_scan_metadata jsonb);
CREATE INDEX ON vehicle_images (user_id, taken_at);
-- frame i of account acct, s seconds after a synthetic start, m metres north of a synthetic point
CREATE FUNCTION fx(i int, acct int, s int, m numeric, itype text, angle text DEFAULT NULL, colour text DEFAULT NULL, make text DEFAULT NULL,
                   dup boolean DEFAULT false, sens boolean DEFAULT false, sup boolean DEFAULT false) RETURNS void LANGUAGE sql AS $$
  INSERT INTO vehicle_images VALUES (k(i), k(acct), NULL, timestamptz '2001-01-01 12:00:00+00' + make_interval(secs => s),
    10 + m / 111320.0, CASE WHEN m IS NOT NULL THEN 20 END, dup, sup, NULL, sens, 'pending',
    jsonb_build_object('classification', jsonb_strip_nulls(jsonb_build_object('image_type', itype, 'classifier_ok', true,
      'vehicle_hints', jsonb_strip_nulls(jsonb_build_object('color', colour, 'make', make)),
      'v2', CASE WHEN angle IS NOT NULL THEN jsonb_build_object('angle', jsonb_build_object('value', angle)) END)),
      'byok_deep_analysis', jsonb_build_object('note', 'never read: written with the filed car known')))
$$;
SELECT fx(1, 101, 0, 0, 'vehicle_exterior', 'exterior_side', 'White', 'Ford'),
       fx(2, 101, 5, 1, 'vehicle_exterior', 'exterior_front', 'white', 'FORD'),
       fx(3, 101, 10, 1, 'vehicle_interior', 'interior_dashboard', 'red', NULL),       -- upholstery colour: not the body
       fx(4, 101, 15, 1, 'detail_closeup', 'detail_shot'),
       fx(5, 101, 20, 2, 'vehicle_exterior', 'exterior_rear', 'white and chrome', NULL),
       fx(6, 101, 37, 2, 'vehicle_exterior', 'exterior_side', 'blue', NULL),            -- 17 s, no move: identity alone
       fx(7, 101, 42, 2, 'vehicle_exterior', 'exterior_front', 'Navy Blue', 'Chevy'),
       fx(8, 101, 47, 2, 'vehicle_exterior', 'exterior_side', 'green', NULL),           -- lone disagreeing read
       fx(9, 101, 52, 2, 'vehicle_exterior', 'exterior_rear', 'blue', 'GMC'),           -- same C/K body family as Chevy
       fx(10, 101, 57, 2, 'engine_bay', 'engine_bay'),
       fx(11, 101, 90, NULL, 'detail_closeup', 'detail_shot'),                         -- 33 s and ~78 m: pause and move
       fx(12, 101, 95, NULL, 'undercarriage', 'undercarriage'),                         -- (no fix on either close-up)
       fx(23, 101, 126, 80, 'vehicle_exterior', 'exterior_side', 'yellow', NULL),       -- 31 s and ~78 m again
       fx(24, 101, 128, 80, 'vehicle_exterior', 'exterior_front', 'yellow', NULL),
       fx(13, 101, 130, 80, 'vehicle_exterior', 'exterior_side', 'yellow', NULL),
       fx(14, 101, 134, 80, 'detail_closeup', 'detail_shot'),
       fx(15, 101, 138, 80, 'other', NULL),
       fx(16, 101, 142, 80, 'vehicle_exterior', 'exterior_side', 'black', NULL),        -- change, no clock/place winner
       fx(17, 101, 146, 80, 'vehicle_exterior', 'exterior_front', 'black', NULL),       -- repeats black: confirmed
       fx(18, 101, 846, 80, 'vehicle_exterior', 'exterior_side', 'white', 'Ford'),      -- 700 s later: a new shoot
       fx(19, 101, 6, 1, 'vehicle_exterior', 'exterior_side', 'green', NULL, dup => true),
       fx(20, 101, 7, 1, 'vehicle_exterior', 'exterior_side', 'green', NULL, sens => true),
       fx(21, 101, 8, 1, 'vehicle_exterior', 'exterior_side', 'green', NULL, sup => true),
       fx(22, 102, 9, 1, 'vehicle_exterior', 'exterior_side', 'green', NULL);          -- another account
SELECT fx(1000 + n, 103, n, 0, 'other') FROM generate_series(1, 1501) n;              -- over-full window

ALTER TABLE vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_rows ON vehicle_images FOR SELECT TO authenticated USING (user_id = auth.uid());
GRANT USAGE ON SCHEMA public, auth TO authenticated, anon;
GRANT SELECT ON vehicle_images TO authenticated, anon;
\ir ../migrations/20261217183000_photo_walk_groups.sql

CREATE FUNCTION ok(cond boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;
GRANT EXECUTE ON FUNCTION ok(boolean, text) TO authenticated, anon;

SET ROLE authenticated;
SELECT set_config('test.account', k(101)::text, false);
CREATE TEMP TABLE r AS SELECT photo_walk_groups(k(101), '2001-01-01 11:00+00', '2001-01-01 13:00+00') AS j;
CREATE TEMP VIEW m AS
  SELECT (g->>'group')::int grp, x.id, mem->>'basis' basis
  FROM r, jsonb_array_elements(j->'groups') g, jsonb_array_elements(g->'members') mem
  JOIN (SELECT n, k(n) id FROM generate_series(1, 24) n) x ON x.id = (mem->>'id')::uuid;
CREATE TEMP VIEW gx AS SELECT (g->>'group')::int grp, g FROM r, jsonb_array_elements(j->'groups') g;

SELECT ok((SELECT j->>'status' FROM r) = 'ok' AND (SELECT (j->>'frames')::int FROM r) = 20,
          '20 frames: duplicate, sensitive, superseded and the other account''s frame are left out');
SELECT ok((SELECT count(*) FROM gx) = 6, 'six groups');
SELECT ok((SELECT array_agg(id ORDER BY id) FROM m WHERE grp = 1) = (SELECT array_agg(k(n) ORDER BY k(n)) FROM unnest(ARRAY[1,2,3,4,5]) n),
          'group 1 is the white car with its interior and close-up');
SELECT ok((SELECT basis FROM m WHERE id = k(3)) = 'inherited' AND (SELECT basis FROM m WHERE id = k(4)) = 'inherited'
          AND (SELECT basis FROM m WHERE id = k(1)) = 'seen', 'identity-less frames are inherited, exterior frames seen');
SELECT ok((SELECT g->'identity'->'colours' FROM gx WHERE grp = 1) = '["white"]'::jsonb
          AND (SELECT g->'identity'->'makes' FROM gx WHERE grp = 1) = '["FORD"]'::jsonb
          AND (SELECT (g->'identity'->>'seen_frames')::int FROM gx WHERE grp = 1) = 3,
          'the interior''s red adds nothing to group 1; only seen frames make its identity');
SELECT ok((SELECT g->'boundary_before'->>'kind' FROM gx WHERE grp = 2) = 'identity_change'
          AND (SELECT array_agg(id ORDER BY id) FROM m WHERE grp = 2) = (SELECT array_agg(k(n) ORDER BY k(n)) FROM unnest(ARRAY[6,7,9,10]) n),
          'a 17 s change with no move is cut on seen identity; Chevy and GMC agree');
SELECT ok((SELECT e->>'weak' FROM gx, jsonb_array_elements(g->'boundary_before'->'evidence') e
           WHERE grp = 2 AND e->>'class' = 'raw_single_photo_read') = 'true'
          AND (SELECT e->'before'->>'id' FROM gx, jsonb_array_elements(g->'boundary_before'->'evidence') e
               WHERE grp = 2 AND e->>'class' = 'raw_single_photo_read') = k(5)::text
          AND (SELECT e->'after'->>'id' FROM gx, jsonb_array_elements(g->'boundary_before'->'evidence') e
               WHERE grp = 2 AND e->>'class' = 'raw_single_photo_read') = k(6)::text,
          'the identity boundary cites both seen frames as weak raw reads');
SELECT ok((SELECT x->>'reason' FROM r, jsonb_array_elements(j->'ambiguous') x WHERE (x->>'id')::uuid = k(8)) = 'lone_conflicting_read'
          AND NOT EXISTS (SELECT FROM m WHERE id = k(8)), 'a lone disagreeing read stays ambiguous, in no group');
SELECT ok((SELECT g->'boundary_before'->>'kind' FROM gx WHERE grp = 3) = 'pause_and_move'
          AND (SELECT count(*) FROM m WHERE grp = 3 AND basis = 'unseen') = 2
          AND EXISTS (SELECT FROM gx, jsonb_array_elements(g->'boundary_before'->'evidence') e
                      WHERE grp = 3 AND e->>'class' = 'device_place' AND (e->>'shift_m')::numeric > 30),
          'a pause with a move cuts; a group with no seen frame is unseen, with the place shift cited');
SELECT ok((SELECT array_agg(x->>'reason') FROM r, jsonb_array_elements(j->'ambiguous') x
           WHERE (x->>'id')::uuid IN (k(14), k(15))) = ARRAY['between_two_identities', 'between_two_identities']
          AND (SELECT array_agg(id ORDER BY id) FROM m WHERE grp = 5) = (SELECT array_agg(k(n) ORDER BY k(n)) FROM unnest(ARRAY[16,17]) n)
          AND (SELECT array_agg(id ORDER BY id) FROM m WHERE grp = 4) = (SELECT array_agg(k(n) ORDER BY k(n)) FROM unnest(ARRAY[23,24,13]) n),
          'between yellow and a confirmed black with no clock/place winner, the frames between stay ambiguous');
SELECT ok((SELECT g->'boundary_before'->>'kind' FROM gx WHERE grp = 6) = 'shoot', 'a 700 s gap starts a new shoot');
SELECT ok((SELECT j::text FROM r) NOT LIKE '%never read%', 'byok_deep_analysis is never read');

-- baseline switch: identity off leaves only clock and place
SELECT ok((SELECT jsonb_array_length(photo_walk_groups(k(101), '2001-01-01 11:00+00', '2001-01-01 13:00+00', 20, 15, false)->'groups')) = 4,
          'with identity off, four groups (two pause-and-move cuts and the shoot)');

-- refusals
DO $$ BEGIN
  PERFORM photo_walk_groups(k(102), '2001-01-01 11:00+00', '2001-01-01 13:00+00');
  RAISE EXCEPTION 'FAIL: another account was read';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'ok: another account is refused';
END $$;
SELECT ok((photo_walk_groups(k(101), '2001-01-01 00:00+00', '2001-01-02 00:00:01+00'))->>'status' = 'refused', 'a window over 24 h is refused');
SELECT set_config('test.account', k(103)::text, false);
SELECT ok((photo_walk_groups(k(103), '2001-01-01 11:00+00', '2001-01-01 13:00+00'))->>'status' = 'refused', 'over 1500 frames is refused');
RESET ROLE;
SET ROLE anon;
SELECT set_config('test.account', '', false);
DO $$ BEGIN
  PERFORM photo_walk_groups(k(101), '2001-01-01 11:00+00', '2001-01-01 13:00+00');
  RAISE EXCEPTION 'FAIL: anon could execute';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'ok: anon has no EXECUTE';
END $$;
RESET ROLE;
SELECT ok((SELECT provolatile = 's' AND NOT prosecdef AND proconfig @> ARRAY['statement_timeout=10s']
           FROM pg_proc WHERE proname = 'photo_walk_groups'), 'stable, invoker, 10 s bound');
