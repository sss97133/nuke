# Reading a fashion credit

A magazine **page** points to one edition file and one page number. A result keeps that source even if the same issue has other covers. A **person** can wear several pieces, and several people can share one photograph. A **credit** can point across a spread. Keep the photograph, print page, garment record, citation and proposed runway reference distinct.

## Sources and scope

| Reader or operator | Operation | Evidence and authority |
| --- | --- | --- |
| Reader | Find a page, inspect clothing, follow a public source | The existing published shelf, page text, visible annotations, garment credits and public brand index. Exclude hidden proofs and quarantined tags. |
| Individual contributor, model, stylist or photographer | Appear in a credit | A printed name describes participation. It confers no account or research rights. |
| Brand team or appointed agency | Review the house’s coverage or indexed product pages | The caller holds the relevant brand permission for the unique linked brand organization. The canonical house must have a unique organization binding. Conflicting bindings for its aliases disable house-wide access. |
| Publisher team | Review the publication’s coverage or indexed product pages | The caller holds the relevant publisher permission for the organization linked to the source publication ID. |
| Boutique, stockist or venue | Appear as a retail or venue reference | Operating a store, an exclusive arrangement or a local name cannot substitute for a brand organization link. |
| Enterprise administrator | Assign, expire or withdraw a tool | Existing business membership administration and its database policies remain authoritative. There is no self-grant in the reader. |
| Editorial researcher | Link a named piece or document a visual comparison | Keep the collection, source URL, image credit and supporting print evidence together. A visual reference requires the source page ID and matching caption. |
| Studio and sample staff | Handle inventory, contacts, rights, rates and requests | Existing separate systems. Archive research confers no access to those records. |

The app reads the signed-in caller’s active rows from `business_user_roles` under existing row-level security. The account ID must match and the UTC day must be inside any specified start and end dates, inclusive. Tools use independent permissions.

| Tool | Brand | Publisher |
| --- | --- | --- |
| Brand coverage | `magazine.brand.coverage.read` | `magazine.publisher.coverage.read` |
| Placement classification | `magazine.brand.placement.read` | `magazine.publisher.placement.read` |

For each placement check `organization_brands.brand_organization_id` for the brand or `publications.organization_id` for the edition file. Never infer a grant from a title, an email domain, a platform role or `organization_brands.organization_id`. Different memberships can authorize different tools. Count only authorized records before grouping them into page totals. A missing binding or missing permission supplies no authority. The app reloads the assignment when opening research or returning to the app.

These two tools summarize **already public** text, credits and index records locally. Anyone with the published pages can independently study them. The app does not read private commercial data. For any new private operation, enforce the specific capability and resource relationship on every database or server read before returning rows or aggregates. Recheck authenticated identity, active membership, dates, source scope, revocation and denial independently of the view. Do not send private fields to a client for filtering. No access policy, membership, sample or organization binding is written by this feature.

## Checking a shared name

1. Retrieve the spellings linked to one house by the public fashion catalog. Case, punctuation and accents can vary. A spelling claimed by more than one catalog entry stays searchable on its own and cannot establish a house. Distinct collections and longer named entities keep their own identity.
2. Inspect each occurrence within a single file and page. Read the neighboring words in that sentence, page type and overlapping names of people, places, businesses and brands. An employment phrase can identify a house. A designer byline can qualify a house when the house also has its own source. A separate catalog identity takes precedence. Prefer an explicit conflict, person or location over a product cue. For example, a store beside Hermès supplies a location. A line crediting a silk dress supplies product evidence. A tag without words remains open. These are conservative English and French reading rules. An unfamiliar phrase can remain unresolved or be misclassified.
3. Keep each excerpt and reason available under the result’s information button. Filter by meaning before choosing a page from repeated interiors. Use the copy menu to choose a physical file. Its excerpts, scan check and reader link stay together. A mixed page can appear under more than one filter, so filter counts need not add up to the number of pages.
4. Calculate coverage only from product and brand contexts that the caller can research. An indexed placement also needs a product, a matching page ID and compatible readings for every occurrence in that file. A mixed meaning withholds the page label. The remaining mentions stay visible in search. No decision here merges source records, assigns a user to a house or modifies a catalog entry.
5. For a repeat garment credit, check the exact product name next to the maker in each citation. An unrelated maker in another sentence cannot supply the link. Retain the source page and matching printed words for each visual comparison.

Run `testSharedNameKeepsContext` for the Chloé article and bag credit. The standalone checks also cover a Greek god, an unrelated organization, a page mixing two meanings, different covers, ambiguous aliases and mismatched page IDs.

## Checking words missing from the archive

A reader can open the information button under a match and choose **Read text from scan**. The app downloads that public JPEG and uses Apple Vision locally. It shows matching lines and can include the preceding line when a maker is alone beneath it in the same column. A small or slanted label can be misread. The text is temporary and cannot influence counts, assignments or access.

For a reviewed correction, compare the original scan with the extracted text. Keep short, contiguous excerpts from each column as distinct entries in `Resources/GuideFolio/ScanCaptions.json`. Store the source page ID and its published `vphash` from `mag_brand_page_facts`. Keep all observations for that image together. Never store an inferred category or a replacement for the source row. An index match must agree on the exact name, page and image fingerprint before the missing words can be used. A live text match takes precedence. The same context checks run on the transcribed words for every applicable name. A partial transcription cannot assign an advertising label.

For example, one page puts a Ralph Lauren watch above an Hermès stool. The captions are separate. A broad category of watches on the Hermès tag cannot establish the watch’s maker. `testMissingCaptionScan` checks a different page with adjacent earrings and ring credits. The standalone checks also exercise a second maker on the same scan, a changed image, a changed page, a missing maker and a newer text match.

## Reading the result

- A page match can be a mention, address, advertisement, fashion credit or image tag. Count an interior page once per canonical issue and number. Keep distinct covers. Mark failed or capped searches as partial.
- The research index covers a subset of print references. An advertisement marker is an index classification. It cannot establish payment.
- An item box can prioritize a piece. When only a person box is available, the press location orders choices. A unique wearer can narrow them. Unknown or overlapping wearers leave page credits available without assigning them to the person.
- Near the neck, prioritize a necklace over a broader garment when no item box resolves the press. On a single wearer, a simple translated name can repeat the sole printed piece from that house. Show the printed version once, retain both records, and keep ambiguous, named, boxed or separately referenced choices distinct. Whole-page text beside an annotation is context only.
- Follow explicit page directions. Use the actual photograph for the comparison and saving. The credit button opens the original wording.
- A repeat credit links the same maker and product description from the garment records in another issue. It cannot establish a shared physical sample. A named runway match needs both house and product in the citation. A visual match is scoped to one witness and labelled as such. Follow the source before making a stronger attribution.

Run `Checks/PrintChecks.swift` with the command in its header. The simulator tests `testSearchInsidePrint`, `testFacingPageDress` and `testShoeCreditAcrossPublications` use the live public archive and stop before sending anything.

## When the archive is slow

Search first checks a dated public list of brand names and page numbers from both editions. Rebuild the file with `python3 scripts/print_index.py EXPORT_FOLDER YYYY-MM-DD` from the app directory. Include the public fashion catalog as `public-brands.json` with each brand name and its nested `brand_aliases(alias_name)`. The script describes the public inputs and checks that every hosted issue file has a complete sequence of pages. Review any changes to the included editions and spelling variants before committing a new snapshot.

An exact normalized name can return page numbers before a connection is available. The list excludes the underlying prose, image annotations and placement classifications. A cached or live shelf narrows eligible files. An incomplete refresh retains saved matches and adds any new hits. A successful search replaces the snapshot, including when there are no matches. Search terms absent from the saved list still use the live archive. Images require a cached copy or a working connection. Research tools require a complete live search. The saved list supplies page pointers only.

Run `Checks/PrintChecks.swift` from the app directory to verify the dated snapshot and the refresh rules. `testPrintIndexDuringRefresh` exercises both edition filters and opens an exact page without requiring the image service.
