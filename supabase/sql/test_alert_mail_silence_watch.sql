\set ON_ERROR_STOP on
-- 20261231155600: the hourly feed watch also reports alert mail that stopped, beside the feeds it already watched.
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'Disposable contract database required'; END IF;
END $$;
CREATE TABLE public.listing_feeds(source_slug text, enabled boolean, error_count integer, last_error text, last_polled_at timestamptz, created_at timestamptz DEFAULT now(), poll_interval_minutes integer, search_criteria jsonb);
CREATE TABLE public.alert_email_log(id bigserial PRIMARY KEY, source_slug text, created_at timestamptz NOT NULL);
INSERT INTO public.listing_feeds VALUES ('watched', true, 0, NULL, now(), now(), 60, '{"alarm_after_failures": 4}');

\ir ../migrations/20261231155600_alert_mail_silence_watch.sql

DO $$ DECLARE r jsonb; raised boolean := false; BEGIN
  r := public.assay_watched_listing_feeds();
  ASSERT r ->> 'status' = 'passed' AND r ->> 'watched' = '1', 'an empty mail log is not a stopped source';
  INSERT INTO public.alert_email_log(source_slug, created_at) VALUES ('bat', now() - interval '9 days'), ('bat', now() - interval '47 hours');
  r := public.assay_watched_listing_feeds();
  ASSERT r ->> 'status' = 'passed' AND r ->> 'watched' = '2', 'the newest mail decides';
  UPDATE public.alert_email_log SET created_at = created_at - interval '2 hours';
  BEGIN PERFORM public.assay_watched_listing_feeds();
  EXCEPTION WHEN raise_exception THEN raised := SQLERRM LIKE '1 of 2 watched%alert mail: none received since%'; END;
  ASSERT raised, 'two days without a mail raises and names it';
  UPDATE public.listing_feeds SET error_count = 4, last_error = 'HTTP 500';
  ASSERT jsonb_array_length(public.assay_watched_listing_feeds(false) -> 'stopped') = 2, 'a stopped feed is named beside it';
END $$;
