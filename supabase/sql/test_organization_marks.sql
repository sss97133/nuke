-- Contract for 20261230200000_organization_marks.sql. Disposable PG17; synthetic rows only; never production.
--   * a mark goes to the organization its source is linked to, not to a second organization with the same file;
--   * two unlinked organizations with the same file are left out, not guessed, and so are two linked ones beside a third;
--   * a light and a dark screen get different files; a photo always gets the dark one;
--   * a tile is offered as an avatar and nowhere else, and no row can change that;
--   * a mark cannot be called a tile, or not a tile, against its own measurement; anon reads and cannot write;
--   * replay changes nothing.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE TABLE public.organizations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), business_name text, logo_url text, metadata jsonb DEFAULT '{}');
CREATE TABLE public.observation_sources (slug text PRIMARY KEY, business_id uuid REFERENCES public.organizations(id));
CREATE TABLE public.pipeline_registry (id uuid DEFAULT gen_random_uuid(), table_name text, column_name text, owned_by text,
  description text, do_not_write_directly boolean, write_via text);
INSERT INTO public.organizations (id, business_name, logo_url) VALUES
  ('00000000-0000-0000-0000-000000000001', 'House, linked', 'https://nuke.ag/source-logos/bat.png'),
  ('00000000-0000-0000-0000-000000000002', 'House, second record', 'https://nuke.ag/source-logos/bat.png'),
  ('00000000-0000-0000-0000-000000000003', 'Tile house', 'https://nuke.ag/source-logos/hemmings.png'),
  ('00000000-0000-0000-0000-000000000004', 'Underscore file', 'https://nuke.ag/source-logos/ebay_motors.png'),
  ('00000000-0000-0000-0000-000000000005', 'Twin A', 'https://nuke.ag/source-logos/gooding.png'),
  ('00000000-0000-0000-0000-000000000006', 'Twin B', 'https://nuke.ag/source-logos/gooding.png'),
  ('00000000-0000-0000-0000-000000000007', 'Linked twin A', 'https://nuke.ag/source-logos/mecum.png'),
  ('00000000-0000-0000-0000-000000000008', 'Linked twin B', 'https://nuke.ag/source-logos/mecum.png'),
  ('00000000-0000-0000-0000-000000000009', 'Unlinked third', 'https://nuke.ag/source-logos/mecum.png');
INSERT INTO public.observation_sources VALUES
  ('mecum', '00000000-0000-0000-0000-000000000007'), ('mecum-two', '00000000-0000-0000-0000-000000000008'),
  ('bat', '00000000-0000-0000-0000-000000000001'), ('hemmings', '00000000-0000-0000-0000-000000000003');
\ir ../migrations/20261230200000_organization_marks.sql
\ir ../migrations/20261230200000_organization_marks.sql
DO $$
DECLARE one constant uuid := '00000000-0000-0000-0000-000000000001'; tile constant uuid := '00000000-0000-0000-0000-000000000003';
BEGIN
  ASSERT (SELECT array_agg(organization_id::text || ground ORDER BY ground) FROM organization_marks WHERE mark_key='bat')
         = ARRAY[one::text || 'dark', one::text || 'light'], 'the linked organization owns both versions';
  ASSERT NOT EXISTS (SELECT 1 FROM organization_marks WHERE mark_key='gooding'), 'two unlinked candidates are left out';
  ASSERT NOT EXISTS (SELECT 1 FROM organization_marks WHERE mark_key='mecum'), 'two linked candidates never fall through to an unlinked one';
  ASSERT EXISTS (SELECT 1 FROM organization_marks WHERE mark_key='ebay-motors'), 'the underscore copy resolves';
  ASSERT (SELECT file_path FROM organization_mark_choice WHERE organization_id=one AND placement='control' AND scheme='light') = '/org-marks/bat.svg';
  ASSERT (SELECT file_path FROM organization_mark_choice WHERE organization_id=one AND placement='control' AND scheme='dark') = '/org-marks/bat-on-dark.svg';
  ASSERT (SELECT array_agg(DISTINCT file_path) FROM organization_mark_choice WHERE organization_id=one AND placement='photo') = ARRAY['/org-marks/bat-on-dark.svg'];
  ASSERT (SELECT array_agg(DISTINCT placement) FROM organization_mark_choice WHERE organization_id=tile) = ARRAY['avatar'], 'a tile is only an avatar';
  ASSERT (SELECT count(*) FROM (SELECT 1 FROM organization_mark_choice GROUP BY organization_id, placement, scheme HAVING count(*) > 1) d) = 0, 'one file per place';
  ASSERT (SELECT count(*) FROM pipeline_registry) = 2, 'replay registers once';
  BEGIN UPDATE organization_mark_placements SET accepts_own_ground = true WHERE placement='control'; RAISE EXCEPTION 'tile allowed in a control';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN UPDATE organization_marks SET own_ground = false WHERE organization_id = tile; RAISE EXCEPTION 'a tile was relabelled';
  EXCEPTION WHEN check_violation THEN NULL; END;
  SET LOCAL ROLE anon;
  ASSERT (SELECT count(*) FROM organization_mark_choice) > 0, 'anon reads the choice';
  BEGIN DELETE FROM organization_marks; RAISE EXCEPTION 'anon wrote'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
END $$;
\echo organization_marks contract ok
