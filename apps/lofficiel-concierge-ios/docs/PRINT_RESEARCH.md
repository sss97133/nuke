# Reading a fashion credit

A magazine **page** points to one edition file and one page number. A result keeps that source even if the same issue has other covers. A **person** can wear several pieces, and several people can share one photograph. A **credit** can point across a spread. Keep the photograph, print page, garment record, citation and proposed runway reference distinct.

## Sources and scope

| Reader or operator | Operation | Evidence and authority |
| --- | --- | --- |
| Reader | Find a page, inspect clothing, follow a public source | The existing published shelf, page text, visible annotations, garment credits and public brand index. Exclude hidden proofs and quarantined tags. |
| Individual contributor, model, stylist or photographer | Appear in a credit | A printed name describes participation. It confers no account or research rights. |
| Brand team or appointed agency | Review the house’s indexed coverage or placement | The caller holds the relevant brand permission for the unique linked brand organization. The exact normalized brand on each index record must match. |
| Publisher team | Review the publication’s indexed coverage or placement | The caller holds the relevant publisher permission for the organization linked to the source publication ID. |
| Boutique, stockist or venue | Appear as a retail or venue reference | Operating a store, an exclusive arrangement or a local name cannot substitute for a brand organization link. |
| Enterprise administrator | Assign, expire or withdraw a tool | Existing business membership administration and its database policies remain authoritative. There is no self-grant in the reader. |
| Editorial researcher | Link a named piece or document a visual comparison | Keep the collection, source URL, image credit and supporting print evidence together. A visual reference requires the source page ID and matching caption. |
| Studio and sample staff | Handle inventory, contacts, rights, rates and requests | Existing separate systems. Archive research confers no access to those records. |

The app reads the signed-in caller’s active rows from `business_user_roles` under existing row-level security. The account ID must match and the UTC day must be inside any specified start and end dates, inclusive. Tools use independent permissions.

| Tool | Brand | Publisher |
| --- | --- | --- |
| Index coverage | `magazine.brand.coverage.read` | `magazine.publisher.coverage.read` |
| Placement classification | `magazine.brand.placement.read` | `magazine.publisher.placement.read` |

For each placement check `organization_brands.brand_organization_id` for the brand or `publications.organization_id` for the edition file. Never infer a grant from a title, an email domain, a platform role or `organization_brands.organization_id`. Different memberships can authorize different tools. Count only authorized records before grouping them into page totals. A missing binding or missing permission supplies no authority. The app reloads the assignment when opening research or returning to the app.

These two tools summarize **already public** index records locally. Anyone with the published pages can independently study them. The app does not read private commercial data. For any new private operation, enforce the specific capability and resource relationship on every database or server read before returning rows or aggregates. Recheck authenticated identity, active membership, dates, source scope, revocation and denial independently of the view. Do not send private fields to a client for filtering. No access policy, membership, sample or organization binding is written by this feature.

## Reading the result

- A page match can be a mention, address, advertisement, fashion credit or image tag. Count an interior page once per canonical issue and number. Keep distinct covers. Mark failed or capped searches as partial.
- The research index covers a subset of print references. An advertisement marker is an index classification. It cannot establish payment.
- An item box can prioritize a piece. When only a person box is available, the press location orders choices. A unique wearer can narrow them. Unknown or overlapping wearers leave page credits available without assigning them to the person.
- Near the neck, prioritize a necklace over a broader garment when no item box resolves the press. On a single wearer, a simple translated name can repeat the sole printed piece from that house. Show the printed version once, retain both records, and keep ambiguous, named, boxed or separately referenced choices distinct. Whole-page text beside an annotation is context only.
- Follow explicit page directions. Use the actual photograph for the comparison and saving. The credit button opens the original wording.
- A repeat credit links the same maker and product description from the garment records in another issue. It cannot establish a shared physical sample. A named runway match needs both house and product in the citation. A visual match is scoped to one witness and labelled as such. Follow the source before making a stronger attribution.

Run `Checks/PrintChecks.swift` with the command in its header. The simulator tests `testSearchInsidePrint`, `testFacingPageDress` and `testShoeCreditAcrossPublications` use the live public archive and stop before sending anything.

## When the archive is slow

Search first checks a dated public list of brand names and page numbers from both editions. Rebuild the file with `python3 scripts/print_index.py EXPORT_FOLDER YYYY-MM-DD` from the app directory. The script describes the public inputs and checks that every hosted issue file has a complete sequence of pages. Review any changes to the included editions and spelling variants before committing a new snapshot.

An exact normalized name can return page numbers before a connection is available. The list excludes the underlying prose, image annotations and placement classifications. A cached or live shelf narrows eligible files. An incomplete refresh retains saved matches and adds any new hits. A successful search replaces the snapshot, including when there are no matches. Search terms absent from the saved list still use the live archive. Images require a cached copy or a working connection. Research tools use the complete live index only.

Run `Checks/PrintChecks.swift` from the app directory to verify the dated snapshot and the refresh rules. `testPrintIndexDuringRefresh` exercises both edition filters and opens an exact page without requiring the image service.
