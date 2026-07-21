-- mag_brand_footprint: make each by_issue row internally CONSISTENT.
--
-- The bug (measured 2026-07-21, Chrome Hearts): a canon_issue merges the several
-- physical `publications` rows that are re-scans of the same issue (e.g.
-- #9:2023 = slugs stbarth-07, -24, -25). The by_issue row then took `min(slug)`,
-- `max(storage_cover_path)`, `max(title)`, `max(date)` and the UNION of pages as
-- INDEPENDENT aggregates — so the emitted slug and cover came from DIFFERENT
-- physical publications (slug stbarth-07 rendered a cover from stbarth-24), and
-- the page list could contain page numbers that don't exist under the emitted
-- slug. The iOS "IN L'OFFICIEL" rail is drilled by (slug, pages), so cover and
-- pages must belong to ONE publication.
--
-- Fix: pick a REPRESENTATIVE publication per canon_issue — the slug carrying the
-- most brand-tagged pages (tie → lexically-first slug) — and take slug, title,
-- publisher, date, cover AND pages all from that one publication. `count` stays
-- the canon_issue's deduped brand-page total (the headline number the web
-- media-kit already relies on). Shape is unchanged; only provenance is repaired.

CREATE OR REPLACE FUNCTION public.mag_brand_footprint(q text)
 RETURNS json
 LANGUAGE sql
 STABLE
AS $function$
  with hits as (
    select mag_canon_issue(p.*) as canon_issue,
           p.slug, p.title, p.publisher_slug, p.publication_date, p.storage_cover_path,
           pp.page_number, pp.page_type,
           coalesce(pp.phash,'id:'||pp.id::text) as vphash,
           b->>'category' as category
    from publication_pages pp
    join publications p on p.id = pp.publication_id
    cross join lateral jsonb_array_elements(coalesce(pp.spatial_tags->'brands','[]'::jsonb)) b
    where p.publisher_slug in ('lofficiel_stbarth','lofficiel_riviera')
      and mag_canon_brand(b->>'name') = mag_canon_brand(q)
  ),
  dedup as (
    select distinct on (canon_issue, vphash)
       canon_issue, slug, title, publisher_slug, publication_date, storage_cover_path,
       page_number, page_type, category, vphash
    from hits
    order by canon_issue, vphash, slug
  ),
  classified as (
    select d.*, mag_is_ad(d.canon_issue, d.vphash, d.page_type) as is_ad from dedup d
  )
  select json_build_object(
    'name', coalesce(mag_canon_brand(q), q), 'type','brand',
    'total', (select count(*) from classified),
    'issues', (select count(distinct canon_issue) from classified),
    'category', (select mode() within group (order by category) from classified),
    'ads', (select count(*) from classified where is_ad),
    'editorial', (select count(*) from classified where not is_ad),
    'by_issue', (select coalesce(json_agg(x order by (x->>'count')::int desc),'[]'::json) from (
       with counts as (
         select canon_issue, count(*) as cnt from classified group by canon_issue
       ),
       rep as (   -- one representative publication per issue: most pages, tie -> min slug
         select distinct on (canon_issue)
                canon_issue, slug, title, publisher_slug, publication_date, storage_cover_path
         from (
           select canon_issue, slug,
                  max(title) as title, max(publisher_slug) as publisher_slug,
                  max(publication_date) as publication_date, max(storage_cover_path) as storage_cover_path,
                  count(distinct page_number) as slug_pages
           from classified group by canon_issue, slug
         ) s
         order by canon_issue, slug_pages desc, slug
       ),
       rep_pages as (   -- pages from the representative publication only
         select c.canon_issue, array_agg(distinct c.page_number order by c.page_number) as pages
         from classified c
         join rep r on r.canon_issue = c.canon_issue and r.slug = c.slug
         group by c.canon_issue
       )
       select json_build_object('slug',r.slug,'title',r.title,'publisher',r.publisher_slug,
              'date',r.publication_date,'cover',r.storage_cover_path,
              'pages',rp.pages,'count',co.cnt) x
       from rep r
       join counts co on co.canon_issue = r.canon_issue
       join rep_pages rp on rp.canon_issue = r.canon_issue) x)
  );
$function$;
