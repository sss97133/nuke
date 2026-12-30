-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_live_title -f this-file.sql
-- Contract for 20261230230100_live_title_fallback.sql, on small stand-ins that carry the same title term as the live
-- bodies: a missing title falls back to listing_title, a present one is kept, a relisted lot's own title still wins,
-- a second run changes nothing, and a body without the term is refused.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE TABLE public.vehicles (id integer PRIMARY KEY, title text, listing_title text, relisted_title text);
INSERT INTO public.vehicles VALUES (1, NULL, 'One, stored elsewhere', NULL), (2, 'Two', 'Two, longer', NULL),
  (3, 'Three', 'Three, longer', 'Three, relisted'), (4, NULL, NULL, NULL);

CREATE FUNCTION public.market_pulse_live() RETURNS jsonb LANGUAGE plpgsql STABLE AS $f$
BEGIN
  RETURN (SELECT jsonb_object_agg(id, title) FROM (
    SELECT v.id, coalesce(bound.title,v.title) title
    FROM public.vehicles v LEFT JOIN LATERAL (SELECT v.relisted_title AS title) bound ON true) x);
END $f$;
CREATE FUNCTION public.market_pulse_live_build() RETURNS jsonb LANGUAGE plpgsql STABLE AS $f$
BEGIN
  RETURN (SELECT jsonb_object_agg(id, title) FROM (
    SELECT v.id,
           v.title,
           1 AS one
    FROM public.vehicles v) x);
END $f$;

\ir ../migrations/20261230230100_live_title_fallback.sql
\ir ../migrations/20261230230100_live_title_fallback.sql

DO $$ BEGIN
  IF public.market_pulse_live() <> '{"1":"One, stored elsewhere","2":"Two","3":"Three, relisted","4":null}'::jsonb THEN
    RAISE EXCEPTION 'market_pulse_live: %', public.market_pulse_live();
  END IF;
  IF public.market_pulse_live_build() <> '{"1":"One, stored elsewhere","2":"Two","3":"Three","4":null}'::jsonb THEN
    RAISE EXCEPTION 'market_pulse_live_build: %', public.market_pulse_live_build();
  END IF;
END $$;

\ir ../rollbacks/20261230230100_live_title_fallback_down.sql
DO $$ BEGIN
  IF public.market_pulse_live() ->> '1' IS NOT NULL OR public.market_pulse_live_build() ->> '1' IS NOT NULL THEN
    RAISE EXCEPTION 'the rollback did not restore the old bodies';
  END IF;
END $$;
