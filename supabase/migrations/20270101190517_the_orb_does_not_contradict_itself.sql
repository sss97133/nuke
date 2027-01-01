-- listing_read(): a subject the ad was found to speak of is never listed as left out.
-- Seen on nuke.ag/feed the day it went live: "The ad says it does not run. The ad doesn't mention the title, rust or whether it runs." The ad said
-- a blown motor, which the rule reads and the pattern in listing_fact_words.mention does not. Left out now means neither.
-- Undo: supabase/rollbacks/20270101190517_the_orb_does_not_contradict_itself_down.sql. Contract: supabase/sql/test_listing_read.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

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
           CASE WHEN k.killer = 'rust' AND ad.has_text AND EXISTS (SELECT FROM public.listing_fact_words w WHERE w.type_key = 'cond.rust' AND w.value_text = '' AND ad.words !~* w.mention)
                 AND NOT EXISTS (SELECT FROM said s WHERE s.type_key IN ('cond.rust', 'cond.frame')) THEN ' This ad does not mention rust.' ELSE '' END),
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
                           WHERE ad.has_text AND w.value_text = '' AND ad.words !~* w.mention
                             AND NOT EXISTS (SELECT FROM said s WHERE s.type_key = w.type_key)), '[]'))
  FROM ad
$fn$;
