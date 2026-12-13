-- Parse repair (20261213161700): the year on the title, read from the stored Bring a Trailer page of a sold row with no year.
--
-- Bring a Trailer lists replicas, kits and customs without a year. The listing body usually ends with the title line
-- ("a clean California title in the seller's name referring to the vehicle as a 1965 Toyota"), which the stored
-- description (a 480-character summary) does not carry. Measured 2026-12-13 on 30 sold no-year BaT rows: 17 have a
-- stored page with html; 13 of those 17 state the title year in the listing body. Population: 1,154 sold no-year BaT
-- rows in mv_family_outcomes.
-- A stored page is about 500 KB, so this is its own small pass instead of a rule in vehicle_parse_repair_candidates:
--   1. vehicle_parse_repair_page_reads: the worklist and the record of each page read (grain: vehicle).
--   2. vehicle_parse_repair_page_tick(p_n): reads at most five pages a call, only the listing body (between the
--      excerpt and the comments, at most 60,000 characters; comments are never read), and queues a year correction in
--      vehicle_parse_repair_queue with the snapshot id and the quoted words. The existing tick applies it through
--      correct_vehicle_sale_provenance_batch. A row whose year was filled meanwhile is skipped.
--   3. Cron vehicle-parse-repair-pages, every ten minutes at :08 (off the quarter-hour), 20 s timeout.
-- Reversal: cron.unschedule('vehicle-parse-repair-pages'); drop the function and the table. Applied years are reversed
-- through the writer (superseded_rows).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

BEGIN;

CREATE TABLE IF NOT EXISTS public.vehicle_parse_repair_page_reads (
  -- guardrail-allow(center-key-fk): vehicle_parse_repair_page_reads.vehicle_id: keyed to vehicles(id) by the ALTER TABLE at the end of this file, with short lock waits
  vehicle_id   uuid PRIMARY KEY,
  named_by     text        NOT NULL,
  named_at     timestamptz NOT NULL DEFAULT now(),
  read_at      timestamptz,
  snapshot_id  uuid,
  outcome      text CHECK (outcome IN ('queued', 'no_page', 'no_listing_body', 'no_title_statement', 'year_already_set', 'not_eligible')),
  year_found   integer,
  quote        text
);
CREATE INDEX IF NOT EXISTS vehicle_parse_repair_page_reads_unread ON public.vehicle_parse_repair_page_reads (vehicle_id) WHERE read_at IS NULL;
COMMENT ON TABLE public.vehicle_parse_repair_page_reads IS
  'Worklist and record of stored listing pages read for a title-year statement (grain: vehicle). Named from the sold no-year Bring a Trailer rows of mv_family_outcomes; read by vehicle_parse_repair_page_tick (cron vehicle-parse-repair-pages), which queues the year in vehicle_parse_repair_queue.';
COMMENT ON COLUMN public.vehicle_parse_repair_page_reads.outcome IS 'What the read found: queued (a title year was queued as a correction), no_page, no_listing_body, no_title_statement, year_already_set, not_eligible.';
COMMENT ON COLUMN public.vehicle_parse_repair_page_reads.snapshot_id IS 'listing_page_snapshots.id of the page that was read.';
ALTER TABLE public.vehicle_parse_repair_page_reads ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_parse_repair_page_reads FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_parse_repair_page_reads TO service_role;

CREATE OR REPLACE FUNCTION public.listing_page_title_year(p_html text)
RETURNS TABLE (year integer, quote text, has_body boolean)
LANGUAGE sql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $fn$
  -- the listing body only: from the excerpt to the comments block, never the comments
  WITH g AS (SELECT position('post-excerpt' IN p_html) AS a, position('id="comments' IN p_html) AS b),
  x AS (SELECT CASE WHEN g.a > 0 AND g.b > g.a
                    THEN regexp_replace(regexp_replace(replace(substr(p_html, g.a, least(g.b - g.a, 60000)), '&#8217;', ''''), '<[^>]+>', ' ', 'g'), '\s+', ' ', 'g') END AS body
          FROM g),
  m AS (SELECT x.body, regexp_match(x.body, '(\m(?:titled?|registered|registration)\M[^.]{0,140}?\mas an? ((?:19|20)\d\d))\M') AS hit FROM x)
  SELECT (m.hit)[2]::integer, btrim((m.hit)[1]), m.body IS NOT NULL FROM m
$fn$;
COMMENT ON FUNCTION public.listing_page_title_year(text) IS
  'The year a stored Bring a Trailer page states on the title ("titled as a 1965 ...", "title ... listing the car as a 1965"), with the quoted words; reads the listing body only, never the comments. has_body is false when the page has no listing body.';
REVOKE ALL ON FUNCTION public.listing_page_title_year(text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.vehicle_parse_repair_page_tick(p_n integer DEFAULT 5)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE
  v_t0 timestamptz := clock_timestamp();
  w record; v record;
  v_sid uuid; v_html text; v_fetched timestamptz; v_year integer; v_quote text; v_body boolean;
  v_read integer := 0; v_queued integer := 0; v_outcome text;
BEGIN
  FOR w IN SELECT r.vehicle_id FROM public.vehicle_parse_repair_page_reads r
            WHERE r.read_at IS NULL ORDER BY r.vehicle_id LIMIT least(greatest(coalesce(p_n, 5), 1), 5)
            FOR UPDATE SKIP LOCKED LOOP
    EXIT WHEN clock_timestamp() - v_t0 > interval '8 seconds';
    v_sid := NULL; v_html := NULL; v_fetched := NULL; v_year := NULL; v_quote := NULL; v_body := NULL;
    SELECT x.id, x.year, x.sale_price, x.sale_date, x.listing_kind, x.deleted_at, x.merged_into_vehicle_id,
           coalesce(x.discovery_url, x.listing_url) AS url
      INTO v FROM public.vehicles x WHERE x.id = w.vehicle_id;
    IF v.id IS NULL OR v.deleted_at IS NOT NULL OR v.merged_into_vehicle_id IS NOT NULL OR coalesce(v.listing_kind, 'vehicle') <> 'vehicle'
       OR v.sale_price IS NULL OR v.sale_price <= 0 OR v.url IS NULL THEN
      v_outcome := 'not_eligible';
    ELSIF v.year IS NOT NULL THEN
      v_outcome := 'year_already_set';
    ELSE
      SELECT l.id, l.html, l.fetched_at INTO v_sid, v_html, v_fetched FROM public.listing_page_snapshots l
       WHERE l.listing_url IN (v.url, v.url || '/', rtrim(v.url, '/')) AND l.success AND l.html IS NOT NULL
       ORDER BY l.fetched_at DESC LIMIT 1;
      IF v_sid IS NULL THEN
        v_outcome := 'no_page';
      ELSE
        SELECT y.year, y.quote, y.has_body INTO v_year, v_quote, v_body FROM public.listing_page_title_year(v_html) y;
        v_html := NULL;
        IF NOT coalesce(v_body, false) THEN
          v_outcome := 'no_listing_body';
        ELSIF v_year IS NULL OR v_year < 1885 OR v_year > coalesce(extract(year FROM v.sale_date)::integer, extract(year FROM now())::integer) + 1 THEN
          v_outcome := 'no_title_statement';
        ELSE
          INSERT INTO public.vehicle_parse_repair_queue (vehicle_id, repair, writer, corrections, source, reason)
          VALUES (v.id, 'sold_year_from_stored_page', 'correct_vehicle_sale_provenance_batch',
                  jsonb_build_object('year', jsonb_build_object('value', v_year, 'expected', NULL)),
                  jsonb_build_object('type', 'page_title_statement', 'ref', 'listing_page_snapshots/' || v_sid, 'url', v.url,
                                     'fetched_at', v_fetched, 'read_from', 'listing_page_snapshots.html (listing body)', 'quote', left(v_quote, 240)),
                  'the listing has no year in its name; the stored listing page states the year on the title')
          ON CONFLICT (vehicle_id, repair) DO NOTHING;
          v_outcome := 'queued';
          v_queued := v_queued + 1;
        END IF;
      END IF;
    END IF;
    UPDATE public.vehicle_parse_repair_page_reads
       SET read_at = now(), outcome = v_outcome, snapshot_id = v_sid, year_found = v_year, quote = left(v_quote, 240)
     WHERE vehicle_id = w.vehicle_id;
    v_read := v_read + 1;
  END LOOP;
  RETURN jsonb_build_object('read', v_read, 'queued', v_queued, 'ms', (extract(epoch FROM clock_timestamp() - v_t0) * 1000)::integer);
END $fn$;
COMMENT ON FUNCTION public.vehicle_parse_repair_page_tick(integer) IS
  'Reads at most five stored listing pages named in vehicle_parse_repair_page_reads (stops after 8 s), and queues the title year each states as a cited correction in vehicle_parse_repair_queue. Run by cron vehicle-parse-repair-pages.';
REVOKE ALL ON FUNCTION public.vehicle_parse_repair_page_tick(integer) FROM PUBLIC, anon, authenticated;

DO $do$
BEGIN
  IF to_regclass('public.mv_family_outcomes') IS NOT NULL THEN
    INSERT INTO public.vehicle_parse_repair_page_reads (vehicle_id, named_by)
    SELECT DISTINCT o.vehicle_id, '20261213161700:bat_sold_no_year'
      FROM public.mv_family_outcomes o
     WHERE o.year IS NULL AND o.outcome = 'sold' AND o.vehicle_id IS NOT NULL AND o.house = 'Bring a Trailer'
    ON CONFLICT (vehicle_id) DO NOTHING;
  END IF;
END $do$;

DO $cron$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'vehicle-parse-repair-pages';
  PERFORM cron.schedule('vehicle-parse-repair-pages', '8-59/10 * * * *',
    $job$SET client_min_messages = error; SET statement_timeout = '20s'; SET lock_timeout = '2s'; SELECT public.vehicle_parse_repair_page_tick(5) WHERE NOT public.auction_close_yield('vehicle-parse-repair');$job$);
END $cron$;

COMMIT;

-- key the worklist to vehicles with short lock waits (vehicles is written every few seconds); a long wait here would
-- queue every other writer behind this statement
SET statement_timeout = '150s';
DO $fk$
DECLARE i integer;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'vehicle_parse_repair_page_reads_vehicle_id_fkey') THEN RETURN; END IF;
  FOR i IN 1..40 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      ALTER TABLE public.vehicle_parse_repair_page_reads
        ADD CONSTRAINT vehicle_parse_repair_page_reads_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE CASCADE NOT VALID;
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 40 THEN RAISE EXCEPTION 'vehicle_parse_repair_page_reads: vehicles stayed locked for 40 attempts; the foreign key is not added'; END IF;
      PERFORM pg_sleep(2);
    END;
  END LOOP;
END $fk$;
ALTER TABLE public.vehicle_parse_repair_page_reads VALIDATE CONSTRAINT vehicle_parse_repair_page_reads_vehicle_id_fkey;
