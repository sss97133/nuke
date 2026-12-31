-- Disposable synthetic contract; never production. Every id, name, number and sentence below is invented.
-- person_photo_search (20261231111500): the agent on a person's car finds that person's photos of cars, parts and work, wherever they were filed,
-- and learns nothing of the others: not by words, not by time, not by id, not from a count.
\set ON_ERROR_STOP on
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role BYPASSRLS;

-- Live shapes (2026-12-31), reduced to the columns the readers use.
CREATE TYPE public.vision_gate AS ENUM ('pending', 'approved', 'review_needed', 'rejected_personal', 'rejected_misattributed');
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, year integer, make text, model text);
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid REFERENCES public.vehicles(id), image_url text NOT NULL, taken_at timestamptz, is_sensitive boolean NOT NULL DEFAULT false,
  is_document boolean, doc_flag boolean, document_category text, vision_gate_status public.vision_gate, is_superseded boolean, is_duplicate boolean);
CREATE INDEX ON public.vehicle_images (user_id, taken_at);
CREATE TABLE public.photo_extracted_fields(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), user_id uuid, field_name text, value text, source text, is_superseded boolean NOT NULL DEFAULT false,
  UNIQUE (image_id, field_name, source));
CREATE TABLE public.photo_text_lines(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), user_id uuid, line_idx integer, text text, source text, UNIQUE (image_id, line_idx, source));
CREATE TABLE public.image_text_reads(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_id uuid REFERENCES public.vehicle_images(id), user_id uuid, lines jsonb, revoked_at timestamptz);
CREATE TABLE public.capture_set_candidates(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), rank smallint, combined numeric, band text, created_at timestamptz NOT NULL DEFAULT now(), revoked_at timestamptz);
CREATE TABLE public.capture_set_members(candidate_id uuid REFERENCES public.capture_set_candidates(id), image_id uuid REFERENCES public.vehicle_images(id), PRIMARY KEY (candidate_id, image_id));
-- New functions in public are open to everyone by default here, as they are live.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO service_role;

\ir ../migrations/20261231111500_person_photo_search.sql

CREATE FUNCTION public.assert(ok boolean, message text) RETURNS void LANGUAGE plpgsql AS $$
  BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', message; END IF; END $$;
CREATE FUNCTION public.refuses(statement text, expected text) RETURNS void LANGUAGE plpgsql AS $$
  BEGIN
    BEGIN EXECUTE statement;
    EXCEPTION WHEN OTHERS THEN
      IF SQLSTATE = expected THEN RETURN; END IF;
      RAISE EXCEPTION 'FAIL: % refused with % (%), expected %', statement, SQLSTATE, SQLERRM, expected;
    END;
    RAISE EXCEPTION 'FAIL: unexpectedly admitted %', statement;
  END $$;
CREATE FUNCTION public.p(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('40000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.me() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT '10000000-0000-4000-8000-000000000001'::uuid $$;
CREATE FUNCTION public.car(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('30000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- One photo as it lands: the row, what the classifier said of it, and the lines read off it.
CREATE FUNCTION public.photo(n integer, at timestamptz, kind text, words text, lines text[] DEFAULT NULL, on_car uuid DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images(id, user_id, vehicle_id, image_url, taken_at, vision_gate_status) VALUES (p(n), me(), on_car, 'https://example.invalid/' || n || '.jpg', at, 'approved');
  INSERT INTO public.photo_extracted_fields(image_id, user_id, field_name, value, source) SELECT p(n), me(), f, v, 'classifier_v2' FROM (VALUES ('core.image_type', kind), ('core.description', words)) x(f, v) WHERE v IS NOT NULL;
  INSERT INTO public.photo_text_lines(image_id, user_id, line_idx, text, source) SELECT p(n), me(), i - 1, t, 'ocr' FROM unnest(lines) WITH ORDINALITY u(t, i);
$$;
-- The numbers of the photos a search gives, in its order.
CREATE FUNCTION public.got(words text[] DEFAULT NULL, f timestamptz DEFAULT NULL, t timestamptz DEFAULT NULL, near uuid DEFAULT NULL, on_car uuid DEFAULT NULL, loose boolean DEFAULT false, ids uuid[] DEFAULT NULL)
RETURNS integer[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(right(s.id::text, 12)::integer ORDER BY s.o), '{}')
  FROM public.person_photo_search(me(), words, f, t, near, on_car, loose, ids, 200) WITH ORDINALITY s(id, taken_at, vehicle_id, car, kind, words, lines, image_url, total, o) $$;

INSERT INTO public.vehicles VALUES (car(1), 1970, 'Chevrolet', 'Blazer'), (car(2), 1966, 'Ford', 'Mustang');

-- 1. Who may call it. ----------------------------------------------------------------------------------------------------
SELECT assert(count(*) = 2 AND bool_and(NOT has_function_privilege('anon', o.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', o.oid, 'EXECUTE') AND has_function_privilege('service_role', o.oid, 'EXECUTE')),
              'both are the program''s alone')
FROM pg_proc o WHERE o.pronamespace = 'public'::regnamespace AND o.proname IN ('person_photo_search', 'person_photo_around');

-- 2. What a search finds. ------------------------------------------------------------------------------------------------
SELECT photo(1, '2026-10-15 13:46Z', 'detail_closeup', 'Close-up of a red firewall with a rectangular cutout. A yellow measuring tape lies across the Fuse Box opening. [Apple ML: tool, people]', NULL, car(1)),
       photo(2, '2026-10-15 13:48Z', 'part_closeup', 'A small cardboard box for a blower motor. A person''s gloved hand holds it.', ARRAY['FOUR SEASONS', '35587'], car(2)),
       photo(3, '2026-10-15 15:00Z', 'engine_bay', 'A bare engine bay with a fuse block.'),
       photo(4, '2026-10-20 09:00Z', 'other', 'Close-up of a black connector with four wires on a workbench. No vehicle is visible.'),
       photo(5, '2026-06-01 09:00Z', 'detail_closeup', 'A tailgate badge.', ARRAY['4 WHEEL DRIVE', '4602420017', 'NS 95407'], car(1));
SELECT assert(got(ARRAY['fuse', 'box']) = '{1}', 'every word has to be there, in any case');
SELECT assert(got(ARRAY['fuse']) = '{3,1}', 'the newest first');
SELECT assert(got(ARRAY['35587']) = '{2}', 'a number read off a box finds it, on whichever car it lies');
SELECT assert(got(ARRAY['blower', '35587']) = '{2}', 'one word from the description and one off the box');
SELECT assert((SELECT words FROM person_photo_search(me(), ARRAY['tape'])) NOT LIKE '%Apple ML%', 'the labels a phone gave are not shown, and "people" among them does not close a photo');
SELECT assert(got(ARRAY['wheel']) = '{5}' AND got(ARRAY['4602420017']) = '{5}', 'a badge is no address and a long part number no telephone');
SELECT assert(got(ARRAY['connector']) = '{4}', 'a part on a bench is work, though no vehicle is in the picture');
SELECT assert(got(f => '2026-10-15', t => '2026-10-16') = '{3,2,1}', 'a day');
SELECT assert(got(f => '2026-01-01', on_car => car(1)) = '{1,5}' AND got(f => '2026-01-01', loose => true) = '{4,3}', 'on one car, on none');
SELECT assert(got(near => p(1)) = '{2,3}', 'around a photo: nearest first, three days, not itself');
SELECT assert((SELECT array_agg(total) FROM person_photo_search(me(), p_from => '2026-10-15', p_limit => 2)) = '{4,4}'
  AND (SELECT count(*) FROM person_photo_search(me(), p_from => '2026-10-15', p_limit => 2, p_offset => 2)) = 2, 'how many there are, and the next ones');
SELECT assert((SELECT car = '1966 Ford Mustang' AND kind = 'part_closeup' AND lines = ARRAY['FOUR SEASONS', '35587'] FROM person_photo_search(me(), ARRAY['35587'])), 'each with its car, kind and lines');
SELECT refuses($$SELECT * FROM person_photo_search(me())$$, '22023'), refuses($$SELECT * FROM person_photo_search(me(), ARRAY['%', '_'])$$, '22023'), refuses($$SELECT * FROM person_photo_search(me(), ARRAY['a%'])$$, '22023');
SELECT assert(got(ARRAY['fu_e']) = '{}' AND got(ARRAY['tape%box']) = '{}' AND got(ARRAY['fuse%box']) = '{1}', 'a sign of a pattern is a space');

-- 3. What it never gives. Each of these has the word "firewall" and lies on the day of the photos above. -----------------------------
SELECT photo(101, '2026-10-15 13:50Z', 'vehicle_exterior', 'A man in a red shirt leans on a firewall.'),
       photo(102, '2026-10-15 13:50Z', 'progress_shot', 'Two people work on a firewall.'),
       photo(103, '2026-10-15 13:50Z', 'receipt_document', 'A firewall pad order.'),
       photo(104, '2026-10-15 13:50Z', 'part_closeup', 'An invoice for a firewall pad.'),
       photo(105, '2026-10-15 13:50Z', 'part_closeup', 'A box with a firewall pad.', ARRAY['12 Example Road']),
       photo(106, '2026-10-15 13:50Z', 'part_closeup', 'A box with a firewall pad.', ARRAY['Boulder NV 89000']),
       photo(107, '2026-10-15 13:50Z', 'vehicle_exterior', 'A van with a firewall.', ARRAY['Call (702) 555-0100']),
       photo(108, '2026-10-15 13:50Z', 'part_closeup', 'A firewall pad.', ARRAY['DRIVER LICENSE']),
       photo(109, '2026-10-15 13:50Z', 'part_closeup', 'A firewall pad.', ARRAY['4000 1234 5678 9010']),
       photo(110, '2026-10-15 13:50Z', 'other', 'A combination lock box on a firewall, its code visible, beside a wrench.'),
       photo(111, '2026-10-15 13:50Z', 'other', 'A firewall poster above a bed with a wrench. No vehicle is visible.'),
       photo(112, '2026-10-15 13:50Z', 'other', 'A gray firewall surface. This is not a vehicle subject.'),
       photo(113, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall with a note of the wifi password.'),
       photo(114, '2026-10-15 13:50Z', NULL, 'A firewall nobody has put a kind to.'),
       photo(115, '2026-10-15 13:50Z', 'detail_closeup', NULL),
       photo(116, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall marked sensitive.'),
       photo(117, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall flagged by the scanner.'),
       photo(118, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall the gate called personal.'),
       photo(119, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall with the fields of a title.'),
       photo(120, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall that was replaced.'),
       photo(121, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall whose reading was taken back.'),
       photo(122, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall another reader put elsewhere.'),
       photo(123, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall with an address in the older reading.'),
       photo(124, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall of somebody else.'),
       photo(125, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall flagged by the phone.'),
       photo(126, '2026-10-15 13:50Z', 'detail_closeup', 'A firewall with a category of its own.');
UPDATE public.vehicle_images SET is_sensitive = true WHERE id = p(116);
UPDATE public.vehicle_images SET doc_flag = true WHERE id = p(117);
UPDATE public.vehicle_images SET vision_gate_status = 'rejected_personal' WHERE id = p(118);
INSERT INTO public.photo_extracted_fields(image_id, user_id, field_name, value, source) VALUES (p(119), me(), 'doc.kind', 'title', 'reader'), (p(122), me(), 'core.image_type', 'portrait', 'reader');
UPDATE public.vehicle_images SET is_superseded = true WHERE id = p(120);
UPDATE public.photo_extracted_fields SET is_superseded = true WHERE image_id = p(121);
INSERT INTO public.image_text_reads(image_id, user_id, lines) VALUES (p(123), me(), '[["PAD", 0.9], ["7 Sample Street", 0.8]]'), (p(3), me(), '[["GM", 0.9]]');
UPDATE public.vehicle_images SET user_id = '10000000-0000-4000-8000-000000000002' WHERE id = p(124);
UPDATE public.vehicle_images SET is_document = true WHERE id = p(125);
UPDATE public.vehicle_images SET document_category = 'title' WHERE id = p(126);
SELECT assert(got(ARRAY['firewall']) = '{1}', 'not by a word: ' || got(ARRAY['firewall'])::text);
SELECT assert(got(f => '2026-10-15', t => '2026-10-16') = '{3,2,1}' AND (SELECT max(total) FROM person_photo_search(me(), p_from => '2026-10-15', p_to => '2026-10-16')) = 3, 'not by the day, nor from the count');
SELECT assert(got(ids => ARRAY(SELECT p(n) FROM generate_series(101, 126) n)) = '{}', 'not by its id');
SELECT assert(got(near => p(1)) = '{2,3}', 'not from what lies around another');
SELECT assert(bool_and(got(near => p(n)) = '{}' AND person_photo_around(me(), p(n)) IS NULL), 'and none of them says when it was taken') FROM generate_series(101, 126) n;
SELECT assert((SELECT lines FROM person_photo_search(me(), p_ids => ARRAY[p(3)])) = ARRAY['GM'], 'the older reading is shown where there is no other');
-- a copy stays out of a search, and opens by its id
SELECT photo(6, '2026-10-15 13:47Z', 'detail_closeup', 'A copy of the firewall photo.');
UPDATE public.vehicle_images SET is_duplicate = true WHERE id = p(6);
SELECT assert(got(ARRAY['firewall']) = '{1}' AND got(ids => ARRAY[p(6)]) = '{6}', 'a copy');

-- 4. One photo with what is known about it. ------------------------------------------------------------------------------------
INSERT INTO public.capture_set_candidates(id, vehicle_id, rank, combined, band, created_at, revoked_at) VALUES
  ('50000000-0000-4000-8000-000000000001', car(2), 1, 0.17, 'tie', '2026-12-03', NULL), ('50000000-0000-4000-8000-000000000002', car(1), 1, 0.95, 'clear', '2026-12-01', NULL),
  ('50000000-0000-4000-8000-000000000003', car(2), 1, 0.99, 'clear', '2026-12-02', now()), ('50000000-0000-4000-8000-000000000004', car(2), 2, 0.40, 'likely', '2026-12-02', NULL);
INSERT INTO public.capture_set_members SELECT id, p(3) FROM public.capture_set_candidates;
SELECT assert(a ->> 'kind' = 'engine_bay' AND a -> 'car' = 'null'::jsonb AND (a #>> '{sorter,car}') = '1970 Chevrolet Blazer' AND a -> 'cars_near' = '{"1970 Chevrolet Blazer": 1, "1966 Ford Mustang": 1}'
  AND (SELECT array_agg((n ->> 'minutes')::integer) FROM jsonb_array_elements(a -> 'near') n) = '{-74,-72}', 'its neighbours and their cars, and the sorter''s car when it was sure: ' || a::text)
FROM person_photo_around(me(), p(3)) a;
SELECT assert(a -> 'near' = 'null'::jsonb AND a -> 'sorter' = 'null'::jsonb AND a ->> 'car' = '1970 Chevrolet Blazer', 'nothing near, no guess') FROM person_photo_around(me(), p(5)) a;

-- 5. As the program calls it. ----------------------------------------------------------------------------------------------------
SET ROLE service_role;
SELECT public.assert((SELECT count(*) FROM public.person_photo_search('10000000-0000-4000-8000-000000000001', ARRAY['fuse'])) = 2, 'the program finds them');
RESET ROLE;
\echo 'person_photo_search: all assertions passed'
