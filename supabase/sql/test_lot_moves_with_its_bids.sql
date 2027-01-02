-- Isolated PostgreSQL 17 regression: synthetic rows and placeholder links only, never production data.
-- Contract for 20261231074500_lot_moves_with_its_bids.sql: a lot leaves the wrong car with its bids and comes back unchanged;
-- without the flag it is held as before; a third car's comment, an observation read from a comment, a link, a prediction and a lot
-- the target already holds are held with nothing written; a rejected reading is restored once; the undo file restores both bodies.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%'
   OR current_setting('server_version_num')::int / 10000 <> 17
   OR EXISTS(SELECT 1 FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
 RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database'; END IF;
END $$;
SET statement_timeout='30s';
SET lock_timeout='3s';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE TABLE public.vehicles(id uuid PRIMARY KEY, deleted_at timestamptz);
CREATE TABLE public.auction_events(
  id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source text, source_url text, lot_number text,
  outcome text, winning_bid numeric, merged_from_vehicle_id uuid REFERENCES public.vehicles(id), created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now());
CREATE UNIQUE INDEX idx_auction_events_vehicle_source_url ON public.auction_events (vehicle_id, source_url);
CREATE TABLE public.superseded_rows(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_table text NOT NULL, row_id uuid NOT NULL, row_data jsonb NOT NULL,
  superseded_at timestamptz NOT NULL DEFAULT now(), asserted_by text NOT NULL, source jsonb NOT NULL, reason text NOT NULL,
  restored_at timestamptz);
CREATE TABLE public.auction_comments(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id),
  auction_event_id uuid REFERENCES public.auction_events(id) ON DELETE CASCADE, bid_amount numeric, content_hash text,
  UNIQUE (vehicle_id, content_hash));
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id),
  source_comment_id uuid REFERENCES public.auction_comments(id));
CREATE TABLE public.auction_event_links(id uuid PRIMARY KEY,
  from_auction_event_id uuid REFERENCES public.auction_events(id) ON DELETE CASCADE,
  to_auction_event_id uuid REFERENCES public.auction_events(id) ON DELETE CASCADE);
CREATE TABLE public.hammer_predictions(id uuid PRIMARY KEY,
  auction_event_id uuid REFERENCES public.auction_events(id) ON DELETE SET NULL);
CREATE TABLE public.field_evidence(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), field_name text,
  proposed_value text, status text NOT NULL, contradicting_signals jsonb);
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
 IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label;
END $$;

\ir ../migrations/20261016163000_correct_auction_event_link.sql
\ir ../migrations/20261016181500_correct_auction_event_link_dependents.sql
\ir ../migrations/20260928153000_correct_field_evidence_chokepoint.sql
CREATE TABLE pg_temp.body AS SELECT pg_get_functiondef('public.correct_auction_event_link(jsonb,text)'::regprocedure) AS a,
  pg_get_functiondef('public.correct_field_evidence(uuid[],text,jsonb,text)'::regprocedure) AS f;
\ir ../migrations/20261231074500_lot_moves_with_its_bids.sql
CREATE TABLE pg_temp.body2 AS SELECT pg_get_functiondef('public.correct_auction_event_link(jsonb,text)'::regprocedure) AS a,
  pg_get_functiondef('public.correct_field_evidence(uuid[],text,jsonb,text)'::regprocedure) AS f;
-- A second application changes nothing.
\ir ../migrations/20261231074500_lot_moves_with_its_bids.sql
SELECT pg_temp.ok('a second application is a no-op',
  a = pg_get_functiondef('public.correct_auction_event_link(jsonb,text)'::regprocedure)
  AND f = pg_get_functiondef('public.correct_field_evidence(uuid[],text,jsonb,text)'::regprocedure)) FROM pg_temp.body2;

-- a1 the wrong car, b1 the lot's own car, c1 a third car.
INSERT INTO public.vehicles VALUES ('00000000-0000-0000-0000-0000000000a1', NULL),
  ('00000000-0000-0000-0000-0000000000b1', NULL), ('00000000-0000-0000-0000-0000000000c1', NULL);
INSERT INTO public.auction_events (id, vehicle_id, source, source_url, outcome) VALUES
  ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'pcarmarket', 'https://example.invalid/auction/one', 'reserve_not_met'),
  ('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000a1', 'pcarmarket', 'https://example.invalid/auction/two', 'sold'),
  ('00000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000000a1', 'pcarmarket', 'https://example.invalid/auction/three', 'sold'),
  ('00000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-0000000000a1', 'pcarmarket', 'https://example.invalid/auction/four', 'sold'),
  ('00000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-0000000000a1', 'pcarmarket', 'https://example.invalid/auction/five', 'sold'),
  ('00000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-0000000000a1', 'pcarmarket', 'https://example.invalid/auction/six', 'sold'),
  ('00000000-0000-0000-0000-000000000016', '00000000-0000-0000-0000-0000000000b1', 'pcarmarket', 'https://example.invalid/auction/six/', 'sold');
INSERT INTO public.auction_comments VALUES
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000001', 5000,
   'pcm_00000000-0000-0000-0000-0000000000a1_2026-12-10T13:45:06Z_one_5000_bid'),
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000001', 6000,
   'pcm_00000000-0000-0000-0000-0000000000a1_2026-12-10T13:46:06Z_two_6000_bid'),
  -- another lot's bid on the same car: never touched
  ('00000000-0000-0000-0000-000000000103', '00000000-0000-0000-0000-0000000000a1', NULL, 7000, 'other'),
  ('00000000-0000-0000-0000-000000000201', '00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-000000000002', 1, 'third'),
  ('00000000-0000-0000-0000-000000000301', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000003', 1, 'read'),
  ('00000000-0000-0000-0000-000000000601', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000006', 1, 'dup');
INSERT INTO public.vehicle_observations VALUES
  ('00000000-0000-0000-0000-000000000901', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000301');
INSERT INTO public.auction_event_links VALUES ('00000000-0000-0000-0000-000000000902', '00000000-0000-0000-0000-000000000004', NULL);
INSERT INTO public.hammer_predictions VALUES ('00000000-0000-0000-0000-000000000903', '00000000-0000-0000-0000-000000000005');

CREATE FUNCTION pg_temp.move(ev text, from_car text, to_car text, extra jsonb DEFAULT '{"with_comments": true}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.correct_auction_event_link(jsonb_build_array(jsonb_build_object('event_id', '00000000-0000-0000-0000-' || ev,
    'expected_vehicle_id', '00000000-0000-0000-0000-0000000000' || from_car, 'action', 'move',
    'to_vehicle_id', '00000000-0000-0000-0000-0000000000' || to_car,
    'source', jsonb_build_object('type', 'listing_page', 'ref', 'https://example.invalid/auction/one'),
    'reason', 'the page states the other car''s VIN') || extra), 'contract') $$;

-- What the undo has to give back, clocks aside.
CREATE TABLE pg_temp.before AS
  SELECT 'e' AS k, id, to_jsonb(e) - 'updated_at' AS j FROM public.auction_events e
  UNION ALL SELECT 'c', id, to_jsonb(c) FROM public.auction_comments c;

-- 1. Without the flag a lot with bids is held, as before.
DO $$ DECLARE r jsonb := pg_temp.move('000000000001', 'a1', 'b1', '{}'); BEGIN
  PERFORM pg_temp.ok('held without the flag', jsonb_array_length(r -> 'held') = 1 AND (r ->> 'moved')::int = 0);
END $$;

-- 2. With the flag: held cases write nothing.
DO $$ DECLARE r jsonb; ev text; BEGIN
  FOREACH ev IN ARRAY ARRAY['000000000002', '000000000003', '000000000004', '000000000005', '000000000006'] LOOP
    r := pg_temp.move(ev, 'a1', 'b1');
    PERFORM pg_temp.ok('held: ' || ev, jsonb_array_length(r -> 'held') = 1 AND (r ->> 'moved')::int = 0
      AND (r ->> 'retired_duplicates')::int = 0);
  END LOOP;
  PERFORM pg_temp.ok('held lots wrote nothing', NOT EXISTS (SELECT 1 FROM public.superseded_rows)
    AND NOT EXISTS ((SELECT 'e', id, to_jsonb(e) - 'updated_at' FROM public.auction_events e
                     UNION ALL SELECT 'c', id, to_jsonb(c) FROM public.auction_comments c) EXCEPT SELECT k, id, j FROM pg_temp.before));
END $$;

-- 3. The move: the lot and its two bids, each prior row kept, the car inside the bid key changed.
DO $$ DECLARE r jsonb := pg_temp.move('000000000001', 'a1', 'b1'); BEGIN
  PERFORM pg_temp.ok('one lot and two bids moved', (r ->> 'moved')::int = 1 AND (r ->> 'moved_comments')::int = 2);
  PERFORM pg_temp.ok('the lot names its origin', (SELECT vehicle_id = '00000000-0000-0000-0000-0000000000b1'
    AND merged_from_vehicle_id = '00000000-0000-0000-0000-0000000000a1' FROM public.auction_events WHERE id = '00000000-0000-0000-0000-000000000001'));
  PERFORM pg_temp.ok('the bids carry the new car and the key the importer would write',
    (SELECT array_agg(content_hash ORDER BY id) FROM public.auction_comments WHERE vehicle_id = '00000000-0000-0000-0000-0000000000b1')
      = ARRAY['pcm_00000000-0000-0000-0000-0000000000b1_2026-12-10T13:45:06Z_one_5000_bid',
              'pcm_00000000-0000-0000-0000-0000000000b1_2026-12-10T13:46:06Z_two_6000_bid']);
  PERFORM pg_temp.ok('three rows kept as they were', (SELECT count(*) = 3 AND bool_and(row_data ->> 'vehicle_id' = '00000000-0000-0000-0000-0000000000a1')
    FROM public.superseded_rows));
  PERFORM pg_temp.ok('the other bid stays', (SELECT vehicle_id = '00000000-0000-0000-0000-0000000000a1' FROM public.auction_comments
    WHERE id = '00000000-0000-0000-0000-000000000103'));
END $$;
DO $$ DECLARE r jsonb := pg_temp.move('000000000001', 'a1', 'b1'); BEGIN
  PERFORM pg_temp.ok('a replay is stale', jsonb_array_length(r -> 'stale') = 1 AND (r ->> 'moved')::int = 0);
END $$;

-- 4. The undo: the same call with the cars swapped gives back every column but the clock.
DO $$ DECLARE r jsonb := pg_temp.move('000000000001', 'b1', 'a1'); BEGIN
  PERFORM pg_temp.ok('moved back', (r ->> 'moved')::int = 1 AND (r ->> 'moved_comments')::int = 2);
  PERFORM pg_temp.ok('every row reads as before the move',
    NOT EXISTS (SELECT k, id, j FROM pg_temp.before EXCEPT
      (SELECT 'e', id, to_jsonb(e) - 'updated_at' FROM public.auction_events e UNION ALL SELECT 'c', id, to_jsonb(c) FROM public.auction_comments c)));
END $$;

-- 5. Readings: rejected with a source, restored once, and left alone when something changed them since.
INSERT INTO public.field_evidence VALUES
  ('00000000-0000-0000-0000-000000000701', '00000000-0000-0000-0000-0000000000a1', 'color', 'Grey', 'pending', NULL),
  ('00000000-0000-0000-0000-000000000702', '00000000-0000-0000-0000-0000000000a1', 'color', 'Beige', 'accepted', '[{"note": "kept"}]'),
  ('00000000-0000-0000-0000-000000000703', '00000000-0000-0000-0000-0000000000a1', 'mileage', '1', 'pending', NULL);
DO $$ DECLARE r jsonb; ids uuid[] := ARRAY['00000000-0000-0000-0000-000000000701', '00000000-0000-0000-0000-000000000702',
    '00000000-0000-0000-0000-000000000703']::uuid[]; src jsonb := '{"ref": "https://example.invalid/auction/one"}'; BEGIN
  r := public.correct_field_evidence(ids, 'restore', src, 'contract');
  PERFORM pg_temp.ok('nothing to restore before a correction', (r ->> 'changed')::int = 0 AND (r ->> 'left')::int = 3);
  r := public.correct_field_evidence(ids, 'rejected', src, 'contract');
  PERFORM pg_temp.ok('three rejected', (r ->> 'changed')::int = 3);
  UPDATE public.field_evidence SET status = 'accepted' WHERE id = '00000000-0000-0000-0000-000000000703';
  r := public.correct_field_evidence(ids, 'restore', src, 'contract');
  PERFORM pg_temp.ok('two restored, the changed one left', (r ->> 'changed')::int = 2 AND (r ->> 'left')::int = 1
    AND (SELECT array_agg(status ORDER BY id) FROM public.field_evidence) = ARRAY['pending', 'accepted', 'accepted']);
  PERFORM pg_temp.ok('the history stays', (SELECT contradicting_signals -> 0 = '{"note": "kept"}'::jsonb AND jsonb_array_length(contradicting_signals) = 3
    FROM public.field_evidence WHERE id = '00000000-0000-0000-0000-000000000702'));
  r := public.correct_field_evidence(ids, 'restore', src, 'contract');
  PERFORM pg_temp.ok('a second restore does nothing', (r ->> 'changed')::int = 0);
  BEGIN PERFORM public.correct_field_evidence(ids, 'restore', '{}'::jsonb, 'contract'); RAISE EXCEPTION 'uncited restore accepted';
  EXCEPTION WHEN raise_exception THEN PERFORM pg_temp.ok('a restore needs a source', SQLERRM LIKE '%cited source%'); END;
END $$;

-- 6. Only service_role executes, and the undo file gives both bodies back.
SELECT pg_temp.ok('service role only', has_function_privilege('service_role', f, 'EXECUTE')
    AND NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE'))
  FROM unnest(ARRAY['public.correct_auction_event_link(jsonb,text)', 'public.correct_field_evidence(uuid[],text,jsonb,text)']) f;
\ir ../rollbacks/20261231074500_lot_moves_with_its_bids_down.sql
SELECT pg_temp.ok('the undo file restores both bodies',
  a = pg_get_functiondef('public.correct_auction_event_link(jsonb,text)'::regprocedure)
  AND f = pg_get_functiondef('public.correct_field_evidence(uuid[],text,jsonb,text)'::regprocedure)) FROM pg_temp.body;
