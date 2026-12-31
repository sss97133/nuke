-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_island_shelf_kept.sql
-- Proves 20261230151800_island_shelf_kept.sql, with the job as 20261230214210_island_shelf_sold.sql writes it, the last of its three versions: the list a phone reads is the counted one, kept; it changes when the job runs and not before;
-- a photograph shows only while a piece on that very shop's shelf carries it, the chosen ones first, and a daily feed fills the places left;
-- kinds are the shop's own words for its goods; read_on is the island's day; a shelf that is gone leaves; a list that misses a shelf fails
-- the job's check; a phone can read the list and change nothing.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.concierge_products') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable PG17 database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
-- Production's own defaults: a new table, view or function is open to everyone until its migration closes it.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
CREATE FUNCTION public.ok(what text, passed boolean) RETURNS text LANGUAGE plpgsql AS
$$ BEGIN IF passed IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RETURN 'ok: ' || what; END $$;
CREATE FUNCTION public.o(shop text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5(shop)::uuid $$;

-- The tables as they are live, and stand-ins for pg_cron and the job registry that keep what they are told.
CREATE SCHEMA island;
GRANT USAGE ON SCHEMA island TO service_role;
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text NOT NULL, website text);
CREATE TABLE public.concierge_products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL REFERENCES public.organizations, name text NOT NULL, description text,
  kind text NOT NULL DEFAULT 'retail_item', price numeric, currency text NOT NULL DEFAULT 'EUR', source text NOT NULL DEFAULT 'hand',
  method text NOT NULL, observed_at timestamptz NOT NULL, provenance jsonb NOT NULL DEFAULT '{}', media jsonb NOT NULL DEFAULT '[]',
  structured_data jsonb NOT NULL DEFAULT '{}', access_tier text NOT NULL DEFAULT 'public', status text NOT NULL DEFAULT 'live',
  is_superseded boolean NOT NULL DEFAULT false, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.concierge_partner_connections (id uuid PRIMARY KEY, read_whole_at timestamptz);
CREATE TABLE public.job_assay_readings (
  jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms integer, attempted_at timestamptz, attempt_error text,
  refresh_every interval NOT NULL, fresh_for interval NOT NULL);
CREATE TABLE public.done_checks (
  key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' in count_sql) = 0),
  said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30));
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_partner_connections ENABLE ROW LEVEL SECURITY;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(i bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = i RETURNING true $$;
CREATE TABLE public.registered (jobname text PRIMARY KEY, per_hour integer);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ INSERT INTO public.registered VALUES (p_jobname, p_max_runs_per_hour) $$;

-- The guard over new views, and the two views as they are live, from the migrations that last wrote them.
\ir ../migrations/20261014214500_view_write_guard.sql
CREATE TABLE public.listed (org_id uuid, kind text, name text, website text);
CREATE VIEW public.v_island_place WITH (security_invoker = true) AS SELECT * FROM public.listed;
\ir ../migrations/20261230053000_island_shelf.sql
\set piece `sed -n '/^CREATE OR REPLACE VIEW public.concierge_shelf_piece/,/;$/p' supabase/migrations/20261230093700_concierge_partner_feed_land.sql`
:piece
REVOKE ALL ON public.concierge_shelf_piece FROM PUBLIC, anon, authenticated;
\set counted `sed -n '/^CREATE OR REPLACE VIEW public.v_island_shelf/,/;$/p' supabase/migrations/20261230063000_concierge_one_reading_per_menu.sql`
:counted
RESET lock_timeout; RESET statement_timeout;

-- 'fed' is read every day, 'lapsed' was read by the same reader six weeks ago, 'hand' and 'other' were read by hand in July, 'table' is a
-- restaurant, 'guide' one known from a printed guide, 'gone' a shop that will close.
INSERT INTO public.organizations (id, business_name) SELECT o(s), s FROM unnest('{fed,lapsed,hand,other,table,guide,gone}'::text[]) s;
INSERT INTO public.listed SELECT o(v.s), v.k, v.s, NULL FROM (VALUES ('fed', 'shop'), ('hand', 'shop'), ('table', 'restaurant')) v(s, k);
INSERT INTO public.concierge_partner_connections VALUES (o('fed'), now() - interval '2 hours'), (o('lapsed'), now() - interval '45 days');
CREATE FUNCTION public.pic(n text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 'https://cdn.shopify.com/s/files/' || n || '.jpg' $$;
INSERT INTO public.concierge_products (org_id, name, source, method, observed_at, provenance, media, structured_data, created_at)
SELECT o(v.shop), v.name, 'partner_feed', 'shopify_public_feed', now() - interval '60 days', jsonb_build_object('connection_id', o(v.shop)),
       jsonb_build_object('images', to_jsonb(v.pics)), jsonb_build_object('product_type', v.section), now() - v.age * interval '1 day'
  FROM (VALUES
    ('fed', 'Swim old', 'SWIMSHORT', 9, ARRAY[pic('swim-old') || '?v=1', pic('swim-old-back') || '?v=1']), ('fed', 'Swim new', 'SWIMSHORT', 1, ARRAY[pic('swim-new') || '?v=2']),
    ('fed', 'Swim mid', 'SWIMSHORT', 5, ARRAY[pic('swim-mid')]), ('fed', 'Swim bare', 'SWIMSHORT', 0, ARRAY[]::text[]),
    ('fed', 'Top one', 'TOP_BIKINI', 1, ARRAY[pic('top')]), ('fed', 'Top two', 'TOP_BIKINI', 2, ARRAY[pic('top-two')]), ('fed', 'Top three', 'TOP_BIKINI', 3, ARRAY[pic('top-three')]),
    ('fed', 'E-Gift card', 'Gift Card', 1, ARRAY[pic('gift')]), ('fed', 'Card two', 'Gift Card', 1, ARRAY[pic('gift2')]), ('fed', 'Card three', 'Gift Card', 1, ARRAY[pic('gift3')]),
    ('fed', 'Card four', 'Gift Card', 1, ARRAY[pic('gift4')]), ('fed', 'Card five', 'Gift Card', 1, ARRAY[pic('gift5')]),
    ('fed', 'Hat', 'Hat', 1, ARRAY[pic('hat-size-chart')]), ('fed', 'Hat two', 'Hat', 2, ARRAY[pic('hat')]), ('fed', 'Belt', 'Belt', 1, ARRAY[pic('belt') || '?v=3']),
    ('lapsed', 'Dress', 'Dress', 1, ARRAY[pic('lapsed')])) v(shop, name, section, age, pics);
INSERT INTO public.concierge_products (org_id, name, kind, method, observed_at, media, structured_data)
SELECT o(v.shop), v.name, v.kind, v.method, v.seen::timestamptz, CASE WHEN v.pic IS NULL THEN '[]' ELSE jsonb_build_array(jsonb_build_object('url', v.pic, 'type', 'image')) END,
       jsonb_build_object('product_type', v.section)
  FROM (VALUES
    ('hand', 'One', 'retail_item', 'web_scrape', '2026-07-21 02:00Z', 'https://hand.example/one.jpg?x=1', 'simple'), ('hand', 'Two', 'retail_item', 'web_scrape', '2026-07-01', 'https://hand.example/two.jpg', 'simple'),
    ('hand', 'Three', 'retail_item', 'web_scrape', '2026-07-01', 'https://hand.example/three.jpg', 'simple'), ('hand', 'Four', 'retail_item', 'web_scrape', '2026-07-01', 'https://hand.example/four.jpg', 'EB Hard Stock'),
    ('hand', 'Five', 'retail_item', 'web_scrape', '2026-07-01', 'https://hand.example/five.jpg', 'EB Hard Stock'), ('hand', 'Six', 'retail_item', 'web_scrape', '2026-07-01', NULL, 'EB Hard Stock'),
    ('other', 'Ring', 'artwork', 'web_scrape', '2026-07-01', 'https://hand.example/ring.jpg', 'drts_plug_in'), ('other', 'Ring two', 'artwork', 'web_scrape', '2026-07-01', NULL, 'drts_plug_in'),
    ('other', 'Ring three', 'artwork', 'web_scrape', '2026-07-01', NULL, 'drts_plug_in'), ('other', 'Vase', 'artwork', 'web_scrape', '2026-07-01', NULL, 'Vase'), ('other', 'Vase two', 'artwork', 'web_scrape', '2026-07-01', NULL, 'Vase'),
    ('table', 'Lobster', 'dish', 'menu_sweep', '2026-07-03', 'https://table.example/lobster.jpg', 'Mains'), ('table', 'Tart', 'dish', 'menu_sweep', '2026-07-03', NULL, 'Desserts'),
    ('table', 'Snapper', 'dish', 'menu_sweep', '2026-07-03', NULL, 'Mains'), ('table', 'Rib', 'dish', 'menu_sweep', '2026-07-03', NULL, 'Mains'),
    ('guide', 'Fish', 'dish', 'publication_ocr', '2024-01-01', NULL, 'Mains'), ('gone', 'Lamp', 'retail_item', 'web_scrape', '2026-07-01', NULL, 'Lamp')
  ) v(shop, name, kind, method, seen, pic, section);

-- The shops the migration names, so that its own rows meet the foreign key.
\set shops `grep -oE "^  \\('[0-9a-f-]{36}'" -h supabase/migrations/20261230151800_island_shelf_kept.sql supabase/migrations/20261230223000_island_shelf_open_stores.sql | tr -d " ('" | sort -u | paste -sd, -`
INSERT INTO public.organizations (id, business_name) SELECT s::uuid, 'chosen' FROM unnest(string_to_array(:'shops', ',')) s;
SELECT string_agg(s::text, E'\n' ORDER BY s.shelf_org_id) AS counted FROM public.v_island_shelf s \gset
\ir ../migrations/20261230151800_island_shelf_kept.sql
\ir ../migrations/20261230223000_island_shelf_open_stores.sql
CREATE TABLE island.shelf_place (shelf_org_id uuid, found text, place_org_id uuid); -- the findings, tested in test_island_shops_on_map.sql
\ir ../migrations/20261230214210_island_shelf_sold.sql
RESET lock_timeout; RESET statement_timeout;

SELECT ok('the list says what the count said before it was moved', :'counted' = string_agg((SELECT x FROM (SELECT s.shelf_org_id, s.org_id, s.offers, s.pieces, s.as_of, s.sections) x)::text, E'\n' ORDER BY s.shelf_org_id)
   AND :'counted' = (SELECT string_agg((SELECT x FROM (SELECT c.shelf_org_id, c.org_id, c.offers, c.pieces, c.as_of, c.sections) x)::text, E'\n' ORDER BY c.shelf_org_id) FROM public.island_shelf_count c)) FROM public.v_island_shelf s;
SELECT ok('every chosen photograph is one address on one server, each shop''s from 1 up, the first at least 600 px wide',
          count(*) > 150 AND count(*) FILTER (WHERE split_part(p.shown, '/', 3) <> split_part(p.on_piece, '/', 3)) = 0 AND count(*) FILTER (WHERE p.place = 1 AND p.width < 600) = 0
          AND bool_and(p.place = p.nth)) FROM (SELECT *, row_number() OVER (PARTITION BY org_id ORDER BY place) AS nth FROM island.shelf_photo) p;
SELECT ok('the job runs twice an hour, after the feeds, inside its budget', (SELECT count(*) = 1 AND bool_and(schedule = '27,57 * * * *' AND command ~ 'island_shelf_board_keep') FROM cron.job)
          AND (SELECT per_hour = 2 FROM public.registered WHERE jobname = 'island-shelf-board'));

-- What a phone gets of a shop: its photographs by their file names, its kinds, its day.
CREATE FUNCTION public.window_of(shop text) RETURNS text LANGUAGE sql AS $$
  SELECT format('%s | %s | %s', coalesce((SELECT string_agg(regexp_replace(p, '^.*/', ''), ' ' ORDER BY n) FROM unnest(s.photos) WITH ORDINALITY x(p, n)), '-'), coalesce(array_to_string(s.kinds, ','), '-'), coalesce(s.read_on::text, '-'))
    FROM public.v_island_shelf s WHERE s.shelf_org_id = public.o(shop) $$;
INSERT INTO island.shelf_photo (org_id, place, on_piece, shown, width, height, basis)
SELECT o(v.shop), v.place, v.at, v.at || v.rest, 800, 1200, 'a stand-in for a look' FROM (VALUES
  ('hand', 1, 'https://hand.example/one.jpg', '?w=800'), ('hand', 2, 'https://hand.example/ring.jpg', ''), ('hand', 3, 'https://hand.example/three.jpg', ''),
  ('hand', 4, 'https://hand.example/two.jpg', ''), ('hand', 5, 'https://hand.example/four.jpg', ''), ('hand', 6, 'https://hand.example/five.jpg', ''),
  ('fed', 1, pic('swim-old-back'), '?v=1&width=800'), ('fed', 2, pic('swim-new'), '?v=2&width=800'), ('table', 1, 'https://table.example/lobster.jpg', '')) v(shop, place, at, rest);
SET ROLE anon;
SELECT ok('nothing changes until the job runs', window_of('hand') = '- | - | 2026-07-20');
RESET ROLE;
SELECT public.island_shelf_board_keep() ->> 'status' AS status \gset
SELECT ok('the job''s own check: every piece on a shelf is counted on the list', :'status' = 'passed' AND (SELECT reading = '{"status": "passed", "shelves": 7, "of_shelves": 7, "pieces": 33, "of_pieces": 33, "with_photos": 2}'
          AND assayed_at IS NOT NULL AND fresh_for = '2 hours' FROM public.job_assay_readings WHERE jobname = 'island-shelf-board'));
SET ROLE anon;
SELECT ok('the chosen photographs in their order, four at most, none that only another shop''s piece carries; stock words are no kind; the day is the island''s',
          window_of('hand') = 'one.jpg?w=800 three.jpg two.jpg four.jpg | - | 2026-07-20');
SELECT ok('a daily feed fills the places left: the newest piece of each kind once, the largest kind first, about 800 px wide, no gift card and no size chart',
          window_of('fed') = 'swim-old-back.jpg?v=1&width=800 swim-new.jpg?v=2&width=800 top.jpg?width=800 hat.jpg?width=800 | SWIMSHORT,TOP_BIKINI | '
            || ((now() - interval '2 hours') AT TIME ZONE 'America/St_Barthelemy')::date);
SELECT ok('a feed that stopped vouches for nothing', window_of('lapsed') LIKE '- | - | ____-__-__');
SELECT ok('a plug-in''s code and a word two pieces share are no kinds', window_of('other') = '- | - | 2026-06-30');
SELECT ok('a menu has its sections, and no window', window_of('table') = '- | - | 2026-07-02' AND (SELECT sections = '{Mains,Desserts}' FROM public.v_island_shelf WHERE shelf_org_id = o('table')));
SELECT ok('a printed guide has its year and no day', window_of('guide') = '- | - | -' AND (SELECT as_of = '2024' FROM public.v_island_shelf WHERE shelf_org_id = o('guide')));
RESET ROLE;

-- The first piece of 'hand' is replaced without its picture, and 'gone' closes.
UPDATE public.concierge_products SET is_superseded = true WHERE org_id = o('hand') AND name = 'One';
UPDATE public.concierge_products SET status = 'retired' WHERE org_id = o('gone');
UPDATE public.listed SET org_id = o('other') WHERE org_id = o('hand');
SET ROLE anon;
SELECT ok('the list stands between two runs', window_of('hand') LIKE 'one.jpg%' AND window_of('gone') IS NOT NULL AND (SELECT pieces = 6 FROM public.v_island_shelf WHERE shelf_org_id = o('hand')));
RESET ROLE;
SELECT public.island_shelf_board_keep() ->> 'status' AS status \gset
SET ROLE anon;
SELECT ok('a photograph goes with the last piece that carries it, and the next moves up', window_of('hand') = 'three.jpg two.jpg four.jpg five.jpg | - | 2026-06-30');
SELECT ok('a shelf with nothing on it leaves the list', window_of('gone') IS NULL AND (SELECT count(*) = 6 FROM public.v_island_shelf));
SELECT ok('a shop put on the map, or taken off it, is found there', (SELECT org_id = o('other') FROM public.v_island_shelf WHERE shelf_org_id = o('other')) AND (SELECT org_id IS NULL FROM public.v_island_shelf WHERE shelf_org_id = o('hand')));
RESET ROLE;
SELECT ok('and the list still says what the count says', :'status' = 'passed' AND NOT EXISTS (
  (SELECT shelf_org_id, org_id, offers, pieces, as_of, sections, sold FROM public.v_island_shelf) EXCEPT (SELECT * FROM public.island_shelf_count)) AND NOT EXISTS (
  (SELECT * FROM public.island_shelf_count) EXCEPT (SELECT shelf_org_id, org_id, offers, pieces, as_of, sections, sold FROM public.v_island_shelf)));

-- A phone reads the list, and nothing behind it, and changes nothing.
CREATE FUNCTION public.refused(stmt text) RETURNS boolean LANGUAGE plpgsql AS
$$ BEGIN EXECUTE stmt; RETURN false; EXCEPTION WHEN insufficient_privilege THEN RETURN true; END $$;
SET ROLE anon;
SELECT ok('a phone changes nothing through the list or its table', refused('UPDATE public.v_island_shelf SET pieces = 1') AND refused('DELETE FROM public.v_island_shelf') AND refused('INSERT INTO public.v_island_shelf (shelf_org_id) VALUES (NULL)')
          AND refused('UPDATE public.island_shelf_board SET pieces = 1') AND refused('DELETE FROM public.island_shelf_board') AND refused('TRUNCATE public.island_shelf_board'));
SELECT ok('nor does it reach the count, the choices, the pieces or the job', refused('SELECT count(*) FROM public.island_shelf_count') AND refused('SELECT count(*) FROM island.shelf_photo')
          AND refused('SELECT count(*) FROM public.concierge_shelf_piece') AND refused('SELECT public.island_shelf_board_keep()') AND (SELECT count(*) = 0 FROM public.concierge_products));
RESET ROLE;
SELECT count_sql AS counts FROM public.done_checks WHERE key = 'island-shops-show-a-photograph' \gset
SELECT ok('shops on the map without a photograph are counted', left_n = 1 AND of_n = 2) FROM (:counts) q;

SELECT ok('each is closed by its own grants, not by what lies behind it', NOT has_table_privilege('anon', 'public.island_shelf_count', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.island_shelf_count', 'SELECT')
          AND NOT has_function_privilege('anon', 'public.island_shelf_board_keep()', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.island_shelf_board_keep()', 'EXECUTE')
          AND (SELECT bool_and(coalesce(c.reloptions, '{}') @> '{security_invoker=true}') FROM pg_class c WHERE c.oid IN ('public.v_island_shelf'::regclass, 'public.island_shelf_count'::regclass)));

-- 'store' keeps its photographs on its own server and was read two hours ago; 'silent' was read there six weeks ago.
INSERT INTO public.organizations (id, business_name) VALUES (o('store'), 'store'), (o('silent'), 'silent');
INSERT INTO public.concierge_partner_connections VALUES (o('store'), now() - interval '2 hours'), (o('silent'), now() - interval '45 days');
INSERT INTO public.concierge_products (org_id, name, source, method, observed_at, provenance, media, structured_data, created_at)
SELECT o(v.shop), v.name, 'partner_feed', 'woocommerce_store_api', now() - interval '60 days', jsonb_build_object('connection_id', o(v.shop)),
       jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('url', 'https://store.example/' || v.photo, 'copy', 'https://store.example/' || v.copy, 'type', 'image'))),
       jsonb_build_object('product_type', v.section), now() - v.age * interval '1 day'
  FROM (VALUES
    ('store', 'Ring', 'Rings', 1, 'ring.jpg', 'ring-800x800.jpg'), ('store', 'Ring two', 'Rings', 2, 'ring.jpg', 'ring-800x800.jpg'),
    ('store', 'Bag', 'Bags', 1, 'bag.jpg', 'bag-800x800.jpg'), ('store', 'Bag two', 'Bags', 2, 'bag-two.jpg', NULL), ('store', 'Bag three', 'Bags', 3, 'bag-three.jpg', NULL),
    ('store', 'Shoe', 'Shoes', 1, 'shoe.jpg?v=3', NULL), ('store', 'Hat', 'Hats', 1, 'chapeau d’été.jpg', NULL), ('store', 'Carte cadeau', 'Cards', 1, 'card.jpg', NULL),
    ('silent', 'Vase', 'Vases', 1, 'vase.jpg', NULL)
  ) v(shop, name, section, age, photo, copy);
INSERT INTO island.shelf_photo (org_id, place, on_piece, shown, width, height, basis)
VALUES (o('store'), 1, 'https://store.example/ring.jpg', 'https://store.example/ring-768x768.jpg', 768, 768, 'a stand-in for a look');
SELECT public.island_shelf_board_keep() ->> 'status' AS status \gset
SET ROLE anon;
SELECT ok('a store read this month fills its window from its own server: the copy it keeps, else the photograph as it is, none twice and none a phone cannot open',
          :'status' = 'passed' AND window_of('store') = 'ring-768x768.jpg bag-800x800.jpg shoe.jpg?v=3 | Bags | ' || ((now() - interval '2 hours') AT TIME ZONE 'America/St_Barthelemy')::date);
SELECT ok('and one not read for six weeks vouches for nothing', window_of('silent') LIKE '- | - | ____-__-__');
RESET ROLE;

-- A count that misses a shelf is heard.
CREATE OR REPLACE VIEW public.island_shelf_count WITH (security_invoker = true) AS
  SELECT s.shelf_org_id, s.org_id, s.offers, s.pieces, s.as_of, s.sections, s.sold FROM public.island_shelf_board s WHERE s.shelf_org_id <> o('fed');
SELECT ok('a list that misses a shelf fails the job''s check', public.island_shelf_board_keep() ->> 'status' = 'failed');
