-- Name transport-artifact repair — organizations.name
-- Applied to prod (qkgaybvrernstplzjaam) 2026-07-19. Committed for drift repair.
--
-- WHY THIS IS A REPAIR AND NOT AN OVERWRITE
-- HTML entities and markdown-link wrappers are TRANSPORT encoding introduced by the
-- scrape. 'TOIT &amp; MOI' was never the merchant's name; '&amp;' is how '&' survived
-- the wire. Decoding restores the observed value rather than replacing it. The original
-- is preserved verbatim in metadata.name_transport_artifact.original, so the artifact
-- stays inspectable and the change is reversible from the row itself.
--
-- These are REAL BUSINESSES, not garbage. An earlier broad markup detector flagged 295
-- orgs (68 on the map) and treating that count as chrome would have wiped most of the
-- island's local trade off the map. Only 3 rows were ever true scraper chrome, and those
-- are handled by the quarantine in 20260719010000 -- and are EXCLUDED here, since they
-- are pending an owner deletion decision and must not be mutated first.
--
-- PRE-FLIGHT (measured before writing):
--   double-encoded (&amp;amp; etc) ... 0   <- checked explicitly; none present
--   entity tokens present ............ &#039; (58), &amp; (35), &Amp; (2, chrome rows)
--   entity names ..................... 93
--   markdown-link names .............. 198   (overlap: 0)
--
-- A first pass at the transform would have BLANKED 31 rows: the trailing-link strip
-- consumed shape A ('[Label](url)' as the entire name) before the label could be
-- extracted. Caught in preview, never written. Hence the explicit ordered CASE below.
--
-- Shapes, all verified by eye before the write:
--   A  [Label](url)                    -> Label
--   D  [Label](url) (maintained by …)  -> Label
--   B  X ([Label](url))                -> X      (legitimate parens survive:
--   C  X [Label](url)                  -> X       'Hagerty (The Hagerty Group, LLC)')

with decoded as (
  select id, name,
    replace(replace(replace(replace(replace(replace(replace(
      name,'&#039;',''''),'&#39;',''''),'&amp;','&'),'&Amp;','&'),
      '&quot;','"'),'&lt;','<'),'&gt;','>') as d
  from organizations
  where (name ~ '&(#?\w+);' or name ~ '\[.+\]\(.+\)')
    -- the 3 quarantined chrome rows: pending owner deletion, do not mutate
    and id not in ('561527c6-a88d-4870-9917-9e93de8e0e54',
                   'e53997b7-abe2-48f4-9144-a96f684b974a',
                   'e4d42298-e262-4130-bbe9-038cbf856206')
),
repaired as (
  select id, name as original, btrim(case
      when d ~ '^\[[^\]]+\]\([^)]*\)$'
        then regexp_replace(d, '^\[([^\]]+)\]\([^)]*\)$', '\1')
      when d ~ '^\[[^\]]+\]\([^)]*\)\s*\(maintained by .*\)$'
        then regexp_replace(d, '^\[([^\]]+)\]\([^)]*\).*$', '\1')
      when d ~ '\s*\(\[[^\]]+\]\([^)]*\)\)\s*$'
        then regexp_replace(d, '\s*\(\[[^\]]+\]\([^)]*\)\)\s*$', '')
      when d ~ '\s*\[[^\]]+\]\([^)]*\)\s*$'
        then regexp_replace(d, '\s*\[[^\]]+\]\([^)]*\)\s*$', '')
      else d end) as new_name
  from decoded
)
update organizations o
set name = r.new_name,
    metadata = coalesce(o.metadata,'{}'::jsonb) || jsonb_build_object(
      'name_transport_artifact', jsonb_build_object(
        'original', r.original,
        'repaired_at', '2026-07-19',
        'repair', 'html_entity_decode + markdown_link_unwrap',
        'note', 'Transport-encoding artifact from scrape. Original preserved verbatim; the decoded form is the merchant''s actual name.'
      ))
from repaired r
where o.id = r.id and r.new_name <> o.name;

-- POST-VERIFY (measured after the write):
--   rows changed ......................... 290
--   entity names remaining ............... 1    (the excluded chrome row's &Amp;)
--   markdown names remaining ............. 0
--   blank names caused by this repair .... 0
--   originals preserved in metadata ...... 290
--   concierge_supply_stbarth ............. 1693 (unchanged)  villas 362 (unchanged)
--
-- NOTE, unrelated pre-existing issue found while verifying: 702 organizations rows have
-- an empty `name` but a populated `business_name`. Not caused by this repair (verified:
-- 0 of the 290 touched rows are blank). Flagged, not fixed.

-- ---------------------------------------------------------------------------
-- Empty-brand backfill — concierge_products
-- The scrape captured an empty brand string on 2 rows; the house is unambiguous from
-- each row's own name + merchant reference, so this is a backfill of a missing field,
-- not an inference over an observed value. Derivation recorded in brand_provenance.
-- Only the LIVE row is touched: 'Roberto Coin Scalare' (5e37a393…) is already
-- is_superseded=true and does not render, so its testimony is left alone.
update concierge_products
set structured_data = structured_data
  || jsonb_build_object(
       'brand', 'BlancPain',
       'brand_provenance', jsonb_build_object(
         'basis', 'derived_from_own_row',
         'evidence', 'product name "BlancPain Ladybird Colors" + merchant reference "blancpain-3661-1954-55B" + source URL path /watches/blancpain-3661-1954-55B',
         'prior_value', '',
         'derived_at', '2026-07-19',
         'note', 'Scrape captured an empty brand string; the house is unambiguous from the row itself. Spelling matches the 22 sibling BlancPain products in the same catalogue.'
       ))
where id = 'e36fac89-ced1-4214-b3f7-921e7c1b38a4'
  and structured_data->>'brand' = '';
-- Verified: Blancpain now resolves to 17 live / 23 total products under one house.

-- ---------------------------------------------------------------------------
-- PART 2 — the same repair on organizations.business_name
--
-- MISS IN PART 1: the repair above targeted `name` only. The app reads BOTH:
--   concierge_supply_stbarth  selects `name`          -> iOS island map (fixed by part 1)
--   src/app/read/shop/[org]/page.tsx:38 selects `business_name`, renders at :105
--                                                    -> web boutique page (still broken)
-- So part 1 fixed the map and left the boutique page showing 'TOIT &amp; MOI'.
--
-- ARE name AND business_name THE SAME FIELD? Measured, and the answer is
-- "same by convention, not by contract":
--   identical ......................... 4695 / 5699
--   genuinely divergent ............... 12    (legal vs trading name --
--                                              'BK Kustoms' / 'BK Kustoms, LLC',
--                                              'SAINT BARTH MEDIA GROUP' / '… SAS',
--                                              plus [DUPE→…] dedup annotations)
--   name blank, business_name set ..... 702   (separate pre-existing defect)
--   L'Officiel set .................... 1698 / 1698 identical BEFORE part 1
--   sync trigger ...................... NONE (pg_trigger checked; the 8 triggers on
--                                              this table do slug/search/business_type,
--                                              none syncs these two columns)
-- Part 1 therefore CREATED the divergence on its 290 rows: verified 290/290 divergent
-- rows carried name_transport_artifact, and business_name still equalled the recorded
-- original on all 290.
--
-- Repaired business_name INDEPENDENTLY (not `business_name = name`) so the 12 genuine
-- legal-vs-trading divergences are untouched -- they carry no artifact and are not in scope.
--
-- RECOMMENDATION (not applied -- app-layer, and a sync trigger would be wrong):
-- do NOT add a name/business_name sync trigger; it would clobber those 12 legitimate
-- rows. The real defect is that two screens read two columns for one concept. Pick one
-- field for display and have the other follow explicitly.

with decoded as (
  select id, business_name,
    replace(replace(replace(replace(replace(replace(replace(
      business_name,'&#039;',''''),'&#39;',''''),'&amp;','&'),'&Amp;','&'),
      '&quot;','"'),'&lt;','<'),'&gt;','>') as d
  from organizations
  where (business_name ~ '&(#?\w+);' or business_name ~ '\[.+\]\(.+\)')
    and id not in ('561527c6-a88d-4870-9917-9e93de8e0e54',
                   'e53997b7-abe2-48f4-9144-a96f684b974a',
                   'e4d42298-e262-4130-bbe9-038cbf856206')
),
repaired as (
  select id, business_name as original, btrim(case
      when d ~ '^\[[^\]]+\]\([^)]*\)$' then regexp_replace(d, '^\[([^\]]+)\]\([^)]*\)$', '\1')
      when d ~ '^\[[^\]]+\]\([^)]*\)\s*\(maintained by .*\)$' then regexp_replace(d, '^\[([^\]]+)\]\([^)]*\).*$', '\1')
      when d ~ '\s*\(\[[^\]]+\]\([^)]*\)\)\s*$' then regexp_replace(d, '\s*\(\[[^\]]+\]\([^)]*\)\)\s*$', '')
      when d ~ '\s*\[[^\]]+\]\([^)]*\)\s*$' then regexp_replace(d, '\s*\[[^\]]+\]\([^)]*\)\s*$', '')
      else d end) as new_bn
  from decoded
)
update organizations o
set business_name = r.new_bn,
    metadata = coalesce(o.metadata,'{}'::jsonb) || jsonb_build_object(
      'name_transport_artifact',
      coalesce(o.metadata->'name_transport_artifact','{}'::jsonb) || jsonb_build_object(
        'original_business_name', r.original,
        'business_name_repaired_at', '2026-07-19',
        'fields_repaired', jsonb_build_array('name','business_name')
      ))
from repaired r
where o.id = r.id and r.new_bn <> o.business_name;

-- PRE-FLIGHT (before write):  double-encoded 0 · would_blank 0 · still_entity 0
--                             still_markup 0 · would_still_differ_from_name 0
-- POST-VERIFY (after write):
--   rows changed ...................... 290
--   business_name entity remaining .... 1    (excluded chrome row, intentional)
--   business_name markdown remaining .. 0
--   blanks caused ..................... 0
--   my 290 rows out of sync ........... 0    (name == business_name restored)
--   total divergent rows .............. 12   (exactly the pre-existing legitimate ones)
--   concierge_supply_stbarth .......... 1693 (unchanged)   villas 362 (unchanged)
--   search_vector ..................... refreshed by the existing BEFORE UPDATE triggers;
--                                       'TOIT & MOI' matches both 'toit' and 'moi'.
