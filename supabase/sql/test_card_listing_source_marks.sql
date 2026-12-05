-- Run with psql in a fresh disposable PG17 database.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000 <> 17
    OR to_regclass('public.card_zone_doctrine') IS NOT NULL THEN RAISE EXCEPTION 'Fresh disposable PG17 required'; END IF;
END $$;
CREATE TABLE public.card_zone_doctrine (
  zone_key text PRIMARY KEY, density_rank integer NOT NULL, purpose text NOT NULL, rule text NOT NULL,
  run_id text NOT NULL, retired_at timestamptz
);
CREATE TABLE public.card_venue_inks (
  mark_file text PRIMARY KEY, ink_hex text NOT NULL CHECK(ink_hex ~ '^#[0-9A-F]{6}$'),
  share numeric(3,2) NOT NULL CHECK(share>0 AND share<=1), basis text NOT NULL, run_id text NOT NULL
);
INSERT INTO public.card_zone_doctrine VALUES ('source',2,'Legacy venue','Legacy mark','fixture',NULL),
                                             ('art',1,'Photograph','Fit','fixture',NULL);
INSERT INTO public.card_venue_inks VALUES ('craigslist','#8B12CB',1,'source-logos/craigslist.png','fixture');

\ir ../migrations/20261205033200_card_listing_source_marks.sql
\ir ../migrations/20261205033200_card_listing_source_marks.sql
DO $$ BEGIN
  IF (SELECT density_rank=1 AND run_id='card-listing-source-marks-20261205'
      AND purpose LIKE '%published this listing%' AND rule LIKE '%source name%' FROM public.card_zone_doctrine WHERE zone_key='source') IS NOT TRUE
    OR (SELECT run_id='fixture' AND rule='Fit' FROM public.card_zone_doctrine WHERE zone_key='art') IS NOT TRUE
    OR (SELECT count(*)=3 FROM public.card_venue_inks) IS NOT TRUE
    OR (SELECT ink_hex='#4AD291' AND share=0.21 FROM public.card_venue_inks WHERE mark_file='cars-and-bids') IS NOT TRUE
    OR (SELECT ink_hex='#D24446' AND share=0.67 FROM public.card_venue_inks WHERE mark_file='gr-auto-gallery') IS NOT TRUE
    OR EXISTS(SELECT FROM public.card_venue_inks WHERE mark_file='bat') THEN
      RAISE EXCEPTION 'Venue rank, original photo doctrine or sourced inks changed unexpectedly';
  END IF;
END $$;
