-- A statement by somebody who worked on a car is labelled with what they say they did.
--
-- vehicle_owner_words called every ownership_claim_v1 row of relation 'shop' "Shop that worked on it". 2026-12-31 15:25Z: of the 25 that stand,
-- 11 carry relation_detail 'inspector' ("I inspected this car today", "I inspected this car on behalf of one of the bidders"): they looked at it and
-- worked on nothing. Of the others some are one person ("I worked on this truck! ... I no longer work at Matthey"), not a shop.
-- Now: inspector 'Inspected it', painter 'Painted it', everybody else 'Worked on it'. The page and the phone print this text as it comes.
-- The body is the live one of 20261231141500 with that one CASE changed. Tables changed: none.

SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.vehicle_owner_words(p_vehicle_id uuid)
RETURNS TABLE (claim_id uuid, who text, years text, words text, author text, said_at timestamptz, url text, comment_text text)
LANGUAGE sql STABLE SET search_path TO ''
AS $fn$
  WITH said AS (
    SELECT o.id, o.source_comment_id, o.observer_id, o.observed_at, o.source_url,
           o.structured_data ->> 'ownership_relation' AS rel, o.structured_data ->> 'relation_detail' AS detail,
           (o.structured_data ->> 'window_start_earliest')::date AS s1, (o.structured_data ->> 'window_start_latest')::date AS s2,
           (o.structured_data ->> 'window_end_earliest')::date AS e1, (o.structured_data ->> 'window_end_latest')::date AS e2,
           o.structured_data ->> 'window_quote' AS dates_said,
           viewer_text.observation_text(o.id) AS sentence
      FROM public.vehicle_observations o
     WHERE o.vehicle_id = p_vehicle_id AND o.is_superseded = false
       AND o.property_id = (SELECT p.id FROM public.observation_properties p WHERE p.property_key = 'ownership_relation' AND p.deprecated_at IS NULL)
       AND o.structured_data ->> 'ownership_relation' <> 'bystander'
  ), dated AS (
    -- a date as exactly as the words give it: the month, the year, about the year when they leave up to three open. When they leave more ("a few years
    -- ago", "for over 20 years") there is none, and the sentence says it.
    SELECT s.*,
           CASE WHEN to_char(s.s1, 'YYYYMM') = to_char(s.s2, 'YYYYMM') THEN to_char(s.s1, 'Mon YYYY')
                WHEN to_char(s.s1, 'YYYY') = to_char(s.s2, 'YYYY') THEN to_char(s.s1, 'YYYY')
                WHEN s.s2 - s.s1 <= 1100 THEN 'about ' || to_char(s.s1 + (s.s2 - s.s1) / 2, 'YYYY') END AS since,
           CASE WHEN to_char(s.e1, 'YYYYMM') = to_char(s.e2, 'YYYYMM') THEN to_char(s.e1, 'Mon YYYY')
                WHEN to_char(s.e1, 'YYYY') = to_char(s.e2, 'YYYY') THEN to_char(s.e1, 'YYYY')
                WHEN s.e2 - s.e1 <= 1100 THEN 'about ' || to_char(s.e1 + (s.e2 - s.e1) / 2, 'YYYY') END AS until
      FROM said s
  ), one AS (
    SELECT DISTINCT ON (d.observer_id, d.rel) d.*
      FROM dated d
     ORDER BY d.observer_id, d.rel, num_nonnulls(d.since, d.until) DESC, d.observed_at DESC, d.id
  )
  SELECT o.id,
         CASE o.rel
           WHEN 'owner_past' THEN CASE o.detail WHEN 'original_owner' THEN 'First owner' ELSE 'Past owner' END
           WHEN 'owner_current' THEN CASE o.detail WHEN 'seller' THEN 'Seller in ' || to_char(o.observed_at, 'YYYY') ELSE 'Owner in ' || to_char(o.observed_at, 'YYYY') END
           WHEN 'family' THEN CASE WHEN o.detail IN ('parent', 'grandparent', 'spouse', 'sibling', 'child') THEN 'Commenter''s ' || o.detail ELSE 'Commenter''s family' END
           WHEN 'dealer' THEN 'Dealer that had it'
           ELSE CASE o.detail WHEN 'inspector' THEN 'Inspected it' WHEN 'painter' THEN 'Painted it' ELSE 'Worked on it' END END,
         CASE WHEN o.since = o.until THEN o.since
              WHEN o.since IS NOT NULL AND o.until IS NOT NULL THEN o.since || '–' || o.until
              WHEN o.since IS NOT NULL THEN CASE o.rel WHEN 'owner_current' THEN 'since ' ELSE 'from ' END || o.since
              WHEN o.until IS NOT NULL THEN 'until ' || o.until END,
         -- when another sentence gives the date, that one too
         viewer_text.public_words(CASE WHEN strpos(o.sentence, o.dates_said) = 0 THEN o.sentence || ' … ' || o.dates_said ELSE o.sentence END, 'auction_comments', c.id),
         coalesce(i.handle, c.author_username), o.observed_at, o.source_url,
         viewer_text.public_words(c.comment_text, 'auction_comments', c.id)
    FROM one o
    JOIN public.auction_comments c ON c.id = o.source_comment_id
    LEFT JOIN public.external_identities i ON i.id = o.observer_id
   ORDER BY CASE o.rel WHEN 'owner_past' THEN 1 WHEN 'family' THEN 2 WHEN 'owner_current' THEN 3 ELSE 4 END,
            coalesce(o.e2, o.s2) DESC NULLS LAST, o.observed_at DESC, o.id
   LIMIT 20
$fn$;
