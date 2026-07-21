-- Cross-corpus brand entity resolution + markup quarantine
-- Applied to prod (qkgaybvrernstplzjaam) 2026-07-19. Committed for drift repair.
-- Follows 20260719000000_brand_entity_resolution_registry.sql.
--
-- 1. THE LAYERING (this is the answer to "can brand_aliases span both corpora?")
--    Yes -- because identity and junk-filtering are already separate functions:
--      mag_canon_brand_base  = normalisation + brands/brand_aliases registry.
--                              CORPUS-NEUTRAL. Safe for magazine pages, merchant
--                              catalogues, and organization_brands alike.
--      mag_canon_brand       = mag_canon_brand_base + MAGAZINE-ONLY junk gates
--                              (French/English stopwords, geography, date labels).
--    The magazine gate must NOT be applied to merchant data. Measured proof:
--    mag_canon_brand('Infinity By The Sea') and ('Sons Of The Sea') both return
--    NULL because the stopword list contains 'the' -- so mag_brand_stockists
--    silently returned zero stockists for two real brands. Same for the product
--    brand 'The Skinny Confidential'.
--
-- 2. Product-side variants found in concierge_products.structured_data->>'brand'.
--    Casing already collapsed via the registry (DJULA/Djula, YEMA/Yema,
--    dinh van/Dinh Van, Bvlgari/BVLGARI) -- these are the SPELLING merges.
insert into brands (name, slug, industry, category, description)
select v.name, v.slug, 'fashion', v.cat,
       'Registered 2026-07-19 for cross-corpus brand entity resolution.'
from (values
  ('Balenciaga','balenciaga','fashion_house'),
  ('Bell & Ross','bell-ross','watches'),
  ('Baume & Mercier','baume-mercier','watches'),
  ('La Brune et La Blonde','la-brune-et-la-blonde','jewelry'),
  ('Montblanc','montblanc','watches'),
  ('Phillip Gavriel','phillip-gavriel','jewelry')
) as v(name,slug,cat)
on conflict (name) do nothing;

insert into brand_aliases (brand_id, alias_name, alias_type)
select b.id, v.alias, v.atype
from (values
  ('Balenciaga','balanciaga','misspelling'),
  ('Bell & Ross','bell ross','misspelling'),
  ('Baume & Mercier','baume mercier','misspelling'),
  ('La Brune et La Blonde','labruneetlablonde','misspelling'),
  -- merchant URL-slug disambiguators, cited:
  --   /watches/montblanc-2/MB129370  /jewelry/montblanc-3/MB130999
  -- product names are 'Montblanc 1858 Iced Sea' / 'Montblanc'; MB* refs are genuine.
  ('Montblanc','montblanc 2','misspelling'),
  ('Montblanc','montblanc 3','misspelling'),
  -- JUDGEMENT CALL (flagged to the lead, not silent): same merchant, same PG- SKU
  -- prefix, and the brand/name fields swap spellings across rows on
  -- jewelrygoldfinger.com (brand='Philip Gavriel' name='Phillip Gavriel' and the
  -- reverse). Royal Chain -- Phillip Gavriel's parent -- is in the same catalogue.
  ('Phillip Gavriel','philip gavriel','misspelling')
) as v(brand,alias,atype)
join brands b on b.name = v.brand
on conflict (brand_id, alias_name) do nothing;

-- 3. Structural junk rules added to the generated canon (see prod definition of
--    mag_rebuild_brand_canon): a credits line captured as one brand is rejected by
--    >60 chars, 2+ commas, or 2+ pipes. Two delimiters not one, so a real mark that
--    keeps a pipe survives -- 'JRP|Editions' is a genuine art publisher.
--    Also added 'horlogerie' to the category-not-a-brand list (matches 'joaillerie').
select mag_rebuild_brand_canon();

-- 4. mag_brand_stockists: see prod definition. Three fixes --
--    (a) resolves through mag_canon_brand_base, unblocking the two dropped brands;
--    (b) 'inventory' counts products OF THAT HOUSE (was: the org's entire catalogue,
--        so a multi-brand jeweller reported its whole stock for every brand);
--    (c) adds basis='observed' stockists from catalogued products. organization_brands
--        holds DECLARED authorisations and is incomplete: Goldfinger St Barths carries
--        31 live Bvlgari pieces with no organization_brands row. A catalogued product
--        is evidence of stocking, so it surfaces as observed rather than being
--        invented as a declaration.
--    Verified: BVLGARI / Bulgari / Bvlgari / BULGARI / bvlgari all return one identity
--    -> 42 magazine pages across 11 issues + 2 stockists + 31 products.

-- 5. MARKUP QUARANTINE on concierge_supply_stbarth (full view body applied in prod).
--    Three elanvillarental.com rows whose name IS a CSS class attribute / query string.
--    Soft quarantine, same doctrine as the 2026-07-02 closure gate: org rows UNTOUCHED
--    and recoverable, only serving stops. 1696 -> 1693 supply rows, villas 365 -> 362.
--
--    DELIBERATELY NARROW. An initial broad detector flagged 295 orgs, 68 of them
--    rendering on the map -- but those were FALSE POSITIVES: real St Barth businesses
--    whose names carry HTML entities ('LIL&#039;E ST-BARTH', 'TOIT &amp; MOI',
--    'SEA, SALT &amp; PEPPER') plus ~198 real registries wrapped in markdown links.
--    Those need DECODING, not suppression -- suppressing them would have hidden 68
--    live entities from the map. See the report; that repair is proposed, not applied.
