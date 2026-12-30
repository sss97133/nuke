-- Stack registry: S62 version 1, "A photo library as a work history", registered as the question being built.
--
-- Defect: the owner's first product (2026-12-16: a person's photo library mapped to their career; 2026-12-15: judged from a
-- new person's first minute) was in no registered question. The registry held 66 questions, 65 of them about the market
-- or the machine and one about a wiring harness, so the list agents work from could not show what this one waits on.
-- Status building is the registry's own word for a question whose layers are under construction; no question carried it.
-- 20261230023500 puts its open needs first in v_stack_needs_open.
--
-- NEEDS (12), each something the question cannot do without. Read live 2026-12-30:
--   log        library_inventory.first_seen_at   83,538 photos, newest 2026-12-29; present
--              work_sessions.created_at          2,087 sessions, newest 2026-12-05; stale, sessions wait on photos filed to a car
--   key        work_sessions.vehicle_id          filled on every row; present
--              work_sessions.place_id            20261230021000 fills it on 96.2% of the sessions with a located photo
--                                                (1,613 of 1,676; the other 400 have none), so located_photos is its denominator
--              library photo to vehicle key      missing: of 438 photos landed within three days of being taken since 2026-11-16, none names a car
--              work place to organization key    missing: 4 of 584 places carry a name, none a key
--              person subject                    missing, shared with S61
--   dimension  library_places, person_organization_roles  present
--   fold       library_career_map                present
--   feature    image fold                        missing, shared with S33: what was done, read from the photos of a session
--   outcome    work_sessions.owner_confirmed_at  a clock, not a fill: answers have to keep arriving (4 ever, on 2,087
--                                                sessions); a person is not asked to confirm every row
-- Rows only, in the registry's own tables, by its writer (a migration). Append-only, so no rollback file: a mistake is
-- corrected by version 2. Contract: supabase/sql/test_stack_registry.sql applies this file last. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.stack_substrates (substrate, note, source, registered_by)
VALUES
  ('library photo to vehicle key',
   'Which vehicle a photo in a person''s own library shows, and who or what says so: the person''s album or tap, a plate or VIN in the frame, the work around it at the time. Today the only link is vehicle_images.vehicle_id, reached through exif_data uuid. Measured 2026-12-17: time, place, colour and on-device likeness do not split a run of photos by car well enough to file them alone; propose a break and let the person confirm it.',
   'Owner direction 2026-12-15 to 2026-12-17; measured 2026-12-30', 'claude-code (Opus 5.6), for the owner'),
  ('work place to organization key',
   'Which shop, site or client a place in a person''s library is, as organizations.id. library_places carries candidate rows in name_rows and no key.',
   'Measured 2026-12-30', 'claude-code (Opus 5.6), for the owner')
ON CONFLICT (substrate) DO NOTHING;

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status, source, supersedes_version, registered_by)
VALUES
  ('S62', 1, 'A photo library as a work history',
   'From a person''s own photo library: what have they worked on, where, for whom, when and for how long, starting with the first minute they connect it?',
   'people and reputation',
   ARRAY[
     'log: each photo''s time, coarse place and device as taken (library_inventory); a session per car and day (work_sessions)',
     'key: photo to vehicle; session to vehicle and place; place to organization; the person as a subject of their own',
     'dimension: the places in a library (library_places); roles held at organizations (person_organization_roles)',
     'fold: places and spans by year (library_career_map); sessions and cars by year and place (v_library_career_work)',
     'baseline: not registered yet. How long the same kind of work usually takes',
     'residual: not registered yet. What this history shows that a usual one does not',
     'feature: what was done in a session, read from its photos',
     'prediction: not registered yet. Work this person could take on next',
     'outcome: the person confirms or corrects an entry'
   ],
   NULL,
   'The person whose photos they are; then anyone they choose to show it to.',
   'The share of entries the person confirms unchanged, and the number of people besides the owner whose library has a map.',
   'building',
   'Owner direction 2026-12-15 and 2026-12-16; needs read live 2026-12-30.',
   NULL, 'claude-code (Opus 5.6), for the owner')
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
VALUES
  ('S62', 1, 'log', 'intake', 'library_inventory.first_seen_at', NULL, interval '2 days', 'photos reaching the ledger as they are taken'),
  ('S62', 1, 'log', 'intake', 'work_sessions.created_at', NULL, interval '14 days', 'sessions made from photos filed to a car'),
  ('S62', 1, 'key', 'column', 'work_sessions.vehicle_id', NULL, NULL, 'what was worked on'),
  ('S62', 1, 'key', 'column', 'work_sessions.place_id', 'work_sessions.located_photos', NULL, 'where; a session with no located photo stays empty'),
  ('S62', 1, 'key', 'abstract', 'library photo to vehicle key', NULL, NULL, 'which car a photo shows, and who or what says so. Propose a break in a run of photos and let the person confirm it; filing photos alone was measured 2026-12-17 and does not hold'),
  ('S62', 1, 'key', 'abstract', 'work place to organization key', NULL, NULL, 'for whom'),
  ('S62', 1, 'key', 'abstract', 'person subject', NULL, NULL, 'the person, apart from their login'),
  ('S62', 1, 'dimension', 'table', 'library_places', NULL, NULL, 'the places in a library'),
  ('S62', 1, 'dimension', 'table', 'person_organization_roles', NULL, NULL, 'roles held, with dates'),
  ('S62', 1, 'fold', 'function', 'library_career_map', NULL, NULL, 'places and spans by year'),
  ('S62', 1, 'feature', 'abstract', 'image fold', NULL, NULL, 'what was done in a session'),
  ('S62', 1, 'outcome', 'intake', 'work_sessions.owner_confirmed_at', NULL, interval '30 days', 'the person answered in the last month: this entry is right, or here is the correction')
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;
COMMIT;
