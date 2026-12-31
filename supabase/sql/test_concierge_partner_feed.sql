-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_concierge_partner_feed.sql
-- Proves 20261230093700_concierge_partner_feed_land.sql, 20261230094100_concierge_partner_feed_currency.sql and
-- 20261230105341_concierge_partner_refusals_heard.sql: a shop's reading never leaves a piece live twice, closes nothing unless the whole
-- shop was read, and lands no price in a currency the shop's own page did not confirm; an unchanged piece keeps its row and stays current;
-- a refusal is written down, asked again later, one shop a tick, and fails the job when it lasts; the saved prices of three shops stop
-- claiming euros; a link to a piece opens the row that has replaced it (20261230142300_mag_shop_piece_links.sql); a whole reading closes the
-- shop's rows in another currency (20261230161200_concierge_partner_other_currency.sql); each shop that refuses is a failure of its own, and
-- one that keeps asking for a signature is asked once a week (20261230162400_concierge_partner_each_refusal.sql); an open store, whose shop
-- did not sign up, is read by the same rules, more seldom, never sold from and never asked again after a no
-- (20261230194700_concierge_open_stores.sql), whether it runs on WooCommerce or on Shopify (20261230221930_concierge_open_shopify_stores.sql,
-- 20261231231500_concierge_ten_brand_stores.sql);
-- a day's rent names its currency (20261230214240_mag_shop_rate_currency.sql), and a rate far above the shop's others is not shown
-- (20261231045500_mag_shop_rate_held_back.sql). What a guest gets is read signed out, through the live readers.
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
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;

CREATE FUNCTION public.ok(what text, passed boolean) RETURNS text LANGUAGE plpgsql AS
$$ BEGIN IF passed IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RETURN 'ok: ' || what; END $$;
CREATE FUNCTION public.refused(what text, stmt text, state text) RETURNS text LANGUAGE plpgsql AS
$$ BEGIN
  BEGIN EXECUTE stmt; EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE <> state THEN RAISE EXCEPTION 'FAILED: % (% %)', what, SQLSTATE, SQLERRM; END IF; RETURN 'ok: ' || what; END;
  RAISE EXCEPTION 'FAILED: % (it was accepted)', what; END $$;

-- The tables as they are live.
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text NOT NULL, city text, logo_url text, website text, metadata jsonb DEFAULT '{}');
CREATE TABLE public.concierge_products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL REFERENCES public.organizations, name text NOT NULL, description text,
  kind text NOT NULL DEFAULT 'other' CHECK (kind IN ('dish', 'drink', 'retail_item', 'artwork', 'treatment', 'experience', 'other')),
  price numeric CHECK (price IS NULL OR price >= 0), currency text NOT NULL DEFAULT 'EUR', price_unit text NOT NULL DEFAULT 'each',
  source text NOT NULL, method text NOT NULL, observed_at timestamptz NOT NULL, trust text NOT NULL DEFAULT 'T3' CHECK (trust IN ('T1', 'T2', 'T3')),
  confidence_score numeric, provenance jsonb NOT NULL DEFAULT '{}', media jsonb NOT NULL DEFAULT '[]', structured_data jsonb NOT NULL DEFAULT '{}',
  access_tier text NOT NULL DEFAULT 'public' CHECK (access_tier IN ('public', 'member', 'gated')),
  status text NOT NULL DEFAULT 'live' CHECK (status IN ('live', 'review', 'quarantined', 'sold', 'retired')),
  is_superseded boolean NOT NULL DEFAULT false, superseded_by uuid REFERENCES public.concierge_products, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX concierge_products_org_idx ON public.concierge_products (org_id, kind) WHERE status = 'live';
CREATE TABLE public.concierge_partner_connections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL REFERENCES public.organizations, channel text NOT NULL, endpoint text,
  credential_secret_id uuid, mandate text NOT NULL DEFAULT 'display', access_tier_default text NOT NULL DEFAULT 'public',
  consent jsonb NOT NULL DEFAULT '{}', status text NOT NULL DEFAULT 'invited', sync_interval_minutes integer NOT NULL DEFAULT 1440,
  last_sync_at timestamptz, next_sync_at timestamptz, last_sync_count integer, last_error text,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE (org_id, channel));
CREATE TABLE public.concierge_partner_sync_runs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), connection_id uuid NOT NULL REFERENCES public.concierge_partner_connections,
  started_at timestamptz NOT NULL DEFAULT now(), finished_at timestamptz, ok boolean, items_seen integer NOT NULL DEFAULT 0,
  items_landed integer NOT NULL DEFAULT 0, items_superseded integer NOT NULL DEFAULT 0, error text);
CREATE TABLE public.job_assay_readings (
  jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms integer, attempted_at timestamptz, attempt_error text,
  refresh_every interval NOT NULL, fresh_for interval NOT NULL, CHECK (refresh_every > '0' AND fresh_for > refresh_every),
  CHECK ((assayed_at IS NULL) = (elapsed_ms IS NULL) AND elapsed_ms >= 0));
CREATE TABLE public.job_health_failures (
  id bigserial PRIMARY KEY, jobname text NOT NULL, check_key text NOT NULL, first_failed_at timestamptz NOT NULL, last_seen_at timestamptz NOT NULL,
  cleared_at timestamptz, last_reading jsonb, CHECK (check_key = ANY (ARRAY['assay', 'runs']) OR check_key ~ '^item:[a-z0-9_-]+$'));
CREATE UNIQUE INDEX job_health_failures_open ON public.job_health_failures (jobname, check_key) WHERE cleared_at IS NULL;
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_partner_connections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_partner_sync_runs ENABLE ROW LEVEL SECURITY;

-- Stand-ins for pg_cron, pg_net and the job registry: they keep what they are told.
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint PRIMARY KEY, jobname text, schedule text, command text, active boolean DEFAULT true);
INSERT INTO cron.job VALUES (496, 'concierge-partner-sync', '23 * * * *', 'every due shop at once');
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL, database text DEFAULT NULL, username text DEFAULT NULL,
  active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job j SET schedule = coalesce($2, j.schedule), command = coalesce($3, j.command), active = coalesce($6, j.active) WHERE j.jobid = $1 $$;
CREATE SCHEMA net;
CREATE TABLE net.sent (n bigserial, url text, body jsonb);
CREATE FUNCTION net.http_post(url text, body jsonb DEFAULT '{}', params jsonb DEFAULT '{}', headers jsonb DEFAULT '{}', timeout_milliseconds integer DEFAULT 5000)
  RETURNS bigint LANGUAGE sql AS $$ INSERT INTO net.sent (url, body) VALUES ($1, $2) RETURNING n $$;
CREATE FUNCTION public.get_service_url() RETURNS text LANGUAGE sql AS $$ SELECT 'https://project' $$;
CREATE FUNCTION public.get_service_role_key_for_cron() RETURNS text LANGUAGE sql AS $$ SELECT 'key' $$;
CREATE TABLE public.budget (jobname text, runs integer);
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric,
  p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT NULL,
  p_min_runs_for_rate integer DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ INSERT INTO public.budget VALUES ($1, $3) $$;

-- How a failed check is kept, as it is live (20261230012100 and before): opened once, then only its last reading moves, until it is cleared.
CREATE FUNCTION public.job_health_failure_step(p_jobname text, p_check text, p_failed boolean, p_at timestamptz, p_reading jsonb) RETURNS void
LANGUAGE plpgsql AS $$ BEGIN
  IF p_failed THEN
    UPDATE public.job_health_failures SET last_seen_at = greatest(last_seen_at, p_at), last_reading = p_reading WHERE jobname = p_jobname AND check_key = p_check AND cleared_at IS NULL;
    IF NOT FOUND THEN INSERT INTO public.job_health_failures (jobname, check_key, first_failed_at, last_seen_at, last_reading) VALUES (p_jobname, p_check, p_at, p_at, p_reading); END IF;
  ELSE UPDATE public.job_health_failures SET cleared_at = greatest(p_at, last_seen_at) WHERE jobname = p_jobname AND check_key = p_check AND cleared_at IS NULL; END IF;
END $$;

-- The guard over new views, and the readers guests use, from the migrations that last wrote them.
\ir ../migrations/20261014214500_view_write_guard.sql
CREATE VIEW public.v_island_place WITH (security_invoker = true) AS
  SELECT id AS org_id, business_name AS name, 'shop'::text AS kind, website FROM public.organizations;
CREATE FUNCTION public.mag_canon_brand_base(raw text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT lower(btrim(raw)) $$;
\set products `sed -n '/^CREATE OR REPLACE FUNCTION public.mag_shop_products(/,/^\$function\$;/p' supabase/migrations/20261225104100_concierge_shop_one_piece.sql`
:products
\set types `sed -n '/^CREATE OR REPLACE FUNCTION public.mag_shop_types(/,/^\$function\$;/p' supabase/migrations/20261225104100_concierge_shop_one_piece.sql`
:types
\set directory `sed -n '/^CREATE OR REPLACE FUNCTION public.mag_shop_directory(/,/^\$function\$;/p' supabase/migrations/20261225081200_concierge_shop_public_reader.sql`
:directory
\ir ../migrations/20261230053000_island_shelf.sql
\ir ../migrations/20261230063000_concierge_one_reading_per_menu.sql
RESET lock_timeout; RESET statement_timeout;

-- Five shops as they stood on 2026-12-30, under their live connection ids, a sixth that was invited and never answered, and a restaurant.
CREATE FUNCTION public.org(shop text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT CASE shop WHEN 'carla' THEN '535fd1da-5dae-4375-9aaa-4486e08f632c'
  WHEN 'kalinas' THEN '7f0ad450-53a3-4df5-853a-eb6f95635bcc' WHEN 'moon' THEN 'd15f4074-0edb-4f71-b1ee-3088119387d8'
  WHEN 'tawa' THEN '9aff9295-029b-4192-9ebb-eb692a052782' WHEN 'pasha' THEN '44ba1d4b-eed6-47f5-a46e-6991a6d22639'
  WHEN 'terra' THEN 'c658b2e4-4d43-4ac6-bcde-e0e59ae89d19' WHEN 'gaia' THEN '1435a8b6-6cb7-4519-bb75-975016d5c89d'
  WHEN 'perse' THEN 'f39d6996-a6b0-4c9d-80b8-e74b641fcc1c' WHEN 'creed' THEN 'afc4e9c1-9627-4cf1-b834-ebf5828072a8' ELSE md5(shop) END::uuid $$;
INSERT INTO public.organizations (id, business_name) SELECT org(s), s FROM unnest('{calypso,poupette,zolty,lolita,mc2,invited,restaurant}'::text[]) s;
INSERT INTO public.concierge_partner_connections (id, org_id, channel, endpoint, status, last_error, next_sync_at) VALUES
  ('d337c727-c371-48f1-9a03-c0c438d5f236', org('calypso'), 'shopify', 'calypso.example', 'error', 'shopify public feed 429', '2026-10-14 02:00Z'),
  ('01d91452-e38e-4387-83af-b312f84872ad', org('poupette'), 'shopify', 'poupette.example', 'error', 'shopify public feed 429', '2026-10-14 01:00Z'),
  ('be5551e4-630c-4dc4-aaf8-86e19994e67d', org('zolty'), 'shopify', 'zolty.example', 'error', 'shopify public feed 429', '2026-10-14 03:00Z'),
  ('494bebcd-88bd-4f73-b437-b277c0a94c33', org('lolita'), 'shopify', 'lolita.example', 'error', 'shopify public feed 429', '2026-10-14 04:00Z'),
  ('8bb63d1c-1d1d-469a-9516-152c551595fd', org('mc2'), 'shopify', 'mc2.example', 'error', 'shopify public feed 429', '2026-10-14 05:00Z'),
  (md5('invited-connection')::uuid, org('invited'), 'shopify', NULL, 'invited', NULL, NULL);
UPDATE public.concierge_partner_connections SET created_at = '2026-07-02';
CREATE FUNCTION public.conn(shop text) RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER AS
$$ SELECT id FROM public.concierge_partner_connections WHERE org_id = public.org(shop) ORDER BY channel LIMIT 1 $$; -- its Shopify shop, if it has two
INSERT INTO public.concierge_products (org_id, name, kind, price, source, method, observed_at, trust, status, provenance, media, structured_data)
SELECT org(v.shop), 'Piece ' || v.id, 'retail_item', v.price, 'partner_feed', 'shopify_public_feed', v.seen::timestamptz, 'T1', v.status,
       jsonb_build_object('connection_id', conn(v.shop), 'external_id', v.id, 'url', 'https://' || v.shop || '.example/products/' || v.id),
       '{"images": ["https://cdn.example/1.jpg"]}', jsonb_build_object('product_type', 'Dress', 'compare_at_price', v.price + 50)
  FROM (VALUES
    ('calypso', '11', 295, '2026-09-27', 'live'), ('calypso', '12', 225, '2026-07-02', 'live'), ('calypso', '13', 90, '2026-07-02', 'retired'),
    ('poupette', '21', 950, '2026-09-24', 'live'), ('zolty', '31', 1119, '2026-10-02', 'live'), ('zolty', '32', 64, '2026-09-24', 'live'),
    ('lolita', '41', 180, '2026-07-19', 'live'), ('mc2', '51', 789, '2026-07-02', 'live'), ('mc2', '51', 789, '2026-09-24', 'live'),
    ('mc2', '52', 79, '2026-09-24', 'live'),
    -- Closed by an early sync, in euros the two shops never asked: three that are published again, one that is not, one a person holds back.
    ('poupette', '21', 1900, '2026-07-02', 'retired'), ('poupette', '21', 1900, '2026-07-19', 'retired'), ('poupette', '22', 300, '2026-07-02', 'retired'),
    ('calypso', '14', 620, '2026-07-02', 'retired'), ('calypso', '16', 70, '2026-07-02', 'quarantined'), ('mc2', '54', 20, '2026-07-02', 'retired')
  ) v(shop, id, price, seen, status);
INSERT INTO public.concierge_products (org_id, name, kind, price, source, method, observed_at, structured_data) VALUES
  (org('restaurant'), 'Lobster', 'dish', 62, 'menu', 'menu_sweep', '2026-07-01', '{"section": "Mains"}'),
  (org('restaurant'), 'Old lobster', 'dish', 40, 'guestbook', 'publication_ocr', '2024-01-01', '{"section": "Mains"}');
CREATE TABLE public.before AS SELECT * FROM public.concierge_products;
CREATE TABLE public.shelf_before AS SELECT id, name, price, currency, observed_at, section FROM public.concierge_shelf_piece;

\ir ../migrations/20261230093700_concierge_partner_feed_land.sql
RESET lock_timeout; RESET statement_timeout;
SELECT ok('the shelf holds what it held, but for the older reading of a doubled piece',
  (SELECT count(*) = 1 AND bool_and(b.name = 'Piece 51' AND b.observed_at = '2026-07-02') FROM (SELECT * FROM shelf_before EXCEPT
    SELECT id, name, price, currency, observed_at, section FROM concierge_shelf_piece) b)
  AND NOT EXISTS (SELECT id FROM concierge_shelf_piece EXCEPT SELECT id FROM shelf_before));
SELECT ok('the older reading of a doubled piece points at the newer one', (SELECT o.is_superseded AND n.observed_at = '2026-09-24' AND NOT n.is_superseded
  FROM concierge_products o JOIN concierge_products n ON n.id = o.superseded_by WHERE o.name = 'Piece 51'));

\ir ../migrations/20261230094100_concierge_partner_feed_currency.sql
RESET lock_timeout; RESET statement_timeout;
\ir ../migrations/20261230105341_concierge_partner_refusals_heard.sql
RESET lock_timeout; RESET statement_timeout;
\ir ../migrations/20261230142300_mag_shop_piece_links.sql
RESET lock_timeout; RESET statement_timeout;
-- Poupette was read whole, in dollars, before the next migration ran; Calypso only in part.
INSERT INTO public.concierge_partner_sync_runs (id, connection_id, started_at, finished_at, ok, reading) VALUES
  (md5('read whole')::uuid, conn('poupette'), now() - interval '3 hours', now() - interval '3 hours', true, '{"currency": "USD", "ended": true}'),
  (md5('read in part')::uuid, conn('calypso'), now() - interval '3 hours', now() - interval '3 hours', false, '{"currency": "USD", "ended": false}');
\ir ../migrations/20261230161200_concierge_partner_other_currency.sql
RESET lock_timeout; RESET statement_timeout;
\ir ../migrations/20261230162400_concierge_partner_each_refusal.sql
RESET lock_timeout; RESET statement_timeout;
-- Three shops with an open store, under their live ids, as the readings of July left them: two stores list every piece once per language, and
-- two of Carla's pieces were saved again from the shop's front page.
INSERT INTO public.organizations (id, business_name) SELECT org(s), s FROM unnest('{carla,kalinas,moon}'::text[]) s;
INSERT INTO public.concierge_products (org_id, name, kind, price, source, method, observed_at, trust, provenance, media)
SELECT org(v.shop), v.name, 'retail_item', v.price, v.shop || '.example', 'woocommerce_store_api', '2026-07-20', 'T2',
       jsonb_build_object('woo_product_id', v.id, 'sku', v.sku, 'url', 'https://' || v.shop || '.example/' || v.tongue || 'product/' || v.id),
       jsonb_build_array(jsonb_build_object('url', 'https://' || v.shop || '.example/' || v.photo || '.jpg'))
  FROM (VALUES
    ('kalinas', 52632, '', 'Bague', 245, '', 'ring'), ('kalinas', 54136, 'en/', 'Ring', 245, '', 'ring-01'), ('kalinas', 601, '', 'Collier', 100, '', 'necklace'),
    ('kalinas', 602, 'en/', 'Necklace', 110, '', 'necklace'), ('kalinas', 603, '', 'Broche', 245, '', 'brooch'),
    ('moon', 701, '', 'Affiche', 50, 'P1', 'poster-fr'), ('moon', 702, 'en/', 'Poster', 50, 'P1', 'poster-en'),
    ('carla', 801, '', 'House – Slipper 95', 715, 'S', 'slipper'), ('carla', 802, '', 'House – Lenses – Blue', 900, 'L', 'lenses')
  ) v(shop, id, tongue, name, price, sku, photo);
INSERT INTO public.concierge_products (org_id, name, source, method, observed_at) VALUES
  (org('carla'), 'House - Slipper 95', 'merchant_site', 'agent_scrape', '2026-07-03'), (org('carla'), 'House - Lenses Lenses - Blue', 'merchant_site', 'agent_scrape', '2026-07-03'),
  (org('carla'), 'A private viewing', 'concierge', 'written_by_hand', '2026-07-03');
\ir ../migrations/20261230194700_concierge_open_stores.sql
RESET lock_timeout; RESET statement_timeout;
CREATE TABLE public.stores_added AS SELECT *, now() AS looked_at FROM public.concierge_partner_connections WHERE channel = 'woocommerce';
-- What became of a shop's closed rows: piece, price, currency, whether it still stands open, where it leads, and why.
CREATE FUNCTION public.closed(shop text) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT string_agg(concat_ws(' ', split_part(o.name, ' ', 2), o.price, o.currency, o.observed_at::date, CASE WHEN o.is_superseded THEN 'closed' ELSE 'open' END,
           coalesce('now ' || n.price || ' ' || n.currency, 'gone'), split_part(o.provenance->>'closed_because', ' ', 1)), ', ' ORDER BY o.name, o.observed_at)
    FROM public.concierge_products o LEFT JOIN public.concierge_products n ON n.id = o.superseded_by WHERE o.org_id = public.org(shop) AND o.status = 'retired' $$;
SELECT ok('a shop read whole in dollars has no euro row left open: a piece it publishes leads to its current row, one it does not is withdrawn, and each keeps what it said',
  closed('poupette') = '21 1900 EUR 2026-07-02 closed now 950 USD the, 21 1900 EUR 2026-07-19 closed now 950 USD the, 22 300 EUR 2026-07-02 closed gone withdrawn:'
  AND (SELECT count(*) = 3 AND bool_and(provenance->>'closed_by_run' = md5('read whole')::uuid::text) FROM concierge_products WHERE org_id = org('poupette') AND status = 'retired'));
SELECT ok('a shop read in part keeps its rows as they are', concierge_partner_close_other_currency(md5('read in part')::uuid) = 0
  AND closed('calypso') = '13 90 EUR 2026-07-02 open gone, 14 620 EUR 2026-07-02 open gone');
CREATE FUNCTION public.refusing() RETURNS text LANGUAGE sql AS
$$ SELECT string_agg(split_part(check_key, ':', 2), ' ' ORDER BY check_key) FROM public.job_health_failures WHERE cleared_at IS NULL $$;
CREATE FUNCTION public.live(shop text) RETURNS SETOF public.concierge_products LANGUAGE sql STABLE SECURITY DEFINER AS
$$ SELECT * FROM public.concierge_products WHERE org_id = public.org(shop) AND status = 'live' AND NOT is_superseded $$;
SELECT ok('the dollar shops'' saved prices are the same numbers, in dollars, with the date they were read',
  (SELECT string_agg(name || ' ' || price || ' ' || currency || ' ' || observed_at::date, ', ' ORDER BY name) FROM (SELECT * FROM live('calypso') UNION ALL SELECT * FROM live('poupette')) x)
  = 'Piece 11 295 USD 2026-09-27, Piece 12 225 USD 2026-07-02, Piece 21 950 USD 2026-09-24');
SELECT ok('the converted prices are withdrawn, with the struck-out ones', (SELECT count(*) = 2 AND bool_and(price IS NULL AND NOT structured_data ? 'compare_at_price') FROM live('zolty')));
SELECT ok('what was saved stays, superseded by its correction', (SELECT count(*) = 5 AND bool_and(o.is_superseded AND o.currency = 'EUR' AND o.price = b.price AND n.name = b.name)
  FROM before b JOIN concierge_products o USING (id) JOIN concierge_products n ON n.id = o.superseded_by WHERE b.status = 'live' AND b.org_id IN (org('calypso'), org('poupette'), org('zolty'))));
SELECT ok('the euro shops, the retired piece and the restaurant are as they were', NOT EXISTS (SELECT * FROM before b WHERE (b.org_id IN (org('lolita'), org('restaurant')) OR b.name IN ('Piece 13', 'Piece 52'))
  EXCEPT SELECT * FROM concierge_products));

-- One reading of a shop as the function sends it: pieces as 'id:price', the shop's own count, and the page that vouches for the currency.
CREATE FUNCTION public.pieces(seen timestamptz, VARIADIC p text[]) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_agg(jsonb_build_object('name', 'Piece ' || split_part(x, ':', 1), 'description', NULL, 'kind', 'retail_item', 'price', split_part(x, ':', 2)::numeric,
    'media', '{"images": ["https://cdn.example/1.jpg"]}'::jsonb, 'observed_at', seen,
    'structured_data', '{"product_type": "Dress", "variants": 2, "availability": {"in_stock": true}}'::jsonb,
    'provenance', jsonb_build_object('external_id', split_part(x, ':', 1), 'url', 'https://shop.example/products/' || split_part(x, ':', 1)))) FROM unnest(p) x $$;
CREATE FUNCTION public.reading(published integer, ended boolean, currency text, witness text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('method', 'shopify_public_feed', 'published', published, 'ended', ended, 'currency', currency, 'witness', CASE WHEN witness <> '' THEN
    jsonb_build_object('external_id', split_part(witness, ':', 1), 'price', split_part(witness, ':', 2)::numeric, 'price_currency', split_part(witness, ':', 3)) END) $$;
CREATE FUNCTION public.run(shop text) RETURNS uuid LANGUAGE sql AS
$$ INSERT INTO public.concierge_partner_sync_runs (connection_id, started_at) VALUES (public.conn(shop), clock_timestamp()) RETURNING id $$;
CREATE FUNCTION public.guest(shop text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', p->>'name', p->>'price', p->>'currency', left(p->>'observed_at', 10)), ', ' ORDER BY p->>'name')
    FROM json_array_elements(public.mag_shop_products(public.org(shop))->'products') p $$;
CREATE FUNCTION public.today() RETURNS text LANGUAGE sql AS $$ SELECT left(to_json(now())#>>'{}', 10) $$;

-- As the edge function calls it.
SET ROLE service_role;
SELECT ok('a first whole reading replaces, adds and closes in one step',
  concierge_partner_land(run('calypso'), pieces(now(), '11:295', '14:310'), reading(2, true, 'USD', '11:295:USD'))
  @> '{"ok": true, "read": 2, "landed": 2, "superseded": 1, "closed": 1, "currency": "USD"}');
RESET ROLE;
SELECT ok('no piece is live twice, and none was lost', (SELECT string_agg(name || ' ' || price, ', ' ORDER BY name) FROM live('calypso')) = 'Piece 11 295, Piece 14 310');
SELECT ok('the replaced row points at its new one', (SELECT n.observed_at > now() - interval '1 minute' AND n.provenance->>'currency_read' = 'USD' FROM concierge_products o JOIN concierge_products n ON n.id = o.superseded_by
  WHERE o.org_id = org('calypso') AND o.name = 'Piece 11' AND o.provenance ? 'currency_evidence'));
SELECT ok('a piece the shop no longer publishes is closed, not deleted, and names the run', (SELECT status = 'retired' AND NOT is_superseded AND provenance->>'closed_by_run' = (SELECT id::text FROM concierge_partner_sync_runs WHERE ok AND connection_id = conn('calypso'))
  FROM concierge_products WHERE org_id = org('calypso') AND name = 'Piece 12' AND currency = 'USD'));
SELECT ok('the same reading closes the shop''s euro rows, and leaves the one a person holds back', closed('calypso') ~ '^12 225 USD 2026-07-02 open gone, 13 90 EUR 2026-07-02 closed gone withdrawn:, 14 620 EUR 2026-07-02 closed now 310 USD the$'
  AND (SELECT status = 'quarantined' AND NOT is_superseded AND currency = 'EUR' AND NOT provenance ? 'closed_by_run' FROM concierge_products WHERE org_id = org('calypso') AND name = 'Piece 16'));
SELECT ok('the connection says when its shop was read whole and comes back in a day', (SELECT status = 'connected' AND last_error IS NULL AND read_whole_at > now() - interval '1 minute'
  AND next_sync_at - now() BETWEEN interval '23 hours' AND interval '24 hours' FROM concierge_partner_connections WHERE id = conn('calypso')));
SELECT concierge_partner_feeds_check() IS NOT NULL AS told \gset
SELECT ok('each shop whose last run failed is a failure of its own, and one that was read is none', refusing() = 'lolita-example mc2-example poupette-example zolty-example');
SET ROLE anon;
SELECT ok('a guest gets the shop''s own currency and today''s date', guest('calypso') = 'Piece 11 295 USD ' || today() || ', Piece 14 310 USD ' || today());
SELECT ok('and no price where none is proven, or where the reading is old', guest('zolty') = 'Piece 31 EUR 2026-10-02, Piece 32 EUR 2026-09-24' AND guest('poupette') = 'Piece 21 USD 2026-09-24');
RESET ROLE;

-- The same shop, unchanged, read again after its rows have grown old.
UPDATE concierge_products SET observed_at = now() - interval '20 days' WHERE org_id = org('calypso') AND status = 'live' AND NOT is_superseded;
UPDATE concierge_partner_connections SET read_whole_at = now() - interval '20 days' WHERE id = conn('calypso');
SELECT ok('after a week unread its prices leave the shelf', guest('calypso') !~ '295' AND guest('calypso') ~ '^Piece 11 USD ');
CREATE TABLE public.kept AS SELECT * FROM live('calypso');
-- (\gset first, then the check: a query does not see what a function it calls has just written.)
SELECT concierge_partner_land(run('calypso'), pieces(now(), '11:295', '14:310'), reading(2, true, 'USD', '14:310:USD')) AS got \gset
SELECT ok('a reading that says the same writes no row', :'got'::jsonb @> '{"ok": true, "read": 2, "landed": 0, "superseded": 0, "closed": 0}'
  AND NOT EXISTS (SELECT * FROM kept EXCEPT SELECT * FROM live('calypso')) AND (SELECT count(*) = 2 FROM live('calypso')));
SELECT ok('and its pieces are current again', guest('calypso') = 'Piece 11 295 USD ' || today() || ', Piece 14 310 USD ' || today());

-- A reading that stopped partway: page 2 refused.
CREATE TABLE public.whole_at AS SELECT read_whole_at FROM concierge_partner_connections WHERE id = conn('calypso');
SELECT concierge_partner_land(run('calypso'), pieces(now(), '11:280', '15:60'),
  reading(400, false, 'USD', '11:280:USD') || '{"stopped": "/products.json?page=2 answered 429, ask again in 60 s"}') AS got \gset
SELECT ok('a partial reading lands what it read and closes nothing', :'got'::jsonb @> '{"ok": false, "read": 2, "landed": 2, "superseded": 1}'
  AND (SELECT string_agg(name || ' ' || price, ', ' ORDER BY name) FROM live('calypso')) = 'Piece 11 280, Piece 14 310, Piece 15 60');
SELECT ok('it says so, with the time, and is asked again in three hours', (SELECT c.status = 'error' AND c.last_error ~ '^/products.json\?page=2 answered 429, ask again in 60 s; read 2 of 400 published pieces, closed none \[\d{4}-\d\d-\d\d \d\d:\d\d UTC\]$'
  AND c.next_sync_at - now() BETWEEN interval '179 minutes' AND interval '3 hours' AND c.read_whole_at = w.read_whole_at FROM concierge_partner_connections c, whole_at w WHERE c.id = conn('calypso')));
SELECT concierge_partner_feeds_check() IS NOT NULL AND concierge_partner_feeds_check() IS NOT NULL AS told \gset
SELECT ok('its refusal is heard at once, however lately it was read whole, and once', (SELECT count(*) = 1 AND bool_and(cleared_at IS NULL AND last_reading->>'reason' = 'last_run_failed'
  AND last_reading->>'last_error' ~ '^/products.json\?page=2 answered 429') FROM job_health_failures WHERE jobname = 'concierge-partner-sync' AND check_key = 'item:calypso-example'));
SELECT concierge_partner_land(run('calypso'), pieces(now(), '11:280'), reading(3, true, 'USD', '11:280:USD')) AS short \gset
SELECT concierge_partner_land(run('calypso'), pieces(now(), '11:280'), reading(NULL, true, 'USD', '11:280:USD')) AS uncounted \gset
SELECT ok('a feed that ends short of the shop''s own count closes nothing either', :'short'::jsonb @> '{"ok": false, "landed": 0}'
  AND :'uncounted'::jsonb @> '{"ok": false, "landed": 0}' AND (SELECT count(*) = 3 FROM live('calypso')));

-- A link to a piece, by an id it had before. Piece 11 was 295, then 280, and is now 270; Piece 12 was withdrawn.
SELECT concierge_partner_land(run('calypso'), pieces(now(), '11:270', '14:310', '15:60'), reading(3, true, 'USD', '11:270:USD')) ->> 'superseded' AS changed \gset
SELECT concierge_partner_feeds_check() IS NOT NULL AS told \gset
SELECT ok('and it is over once the shop is read whole', refusing() !~ 'calypso' AND (SELECT count(*) = 1 FROM job_health_failures WHERE check_key = 'item:calypso-example' AND cleared_at IS NOT NULL));
SELECT (SELECT id FROM before WHERE name = 'Piece 11') AS first11, (SELECT id FROM before WHERE name = 'Piece 12') AS first12, (SELECT id FROM live('calypso') WHERE name = 'Piece 11') AS now11 \gset
-- Rows no writer should leave: two that replace each other, one replaced by a piece of another shop, and one whose chain leaves its shop and
-- comes back. (The shop needs a current piece, or nothing asks where a link leads.)
INSERT INTO concierge_products (id, org_id, name, source, method, observed_at)
  SELECT md5(n)::uuid, org(shop), n, 'menu', 'menu_sweep', now() FROM (VALUES ('invited', 'stays'), ('invited', 'round'), ('invited', 'about'), ('invited', 'astray'), ('calypso', 'leaves')) v(shop, n);
UPDATE concierge_products SET is_superseded = true, superseded_by = CASE name WHEN 'round' THEN md5('about') WHEN 'about' THEN md5('round') WHEN 'leaves' THEN md5('astray') ELSE :'now11' END::uuid
 WHERE name IN ('round', 'about', 'astray', 'leaves');
CREATE FUNCTION public.opened(shop text, link uuid) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' ', j->>'total', j->>'boutique', p->>'name', p->>'price', p->>'id') FROM public.mag_shop_products(public.org(shop), p_id => link) j LEFT JOIN json_array_elements(j->'products') p ON true $$;
SET ROLE anon; SET statement_timeout = '5s';
SELECT ok('a piece whose price changed twice opens by its first id, as the row it is now', :'changed' = '1' AND :'first11' <> :'now11'
  AND opened('calypso', :'first11') = '1 calypso Piece 11 270 ' || :'now11' AND opened('calypso', :'now11') = opened('calypso', :'first11'));
SELECT ok('a withdrawn piece opens nothing', opened('calypso', :'first12') = '0');
SELECT ok('a piece of another shop opens nothing under this one', opened('mc2', :'first11') = '0' AND opened('mc2', :'now11') = '0');
SELECT ok('nor does a chain that leaves its shop', opened('invited', md5('astray')::uuid) = '0' AND opened('calypso', md5('astray')::uuid) = '0' AND opened('calypso', md5('leaves')::uuid) = '0');
SELECT ok('nor one that never ends, and it does not run on', opened('invited', md5('round')::uuid) = '0' AND opened('invited', md5('stays')::uuid) ~ '^1 invited stays');
SELECT ok('and without a link the shelf is whole', (mag_shop_products(org('calypso')) ->> 'total') = '3');
RESET ROLE; RESET statement_timeout;

-- A currency nobody confirmed. Nothing may change, whatever the reason.
CREATE TABLE public.untouched AS SELECT * FROM concierge_products;
SELECT ok('the page names another currency: nothing lands', concierge_partner_land(run('mc2'), pieces(now(), '51:900', '53:10'), reading(2, true, 'EUR', '51:900:USD')) ->> 'error' ~ 'the shop sells in EUR, and the page of piece 51 says 900 USD');
SELECT ok('the page gives another price: nothing lands', concierge_partner_land(run('mc2'), pieces(now(), '51:900', '53:10'), reading(2, true, 'EUR', '51:789:EUR')) ->> 'error' ~ 'currency not settled');
SELECT ok('the page was not read: nothing lands', concierge_partner_land(run('mc2'), pieces(now(), '51:900', '53:10'), reading(2, true, 'EUR', '')) ->> 'error' ~ '\(none read\) says nothing');
SELECT ok('the shop names no currency: nothing lands', concierge_partner_land(run('mc2'), pieces(now(), '51:900', '53:10'), reading(2, true, NULL, '51:900:EUR')) ->> 'error' ~ 'no currency it names');
SELECT ok('no row was added, replaced or closed', NOT EXISTS (SELECT * FROM untouched EXCEPT SELECT * FROM concierge_products) AND (SELECT count(*) FROM untouched) = (SELECT count(*) FROM concierge_products));
SELECT refused('no writer can put a live feed price under a currency nobody read', format($q$INSERT INTO concierge_products (org_id, name, price, currency, source, method, observed_at, provenance)
  VALUES (%L, 'Guess', 10, 'EUR', 'partner_feed', 'shopify_public_feed', now(), '{"connection_id": "x", "external_id": "1"}')$q$, org('mc2')), '23514');
SELECT refused('or a second live row for a piece', format($q$INSERT INTO concierge_products (org_id, name, price, currency, source, method, observed_at, provenance)
  SELECT org_id, name, price, currency, source, method, now(), provenance || '{"currency_read": "EUR"}' FROM live('mc2') WHERE name = 'Piece 52'$q$), '23505');

-- A reading that would leave a piece twice, and a piece a person took off the shelf.
SELECT refused('a piece twice in one reading lands nothing', $q$SELECT concierge_partner_land(run('mc2'), pieces(now(), '51:900', '51:901'), reading(2, true, 'EUR', '51:900:EUR'))$q$, 'P0001');
SELECT ok('and leaves the shop as it was', NOT EXISTS (SELECT * FROM untouched EXCEPT SELECT * FROM concierge_products));
UPDATE concierge_products SET status = 'quarantined' WHERE org_id = org('mc2') AND name = 'Piece 52';
SELECT concierge_partner_land(run('mc2'), pieces(now(), '51:789', '52:79'), reading(2, true, 'EUR', '51:789:EUR')) AS got \gset
SELECT ok('a quarantined piece is not put back by the shop''s feed', :'got'::jsonb @> '{"ok": true, "landed": 1}'
  AND (SELECT string_agg(name, ',') FROM live('mc2')) = 'Piece 51');
SELECT ok('a piece withdrawn earlier in the shop''s own currency stays as it was', closed('mc2') = '54 20 EUR 2026-07-02 open gone');
SELECT refused('a run lands once', $q$SELECT concierge_partner_land((SELECT id FROM concierge_partner_sync_runs WHERE ok LIMIT 1), pieces(now(), '51:789'), reading(1, true, 'EUR', '51:789:EUR'))$q$, 'P0001');

-- When a shop refuses.
SELECT ok('each miss in a row waits longer, to a day at most', (SELECT array_agg(round(extract(epoch FROM (concierge_partner_miss(run('lolita'), 'no') ->> 'next_sync_at')::timestamptz - now()) / 3600)) FROM generate_series(1, 5)) = '{3,6,12,24,24}');
SELECT ok('or as long as the shop asks', (concierge_partner_miss(run('zolty'), 'no', '{"refused": {"retry_after_s": 172800}}') ->> 'next_sync_at')::timestamptz - now() > interval '47 hours');
SELECT ok('a shop that keeps asking for a signature is asked once a week from the third time', (SELECT array_agg(round(extract(epoch FROM (concierge_partner_miss(run('poupette'), 'sign',
  '{"refused": {"status": 429, "wants": "signature"}}') ->> 'next_sync_at')::timestamptz - now()) / 3600)) FROM generate_series(1, 5)) = '{3,6,168,168,168}');
SELECT ok('any other answer from it waits as before', round(extract(epoch FROM (concierge_partner_miss(run('poupette'), 'no') ->> 'next_sync_at')::timestamptz - now()) / 3600) = 24);
SELECT concierge_partner_land(run('poupette'), pieces(now(), '21:950'), reading(1, true, 'USD', '21:950:USD')) ->> 'ok' AS got \gset
SELECT ok('and once it was read whole the count starts again', :'got' = 'true' AND round(extract(epoch FROM (concierge_partner_miss(run('poupette'), 'sign',
  '{"refused": {"status": 429, "wants": "signature"}}') ->> 'next_sync_at')::timestamptz - now()) / 3600) = 3);
SELECT ok('a refusal touches no piece', (SELECT count(*) = 1 FROM live('lolita')) AND (SELECT count(*) = 2 FROM live('zolty')));

-- The job: one shop a tick, the longest overdue first, never one that has no address or was revoked.
UPDATE concierge_partner_connections SET next_sync_at = CASE id WHEN conn('zolty') THEN now() - interval '2 days' WHEN conn('lolita') THEN now() - interval '1 day' ELSE now() + interval '1 day' END WHERE endpoint IS NOT NULL;
UPDATE concierge_partner_connections SET status = 'revoked', next_sync_at = NULL WHERE id = conn('poupette');
SELECT command AS tick FROM cron.job WHERE jobname = 'concierge-partner-sync' \gset
:tick
SELECT ok('one tick asks one shop', (SELECT count(*) = 1 FROM net.sent));
:tick
:tick
SELECT ok('three ticks ask the two shops that are due, once each', (SELECT array_agg((body->>'connection_id')::uuid ORDER BY n) = ARRAY[conn('zolty'), conn('lolita')] AND bool_and(body->>'action' = 'sync' AND url = 'https://project/functions/v1/concierge-partner') FROM net.sent));
SELECT ok('a shop being read is put off, so a run that dies holds up no other', (SELECT next_sync_at - now() BETWEEN interval '119 minutes' AND interval '2 hours' FROM concierge_partner_connections WHERE id = conn('zolty')));
SELECT ok('twice an hour, inside its budget', (SELECT schedule = '23,53 * * * *' AND active FROM cron.job) AND (SELECT runs = 3 FROM budget));

SELECT ok('a feed not read for two days fails the job and says which', concierge_partner_feeds_check() ->> 'status' = 'failed' AND concierge_partner_feeds_check() -> 'late' @> '[{"shop": "lolita.example"}, {"shop": "zolty.example"}]');
SELECT concierge_partner_miss(run(s), 'asked for a signature', '{"refused": {"status": 429, "wants": "signature"}}') IS NOT NULL AS told FROM unnest('{zolty,lolita}'::text[]) s;
SELECT ok('whatever the shops answered, and with their answer', (SELECT got @> '{"status": "failed", "feeds": 7, "read_whole": 2}' AND jsonb_array_length(got -> 'late') = 2
  AND got #>> '{late,0,shop}' = 'lolita.example' AND got #>> '{late,0,last_error}' ~ '^asked for a signature \[.* UTC\]$' FROM concierge_partner_feeds_check() got));
SELECT ok('and the job''s kept reading says so', (SELECT reading ->> 'status' = 'failed' FROM job_assay_readings WHERE jobname = 'concierge-partner-sync'));
UPDATE concierge_partner_connections SET status = 'revoked' WHERE id IN (conn('zolty'), conn('lolita'));
SELECT concierge_partner_feeds_check() AS got \gset
SELECT ok('it passes once every feed still asked was read whole; a shop no longer asked is no failure, nor one just added', :'got'::jsonb - 'left_alone'
  = '{"status": "passed", "feeds": 5, "read_whole": 2, "late": []}' AND refusing() IS NULL);
SELECT ok('it names the shops that are left alone, with their answer', jsonb_path_query_array(:'got', '$.left_alone[*].shop') = '["lolita.example", "poupette.example", "zolty.example"]'
  AND :'got'::jsonb #>> '{left_alone,0,last_error}' ~ '^asked for a signature');

-- An open store: the shop did not sign up.
CREATE FUNCTION public.shelf(shop text) RETURNS text LANGUAGE sql STABLE AS
$$ SELECT string_agg(concat_ws(' ', name, price), ', ' ORDER BY name COLLATE "C") FROM public.live(shop) $$;
SELECT ok('a piece a store lists in two languages stood on the shelf twice; it stands there once, in English, and one listed once stays',
  shelf('kalinas') = 'Broche 245, Necklace 110, Ring 245' AND shelf('moon') = 'Poster 50');
SELECT ok('a piece saved twice stands there once too, and what only a person wrote down stays', shelf('carla') = 'A private viewing, House – Lenses – Blue 900, House – Slipper 95 715');
SELECT ok('each second copy leads to the piece and says why', (SELECT string_agg(o.name || ' > ' || n.name, ', ' ORDER BY o.name COLLATE "C") = 'Affiche > Poster, Bague > Ring, Collier > Necklace, House - Lenses Lenses - Blue > House – Lenses – Blue, House - Slipper 95 > House – Slipper 95'
  AND bool_and(o.provenance->>'closed_because' ~ '^the same piece') FROM concierge_products o JOIN concierge_products n ON n.id = o.superseded_by WHERE o.org_id IN (org('carla'), org('kalinas'), org('moon'))));
SELECT ok('a store is added as open, for show only, every three days, and is not due before its reader is deployed, nor twice in a day', (SELECT count(*) = 3 AND bool_and(mandate = 'display' AND status = 'connected' AND consent->>'note' ~ 'did not sign up'
  AND sync_interval_minutes = 4320 AND next_sync_at - looked_at > CASE org_id WHEN org('carla') THEN interval '23 hours' ELSE interval '59 minutes' END) FROM stores_added));

UPDATE concierge_partner_connections SET next_sync_at = now() - interval '1 minute' WHERE id = conn('carla');
:tick
SELECT ok('the same job asks it in its turn, once a day at most, even when the run dies', (SELECT (body->>'connection_id')::uuid = conn('carla') FROM net.sent ORDER BY n DESC LIMIT 1)
  AND (SELECT next_sync_at - now() BETWEEN interval '23 hours' AND interval '24 hours' FROM concierge_partner_connections WHERE id = conn('carla')));
SELECT id AS july FROM concierge_products WHERE name = 'House - Slipper 95' \gset
SELECT concierge_partner_land(run('carla'), pieces(now(), '801:700'), reading(2, false, 'EUR', '801:700:EUR') || '{"stopped": "page 2 answered 503"}') AS got \gset
SELECT ok('read in part, it replaces July''s row of what was read, and closes nothing', :'got'::jsonb @> '{"ok": false, "read": 1, "landed": 1, "superseded": 1}'
  AND shelf('carla') = 'A private viewing, House – Lenses – Blue 900, Piece 801 700');
SELECT ok('and is asked again after a day, not three hours', (SELECT status = 'error' AND next_sync_at - now() BETWEEN interval '23 hours' AND interval '24 hours' FROM concierge_partner_connections WHERE id = conn('carla')));
SELECT concierge_partner_land(run('carla'), pieces(now(), '801:700', '803:25'), reading(2, true, 'EUR', '801:700:EUR')) AS got \gset
SELECT ok('read whole, it closes July''s row of a piece it no longer lists, and only that', :'got'::jsonb @> '{"ok": true, "read": 2, "landed": 1, "superseded": 0, "closed": 0, "closed_earlier": 1}'
  AND shelf('carla') = 'A private viewing, Piece 801 700, Piece 803 25' AND (SELECT is_superseded AND superseded_by IS NULL AND provenance->>'closed_because' ~ '^withdrawn' FROM concierge_products WHERE name = 'House – Lenses – Blue'));
SELECT ok('and is next read in three days', (SELECT status = 'connected' AND next_sync_at - now() BETWEEN interval '71 hours' AND interval '72 hours' FROM concierge_partner_connections WHERE id = conn('carla')));

-- What may be ordered, as the rule is live (no migration on main holds it).
CREATE FUNCTION public.concierge_product_bindable(p_product_id uuid, p_freshness interval DEFAULT '7 days') RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM concierge_products p JOIN concierge_partner_connections c ON c.id = (p.provenance->>'connection_id')::uuid
    WHERE p.id = p_product_id AND p.status = 'live' AND NOT p.is_superseded AND p.trust = 'T1' AND p.source = 'partner_feed' AND p.price IS NOT NULL
      AND p.observed_at >= now() - p_freshness AND c.status = 'connected' AND c.mandate = 'sell') $$;
UPDATE concierge_partner_connections SET mandate = 'sell' WHERE id IN (conn('carla'), conn('calypso'));
SELECT ok('its pieces keep their own method and trust, and cannot be ordered even where a partner''s could', (SELECT count(*) = 2 AND bool_and(trust = 'T2' AND method = 'woocommerce_store_api'
  AND confidence_score IS NULL AND NOT concierge_product_bindable(id)) FROM live('carla') WHERE source = 'partner_feed') AND (SELECT bool_or(concierge_product_bindable(id)) FROM live('calypso')));

CREATE FUNCTION public.rental() RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_agg(p || CASE p->>'name' WHEN 'Piece 803' THEN '{"price_unit": "day"}' ELSE '{}' END::jsonb)
  FROM jsonb_array_elements(public.pieces(now(), '801:700', '803:25')) p $$;
SELECT concierge_partner_land(run('carla'), rental(), reading(2, true, 'EUR', '801:700:EUR')) AS got \gset
SELECT concierge_partner_land(run('carla'), rental(), reading(2, true, 'EUR', '801:700:EUR')) AS again \gset
SELECT ok('a price that is now for a day is another price, once', :'got'::jsonb @> '{"landed": 1, "superseded": 1}' AND :'again'::jsonb @> '{"landed": 0, "superseded": 0}');
\ir ../migrations/20261230214240_mag_shop_rate_currency.sql
RESET lock_timeout; RESET statement_timeout;
SET ROLE anon;
SELECT ok('a guest gets the price of a piece, and a day''s rent as a rate with its currency, never as a price',
  (SELECT string_agg(concat_ws(' ', p->>'name', p->>'price', (p->>'rate')::jsonb::text), ', ' ORDER BY p->>'name') FROM json_array_elements(mag_shop_products(org('carla'))->'products') p)
  = 'A private viewing, Piece 801 700, Piece 803 {"per": "day", "price": 25, "currency": "EUR"}' AND (SELECT p->>'price' IS NULL FROM json_array_elements(mag_shop_products(org('carla'))->'products') p WHERE p->>'name' = 'Piece 803'));
SELECT ok('a link to July''s second copy opens the piece as it is now', opened('carla', :'july') = '1 carla Piece 801 700 ' || (SELECT id FROM live('carla') WHERE name = 'Piece 801'));
RESET ROLE;

SELECT concierge_partner_land(run('moon'), pieces(now(), '702:60'), reading(1, true, 'USD', '702:60:USD')) AS got \gset
SELECT ok('a store that answers in another currency than its pieces have here lands nothing', :'got'::jsonb ->> 'error' ~ 'the store answers in USD, and its pieces here are in EUR' AND shelf('moon') = 'Poster 50');
SELECT concierge_partner_miss(run('moon'), 'its robots.txt closes the store', '{"refused": {"status": 200, "path": "/robots.txt", "wants": "left_alone"}}') AS got \gset
UPDATE concierge_partner_connections SET next_sync_at = now() + interval '1 day' WHERE id <> conn('moon');
SELECT count(*) AS claimed FROM concierge_partner_claim_due() \gset
SELECT concierge_partner_feeds_check() AS got \gset
SELECT ok('a store that says no is left alone: its answer is kept with the time, and it is never due again', (SELECT status = 'revoked' AND last_error ~ '^its robots.txt closes the store \[.* UTC\]$'
  FROM concierge_partner_connections WHERE id = conn('moon')) AND :claimed = 0 AND shelf('moon') = 'Poster 50');
SELECT ok('the job''s reading names it, and it is no failure', :'got'::jsonb @> '{"status": "passed", "left_alone": [{"shop": "www.moonstbarth.com"}]}' AND refusing() IS NULL);
UPDATE concierge_partner_connections SET created_at = now() - interval '7 days' WHERE id = conn('kalinas');
SELECT concierge_partner_feeds_check() AS got \gset
SELECT ok('one that was never read in twice its interval is late', :'got'::jsonb @> '{"status": "failed", "late": [{"shop": "www.kalinasperles.com"}]}' AND refusing() = 'www-kalinasperles-com');

-- Six stores as their first readings left them: one is gone, one is gone but its record has a new address, two trade elsewhere, one that was
-- gone has been read since, and one only failed.
INSERT INTO public.organizations (id, business_name, website) SELECT org(s), s, 'https://' || CASE WHEN s IN ('gone', 'back') THEN 'www.ngcreationstbarth.com' ELSE s || '.example' END
  FROM unnest('{gone,renamed,rebuilt,moved,back,other}'::text[]) s;
INSERT INTO public.concierge_partner_connections (org_id, channel, endpoint, status, sync_interval_minutes, last_error, next_sync_at, read_whole_at)
SELECT org(s), 'woocommerce', e, CASE s WHEN 'back' THEN 'connected' ELSE 'error' END, 4320, CASE s WHEN 'back' THEN NULL ELSE 'no answer' END,
       now() + CASE s WHEN 'other' THEN interval '1 day' WHEN 'back' THEN interval '3 days' ELSE '0' END, CASE s WHEN 'back' THEN now() END
  FROM (VALUES ('gone', 'www.ngcreationstbarth.com'), ('renamed', 'www.ngcreationstbarth.com'), ('rebuilt', 'caribwaterplay.com'), ('moved', 'www.tawabart.com'), ('back', 'www.ngcreationstbarth.com'), ('other', 'other.example')) v(s, e);
INSERT INTO public.concierge_products (org_id, name, kind, price, source, method, observed_at, trust, provenance)
SELECT org(s), 'Ring', 'retail_item', 50, s || '.example', 'woocommerce_store_api', '2026-07-20', 'T2', '{"woo_product_id": 9}' FROM unnest('{gone,renamed,rebuilt,moved,back,other}'::text[]) s;
INSERT INTO public.concierge_products (org_id, name, kind, price, source, method, observed_at, trust) VALUES (org('gone'), 'Bracelet', 'retail_item', 70, 'hand', 'manual', now(), 'T2');
INSERT INTO public.concierge_partner_sync_runs (connection_id, started_at, finished_at, ok, error) SELECT conn('gone'), now() - n * interval '1 day', now(), false, 'no answer' FROM generate_series(0, 1) n;
SELECT concierge_partner_feeds_check() AS got \gset
SELECT refusing() AS before \gset
\ir ../migrations/20261230235830_concierge_stores_gone.sql
RESET lock_timeout; RESET statement_timeout;
SELECT concierge_partner_feeds_check() AS got \gset
SELECT count(*) AS claimed FROM concierge_partner_claim_due() \gset
SELECT ok('a store that is not there any more is not asked again, and says why', :claimed = 0 AND (SELECT count(*) = 4 AND bool_and(next_sync_at IS NULL AND last_error ~ '^the (web shop|store) is gone.* \[seen 2026-12-30\]$')
  FROM concierge_partner_connections WHERE status = 'revoked' AND org_id IN (org('gone'), org('renamed'), org('rebuilt'), org('moved'), org('back'), org('other'))));
SELECT ok('and its failure is over, while a store that only failed keeps its own',
  :'before' ~ 'caribwaterplay-com' AND :'before' ~ 'www-ngcreationstbarth-com' AND :'before' ~ 'www-tawabart-com' AND refusing() ~ 'other-example' AND refusing() !~ 'caribwaterplay|ngcreation|tawabart');
SELECT ok('what no page lists any more is withdrawn, with the reason and the last run; what came from elsewhere stays',
  (SELECT string_agg(name, ',') FROM live('gone')) = 'Bracelet' AND (SELECT superseded_by IS NULL AND provenance->>'closed_because' = 'withdrawn: the web shop is gone: its address is no longer registered'
    AND provenance->>'closed_by_run' = (SELECT id::text FROM concierge_partner_sync_runs WHERE connection_id = conn('gone') ORDER BY started_at DESC LIMIT 1)
    FROM concierge_products WHERE org_id = org('gone') AND name = 'Ring'));
SELECT ok('its page links to the dead address no more, its record keeps it, and every other shop keeps its link',
  (SELECT website IS NULL AND metadata->'website_gone'->>'was' = 'https://www.ngcreationstbarth.com' AND metadata->'website_gone'->>'why' ~ 'no longer registered' FROM organizations WHERE id = org('gone'))
  AND (SELECT count(*) = 5 AND bool_and(website IS NOT NULL AND metadata = '{}') FROM organizations WHERE id IN (org('renamed'), org('rebuilt'), org('moved'), org('back'), org('other'))));
SELECT ok('a shop that trades elsewhere keeps its pieces, one that is back keeps all, and no other is touched',
  (SELECT count(*) = 4 FROM concierge_products WHERE org_id IN (org('rebuilt'), org('moved'), org('back'), org('other')) AND status = 'live' AND NOT is_superseded)
  AND (SELECT status = 'connected' FROM concierge_partner_connections WHERE id = conn('back')) AND (SELECT status = 'error' FROM concierge_partner_connections WHERE id = conn('other')));

-- Four shops with an open Shopify feed, under their live ids, as the readings of July left them. Tawa's ring comes from the store it ran before.
INSERT INTO public.organizations (id, business_name) SELECT org(s), s FROM unnest('{tawa,pasha,terra,gaia}'::text[]) s;
INSERT INTO public.concierge_partner_connections (org_id, channel, endpoint, status, sync_interval_minutes) VALUES (org('tawa'), 'woocommerce', 'www.tawabart.com', 'revoked', 4320);
INSERT INTO public.concierge_products (org_id, name, kind, price, currency, source, method, observed_at, trust, provenance)
SELECT org(v.shop), v.name, 'retail_item', v.price, v.currency, v.shop || '.example', v.method, '2026-07-20', 'T2', v.found::jsonb
  FROM (VALUES ('tawa', 'Ring', 50, 'EUR', 'woocommerce_store_api', '{"woo_product_id": 911}'), ('pasha', 'Bag', 100, 'EUR', 'shopify_products_json', '{"shopify_product_id": 921}'),
    ('pasha', 'Hat', 70, 'EUR', 'shopify_products_json', '{"shopify_product_id": 922}'), ('terra', 'Shirt', 90, 'USD', 'shopify_products_json', '{"shopify_product_id": 931}'),
    ('gaia', 'Dress', 500, 'EUR', 'shopify_products_json', '{"shopify_product_id": 941}')) v(shop, name, price, currency, method, found);
\ir ../migrations/20261230221930_concierge_open_shopify_stores.sql
RESET lock_timeout; RESET statement_timeout;
CREATE FUNCTION public.no(shop text, status integer) RETURNS jsonb LANGUAGE sql AS $$
  SELECT concierge_partner_miss(run(shop), '/meta.json answered ' || status, jsonb_build_object('refused', jsonb_build_object('status', status, 'path', '/meta.json', 'wants', 'left_alone'))) $$;
CREATE FUNCTION public.asked_still() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(o.business_name, ' ' ORDER BY o.business_name) FROM concierge_partner_connections c JOIN organizations o ON o.id = c.org_id WHERE c.open_store AND c.channel = 'shopify' AND c.status <> 'revoked' $$;
SELECT ok('an open Shopify shop is added for show only, every three days, and is not due before its reader is deployed; a partner stays a partner',
  asked_still() = 'gaia pasha tawa terra' AND (SELECT count(*) = 4 AND bool_and(mandate = 'display' AND status = 'connected' AND consent->>'note' ~ 'did not sign up' AND sync_interval_minutes = 4320
    AND next_sync_at - created_at BETWEEN interval '30 minutes' AND interval '40 minutes') FROM concierge_partner_connections WHERE channel = 'shopify' AND open_store)
  AND (SELECT count(*) = 6 FROM concierge_partner_connections WHERE channel = 'shopify' AND NOT open_store) AND (SELECT bool_and(open_store) FROM concierge_partner_connections WHERE channel = 'woocommerce'));

BEGIN; -- They say no.
SELECT no('tawa', 429) AS got \gset
SELECT ok('its first no is the end of it: the answer is kept with the time, and what came from the store it has replaced is withdrawn, not the shop',
  (SELECT status = 'revoked' AND next_sync_at IS NULL AND last_error ~ '^/meta.json answered 429 \[.* UTC\]$' FROM concierge_partner_connections WHERE id = conn('tawa'))
  AND shelf('tawa') IS NULL AND (SELECT is_superseded AND superseded_by IS NULL AND provenance->>'closed_because' ~ '^withdrawn: the shop has replaced' AND provenance ? 'closed_by_run'
    FROM concierge_products WHERE org_id = org('tawa')) AND EXISTS (SELECT 1 FROM organizations WHERE id = org('tawa')));
SELECT ok('one shop''s no is its own', asked_still() = 'gaia pasha terra');
SELECT no('pasha', 403) AS got \gset
SELECT ok('and so are two different ones; a shop''s own pieces of July stay', asked_still() = 'gaia terra' AND shelf('pasha') = 'Bag 100, Hat 70');
SELECT no('terra', 429) AS got \gset
SELECT ok('when two say the same no before any was read, the others are not asked, and say why', asked_still() IS NULL AND shelf('gaia') = 'Dress 500'
  AND (SELECT next_sync_at IS NULL AND last_error ~ '^not asked: two other shops gave the same answer, /meta.json answered 429 \[.* UTC\]$' FROM concierge_partner_connections WHERE id = conn('gaia')));
SELECT concierge_partner_feeds_check() AS got \gset
SELECT ok('the job names all four as left alone, and none of them as a failure', (SELECT count(*) = 4 FROM jsonb_array_elements(:'got'::jsonb -> 'left_alone') l
  WHERE l->>'shop' IN ('tawabart.com', 'www.pasha-stbarth.com', 'shopmandarine.com', 'cultgaia.com')) AND refusing() !~ 'tawabart-com|pasha|mandarine|gaia');
ROLLBACK;

UPDATE concierge_partner_connections SET next_sync_at = now() + interval '1 day';
UPDATE concierge_partner_connections SET next_sync_at = now() - interval '1 minute' WHERE id = conn('gaia');
SELECT count(*) AS claimed FROM concierge_partner_claim_due() \gset
SELECT ok('a run that dies is tried again after a day', :claimed = 1 AND (SELECT next_sync_at - now() BETWEEN interval '23 hours' AND interval '24 hours' FROM concierge_partner_connections WHERE id = conn('gaia')));
SELECT concierge_partner_miss(run('gaia'), 'page 1 answered 503', '{"refused": {"status": 503}}') IS NOT NULL AS told \gset
SELECT ok('and so is any other miss', (SELECT status = 'error' AND next_sync_at - now() BETWEEN interval '23 hours' AND interval '24 hours' FROM concierge_partner_connections WHERE id = conn('gaia')));

SELECT concierge_partner_land(run('gaia'), pieces(now(), '941:520', '942:80'), reading(2, true, 'USD', '941:520:USD')) AS got \gset
SELECT ok('read whole in its own money, it replaces July''s euros', :'got'::jsonb @> '{"ok": true, "landed": 2, "closed_earlier": 1}' AND shelf('gaia') = 'Piece 941 520, Piece 942 80'
  AND (SELECT n.name = 'Piece 941' AND n.currency = 'USD' AND o.is_superseded FROM concierge_products o JOIN concierge_products n ON n.id = o.superseded_by WHERE o.org_id = org('gaia') AND o.name = 'Dress')
  AND (SELECT status = 'connected' AND next_sync_at - now() BETWEEN interval '71 hours' AND interval '72 hours' FROM concierge_partner_connections WHERE id = conn('gaia')));
UPDATE concierge_partner_connections SET mandate = 'sell' WHERE id = conn('gaia');
SELECT ok('its pieces say how they were read, and cannot be ordered even where a partner''s could', (SELECT count(*) = 2 AND bool_and(source = 'partner_feed' AND method = 'shopify_products_json'
  AND trust = 'T2' AND confidence_score IS NULL AND price > 0 AND NOT concierge_product_bindable(id)) FROM live('gaia')));
SELECT concierge_partner_land(run('pasha'), pieces(now(), '921:110'), reading(2, false, 'EUR', '921:110:EUR') || '{"stopped": "page 2 answered 503"}') AS got \gset
SELECT ok('read in part, it replaces what was read and closes nothing', :'got'::jsonb @> '{"ok": false, "landed": 1, "superseded": 1}' AND shelf('pasha') = 'Hat 70, Piece 921 110');
SELECT concierge_partner_land(run('pasha'), pieces(now(), '921:110', '923:15'), reading(2, true, 'EUR', '921:110:EUR')) AS got \gset
SELECT ok('read whole, it closes what it no longer lists', :'got'::jsonb @> '{"ok": true, "landed": 1, "closed_earlier": 1}' AND shelf('pasha') = 'Piece 921 110, Piece 923 15');
SELECT concierge_partner_land(run('tawa'), pieces(now(), '911:30'), reading(1, true, 'EUR', '911:30:EUR')) AS got \gset
SELECT ok('a shop that has replaced its web shop is read from the new one, and a product number they share by chance ties nothing', shelf('tawa') = 'Piece 911 30'
  AND (SELECT is_superseded AND superseded_by IS NULL AND provenance->>'closed_because' ~ '^withdrawn' FROM concierge_products WHERE org_id = org('tawa') AND name = 'Ring'));
BEGIN;
SELECT no('tawa', 429) AS a, no('pasha', 429) AS b \gset
SELECT ok('once a shop was read, two that say no stop no other, and their pieces stay', asked_still() = 'gaia terra' AND shelf('tawa') = 'Piece 911 30');
ROLLBACK;

-- Two brand shops whose July rows carry other methods, and one that sells elsewhere by hand.
INSERT INTO public.organizations (id, business_name) SELECT org(s), s FROM unnest('{perse,creed}'::text[]) s;
INSERT INTO public.concierge_products (org_id, name, kind, price, currency, source, method, observed_at, trust, provenance)
SELECT org(v.shop), v.name, 'retail_item', v.price, 'USD', v.shop || '.example', v.method, '2026-07-14', 'T2', v.found::jsonb
  FROM (VALUES ('perse', 'Tee', 95, 'web_scrape', '{"shopify_product_id": 951}'), ('perse', 'Sold since', 60, 'web_scrape', '{"shopify_product_id": 952}'),
    ('perse', 'Told by the shop', 40, 'phone', '{}'), ('creed', 'Oud', 590, 'shopify_products_json+pdp_scrape', '{"shopify_product_id": 961}')) v(shop, name, price, method, found);
\ir ../migrations/20261231231500_concierge_ten_brand_stores.sql
RESET lock_timeout; RESET statement_timeout;
SELECT ok('the brand shops are added for show only', (SELECT count(*) = 2 AND bool_and(open_store AND mandate = 'display' AND sync_interval_minutes = 4320)
  FROM concierge_partner_connections WHERE id IN (conn('perse'), conn('creed'))));
UPDATE concierge_partner_connections SET next_sync_at = now() + interval '1 day' WHERE id IN (conn('perse'), conn('creed'));
SELECT concierge_partner_land(run('perse'), pieces(now(), '951:98'), reading(1, true, 'USD', '951:98:USD')) AS got \gset
SELECT ok('a July row under another method gives way to the same product, one no longer listed is closed, and what a person told us stays',
  :'got'::jsonb @> '{"ok": true, "landed": 1, "closed_earlier": 2}' AND shelf('perse') = 'Piece 951 98, Told by the shop 40'
  AND (SELECT n.name = 'Piece 951' FROM concierge_products o JOIN concierge_products n ON n.id = o.superseded_by WHERE o.org_id = org('perse') AND o.name = 'Tee'));
SELECT concierge_partner_land(run('creed'), pieces(now(), '961:600'), reading(1, true, 'USD', '961:600:USD')) AS got \gset
SELECT ok('and so for the other method', shelf('creed') = 'Piece 961 600');

-- Three that hire out, read today: one slip among five boats, the same slip among four (a fifth was read nine days ago), and bicycles.
\ir ../migrations/20261231045500_mag_shop_rate_held_back.sql
RESET lock_timeout; RESET statement_timeout;
INSERT INTO public.organizations (id, business_name) SELECT org(s), s FROM unnest('{yachts,skiffs,bicycles}'::text[]) s;
INSERT INTO public.concierge_products (org_id, name, description, kind, price, currency, price_unit, source, method, observed_at, trust, media, structured_data)
SELECT org(shop), name, 'Afloat', 'retail_item', price, currency, per, shop || '.example', 'shopify_products_json', now() - read * interval '1 day', 'T2', '{"images": ["https://cdn.example/1.jpg"]}', jsonb_build_object('product_type', type)
  FROM (VALUES ('yachts', 'A', 1710, 'EUR', 'half day', 0, 'Boat'), ('yachts', 'B', 1950, 'EUR', 'half day', 0, 'Boat'), ('yachts', 'C', 2630, 'EUR', 'half day', 0, 'Boat'), ('yachts', 'D', 8400, 'EUR', 'half day', 0, 'Boat'),
    ('yachts', 'E', 380000, 'EUR', 'half day', 0, 'Slip'), ('yachts', 'F', 380000, 'EUR', 'each', 0, 'Boat'),
    ('skiffs', 'A', 1710, 'EUR', 'half day', 0, 'Boat'), ('skiffs', 'B', 1950, 'EUR', 'half day', 0, 'Boat'), ('skiffs', 'C', 2630, 'EUR', 'half day', 0, 'Boat'), ('skiffs', 'D', 380000, 'EUR', 'half day', 0, 'Boat'), ('skiffs', 'E', 2000, 'EUR', 'half day', 9, 'Boat'), ('skiffs', 'F', 250000, 'JPY', 'half day', 0, 'Boat'), ('skiffs', 'G', 3000, 'EUR', 'day', 0, 'Boat'),
    ('bicycles', 'A', 10, 'EUR', 'hour', 0, 'Bicycle'), ('bicycles', 'B', 10, 'EUR', 'hour', 0, 'Bicycle'), ('bicycles', 'C', 10, 'EUR', 'hour', 0, 'Bicycle'), ('bicycles', 'D', 12, 'EUR', 'hour', 0, 'Bicycle'), ('bicycles', 'E', 200, 'EUR', 'hour', 0, 'Bicycle'),
    ('bicycles', 'F', 300, 'EUR', 'week', 0, 'Bicycle'), ('bicycles', 'G', 1500, 'JPY', 'hour', 0, 'Bicycle')) v(shop, name, price, currency, per, read, type);
CREATE FUNCTION public.asks(products json) RETURNS text LANGUAGE sql AS $$ -- what a guest is asked for each piece
  SELECT string_agg(concat_ws(' ', p->>'name', p->>'price', p->'rate'->>'price', p->'rate'->>'currency', p->'rate'->>'per'), ', ' ORDER BY p->>'name') FROM json_array_elements(products->'products') p $$;
SELECT id AS slip FROM concierge_products WHERE org_id = org('yachts') AND name = 'E' \gset
SET ROLE anon;
SELECT ok('a rate more than 20 times the middle one of five is not shown, a dear boat is, and so is a piece that is sold for as much',
  asks(mag_shop_products(org('yachts'))) = 'A 1710 EUR half day, B 1950 EUR half day, C 2630 EUR half day, D 8400 EUR half day, E, F 380000');
SELECT ok('nor is it when the piece is asked for alone, by its link, its kind or its name', asks(mag_shop_products(org('yachts'), p_id => :'slip')) = 'E'
  AND asks(mag_shop_products(org('yachts'), 'Slip')) = 'E' AND asks(mag_shop_products(org('yachts'), p_name_starts => 'e')) = 'E');
SELECT ok('everything else of the piece stays', (SELECT p->'price' IS NOT NULL AND p->>'price' IS NULL AND p->'rate' IS NOT NULL AND p->>'rate' IS NULL AND p->>'description' = 'Afloat' AND p->>'currency' = 'EUR'
  AND p->'media'->'images'->>0 = 'https://cdn.example/1.jpg' AND p->'structured_data'->>'product_type' = 'Slip' AND p->>'observed_at' IS NOT NULL FROM json_array_elements(mag_shop_products(org('yachts'), p_id => :'slip')->'products') p));
SELECT ok('four rates are too few to tell by: one no longer shown, one in yen and one for a day do not make them five', asks(mag_shop_products(org('skiffs')))
  = 'A 1710 EUR half day, B 1950 EUR half day, C 2630 EUR half day, D 380000 EUR half day, E, F 250000 JPY half day, G 3000 EUR day');
SELECT ok('20 times is still shown, and an hour is never held against a week, nor euros against yen', asks(mag_shop_products(org('bicycles')))
  = 'A 10 EUR hour, B 10 EUR hour, C 10 EUR hour, D 12 EUR hour, E 200 EUR hour, F 300 EUR week, G 1500 JPY hour');
RESET ROLE;
SELECT ok('the row keeps what the shop publishes', (SELECT price = 380000 AND price_unit = 'half day' AND NOT is_superseded FROM concierge_products WHERE id = :'slip'));
INSERT INTO public.concierge_products (org_id, name, kind, price, price_unit, source, method, observed_at, trust) VALUES (org('yachts'), 'E', 'retail_item', 3800, 'half day', 'yachts.example', 'shopify_products_json', now(), 'T2') RETURNING id AS mended \gset
UPDATE public.concierge_products SET is_superseded = true, superseded_by = :'mended' WHERE id = :'slip';
SET ROLE anon;
SELECT ok('and once the shop has mended it, the old link shows the rate', asks(mag_shop_products(org('yachts'), p_id => :'slip')) = 'E 3800 EUR half day');
RESET ROLE;

SELECT ok('nobody but the service key can land, and nobody signed out reaches the tables behind the shelf',
  NOT has_function_privilege('anon', 'concierge_partner_land(uuid,jsonb,jsonb)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'concierge_partner_miss(uuid,text,jsonb,integer,integer,integer)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'concierge_partner_claim_due()', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'concierge_partner_feeds_check()', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'concierge_partner_close_other_currency(uuid)', 'EXECUTE') AND has_function_privilege('service_role', 'concierge_partner_close_other_currency(uuid)', 'EXECUTE')
  AND has_function_privilege('service_role', 'concierge_partner_land(uuid,jsonb,jsonb)', 'EXECUTE') AND NOT has_table_privilege('anon', 'concierge_shelf_piece', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'concierge_shelf_piece', 'SELECT') AND has_table_privilege('service_role', 'concierge_shelf_piece', 'SELECT'));
SET ROLE anon;
SELECT ok('the island shelf still opens signed out, each shop once', (SELECT count(*) = count(DISTINCT shelf_org_id) AND bool_or(shelf_org_id = org('calypso') AND pieces = 3) FROM v_island_shelf));
RESET ROLE;
