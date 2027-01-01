-- listing_read(listing): what Nuke holds on one ad, the facts worth most to a buyer first. For the orb over the feed.
--
-- The orb was told the ad's make, year, price and peers, and had to write its own SQL for the rest; it may not read listing_observations or
-- marketplace_listings at all. Example of what it could not say: an ad filed as a 1969 Pontiac GTO reads "LeMans GTO Tribute".
--   listing_fact_words   one row per fact value: what it is worth to a buyer (0 to 100), and the plain sentence. The order is a judgement
--                        of 2027-01-01, not a measurement; change a row to change the order. An empty value_text is the sentence for a
--                        subject the ad does not mention.
--   listing_read()       facts read from the ad's text by the rules in force now (about 6 ms), since rows of listing_observations may hold an
--                        older rule's reading; the rows answer when the text is gone. How long the ad has been up. The fault
--                        that decides the model's price, from model_killers, with its number of sales; what the ad leaves out. Every fact
--                        carries whose word it is, and the ad's own words where there are any. Plain phone numbers and e-mail addresses are masked; ones
--                        spelled out to dodge a filter are not caught.
-- Anyone may call it, as with feed_next: only for the ad of a public car, and it gives no seller field.
-- Undo: supabase/rollbacks/20270101184203_the_orb_reads_the_listing_down.sql. Contract: supabase/sql/test_listing_read.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.listing_fact_words (
  type_key text NOT NULL REFERENCES public.listing_observation_types(type_key),
  value_text text NOT NULL,
  worth smallint NOT NULL CHECK (worth BETWEEN 0 AND 100),
  says text NOT NULL CHECK (length(btrim(says)) > 0),
  mention text CHECK ((value_text = '') = (mention IS NOT NULL)),
  citation text NOT NULL CHECK (length(btrim(citation)) > 0),
  PRIMARY KEY (type_key, value_text)
);
COMMENT ON TABLE public.listing_fact_words IS
  'How a fact of listing_observations is said to a buyer, and how much it matters (worth, 0 to 100). One row per type and value; an empty value is for a subject the ad does not mention: none of its words match the pattern in mention. Read by listing_read().';
COMMENT ON COLUMN public.listing_fact_words.type_key IS 'The kind of fact, a key of listing_observation_types.';
COMMENT ON COLUMN public.listing_fact_words.value_text IS 'The value the sentence is for; empty for the sentence said when an ad does not mention the subject.';
COMMENT ON COLUMN public.listing_fact_words.worth IS 'What the fact is worth to a buyer, 0 to 100; listing_read() puts the highest first. A judgement, see citation.';
COMMENT ON COLUMN public.listing_fact_words.says IS 'The plain sentence shown to a buyer; for an empty value, the name of the subject.';
COMMENT ON COLUMN public.listing_fact_words.mention IS 'Only for an empty value: the words that count as a mention. An ad matching none of them does not mention the subject.';
COMMENT ON COLUMN public.listing_fact_words.citation IS 'Where the worth and the sentence come from.';
ALTER TABLE public.listing_fact_words ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.listing_fact_words FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.listing_fact_words TO service_role;

INSERT INTO public.listing_fact_words (type_key, value_text, worth, says, mention, citation)
SELECT x.*, CASE x.type_key || x.value_text
         WHEN 'doc.title' THEN '\mtitle[sd]?\M' WHEN 'cond.rust' THEN '\m(rust|corrosion|rot(ted|ten)?\M)'
         WHEN 'cond.running' THEN '\m(runs?|running|ran|drives?|drivable|driveable|driving|driven|driver|starts?|turn[- ]?key)\M' END, 'Judgement of 2027-01-01 on what moves a buyer, not measured' FROM (VALUES
  ('orig.tribute', 'stated', 100, 'The ad calls it a tribute, clone or replica, so the price of the real one is not its price.'),
  ('doc.title', 'no_title', 95, 'The ad says it has no title.'),
  ('doc.title', 'branded', 92, 'The ad says it has a salvage or rebuilt title.'),
  ('cond.project', 'parts_car', 90, 'The ad speaks of parts, or of a parts car.'),
  ('cond.frame', 'rot', 88, 'The ad mentions rot or damage in the frame or floor.'),
  ('cond.running', 'non_running', 85, 'The ad says it does not run.'),
  ('cond.rust', 'present', 75, 'The ad mentions rust.'),
  ('orig.numbers_matching', 'true', 72, 'The ad says numbers matching. Ask for the stamp.'),
  ('mod.engine_swap', 'true', 65, 'The ad mentions an engine swap.'),
  ('orig.survivor', 'unrestored', 62, 'The ad calls it original or unrestored.'),
  ('data.mileage', 'tmu', 60, 'The ad says the true mileage is not known.'),
  ('rest.level', 'frame_off', 60, 'The ad says a frame-off restoration.'),
  ('doc.factory_paper', 'present', 58, 'The ad mentions factory paper.'),
  ('cond.project', 'project', 57, 'The ad calls it a project.'),
  ('cond.rust', 'claimed_free', 55, 'The ad says no rust. Look underneath.'),
  ('cond.body_damage', 'present', 50, 'The ad mentions dents or damage.'),
  ('orig.miles', 'original_claimed', 50, 'The ad says the miles are original.'),
  ('cond.paint', 'original', 50, 'The ad says original paint.'),
  ('mech.engine', 'rebuilt', 48, 'The ad mentions a new or rebuilt engine.'),
  ('orig.owners', 'one_owner', 45, 'The ad says one owner.'),
  ('rest.level', 'restored', 45, 'The ad says it was restored.'),
  ('mod.restomod', 'true', 40, 'The ad calls it a restomod.'),
  ('doc.records', 'present', 40, 'The ad mentions records or receipts.'),
  ('doc.title', 'clean', 38, 'The ad says a clean title.'),
  ('mech.transmission', 'rebuilt', 35, 'The ad mentions a new or rebuilt transmission.'),
  ('spec.transmission', 'manual', 30, 'The ad says a manual.'),
  ('cond.paint', 'worn_patina', 30, 'The ad mentions worn paint or patina.'),
  ('seller.motivation', 'motivated', 28, 'The ad sounds in a hurry to sell.'),
  ('cond.interior', 'needs_work', 25, 'The ad says the interior needs work.'),
  ('cond.running', 'runs_drives', 25, 'The ad says it runs and drives.'),
  ('doc.title', '', 20, 'the title'),
  ('cond.rust', '', 18, 'rust'),
  ('cond.running', '', 16, 'whether it runs')
) x(type_key, value_text, worth, says)
ON CONFLICT (type_key, value_text) DO NOTHING;

DO $$ BEGIN
  IF to_regprocedure('public.register_reference_table(text,text,text,text,text,text)') IS NOT NULL THEN
    PERFORM public.register_reference_table('listing_fact_words', 'enforced', 'policy', 'citation');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.listing_read(p_listing uuid, p_limit integer DEFAULT 12)
RETURNS jsonb
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $fn$
WITH ad AS MATERIALIZED (
  SELECT m.id, m.title, m.description, coalesce(btrim(m.description), '') <> '' AS has_text, concat_ws(' ', m.title, m.description) AS words, m.first_seen_at, v.year, v.make, v.model
    FROM public.marketplace_listings m JOIN public.vehicles v ON v.id = m.vehicle_id
   WHERE m.id = p_listing AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND m.removed_at IS NULL
), said AS MATERIALIZED (
  SELECT DISTINCT ON (x.type_key, x.value_text) x.type_key, x.value_text, x.excerpt
    FROM (SELECT 1 AS o, t.type_key, t.value_text, t.excerpt FROM ad CROSS JOIN LATERAL public.listing_text_observe(ad.title, left(coalesce(ad.description, ''), 6000)) t
          UNION ALL
          SELECT 2, k.type_key, k.value_text, k.excerpt FROM ad JOIN public.listing_observations k
              ON k.marketplace_listing_id = ad.id AND k.auction_event_id IS NULL AND k.read_id IS NULL AND k.extractor = 'txt-v1'
            JOIN public.listing_observation_rules u ON u.rule_id = k.rule_id AND u.active
           WHERE NOT ad.has_text) x
   ORDER BY x.type_key, x.value_text, x.o
), facts AS (
  SELECT s.type_key AS key, s.value_text AS value, w.worth::int AS worth, w.says, 'the ad' AS word_of,
         regexp_replace(regexp_replace(s.excerpt, '\+?1?[-. (]*[0-9]{3}[-. )]*[0-9]{3}[-. ]*[0-9]{4}', '***', 'g'), '[^[:space:]]+@[^[:space:]]+', '***', 'g') AS quote
    FROM said s JOIN public.listing_fact_words w ON w.type_key = s.type_key AND w.value_text = s.value_text
  UNION ALL
  SELECT 'model.killer', k.killer, 82,
         format('On a %s, %s decides the price: middle sale $%s with it (%s sales), $%s without (%s sales).%s', k.model_key, k.killer,
           to_char(k.killer_mid, 'FM999,999,999'), k.killer_n, to_char(k.clean_mid, 'FM999,999,999'), k.clean_n,
           CASE WHEN k.killer = 'rust' AND ad.has_text AND EXISTS (SELECT FROM public.listing_fact_words w WHERE w.type_key = 'cond.rust' AND w.value_text = '' AND ad.words !~* w.mention) THEN ' This ad does not mention rust.' ELSE '' END),
         'past sales', k.basis
    FROM ad JOIN public.model_killers k ON k.retired_at IS NULL AND ad.title ~* k.title_re AND ad.year BETWEEN k.year_from AND k.year_to
   WHERE NOT EXISTS (SELECT FROM said WHERE type_key = 'orig.tribute')
  UNION ALL
  SELECT 'ad.age', 'weeks', 42, format('Nuke first saw this ad %s weeks ago.', floor(extract(epoch FROM now() - ad.first_seen_at) / 604800)::int), 'Nuke', NULL
    FROM ad WHERE ad.first_seen_at < now() - interval '21 days'
), ranked AS (
  SELECT f.*, row_number() OVER (ORDER BY f.worth DESC, f.key, f.value) AS n FROM facts f
)
SELECT jsonb_build_object(
    'listing_id', ad.id,
    'car', concat_ws(' ', ad.year, ad.make, ad.model),
    'facts', coalesce((SELECT jsonb_agg(jsonb_build_object('key', r.key, 'value', r.value, 'worth', r.worth, 'says', r.says, 'word_of', r.word_of, 'quote', r.quote) ORDER BY r.n)
                         FROM ranked r WHERE r.n <= least(greatest(p_limit, 1), 40)), '[]'),
    'of', (SELECT count(*) FROM ranked),
    'not_said', coalesce((SELECT jsonb_agg(w.says ORDER BY w.worth DESC) FROM public.listing_fact_words w
                           WHERE ad.has_text AND w.value_text = '' AND ad.words !~* w.mention), '[]'))
  FROM ad
$fn$;
COMMENT ON FUNCTION public.listing_read(uuid, integer) IS
  'What Nuke holds on one marketplace ad of a public car: facts, worth most to a buyer first, whose word each is, and what the ad leaves out. No seller field; plain phone numbers and e-mail addresses in quotes are masked. Null when there is no such ad.';
REVOKE ALL ON FUNCTION public.listing_read(uuid, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.listing_read(uuid, integer) TO anon, authenticated, service_role;
