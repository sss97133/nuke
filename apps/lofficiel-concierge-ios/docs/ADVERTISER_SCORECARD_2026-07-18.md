# TOP ADVERTISERS — automatic curation scorecard · 2026-07-18

Twenty top advertisers by magazine footprint, checked against what a stranger actually reaches: an org page, a map pin, a mark, a magazine record, something to buy. Grade summary: **2 B · 9 C · 5 D · 4 F.** No advertiser earns an A. The pattern is consistent: the magazine layer is rich, the org layer is thin, the commerce layer is empty.

## 1. The table

| Advertiser | Grade | Org? | Brand link? | Mag pages | Coord state | Mark? | Products |
|---|---|---|---|---|---|---|---|
| Louis Vuitton | C | yes | yes | 120 | buried — 10 orgs on one point | yes | 0 |
| Vilebrequin | C | yes | yes | 113 | buried — 10 orgs on one point | yes | 0 |
| Dior | D | yes | **no** | 106 | good, unique, address precision | no | 0 |
| Chanel | **F** | **no** (shell only) | no | 99 | none — never geocoded | no | 0 |
| Chrome Hearts | C | yes | yes | 70 | buried — 21 orgs on one point | yes | 0 |
| Dolce & Gabbana | B | yes | yes | 64 | shared with Prada (2 on one pin) | yes | 0 |
| Prada | C | yes | yes | 56 | shared with D&G (2 on one pin) | no | 0 |
| Lolita Jaca | B | yes | yes | 46 | unique, address precision | yes | **172** |
| Bulgari | C | yes | yes | 43 | buried — 10 orgs on one point | yes | 0 |
| Celine | C | no (stockist only) | yes | 40 | carrier geocoded; brand has no entity | no | 0 |
| Miu Miu | D | no (split stockist) | yes | 38 | linked org has null coords | no | 0 |
| Jacques Zolty | D | yes | yes | 38 | none — geocode stamped, no point written | no | **114** |
| Fendi | **F** | **no** | no | 35 | no org, no coords | no | 0 |
| Chopard | C | yes | yes | 31 | buried — 6 orgs on one point | no | 0 |
| Bottega Veneta | D | no (husk + stockist) | no | 30 | brand org null; stockist geocoded | no | 0 |
| Zimmermann | D | yes (shell) | **no** | 29 | none — never geocoded | no | 0 |
| Hermes | C | yes | yes | 27 | unique, OSM POI exact match | no | 0 |
| Loewe | **F** | **no** | no | 23 | no org exists | no | 0 |
| Gucci | **F** | no (stockist only) | yes | 21 | linked org has null coords | no | 0 |
| Mollie Mae Vintage | **F** | no (domain shell) | no | 21 | none — never geocoded | no | 0 |

Only two advertisers have any inventory. Only Hermes and Lolita Jaca have a clean, unique, verified pin. Nobody has all of: pin + mark + magazine record + products.

## 2. Systemic gap classes, ranked by blast radius

Each class hits multiple advertisers. Each gets one pipeline fix — not per-row edits.

**1. Mark and lead-image enrichment never runs — 19/20 affected.**
Pages open brand-naked or as a logo on a blank card, even when we hold 100+ pages of the brand's own imagery in the magazine archive and the brand's website on record.
*Fix:* a standing mark/hero waterfall stage after any brand link: brand-site og:image/favicon/press asset, falling back to the best full-page ad crop already in `mag_brand_footprint` pages — mirrored into our storage with provenance, never hotlinked.

**2. Zero shoppable products — 18/20 affected.**
Product ingestion only runs for orgs seeded from the local directory scrape. Monobrand boutiques of global maisons with fully scrapeable e-commerce sites get nothing.
*Fix:* product ingestion triggered by `organization_brands` creation: for any linked brand with an official catalog, pull the category feed into `concierge_products` with source DNA, scoped to plausible territory stock.

**3. Brand is a string, not an entity — ~13 affected.**
`brand_organization_id` is null nearly everywhere; Celine and Loewe have no brand row at all. Consequence: the worldwide store network (the "stores in the world multiplied by all the other stores" point) is unrepresentable, and magazine footprints hang off one island shop.
*Fix:* brand-canonicalization stage: mint one brand-level org per magazine-canon brand, backfill `brand_organization_id` on every link via an alias table, then ingest each brand's official store-locator as child location orgs.

**4. Coordinate burial — 7 advertisers directly buried.**
Nominatim collapses distinct storefronts to one street/venue centroid and labels it "address" precision. Chrome Hearts sits under a 21-deep stack; the Cour Vendôme point carries 10 orgs.
*Fix:* a collision detector in the geocode pipeline: N>1 orgs on identical lat/lon → downgrade recorded precision, re-geocode at house-number/POI level (the OSM POI match that gave Hermes a clean pin), deterministic offset for genuinely co-located units.

**5. Never geocoded at all — 7 advertisers invisible on the map.**
Orgs minted from editorial/brand signal bypass the geocoder entirely. Jacques Zolty is worse: a geo_recon provenance stamp was written with no coordinates.
*Fix:* make geocoding an org-creation invariant regardless of ingest path, transactional with its provenance stamp; sweep and re-queue any org with geocode metadata but null coords.

**6. Brand↔org seam missing — 7 affected.**
No `organization_brands` row means the org page can never surface its own magazine record. Dior's own boutique is unlinked to "Dior."
*Fix:* nightly reconciler joining `mag_brand_footprint` names to orgs (unaccent, HTML-entity, suffix normalization), auto-writing owner-level links and flagging ambiguous matches.

**7. Ad-vs-editorial classifier undercounts ads — 6 affected.**
Fendi and Loewe: top advertisers with literally zero recognized ads. LV: 1 ad in 120 pages. Ad-revenue attribution is wrong corpus-wide.
*Fix:* re-run classification with full-page single-brand layout signals (full bleed, no body copy, cover-adjacent position ⇒ ad), backfilled across all issues with stored confidence.

**8. Duplicate/ghost orgs, no entity resolution — 6 affected.**
Bare shells alongside curated rows (Chrome Hearts, Bulgari, Chopard, 4x Prada), and Miu Miu's split-brain where the brand link and the map pin live on different duplicates of the same stockist.
*Fix:* entity-resolution gate at org creation (normalized name + alias match) that merges into or links to the existing org instead of minting shells; periodic duplicate audit.

**9. Supply scrape misses flagship boutiques — 6 affected.**
The island directory enumerates local businesses, not maison flagships — so Chanel's and Fendi's real Gustavia stores don't exist in the system while their stockists do.
*Fix:* cross-check pass: every brand above an ad-count threshold gets its official store-locator queried for the territory; verified on-island boutiques minted with locator provenance.

**10. Asset and provenance hygiene — 5 affected.**
Hotlinked CDN URLs that will expire or 404 (Miu Miu's signed URL dies 2026-07-28, Chopard's has an unencoded space), provenance dropped at supply→org promotion, geocodes accepted when the returned POI names a different business.
*Fix:* ingest mirrors every image to own storage, promotion carries source/source_url/scraped_at for every field written, and geocoder post-checks POI name agreement before recording "address" precision.

## 3. The five worst pages a guest can reach today

1. **Chanel** — the magazine's top-tier advertiser (99 pages, 15 issues, 8 ads) resolves to an empty shell: no coordinates, no logo, no products, no supply org for its real Gustavia boutique, and no link connecting the org to its magazine record. A guest gets a bare nameplate with literally nothing on it.

2. **Gucci** — the #1 editorial brand (21 placements, 11 issues) dead-ends at a stockist link to Human Steps, an org with null coordinates, no supply row, no image, and no products. Gucci's actual mono-brand boutique on Rue de la République doesn't exist in the system. Every path a guest takes terminates in nothing.

3. **Miu Miu** — the brand link is attached to one duplicate of the stockist ("Human Steps," null coords, invisible on map) while the map shows the other duplicate ("HUMAN STEPS WOMAN," zero brand links). Whichever entry point a guest uses, the 38-page magazine record is unreachable — and the one lead image on file is a signed URL that 403s in ten days.

4. **Zimmermann** — a shell with a NULL name, the wrong country (US, for an Australian house), no coordinates, no mark, no products, no brand link — while the brand operates a real mono-brand store in Gustavia that our supply scrape never found. Everything on the page that isn't empty is wrong.

5. **Mollie Mae Vintage** — the heaviest editorial presence in issue 05 renders as a domain-string org (`molliemaevintage.com`, name NULL) with no geocode, no mark, no products, and no link to any of its 21 magazine pages. It reads as a data artifact, not a business.

Dishonorable mention: **Chrome Hearts** — a fully curated page that a map-first guest can never find, buried under 21 pins on one coordinate.

The through-line: the magazine corpus is the healthiest layer in the system and almost none of it reaches the pages guests see. The ten fixes above are all pipeline stages, not row edits — the top of this table gets to B/A by running them once across the corpus.