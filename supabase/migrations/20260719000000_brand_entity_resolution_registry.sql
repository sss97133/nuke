-- Brand entity resolution: make brand_aliases the source of truth
-- Applied to prod (qkgaybvrernstplzjaam) 2026-07-19. Committed here for drift repair.
--
-- CONTEXT / what was actually wrong
-- ---------------------------------
-- The reported symptom ("CHANEL 131 pages vs Chanel 75") was measured against the RAW
-- corpus (publication_pages.spatial_tags->'brands'). The READ path was already
-- case-resolved: mag_brand_footprint('CHANEL') and ('Chanel') both returned 99 before
-- this change. Case variants in the raw corpus are expected and are NOT deleted --
-- testimony is preserved; resolution happens on read.
--
-- Measured: casing carries no signal. ALL-CAPS mentions appear on ad pages 25.2% of the
-- time vs 27.5% for mixed-case, and detection_type='logo' is never populated. So the
-- uppercase forms are extraction noise, not house styling, and there is no evidence
-- basis for preserving per-house uppercase. BVLGARI -> Bulgari is therefore a spelling
-- merge (the house's own Latin-V wordmark transliteration), not a casing decision.
--
-- What WAS broken: ~36 houses fragmented across forms the canon function did not know
-- (OCR misreads, diffusion lines, web-address forms, underscore forms), and
-- mag_brand_editorial did raw ILIKE on the literal query so a 'Bulgari' lookup could
-- never match page text spelled 'BVLGARI'.
--
-- DESIGN NOTE (why generated, not a live table lookup)
-- ---------------------------------------------------
-- First attempt had mag_canon_brand_base read brand_aliases directly (STABLE). That
-- regressed mag_brand_footprint from ~290ms to 1412ms because the read path pays one
-- table lookup PER brand mention. The registry is instead COMPILED into an IMMUTABLE
-- CASE by mag_rebuild_brand_canon(). Registry stays the source of truth; read path
-- pays nothing. Verified after: mag_brand_footprint 292ms.

-- 1. Fashion houses in the shared brand registry (industry scopes them away from the
--    automotive/tool marques so 'Lincoln'/'Mercedes' can never capture a magazine mention).
insert into brands (name, slug, industry, category, description)
select v.name, v.slug, 'fashion', v.cat,
       'Fashion house registered 2026-07-19 for L''Officiel brand entity resolution.'
from (values
  ('Vilebrequin','vilebrequin','apparel'), ('Miu Miu','miu-miu','fashion_house'),
  ('Chanel','chanel','fashion_house'), ('Dolce & Gabbana','dolce-gabbana','fashion_house'),
  ('Carla St Barth','carla-st-barth','apparel'), ('Zadig & Voltaire','zadig-voltaire','fashion_house'),
  ('Isa Boulder','isa-boulder','apparel'), ('Di Petsa','di-petsa','apparel'),
  ('Giuseppe Zanotti','giuseppe-zanotti','footwear'), ('Forte Forte','forte-forte','apparel'),
  ('Bulgari','bulgari','jewelry'), ('Messika','messika','jewelry'),
  ('Aquazzura','aquazzura','footwear'), ('Charlotte Tilbury','charlotte-tilbury','beauty'),
  ('Marcia','marcia','apparel'), ('Ralph Lauren','ralph-lauren','fashion_house'),
  ('Dior','dior','fashion_house'), ('Sonia Rykiel','sonia-rykiel','fashion_house'),
  ('Isabel Marant','isabel-marant','fashion_house'), ('Cheval Blanc','cheval-blanc','hospitality'),
  ('Mollie Mae Vintage','mollie-mae-vintage','apparel'),
  ('Celine Par Hedi Slimane','celine-par-hedi-slimane','fashion_house'),
  ('Tiffany & Co','tiffany-co','jewelry'), ('Saint Laurent','saint-laurent','fashion_house'),
  ('Louis Vuitton','louis-vuitton','fashion_house'), ('Chrome Hearts','chrome-hearts','fashion_house'),
  ('Jacques Zolty','jacques-zolty','fragrance'), ('Eden Rock','eden-rock','hospitality'),
  ('Missoni','missoni','fashion_house'), ('Purnell','purnell','watches'),
  ('Buccellati','buccellati','jewelry'), ('Brunello Cucinelli','brunello-cucinelli','fashion_house'),
  ('Zimmermann','zimmermann','apparel'), ('Meluzza','meluzza','apparel'),
  ('Marli New York','marli-new-york','jewelry'), ('Perrier-Jouet','perrier-jouet','spirits'),
  ('Alter Design','alter-design','apparel'), ('Inoui Editions','inoui-editions','accessories'),
  ('Christian Sinicropi','christian-sinicropi','art'),
  ('Loewe X Paula''s Ibiza','loewe-x-paulas-ibiza','fashion_house')
) as v(name, slug, cat)
on conflict (name) do nothing;

-- 2. Aliases. Rows marked NEW are splits measured live in the corpus on 2026-07-19;
--    rows marked MIRRORED were previously hardcoded in the mag_canon_brand_base CASE
--    and are moved here so the registry is the single source of curation.
insert into brand_aliases (brand_id, alias_name, alias_type)
select b.id, v.alias, v.atype
from (values
  -- NEW
  ('Vilebrequin','vilbrequin','misspelling'), ('Miu Miu','miumiu','misspelling'),
  ('Dolce & Gabbana','dolcegabbana','misspelling'), ('Dolce & Gabbana','dolce e gabbana','misspelling'),
  ('Dolce & Gabbana','dolce & gabbana eyewear','common'), ('Carla St Barth','carla saint-barth','common'),
  ('Zadig & Voltaire','zadig & vol','misspelling'), ('Isa Boulder','isa bouldr','misspelling'),
  ('Isa Boulder','isa bolder','misspelling'), ('Di Petsa','di pets','misspelling'),
  ('Giuseppe Zanotti','guieseppe zanotti','misspelling'),
  ('Giuseppe Zanotti','giuseppe zanotti design','common'), ('Bulgari','bulgari group','common'),
  ('Messika','messika paris','common'), ('Aquazzura','aquazzura firenze','common'),
  ('Charlotte Tilbury','charlotte tilbury beauty','common'), ('Marcia','marcia wear','common'),
  ('Ralph Lauren','polo ralph lauren','common'), ('Dior','dior men','common'),
  ('Dior','dior joaillerie','common'), ('Sonia Rykiel','sonia rykiel vintage','common'),
  ('Isabel Marant','isabel marant etoile','common'), ('Cheval Blanc','lvmh cheval blanc','common'),
  ('Mollie Mae Vintage','mollie mae','common'),
  ('Celine Par Hedi Slimane','celine by hedi slimane','common'),
  -- MIRRORED
  ('Dior','christian dior','legacy'), ('Dior','dior homme','common'),
  ('Dior','dior horlogerie','common'), ('Chanel','vintage chanel','common'),
  ('Chanel','chanel beauty','common'), ('Dolce & Gabbana','dolce&gabbana','misspelling'),
  ('Dolce & Gabbana','d&g','abbreviation'), ('Bulgari','bvlgari','legacy'),
  ('Purnell','purnell watches','common'), ('Tiffany & Co','tiffany & co.','common'),
  ('Tiffany & Co','tiffany and co','common'), ('Saint Laurent','ysl','abbreviation'),
  ('Saint Laurent','yves saint laurent','legacy'),
  ('Louis Vuitton','louis vuitton malletier','legacy'), ('Jacques Zolty','jacques folly','misspelling'),
  ('Jacques Zolty','jacques zoltys','misspelling'), ('Jacques Zolty','jacqueszoltys','misspelling'),
  ('Jacques Zolty','jacques zolti','misspelling'), ('Vilebrequin','villebrequin','misspelling'),
  ('Chrome Hearts','ch chrome hearts','common'), ('Buccellati','bucccellati','misspelling'),
  ('Brunello Cucinelli','brunelli cucinelli','misspelling'), ('Zimmermann','zimmerman','misspelling'),
  ('Meluzza','meluzzza','misspelling'), ('Marli New York','marli new-york','misspelling'),
  ('Zadig & Voltaire','zadig&voltaire','misspelling'), ('Carla St Barth','carla st. barth','common'),
  ('Perrier-Jouet','perrier jouet','misspelling'), ('Alter Design','alter designs','misspelling'),
  ('Inoui Editions','inoue editions','misspelling'),
  ('Christian Sinicropi','christian sincicropi','misspelling'),
  ('Loewe X Paula''s Ibiza','loewe paula''s ibiza','common'), ('Missoni','m missoni','common'),
  ('Eden Rock','l''eden rock','common'), ('Eden Rock','eden rock - st barth','common'),
  ('Eden Rock','eden rock - st barths','common'), ('Eden Rock','eden rock st barths','common')
) as v(brand, alias, atype)
join brands b on b.name = v.brand
on conflict (brand_id, alias_name) do nothing;

-- 3. Compiler: brands/brand_aliases -> IMMUTABLE mag_canon_brand_base.
--    Re-run after any registry edit:  select mag_rebuild_brand_canon();
CREATE OR REPLACE FUNCTION public.mag_rebuild_brand_canon()
 RETURNS text
 LANGUAGE plpgsql
AS $gen$
declare
  mapping text; body text; n_rules int;
begin
  select string_agg(format('    when %L then %L', k, v), e'\n' order by k), count(*)
    into mapping, n_rules
  from (
    select distinct on (k) k, v from (
      select lower(b.name) as k, b.name as v from brands b where b.industry='fashion'
      union all
      select lower(a.alias_name), b.name
      from brand_aliases a join brands b on b.id=a.brand_id
      where b.industry='fashion'
    ) u order by k
  ) d;

  body := $f$
CREATE OR REPLACE FUNCTION public.mag_canon_brand_base(raw text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
AS $body$
-- GENERATED by mag_rebuild_brand_canon() -- DO NOT EDIT BY HAND.
-- Curation lives in brands/brand_aliases (industry='fashion'). Edit there, then
-- select mag_rebuild_brand_canon();
declare n text; hit text;
begin
  if raw is null then return null; end if;
  n := lower(btrim(raw));
  n := translate(n, 'àáâãäçèéêëìíîïñòóôõöùúûü', 'aaaaaceeeeiiiinooooouuuu');
  n := replace(n, '_', ' ');
  n := btrim(regexp_replace(n, '\s+', ' ', 'g'));
  n := btrim(regexp_replace(n, '\s*\.(com|fr|net|org|co\.uk|it)$', '', 'i'));
  n := btrim(regexp_replace(n, '[.,''’]+$', ''));
  -- the publication is not one of its own advertisers (incl. the 'lofficier' OCR typo)
  if n ~ '^l\s*''?\s*offici[eé]?[lr]' then return null; end if;
  if n in ('str','n/a','na','unknown','logo','model','none','',
           'joaillerie','parfum','vintage','couture',
           'hospitality','fashion','beauty','jewelry','jewellery','watches','spirits',
           'automotive','marine','real estate','real_estate','publishing','food',
           'food_beverage','travel','hotel','restaurant','art','luxury',
           'st barth','st barths','st. barth','st. barths','saint barth','saint barths',
           'saint barthelemy','saint-barthelemy','st-barth','st-barths','st barthelemy',
           'gustavia','saint tropez','st tropez','st-tropez','cannes','monaco',
           'monte-carlo','monte carlo','riviera','french riviera','cote d''azur',
           'caribbean','caraibes','antilles','ibiza','mykonos','capri','portofino','courchevel',
           'imperial moto','imperial moto lux') then return null; end if;
  if length(n) < 2 then return null; end if;

  hit := case n
$f$ || mapping || $f$
    else null end;
  if hit is not null then return hit; end if;

  return initcap(n);
end $body$;
$f$;

  execute body;
  return format('mag_canon_brand_base rebuilt with %s rules', n_rules);
end $gen$;

select mag_rebuild_brand_canon();

-- 4. mag_brand_editorial: search every surface form of the house, not the literal query.
--    See prod definition; committed in full at
--    output/brand-er-2026-07-19/ (rollback snapshot holds the pre-change version).
