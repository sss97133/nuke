# Nuke Capture — iOS

iPhone port of the proven Mac menu-bar relay (`apps/nuke-capture-mac`).
Photos taken at registered work locations upload straight from the phone to
the owner's own Nuke account — killing the iCloud → Mac → relay hop.

Same engine, same row shape, same privacy gates as the Mac app:

| Concern | Mac relay | This app |
|---|---|---|
| Row shape | `VehicleImageRow` | identical |
| Bucket/path | `vehicle-photos`, `users/<uid>/capture-relay/` | identical (shared path = cross-device dedupe) |
| `source` | `capture_relay` | `capture_relay_ios` |
| Privacy gate 1 | GPS shop-gate on-device | identical (off-shop photos never leave the phone) |
| Privacy gate 2 | server vision pipeline | unchanged |
| Watermark | creationDate + 3-day overlap + (filename,size) seen-set ×1000 | identical |
| Trigger | `PHPhotoLibraryChangeObserver` (always-on app) | foreground sync + `PHPhotoLibraryChangeObserver` + `BGAppRefreshTask` heartbeat |
| Auth | email/password, Keychain session, RLS | identical |

## The room (read this first; `AGENTS.md` sends every agent here)

The app is LIVE on TestFlight, not greenfield. Develop from what exists: name the file and improve it
in place. It is the phone end of the data machine: the one surface that can **capture** (camera roll,
EXIF, location, on-device Vision and OCR, the GPS shop gate), and it **mirrors** the web for everything
else. The user profile starts at image intake, so it lives here (owner, 2026-10-05).

**Garage is a primary destination.** A signed-in account reaches its vehicle records directly from
the bottom bar, independent of Photos access or photo-filing progress. Search uses the existing
garage reader's titles and stored VINs; a primary row opens the actual vehicle profile. Garage
relationship and work controls remain available under the row's Garage details action. A record
with no filed photos must stay findable; adding a record does not establish ownership or prove its specifications.

Two rules outrank taste:

1. **The web is the source of truth; the phone mirrors it.** Same RPCs, same numbers, same masks, same
   rules. Never a parallel local data layer, never a client-side rebuild of a number the database can
   state. The app was once caught showing 766 images against the real 22,315 (2026-06-12); that is the
   failure this rule exists for.
2. **Only a Claim or a Measure reaches the screen, and every number carries its Coverage.** The kit
   (`nuke_frontend/src/kit/types.ts`) is the contract; `Sources/NukeCapture/ProfileDocument.swift` is its
   Swift twin; `RootedValueView` (`RootedValue.swift`) is the one primitive that renders a value, with its
   trust rung, its clock and its drill (or its honest refusal to drill). A bare value is a bug.

**Book allocations use the existing accounting readers.** `AllocationEvidence.swift` opens
`accounting_vehicle_financials` independently of the legacy investment fold. Its pages preserve
book, vehicle, currency, phase and qualification; loaded records are not a complete financial
picture. Each allocation opens its exact current book or bank record through
`accounting_record_evidence`, with an allocation recheck before and after the source read.
An account change, withdrawal, ambiguous identity or changed source reference clears the result.
Amounts remain decimal text; a bank source supplies its own currency and date. Witness references
do not become costs, payment proof, work completion or filing actions. This path adds no financial
totals, original-file access, SQL, grants or writes.

**The header is on the read.** `vehicle_profile_read(uuid)` (migration `20261013143000`, SECURITY
INVOKER, callable by anon and authenticated) returns the vehicle page's header as one ProfileDocument: a
`masthead` (identity columns, the one headline price as a Claim with its kind, platform and clock), a
`strip` (body, engine, transmission, drivetrain, location and odometer as Claims, closed by `coverage`:
n of N facts attributed, as of a clock) and a `timeline` (events dated by day and kind, with coverage).
`VehicleDetailView.loadProfileRead()` fetches it; `ProfileStripView.swift` renders it; the spec table drops
the rows the strip owns, so each datum is stated once. The viewer (`anon`, `contributor`, `owner`) is what
the database decided from `auth.uid()`. Claim source kind → trust rung: owner, document → `.proven`;
listing, image, agent → `.attributed`; model → `.projected`; legacy → `.facade` (dim, "unverified", no
drill: the web says the same in words in its popover, the phone says it by grammar). A live auction
banner owns the headline price; the masthead price stays off while `vehicle_pulse.is_live`. When the read
grows a section, add its case to `ProfileSection` and render it through the same primitives; never add a
new client-side query to the header. **Header tokens open their line items**, as the web's `HeaderTokenItems`:
the masthead's `token_items` (one array per token, as `vehicle_facet_items` returns them) and the strip's `gaps`
decode tolerantly in `ProfileDocument.swift`; `TokenItemsSheet.swift` renders them grouped by facet with status,
sources (photo witness through `NukeImage.thumb`), rule, candidates, availability, equation and what is needed,
in words ported from `kit/Items.tsx` (`ItemText`). Strip rows and gaps open their token; tokens no strip row
covers (year, make, model, trim) get rows of their own. Location alone is read on open
(`vehicle_facet_items(p_dimension: 'location')`), as on the web; its county map is not drawn on the phone yet.

Standing rules the code carries:

- **Images:** every public `vehicle_images` read goes through `VehicleGalleryImage.eligible(_:)`, the web
  gallery's population (`vehicle_image_gallery_eligible` plus the document, duplicate, superseded and
  null-url exclusions of `fetchVehicleImages.ts`), and a separate request after the first page carries the exact count of that
  same predicate; paging and "no photos" are decided from the pages, never from the count. This is display eligibility, not privacy: the row policy on `vehicle_images` is the gate,
  and until it checks `vision_gate_status` a reader that drops the predicate can read rejected frames.
  Thumbnails render through `NukeImage.thumb(url, width:)` (the render endpoint, or BaT's `?w=`), never
  the raw original outside the full-screen viewer.
- **The vehicle screen's lower sections wait for its header:** `VehicleLowerGate` starts them when
  `vehicle_profile_read` returns or fails, or after 3 s. The comment compass and the comment summary share one
  `comment_discoveries` row (`CommentSummary.load`); a car without one shows neither.
- **A car opened from the garage draws the document its card already read.** `VehicleProfileReads` holds
  `vehicle_profile_read` per viewer for 10 minutes; the vehicle screen shows the held copy and always asks for a fresh one.
- **Payments open Stripe, never compose an amount.** A job's `pay_invoice` action comes only from the server (`viewer.actions`, offered to the work order customer while a balance is due). `JobPayment.swift` passes back its `work_order_id` to `create-work-order-invoice-checkout` and opens the returned page only when it is https on stripe.com. Nothing is charged until the customer finishes on Stripe; the payment reaches the job through `stripe-webhook`. Collection only: the app shows no payout or release.
- **Listing submissions are recorded obligations.** Work reads the account's prepared/submitted `listing_exports`
  through its existing own-row policy, showing the latest five with the exact eligible total and read clock.
  Transport status `submitted` is distinct from a recorded `draft_pending_approval` stage; neither proves a live auction.
  Rows open the vehicle or recorded HTTPS listing; the full submissions page opens on nuke.ag. Reading signs nothing.
- **Job history is testimony until someone signs.** A stage's `retained_testimony` (counts of claims quoted from retained work messages) renders in `JobTestimony.swift` on the attributed rung as "N messages from the shop say…", never as accepted, done or paid, and never changes the stage. `JobOperationsSection` takes each operation's rung from `work_order_operations_read`'s `requested_by_basis` (signed → proven, quoted from the work order's text → attributed, no source → recorded); a "complete" line status is the record's mark, not a completion Sign. `JobEvidenceSection` shows `work_order_evidence_read` filings, counting photos the viewer may not see, and names an operation for visitors only in the operations reader's redacted words.
- **Providers are placed by their band, never pinned.** "Choose who does it" (`Jobs/ProviderMatchesView.swift`, from the job while nobody is accepted and from Job posted) renders `work_order_provider_matches_read` in its own order (rank by passed checks, ties shared) with every input in third-person words. Service area and availability are the provider's self-claimed Signs and say so. The readers return no coordinates for people, so the map draws each stated band as a circle around its city's center (MapKit geocoding of the public "City, ST") and the job's public city; no business pin until a reader returns a public business place. Filters cover only the reader's inputs and a stated mobile band. Standing comes from `provider_profile_read` with its basis; Accept offer appears only when `work_order_offers_read` names it. The screen contacts nobody.
- **A job's who-and-where card shows only what the server placed.** `JobProviderPlaceCard.swift` renders `work_order_provider_place_read`: the work order's organization (rating "Not rated" unless reviews are recorded, hours as written), the people on the job (accepted through Nuke apart from recorded assignment rows), and a tracker whose steps, evidence (Sign, record, status) and clocks come from the server's job path; messages are counted under a step and never fill it. A pin, Directions and Call appear only for a storefront business the server located; a personal collection, an untyped organization or a provider's self-stated band is a city-level circle labelled approximate, never a pin.
- **A part is a product page, not a purchase.** The checklist lists a job's parts as product rows; each opens `PartProductView` (`PartProduct.swift`) over `work_order_part_read`: the line's recorded status (not a sign-off), its recorded prices as recorded (a total is never multiplied out), the part's product page (`work_order_part_products`: the seller page, the seller's photo and the match basis), the seller link and recorded retailer offers opened in Safari only when http(s) (no in-app ordering or payment), and a catalog listing matched by exact part number. A product page or catalog listing is labelled with its source and clock as a statement about the product, never as the installed part; row thumbnails are the seller's photo from `work_order_operations_read`'s `product` card. Parts have no key to an operation, so the page names only labor lines sharing the part's job code and attributes no photo to a part.
- **A job opens Live, with Details one tap away.** `JobLiveView.swift` is the order-in-motion screen: map hero, status headline (the latest kind of event in `work_order_activity_read`, not a stage verdict), the server's tracker steps, who is doing it, and the activity feed (`JobActivity.swift`), where each row says how it is known (Signed, Recorded, Card processor, Message · not verified) and never shows a user id, an amount or message text. While open it polls at the server's `poll_after_seconds` with `p_since`, slides new events in and refreshes the detail readers. Actions stay on Details (`JobPathContent`); the fixture backend opens Details so the UI tests drive it.
- **Notifications mirror the web's NotificationCenter.** Inbox reads the account's latest 50 `user_notifications` rows under their own-row policy (exact count beside them), the unread count from `get_unread_notification_count`, and marks read only from a tap through `mark_notification_read` / `mark_all_notifications_read` (`Notifications/`). A row opens a job or conversation when its metadata names one (`work_order_id`, `contact_request_id`), else the web's order: `action_url`, `vehicle_id`, `organization_id`; a nuke.ag path with no screen opens on the web, and other sites are not opened. Anything that needs a Sign stays in `my_signature_queue`. The Inbox badge counts unread updates. Review keeps the queue's coverage beside its rows. Inferred work days never add to the badge. There is no push (no APNs entitlement or registration).
- **A guest's library stays on the phone.** Owner, 2026-12-17 (case ledger §23). `PhotoSharing.allowsLibrary()` asks the
  server's `my_photo_sharing` and fails closed; the capture sync, its backfill, album names, on-device tags and filing all
  check it first. A new account is "by hand": no ignition, no library permission, one page (`StartCar/`) that starts a car
  from one line and sends only what was picked, with the place removed. A new path that sends library data checks it too.
- **Land as taken.** Owner direction, 2026-10-29: "they should be landing as soon as the photos are taken." The
  original bytes no longer go up inside the sync pass (which died with the app's suspension: 80 of 311 frames
  landed over two opens on 2026-10-29). `SyncEngine.processAsset` stages a gated original for `BackgroundUploader`
  (`UploadQueue.swift`): a background `URLSession` carries the storage write after the app is suspended or
  killed, iOS relaunches the app when it finishes (`CaptureAppDelegate`), and the `vehicle_images` row staged
  beside the bytes is inserted then. The row is never inserted before the bytes: the analysis trigger fires on
  INSERT only, so a placeholder row would never be analyzed. The pass itself holds a UIKit background task, so
  leaving the app finishes the original in hand. Three wake-ups: the refresh task, the charging backfill task,
  and `ag.nuke.capture.recent` (network, no charger) booked whenever a pass leaves recent work behind. The
  refresh and recent tasks settle every stored row the server confirms before they end
  (`BackgroundUploader.resumeAndSettle`); a row it does not confirm stays queued. In `ios_sync_pass`,
  `already_settled` is photos skipped by id (nothing read), `deduped` is a server answer, and `passes` counts
  what started each pass since the last report; `stored_owed` is rows this phone has not confirmed and
  `stored_retries` is how the retries for them ended. Only a
  photo's own failures count toward its three attempts (`SyncEngine.countsAgainstThePhoto`); a network, server or
  storage-quota failure retries free, and `Config.failedAttemptsEpoch` clears attempts an older rule counted.
  The Shortcuts door: opening `ag.nuke.capture://sync` runs a pass. Owner recipe, set up once on the phone:
  Shortcuts → Automation → New → App → Camera → "Is Closed" → Run Immediately → New Blank Automation → Open URL
  `ag.nuke.capture://sync`. The Today screen shows landed / landing / queued and a Retry for photos that gave up.
- **Landed photos owe an identity pass.** `UploadQueueState.complete` saves follow-up work with the account,
  PhotoKit asset, original SHA-256, identity method revision and upload privacy receipt before deleting staged
  bytes. Restart resumes that checkpoint; a bounded three-day lookup also recovers recent unfiled captures
  uploaded by earlier builds. `AttributionEngine.runAcknowledged` looks up those exact sources ahead of its
  normal page and uses the existing original-byte reader and audited filing/profile writers. Foreground work
  coalesces arrivals, reads at most two originals per pass while active and cool, and spaces attempts by at
  least 15 seconds; the existing charging task gets 200. Missing originals, changed hashes and transient
  writer failures retain their work. Completing a source read is not a filing receipt: ambiguous sources
  remain unfiled, documents supply context only, and prior album/cloud reads never qualify as identity reads.
- **A small JPEG goes up beside each original.** Once a photo's row is in, the phone makes a 1080 px JPEG (quality
  0.7, no place, time or camera tags) from the staged original and stores it in the same folder as
  `nuke-copy-1080-q70.jpg` (`PhotoCopy.swift`). Originals are HEIC, which a model cannot read; the connector's
  `view_my_photos` sends this file instead. A copy that fails never holds up or fails its photo.
- **Uploads are keyed by their bytes.** The storage path is `users/<uid>/capture-relay/<sha256>/<filename>`
  (`Config.storagePath`). The filename alone wraps at IMG_9999: by 2026-10-15, 586 old paths each held rows of
  different photos (1,266 rows, at least 598 showing another photo's bytes). Never key an object by a name the
  camera reuses. A pass reads no original for an asset it already settled (`SyncEngine.processAsset`, by
  `localIdentifier`), gives each asset three attempts before it stops holding the watermark or the queue, and
  stops on a refused session (`SupabaseService.isAuthFailure`) instead of failing every remaining photo.
- **A capture session is the identity context; an album is not.** Owner direction, 2026-10-28 (case ledger §17): the make
  and year a classic serial needs come from the session itself, in order of strength: a title or registration document read in
  the same session, a cowl or trim tag (`BODY BY FISHER` + `ST73 2FS87` decodes model year, make and series), a make badge
  read on a vehicle-classified frame. These remain retained context. Automatic classic-serial namespace uses the source itself,
  an exact serial-bearing document, or an existing owner album declaration; nearby text alone is unresolved. Every image
  automatically filed by its identifier must independently read that identifier. Without a plate, at least two
  source-bound frames reading the same labelled body number can request a private candidate. Its tag fields must also decode
  from retained native OCR at confidence0.9 or greater. A nearby car without that reading stays separate; time/GPS only bound
  the source set. The existing writer retains `needs_identifier` and asks for the missing plate. The day receipt treats a gap
  of more than an hour between bursts as a question with one tap, whose answer is an owner-testimony work session.
- **Photos file to the owner's vehicles; strong evidence makes a profile.** Owner direction, 2026-10-15: "the app
  after vision run is supposed to assign the vehicle to a profile under the image owners associated vehicle profiles,
  its supposed to create new profiles if theres enough data to support it." `AttributionEngine.run` files an uploaded
  photo through the server (`device_file_images` → `attribute_testimony`, audited) on a fresh exact VIN or chassis
  serial matching one of the owner's vehicles, or on the owner's album mapped to a vehicle (`album_sync_map`) after a
  fresh original-byte read classifies the image as a vehicle. Fuzzy, ambiguous, repaired and sub0.9 identifier reads stay out
  of automatic filing. A valid 17-character VIN (`VisionEngine.isValidVIN`) that matches nothing, or an unmapped album
  named "year make model" (`AlbumLabel`) with `Config.albumProfileMinPhotos` uploaded photos, goes to
  `device_create_vehicle_profile`, which resolves an existing vehicle first and creates a private profile, with the
  owner as photographer and not as owner, only when the server's thresholds hold. Vehicle identity now has its own `identityMethodVersion`: it reads original local photo bytes with on-device
  Vision OCR/classification and does not accept previous cloud, album, or deep-analysis output as identity evidence.
  A fresh VIN-anchored capture read is retained in the existing protected, reading-only `image_observations` lane.
  It records the source hash, method revision, run, bounded peer inputs, local vehicle/document classifications and
  check-digit-valid modern VINs and explicitly labelled 8–16 character classic chassis serials. A bare classic plate may
  match an already-known identifier exactly under the same qualified native OCR rule; it cannot create a new identity.
  The current identity method bounds input to 4096 pixels and rectifies at most two bare identifier regions before
  native OCR. It retains changed intermediate readings separately. Conflicting strong identifier reads veto filing;
  an intermediate reading alone cannot qualify a claim. Album review retains its existing method and image bound.
  It creates no subject or membership. This keeps pre-identity reads out of
  `image_analysis_records` (whose required `vehicle_id` would invent a relation) and avoids a parallel source-read
  table. Before profile admission, the server folds only reads from the same fresh run and exact source hashes, with
  each source's own matching unmodified identifier at native OCR confidence0.9 or greater. Five-minute/25m neighborhoods
  bound the request and never make an unlabelled nearby car a member. A single modern VIN uses the existing one-source
  VIN writer and a protected singleton reading with no subjects or memberships.
  A classic serial additionally needs an unambiguous namespace from its own source, an exact serial-bearing context,
  or the owner's existing album declaration. Unlabelled OCR strings and serials without that context remain unresolved. Invoice/document language in local OCR blocks both VIN
  and serial anchors. The existing bounded native observations include OCR on non-document sources; document OCR stays local.
  Documents, sensitive or rejected photos, stale hashes, missing clocks/locations, and nearby conflicting VINs block
  the fold. The existing audited profile writer then resolves a globally held VIN or creates a private profile with
  the photographer relation. For a newly created 17-character VIN profile, the server invokes the existing
  `decode-vin-and-update` owner so free NHTSA results seed canonical fields and their observation provenance; it
  reports decode unavailable/no-new-fields separately from the successfully filed photos. The live VIN trigger is
  installed but its required database URL and service-key settings are absent, so it currently skips its queue call.
  Camera make/model/lens metadata is not treated as a unique device id. This path includes a pending migration and is
  not deployed or runtime-verified. Broad day/place inheritance remains a suggestion.
  The table fold follows ownership: `vehicle_images` retains original source, owner, hash and capture facts;
  `image_observations` retains private source reads and unresolved subject testimony; `emergent_vehicle_clusters`
  carries supported unresolved depicted subjects; the profile writer uses `vehicles`, `vehicle_contributors` and
  `reattribution_audit` only after admission. `image_analysis_records` and `vehicle_field_evidence` are downstream
  vehicle-linked analysis, so neither is allowed to invent identity before that fold resolves.
  Historical analysis is not silently promoted into fresh identity evidence: the live atlas shows no
  `image_analysis_records` writes since 2026-08-02, `vehicle_observations` has a large photo-pipeline cohort whose
  rows mostly record classifier failures, and `vehicle_field_evidence` contains 238k NHTSA values literally equal
  to `undefined` plus fabricated Hagerty placeholders already flagged for exclusion. `image_identities` is a content
  root, not a vehicle identity; it can connect exact/aliased photo appearances but cannot by itself establish which
  car is pictured. The fresh v2 read is hash-pinned to the retained original and does not reuse those prior verdicts.
  Nothing in the app writes `vehicle_id` directly.
  Confirming one at a time is unrealistic at the owner's volume (owner, 2026-10-17): `SessionConfirmView` files
  photo-backed serial matches to its server suggestion (`get_orphan_sessions.suggested_vehicle_id`) with one tap, or
  across all suggested sessions at once. A session is a day/place review group and can contain several vehicles;
  quick/bulk filing never treats its day-level fallback as evidence for every photo. Remaining photos stay in review,
  and manual filing requires selecting the source photos before choosing a vehicle (60 owner-scoped references per page).
  `WorkDaySignView` signs every loaded day, or every day for one vehicle, in one `confirm_work_sessions_bulk` call.
  Every pixel-uploading sync pass also runs metadata-only album filing, after the album catalog finishes loading.
  Album-name fallback collapses whitespace and preserves competing mappings. A failed evidence read stops filing;
  a profile request counts only photos acknowledged as filed or already filed in the server's receipt.
  **Identity investigation belongs to the machine** (owner, 2026-10-18): manual filing is a correction tool.
  Inspect retained photos and historical references before asking which car they show. Distinguish a depicted
  subject from its year/VIN, existing record and ownership; an unknown specification does not justify losing a
  supported new subject. The [autonomous subject-resolution contract](../../docs/ledger/theory/data-machine-cases.md)
  records the required flow and missing admission. Current VIN/album routing does not implement visual subject
  discovery, and a time group, dirty cover or model confidence cannot substitute for that missing mechanism.
  **Uploaded photos remains a source history, separate from supported photo profiles.** The own-profile
  door reads the existing `check-image-vehicle-match` owner with `mode=read_subjects` and a `source_inbox`
  scope. It includes historical and already-filed source records; opening, paging and refreshing never
  enrolls analysis or starts inference. A single photograph or all-unknown reading remains inspectable
  without claiming one physical vehicle. Each page checks current source locators, hashes, clocks and protected
  reading heads; held or unpinned sources expose metadata without pixels. Metadata-only uploads state
  that pixels were not retained and their reason is unknown, rather than inferring personal content or
  successful analysis. Counters describe source records in the bounded page, not distinct photographs,
  account totals or accessible Photos coverage. Cached fallback is dated and requires a live visibility
  check before showing remote pixels. This does not lift privacy, source-restoration or paid-intake holds.
  The held audited-source continuation keeps immutable reading and anchor IDs separate from a current
  attribution record. A complete exact source family can represent one photograph across several records;
  the inbox still counts records in its page. A replacement needs its own current approval or a protected
  purpose receipt bound to that leaf and family. It inherits no ancestor approval. Pending replacements
  keep pixels and current interpretations hidden while retaining inspectable earlier-reading provenance;
  alias-wide rejection, privacy withdrawal or incomplete lookup keeps that provenance opaque too.
  Attribution history proves source continuity, not the current canonical vehicle attachment. Detail and
  refresh remain read-only. This proposed policy and its correction writer require separate activation.
  The own-user profile also opens **Observed cars**, private photo-backed subject profiles from the existing
  `check-image-vehicle-match` reader's `read_subjects` mode. They retain visual interpretations and unresolved physical
  identity separately from Garage vehicles, owner statements and fleet value. The profile and gallery carry source-photo
  coverage, exclusions, clocks and bounded-read limits. Visual labels use `RootedValueView` at the projected rung, dated
  by their actual reading clock and rooted in the source gallery; opening them starts no inference or filing. `LocalStore` mirrors
  exact owner-scoped backend response pages for offline use, marked saved and potentially stale. Refreshing a page clears
  its old continuations; a source withdrawal is reflected by the next qualified backend read. This consumer does not
  activate the held processing pipeline or establish autonomous identity accuracy.
  Acknowledged pixel uploads also enter an account-scoped visual-reading work queue. Each active, cool-phone sync
  submits at most one bounded comparison request: two fresh photos to start, or one fresh photo with up to two
  source-qualified retained references. Unused photos remain queued. A lone photo with no reference waits for another
  view. The server preserves complete unknown readings separately from supported memberships, reuses exact retained
  contexts before inference, and refuses to restore later-withdrawn memberships from old readings. Native ambiguous
  retries request retained results only. These operational leases bound one device's work; they are not a cross-device
  exactly-once inference guarantee. Retained-reference retrieval is bounded and reports unassessed scope; private
  subject profiles remain unresolved hypotheses, outside canonical vehicle and ownership totals. This code requires
  the protected writer deployed with the approved baseline. The additional private qualification, NULL attribution
  correction and historical reinspection proposal below remains held for separate activation; the global photo
  pipeline remains paused.
  Provider failures retain only allowlisted code, provider, HTTP status and credential-kind diagnostics. A 401 means
  the credential was not accepted by the existing API-key route; it does not prove revocation or expiry. In-memory
  sign-in/API-key shape classification never exports credential values or changes routes or provider order. A complete,
  untruncated outcome for every existing provider can certify no reading began (401, no key or lookup failure only),
  allowing the existing fresh-retry path within its same three-attempt cap and backoff. Ambiguous output/transport,
  mixed failures and already reuse-only batches stay reuse-only; finished source hashes are never reset.
  Own-account analysis status can open the existing Connected accounts screen; no key test, mutation or fallback is triggered.
  An optional `allowed_source_hashes` request map pins at most 64 exact source IDs and hashes, including all requested
  photos and any server-selected or replayed context. Outside or changed sources refuse before input capture/inference;
  it only narrows input scope and never replaces current own-account, privacy or source qualification.
- **A relation is a weight, not a status.** Owner direction, 2026-10-15: "active cant be a hard code like it is. its
  a weight. a relation goes dormant immediately after one day if not maintained by contribution. even within 24hr can
  stall." The app never shows a membership's `status` as ACTIVE. It shows the state the server cuts from
  `relation_weight` (2^(-age/6 h) of the last contribution): live, stalling, or dormant a day after the last one.
  Contributions are passive (photos at the organization's locations, its images, timeline events, contractor work),
  because nobody at work spends a minute in the app. Reads: `user_org_relations` (the profile's list) and
  `get_org_page` (`OrganizationView`). An organization opens inside the app, never on nuke.ag. The list shows on the
  person's own profile only (the owner took organizations off the profile face on 2026-06-13), and only live and
  stalling relations, warmest first: "only show active orgs. its annoying that evening side projects surface to top
  billing." Membership still
  decides permissions and the contributor gate (`fetchActiveOrgMemberships`).
- **Agents: what each one used and made.** Owner direction, 2026-12-15: "user profile should be able to connect
  subscriptions and see their usage and outputs, all the agents." The own profile's section (`Profile/AgentsSection.swift`,
  `AgentPage.swift`, models and words in `MyAgents.swift`) renders `my_agent_usage` and `my_agent_outputs` in the server's
  order and adds up nothing itself. Two counts stay apart in words: `usage.reads` is photo reads in the window (one photo
  can be read twice), `outputs.photos_read` is distinct photos, all time. `usage` null means no usage row in the window and
  is said, never printed as 0. Days use the garage card's square (`DaySquares.swift`) on one scale for all agents. Photos
  come as ids and load only through `VehicleImageLoader.own(ids:)`: `vehicle_images` by id where `user_id` is the viewer and
  the row is neither sensitive nor superseded. Never the gallery's gate, which is the visitors' test and holds back every
  photo not on a car yet; an id that doesn't come back draws no tile. A photo opened here shows this agent's own reads only. A count the server hasn't made yet is left out, never read as nothing made.
  Its first row is the photo-reading switch ("Read my photos"): `my_photo_reading` says on or off, whose plan it uses and
  today's reads and tokens; `set_photo_reading` stops or resumes every automatic read of the person's photos and keeps the
  queue. A photo the person asks about themselves (`analyze-image`) is not automatic and is not covered.
  Until the server has the reader the section does not show; a first read refused with 42501 is the profile's one sign-in
  message, and a later refusal leaves what is on screen. Fixtures: `NUKE_FIXTURE_AGENTS=1|new|down|denied|lapsed|stuck`
  (`Debug/Fixtures/AgentFixtures.swift`, which also holds the contract's samples).
- **Newest first.** Each sync pass leads with the last three days, newest first, ahead of the watermark window, and an
  original that lives only in iCloud goes to the backfill queue (the background job downloads it on Wi-Fi) instead of
  holding the watermark. On 2026-10-15 the owner's window sat in June; every open re-read the same 200 iCloud-only June
  photos and the morning's measurement shots never uploaded. Pixels follow the device rule of record
  (`VisionEngine.triage`, the same rule `scripts/ios-vision-triage` applies to stored frames): clutter and personal stay
  on the phone as metadata only; everything else, a part close-up included, uploads. The contributor firewall
  (`VisionEngine.contributorVerdict`) holds by the same rule.
  A failed decode, classifier or required face read stays in the existing bounded retry path and does not mark the
  source synced; historical photos already settled as metadata only are not automatically replayed.
  The held private-subject qualification path retains an account/hash-bound receipt from that same completed
  native pass, including original and decoded-input digests, detector completion and pinned revisions. Its protected
  intake qualifies only the owner's private subject analysis; global vision approval and processing status stay
  unchanged. Unknown or withdrawn privacy evidence stays held, including across audited copies of the same photo.
  Its held historical bridge reads bounded metadata for retained paid readings, then reinspects at most two exact
  PhotoKit originals per cool, active sync pass with network downloads disabled. A three-source reading can retain
  two leaf-specific proofs and finish the third on a later pass; replay preserves its old inputs, anchor and reading
  clock without new inference or resetting upload settlement. Missing local originals, old readings or current
  permission remain held. This separate private qualification policy requires activation approval.
  Unread historical photos are not enrolled by this replay bridge. They require a separate bounded source-enrollment
  path and approval for new paid analysis; preserving a source or correcting its filing does not create a reading.
  A finite approved repair can instead retain and verify protected readings while its original sources still qualify,
  before any separately approved NULL correction. After the audited correction, each pending leaf needs its own
  current privacy proof; the bridge then reuses the original reading and anchor. Provider authentication, an explicit
  cumulative paid-attempt budget and source/correction approval are prerequisites. An expanded cohort never resets
  the existing pilot's attempts or activates general historical enrollment.
- **Heat is a budget.** Nothing reads originals in bulk while the app is open: iCloud originals download only in
  the background job on Wi-Fi; the album review (originals + accurate OCR) runs in the foreground only on a
  charger at a nominal temperature (`LibraryIngest.mayReviewInForeground`); a foreground backfill slice waits
  when the phone is already warm (`SyncEngine.deviceWarm`); polls pause when the app is not active. Low Power
  Mode holds uploads only on battery (`SyncEngine.lowPowerHolds`): on a charger only heat holds them. A new loop
  that reads photos or the network states its bound and its thermal gate. The 2026-10-15 audit of every
  launch-time cost is in the PR that added this rule.
- **A failed read says why.** `ReadFailure.text(error)` (SupabaseService.swift): no connection, a server timeout,
  an HTTP status, a refused sign-in. "Check your connection" was the copy for every failure, including the
  board's server-side 500s.
- **Money is never anonymous.** The readers mask it at the source (#1037, #1046, #1048, and the day
  receipt since June); the phone also renders the ledger and value curve only when the read's viewer is
  not `anon`, failing closed without a document. OCR text regions from a day receipt are rendered as
  recorded; nothing masks plate-shaped text yet, so do not claim it.
- **Receipt depth follows the current source.** Investment Parts audit rows open the exact receipt through
  its currently visible `receipt_vehicle_links.page_date` and `get_vehicle_day_documents`. The phone requires
  exact receipt/day membership and the reader's `tied` verdict, then rechecks the link and current account.
  Unknown dates, withheld links, retired/duplicate records and failed reads stay explicit; no guessed date
  or older extraction fallback. Detail adds returned lines and source/date qualifications without another
  total panel, payment/allocation/work inference, original-page download, or local financial sum. A read
  timestamp is a snapshot, not a promise that the record cannot change. Older investment-fold clock,
  labor and overlap qualifications remain separate unresolved work.
- **Legacy financial inputs stay evidence.** The legacy proof's `confirmed_labor` is a sum of session
  `total_job_cost`, which can include parts and tools; confirmation records testimony, not payment.
  Its widget keeps receipt, payment/contribution and session record doors, without presenting mixed
  totals, projected photo labor, party totals or ROI as reconciled investment/cash. Session and receipt
  readings omit an invented currency; audit values are explicitly rounded and session dates carry
  no invented timezone. Payment reports retain their declared USD unit and attributed
  status. A missing confirmation is unknown, not an action grant. Existing confirmation/contribution
  writers keep their effects. Session confirmation is displayed only after an explicit successful
  acknowledgement for that session; an HTTP200 refusal, absent/malformed receipt or transport error
  remains unconfirmed with retry. This establishes no vehicle holding or work/payment role.
  The legacy receipt curve is withheld pending a qualified money/clock
  contract; its first receipt is not an acquisition. The canonical valuation/price section is unchanged. This does
  not repair the server folds or replace the canonical book/vehicle accounting service.
- **An estimate is defended or absent.** The web's `marketDefends` rule: an estimate shows only against a
  typed price (sold, bid, ask) or a live listing; an unlisted car, such as an owner's build, shows none, on
  screen and on the share card.
- **Explore opens on the auction market.** The line follows the houses in the latest
  `live_board_share` snapshot. Its high bids use the reader's converted USD column. A close can remove a
  high bid. A missing house breaks the line. Compare the last seven days with the seven before them. Tap or
  drag to inspect a measured instant. VoiceOver can step through the recorded times and read both
  values. All historical pairs are exactly seven days apart. For the latest
  point only, a missing exact match may use the reader's weekly reference, with a common clock across
  the roster. Compare shows the two times and each house's absolute change on a shared scale. Choose a
  house to scope the chart, current activity and open-lot treemap. The treemap opens the current board,
  whose lots can differ from an earlier snapshot. Estimate counts follow the filtered lot list. Browse,
  Map, Trends, Auctions and For sale stay available.
- **Auction clocks stay separate.** Only individual bids from `live_bid_tape` matching an open auction's
  vehicle, listing, currency and house appear in the last 30 minutes. Use the event time even for a bid
  received late. Highlight newly recorded reports between nearby checks, leaving them in the minute
  when they happened. Keep the selected time bin and its rows on the same rolling clock. A later source
  bid or standing high on the exact listing can refresh its high and extend its close, including in the make
  drill. Standing highs never count as individual bids. The market snapshot keeps its own reading time.
  A source may be paused or on a schedule. Report these states from the tape.
  A lot's update time is a record edit. The next 24 hours show scheduled closes. In the last hour the clock
  counts down in seconds. A deadline alone establishes no result. The reserve calendar keeps the Pacific dates,
  missing days and comparison states of `market_day_read`. While visible and active, check the tape at most
  once per 15 seconds and the four other reads once per minute after the opening read. Low Power Mode doubles
  the intervals. Serious or critical heat pauses automatic polling. A pull requests one refresh.
- **Explore keeps the ledger cohort explicit.** `LedgerMapView` browses make → family → model → year → sale,
  including a family with one model. Map/List preserves scope; Chart is deliberate, and Back returns one step.
  The confirmed-sales header opens that cohort's contributors as a list. All-sales colors are neutral; Refine
  and activity comparisons start closed. Optional comparison means sales activity share within its declared
  source cohort, not appreciation; custom windows stay on the activity board with a neutral map. The all-time
  ledger, five-year family chart ($500+; at most 600 plotted rows) and sale leaf (at most 200 rows) retain distinct
  labels. Native make labels use the shared bundled `MakeIdentityView`, with readable missing-artwork text.
- **Context survives the scroll.** The global live board, calendar and source directory start with an explicit
  All Makes boundary after the selected ledger cohort. Source rows use recorded artwork and source type;
  operational arrivals and census comparisons belong under Data coverage. A source introduction leads to its
  linked vehicle records inside Nuke. Preserve source record-date precision and keep intake clocks separate;
  an ingestion timestamp is not a new listing. Unknown vehicle bindings stay unresolved, with the attributed
  source headline and original URL behind a deliberate Source disclosure. Counts and sample limits remain qualified.
- **The board is the web's board.** `market_pulse_live` is read once per 30 s and rendered as nuke.ag renders it:
  bids in dollars (BaT runs every auction in USD; web #1061), the heat tag per lot computed exactly as
  `MarketPulse.tsx heatOf` (curve share by tier at hours left, typical = band p50 × share, hot ≥ 1.25×, cold ≤ 0.8×,
  no verdict past 120 h), the reading rows behind the tag, the week-ago line from `baseline.week_ago`. The track
  record of lots tagged this way is typed into the web page, not carried by a read, so the phone states that and
  waits (market lane plans a table + view, 2026-10-13). Prove a board change lot-for-lot against the live site as a
  stranger (Playwright pattern in memory `reference_logged_out_live_check_playwright.md`).
- **Current-bid ranges use the loaded live board.** Live offers the web's six USD bid ranges, including
  Unrecorded. Zero is recorded under $10,000; absent, negative and nonfinite bids are unrecorded. Map and
  supporting rows share the auction window and bid range; the selection count states its make/decade/window
  denominator and evaluation clock. A make or window change clears the bid range, and Any current bid restores
  all eligible rows. Filtering starts no read or inference; these are current bids, not sold prices or valuations.
- **Calendar rosters continue through the same read.** Live → Calendar uses `auction_calendar_read`, a 200-day
  horizon and explicit 100-lot pages, as the web does. More lots reads only on request. A changed read-model build,
  server day, total or repeated contributor refuses page stitching and offers refresh; a missing build clock or
  prematurely empty page leaves coverage incomplete. Retained lots are distinct from the house's listed roster.
  A lot opens its vehicle and the house's HTTPS source; earlier records retain their occurrence day, currency,
  source outcome and unconfirmed basis. Public source amounts are distinct from private ledger/value-curve money.
  Calendar and roster failures retain prior results and offer retry; no read triggers intake or inference.
- **Coverage on every counter.** A count without its population and clock is not shown; say "unknown"
  instead of guessing (fleet-relative reporting, `docs/ledger/theory/data-machine.md`).
- **Photo days are minute 1.** After the last site decision, ignition shows the person's photographed days before
  anything uploads (`PhotoDays.swift` folds, `PhotoDaysView.swift` draws; Continue is the only way on to the app and
  the backfill). The fold reads every image's creationDate and location on-device, off the main thread: a day is a
  local calendar day with a counted photo, a stretch is photos with no gap over 90 minutes (first and last photo,
  never hours worked), and only photos inside a confirmed site (`SiteStore.sites`, never the `Config.shopLocations`
  fallback) count; with no site, no located photo or none at a site, every dated photo counts as a photo day.
  Dates before 2000 or ahead of now are set aside as undated. A located photo's day and printed clock are where it
  was taken: inside the contiguous US the longitude's hour picks Eastern, Central, Mountain or Pacific with daylight
  time, elsewhere a fixed offset (PhotoKit hides the capture zone; the phone's zone today would move a library shot
  elsewhere onto other days). An unlocated photo uses the phone's calendar. Years are rows of `DaySquares` (54
  Monday-first week columns, one heat scale); a tap opens that day's own library photos. First run: the footer says
  no photo has gone up yet, and a pinned Continue says what it starts (`PhotoDaysWords.continueNote`). Profile →
  Photo days asks for Photos access only when opened, reads `SiteStore.storedSites()` (never `SiteStore.shared`,
  which fetches and geocodes) and sends nothing; time-only wording never mentions sites, and with no located photo
  both doors say how to turn on Camera location.
  `NUKE_DEBUG_SCREEN=photo-days` (with `NUKE_DEBUG_SITE=lat,lon,radius`, `NUKE_DEBUG_PHOTO_YEAR`,
  `NUKE_DEBUG_PHOTO_DAY=yyyy-MM-dd`) opens it over the simulator's own library; `ignition-days` shows the first run's
  step (no session, no site write, Continue inert).
- **Photos opens on the years** (`Career/`). Every year is one row of the same day squares, all on one scale: a full
  square is a day with work on record (`work_days()`), a dot is a day with photos only, and the colour is the place.
  A day's place comes from `library_career_map()`'s `years[].days`, one letter per day. A letter is a rank in that
  year's own `top_places`, so the colour follows the `place_id` it points at, never the letter. Without the letters (an
  older reply) dots are grey: a `span` joins gaps up to 30 days, so it never colours a single day. Three places have
  their own colour, chosen by days and ordered by when they began; violet is a known place elsewhere, grey is a day
  whose place isn't known. The five colours pass every pair in light, dark and colour-blind sight; check a change
  against all pairs. Tapping a colour makes the whole screen about it (`CareerYear.only`): days, cars and both totals.
  Which days were worked is the server's to say. `work_days()` has one row per car and day, cut where the photos were
  taken, with merged cars as one; the app counts its rows and moves none, so the phone and the web show the same number.
  Each row names the records behind it (`session_ids`). A record in `work_sessions` is one car on one UTC day, which in
  America runs from one afternoon to the next, so two days can rest on the same one. It is read for its words and its
  times; its photos are cut between two such days at midnight there. A day is answered with every record of it that
  still stands, in one call, each id once. "Not right" names another day only when nothing else stands on it
  (`CareerFold.also`): `also_days` also lists days that stay. Names of places outside a year's list come from
  `v_library_places_named`.
  A day's sheet shows the person's own photos on that car in those hours (`VehicleImageLoader.own`: the visitors' gate
  hides many of them), each once though some were kept twice. Its row says that number, never `image_count`, which was
  counted before photos moved. When the car has none left, the sheet shows the photos of those hours wherever they are
  filed and says where, and the row has no number.
  A year opens in place: bigger squares, its places, its cars, each with its own days along the year. The server follows
  the merges it accepts and holds back one it knows is wrong, so a car `work_days()` names is itself here, whatever
  `merged_into_vehicle_id` says (`CareerRecord.owner`). Work on removed records is one line in a year, work on
  unreadable ones another, and on a day each such car has its own row and its own answer. Read `work_sessions` with
  `user_id` = the signed-in person: row security also returns other people's sessions on a shared car
  (`CareerRecord.take` drops them again). "Right" goes through `WorkDaySignEngine`, which rechecks the days before
  `confirm_work_sessions_bulk`, and clears a skip set on the Work days screen. "Not right" is kept on the phone with its
  reason and time (`WorkDaySkips.Note`) and sent with `refuse_work_sessions`: one call per answer, in order, tried again
  each time the tab opens until the server gives a status that ends it (`CareerReader.ends`). Only then do the words
  "stays on this phone" go. The server takes a refused record off both reads, so it is read from `work_day_refusals`,
  which has its UTC date and no times: it counts nowhere and has a row of its own, with Undo, even where another record
  of that car stands on the same date. Undo takes back the last answer about those days and none before it: all records
  of one call have one time (`owner_confirmed_at`, `said_at`), which still tells the answers apart after a restart
  (`CareerFold.last`). It sends `p_reason` as null, never without the key. Every call here ends after 15 seconds
  (`CareerReader.soon`), and a read that an answer overtook starts over once the last answer is in. "Another car" does
  not move the photos. `work_sessions.title` is a model's reading: it is shown with the day, labelled as read from the
  photos, and a day whose reading says "off-subject" is left out of a one-tap "right". A place is named with `record_library_place_name`, offered only when the map's places carry
  `named_by`; never write `user_sites` for it. The phone's own photo days, without screenshots, add dots when Photos
  access is on and are sent nowhere; photos without a location go by the time zone of the place with the most days. The
  camera roll is one tap away (`photos.library`). Fixture scenarios: `career`, `career-refusal-fails`, `career-old`,
  `career-stale`, `career-not-built`, `career-no-index`, `career-empty`, `career-fails` (`CareerFixtures.swift`, an
  invented library of 26 years, returned 1,000 rows at a time like the live API); `career-files` reads local, private
  files to look at a real one.
- **No fabricated data anywhere,** including DEBUG builds and screenshots (`docs/design/CONSTRAINTS.md` C0).
  DEBUG-only deep links (`NUKE_DEBUG_*`, `NukeCaptureApp.swift`) drive the screenshot loop and are compiled
  out of Release: `NUKE_DEBUG_VEHICLE_ID=<uuid>` roots on a profile as anon, `NUKE_DEBUG_SCREEN=app|
  profile|explore|today|work|library|garage` (the standalone `explore` link opens Browse and `app` opens Market with its
  tabs. The `garage` link opens the signed-in account's garage cards. With
  `-NukeFixtureBackend 1 -NukeFixturePersona client` and `NUKE_FIXTURE_SCENARIO=garage-cards` it reads the fixture garage), `NUKE_DEBUG_JOB_ID=<uuid>` roots on that work order's `JobView` (with `NUKE_DEBUG_SCROLL_TO=job-completion|job-invoice`) (readable signed out when the reader
  allows it; `NUKE_DEBUG_CODES=1` shows raw reader codes under the plain copy),
  `NUKE_DEBUG_VEHICLE_WORK=<uuid>` hosts a vehicle's Work card alone, `NUKE_DEBUG_STATEMENT_VEHICLE=<uuid>` its statement,
  `NUKE_DEBUG_PROVIDER=<user uuid>` hosts a profile's provider face alone (no photos),
  `NUKE_DEBUG_JOBS_LOOKING=1` hosts Work's "Jobs looking for someone" alone,
  `NUKE_DEBUG_SCREEN=workbench` opens the card workbench (`TradingCardPreviews.swift`: real lots, every frame, era set, tier, the glass set emblem and the zone map); `NUKE_DEBUG_SCREEN=emblems` shows the era-set emblems (`Sources/NukeCapture/Emblems/*.svg`) in Liquid Glass over a photo. Both are also Xcode canvas previews.
  `NUKE_DEBUG_SCREEN=cards` hosts one live lot's printed trading card (`NUKE_DEBUG_CARD_FRAME=<frame>`, `NUKE_DEBUG_CARD_INDEX=<n>`, `NUKE_DEBUG_CARD_ZONEMAP=1` lays the `card_frame_layers` zone map over it),
  `NUKE_DEBUG_WORK_PLAN=<vehicle uuid>` hosts "Plan the work" for a listed vehicle (scroll anchors plan-work, plan-checklist), `NUKE_DEBUG_SCROLL_TO=worth|proof|asset|specs|events|photos|more`,
  `NUKE_DEBUG_EXPLORE_MODE=market|feed|pulse|live|listings|map`, `NUKE_DEBUG_EXPLORE_QUERY=<text>` lands on the search
  results and `NUKE_DEBUG_EXPLORE_PAGES=<n>` walks n more pages through the door, `NUKE_DEBUG_LIVE_READING=1` opens
  the first hot or cold lot's reading on the board, `NUKE_DEBUG_LEDGER_MAKE=Chevrolet` opens that make on the
  Trends treemap (`GlassTreemap.swift`), and with `NUKE_DEBUG_LEDGER_FAMILY=<family_key>`,
  `NUKE_DEBUG_LEDGER_FAMILY_NAME=<name>`, `NUKE_DEBUG_LEDGER_MODEL=<model>`, `NUKE_DEBUG_LEDGER_YEAR=<yyyy>` one level
  deeper each, `NUKE_DEBUG_LEDGER_DETAILS=1` opens its details sheet, `NUKE_DEBUG_ACTOR_ORG=<uuid>` roots on an organization's actor document, `NUKE_DEBUG_DAY=<yyyy-mm-dd>`
  with `NUKE_DEBUG_DAY_USER=<uuid>` (required; there is no default account) opens a day receipt. A session injected once persists in the simulator Keychain;
  terminate and relaunch, or use an explicit screen hook. `simctl install` the fresh product before a
  capture: a launch hook on a stale install looks like a code bug (2026-10-13).

**Shipping to TestFlight.** The owner's phone is the test surface. Three paths; use the first that works
and say which, with the delivery stage (implemented → built → archived → uploaded → on the phone).
"Merged to main" ships nothing by itself.

1. **Xcode Cloud (works, no local credentials).** The workflow "Default" builds the branch
   `fable5/ignition-ios`, archives, and distributes to the TestFlight group "Nuke Internal". Ship a
   commit with `git push origin <sha>:refs/heads/fable5/ignition-ios` and watch
   `gh api repos/sss97133/nuke/commits/<sha>/check-runs` for the check-run `NukeCapture | Default |
   Archive - iOS` (about six minutes). **Move the ref only by a fast-forward.** A forced update is
   ignored by Xcode Cloud (measured 2026-10-13: six minutes, no run). After a squash merge the ref no
   longer descends from main, so carry main onto it with a merge commit whose tree is main's:
   `m=$(git commit-tree <main-sha>^{tree} -p <old-ref-sha> -p <main-sha> -m "ship(ios): carry main <main-sha> onto the Xcode Cloud ref")`
   then `git push origin "$m:refs/heads/fable5/ignition-ios"` (quote the refspec: zsh reads `$m:r` as a modifier).
   A fast-forward pushed while the previous run is still starting can also go unregistered (measured
   2026-10-13 17:19Z, eight minutes, no run): if no check-run appears within three minutes, push a
   fresh same-tree commit (`git commit-tree <ref>^{tree} -p <ref> -m "ship(ios): retrigger"`) onto the ref. Xcode Cloud stamps `CFBundleVersion` with its run counter,
   overriding `project.yml` and both `ci_scripts`; when App Store Connect rejects a build as not higher
   than an earlier one, bump `MARKETING_VERSION` in `project.yml` (a new train has no prior builds). The
   build appears on the phone as a new version with its own Update button.
2. **CLI ship from a Mac** (`scripts/ios/ship-testflight.sh`): `xcodebuild archive` + `-exportArchive`
   with automatic signing. Needs Xcode signed into the team's Apple ID (the errors "Unable to log in with
   account" and "No Account for Team" mean exactly that, not a broken pipeline) or the App Store Connect
   key for the Nuke team (key id `77637BYL66`; issuer id in `~/.appstoreconnect/asc-nuke.env`, never in
   the repo).
3. **GitHub Actions** (`.github/workflows/ios-testflight.yml`): manual trigger, needs six secrets, two
   were never set. Not a working path as of 2026-10-13.

One agent owns this folder at a time; check open PRs on these files with `scripts/ci/pr-surfaces.mjs list <path>` and push your branch early (`AGENTS.md`).
Migrations and edge functions belong to their own rooms; this app only reads them. Shapes are decided in
`nuke_frontend/src/kit`; change `types.ts` and this app's twin together, or not at all.

## Build

There is no committed `.xcodeproj` — it's generated from `project.yml`.
Release CI generates the project and stamps a fresh, monotonic **build number** (CFBundleVersion) so
App Store Connect never rejects an upload for a stale/duplicate build —
the bug that stalled 1.0.0 after build 27. You never hand-bump it.

```bash
brew install xcodegen
cd apps/nuke-capture-ios
xcodegen generate
mkdir -p NukeCapture-iOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp Package.resolved NukeCapture-iOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/
open NukeCapture-iOS.xcodeproj
```

In Xcode: target **NukeCapture-iOS** → Signing & Capabilities → set your
**Team** (automatic signing) → run on a device. These commands generate a local
preview; use the existing CI release path for an upload, without hand-bumping the
build number. `generate.sh` is not tracked on main.

**Tests.** `xcodebuild test -scheme NukeCapture-iOS` runs the unit tests (`UnitTests/`) and the UI tests
(`UITests/`, XCUITest). The UI tests launch the app with `-NukeFixtureBackend 1` and a persona
(`-NukeFixturePersona visitor|client|provider`): the Supabase client then talks only to an in-process fixture
backend on `https://fixture.nuke.invalid` (`Sources/NukeCapture/Debug/FixtureBackend.swift`) and records every
writer call for the assertions. The backend and the reader fixtures (`Sources/NukeCapture/Debug/Fixtures/`, shared
with the unit tests) are wrapped in `#if DEBUG`, so a Release build never contains them and no test reaches production.

## Shipping

The Library's **Albums** door preserves native album names, folder paths and exact
photo membership as the first organization pass. **Analyze album / Analyze library**
reads original on-device photos, including already-assigned images, and saves a
separate versioned Apple Vision/OCR pass. The background backfill visits albums
first, then ungrouped photos. Reads are reused only for matching source and method
versions; unavailable originals stay pending. These reads do not assign ownership,
performer identity or canonical vehicle membership. Existing cloud vehicle IDs are
context, not independent confirmation.

The pass retains raw OCR lines as well as modern VIN-shaped candidates, so shorter
classic-vehicle serials are preserved for later identity review. It is a source and
coverage foundation; it does not yet identify every vehicle from appearance.

Customer cloud subject analysis uses Nuke's server credential and existing prepaid
wallet, following the owner's 2026-10-18 direction. Customers do not connect a
provider key for this path. The resolver reserves a bounded amount before one
provider call and settles only after protected reading storage acknowledges it.
Cached reading replay performs no inference or new charge. Uncertain transport or
settlement outcomes retain a pending reservation rather than starting another paid
call. The platform key, monetary migration and phone runtime must be verified
before claiming this path is active; monthly plan fulfillment is not established
by this wallet integration.

The own-user profile opens this same album/source viewer. Its local projection
matches complete OCR serial tokens against the account's cached exact vehicles,
retains duplicate-serial conflicts and never assigns the rest of an album to a
candidate. Unknown capture dates stay unknown. Source photos, including unalbumed
photos, remain inspectable without a cloud verdict. Scope-specific paging stays
inside the selected album or identity review; an unavailable album cannot fall
back to all photos.

The profile garage also reads `get_my_garage_owner_corrections` for the signed-in
account, alongside the legacy garage RPC. All stated roles, unknown period bounds,
title/dispute qualifiers, evidence IDs and qualified account cover choices survive
the offline cache. Business handling, consignment, representation and pending or
disputed interests remain separate from personal ownership. A fork requires review.

The **Garage** tab and the profile list use `GarageReaders.ownGarage`. Like the web garage (#3612),
they show a single list in the order of recorded activity
(`get_user_garage.last_activity_at`, else the timeline's last day), newest first, under year headings, with
undated cars last under "No dated activity". The relationship (owned, previously owned, contributed, …) is the
first item on the card's lane, never a section, and a photographed or contributed vehicle is never shown as
owned; the footer states the total by relationship and its clock. A card (`GarageCard.swift`) is the web's grid
card with a 4:3 pager. The first swipe or a failed cover reads a reel of up to 12
non-sensitive `VehicleGalleryImage.eligible` rows in the web's order. A failed frame tries at most two
following frames and skips a gap only once another image decodes. This leaves the chosen cover intact.
The card shows the title and the masthead price
from `vehicle_profile_read` (a Claim that opens its source; never `current_value`), one lane of relationship,
"Active 19d ago" and the strip's facets (what the width cannot hold drops off the end), a year of day squares
(`GarageDayGrid.swift`: `get_vehicle_contribution_days_batch`, 500 ids per call, Monday rows, 53 weeks to today in
UTC days, heat 3–6 at the garage-wide quartiles, `HeatRamp` in `DesignSystem.swift` from the web's `--heat-*`
tokens; the day of the photo on screen is outlined; a failed read says "Timeline unavailable"), the record's span
and non-zero counts, and the VIN (tap to copy) or "No VIN recorded". The pure rules live in `GarageTimeline.swift`
and are unit-tested (`GarageCardTests`). Stored bids are labelled separately from live bids.
View days opens the dated history. In Activity, a picture opens the selected group. The viewer rechecks
the IDs, car, capture clocks and current permissions on open and after backgrounding. The name beneath
the picture opens the vehicle profile. The log book link opens existing notes.
A card's menu (long press) holds the car's agent (`vehicle-agent` through
`AgentChatView`, writes allowed), the log book (`vehicle_statements`; Save calls `record_vehicle_statement` with the
web log book's parameters) and Garage details. Merging a duplicate, adding photos and pinch resize stay on the web.
`my_unorganized_photo_count` (the web's inbox badge, capped at 1,000 and shown as
"1,000+") leads to `SessionConfirmView`, which reviews only this app's dated uploads; the screen says so.
Garage details opens a hub: visibility, removal or merge from `vehicle_row_read`, the Work card (jobs,
"Post a job" for an owned vehicle until `vehicle_access` says otherwise, else an inspection) and the
profile. `my_vehicles` is not read: on 2026-10-19 no `work_record` observation carried an observer and
the reader ran past the statement timeout.

Album grouping and on-device review coverage persist locally. Limited Photos access
cannot expose user albums, so the screen reports unknown album coverage while
selected photos remain analyzable. No new
permission prompt, cloud write, paid analysis or upload path is added by this layer.

The local ledger contracts can be tested offline against the lockfile's installed
GRDB checkout:

```bash
GRDB_SOURCE_DIR=/path/to/GRDB.swift bash scripts/test-native-photo-albums.sh
```

For native screen verification, a Debug build accepts `NUKE_DEBUG_SCREEN=library`
without an injected account; it still uses the actual device's PhotoKit access.
Simulator Apple Vision initialization can fail; such originals remain unread with
an explicit analysis-pending reason. A successful Simulator build or SQLite test
does not prove real-library recognition, TestFlight delivery or a zero-network
offline screen. Native album/read synchronization is still pending.

The complete TestFlight + App Store submission runbook lives at
[`../APP_STORE_LAUNCH.md`](../APP_STORE_LAUNCH.md) — including the
**pre-submission server TODO** (`request_account_deletion` RPC) that App
Store rule 5.1.1(v) depends on.

## Files

```
project.yml                        XcodeGen spec (bundle ag.nuke.capture, iOS 17+,
                                   Background Modes, BGTask ids, usage strings)
PrivacyInfo.xcprivacy              Apple privacy manifest (photos, precise location,
                                   email, user id — app functionality, no tracking)
Sources/NukeCapture/
  NukeCaptureApp.swift             @main; BGAppRefreshTask register/schedule; routing
  SignInView.swift                 sign in / sign out / account deletion (5.1.1(v))
  TodayView.swift                  native value screen: counters, thumbs, Sync Now (CaptureSections)
  Career/                          the Photos tab's first screen: every year by place, cars and work days
  Work/WorkConsoleView.swift       the Work tab: signature queue, jobs in motion, Capture
  Work/WorkSessionSignSheet.swift  confirm one work day (confirm_work_session), explicit button
  Account/ProviderLinkView.swift   technician-profile link: my_identity_read claims + self-claim filing
  Jobs/JobQuotes.swift             quote, people and statement DTOs (open prices; payments to parties)
  Jobs/AcceptQuoteSheet.swift      the customer's Sign on one quote version (accept_work_order_quote)
  Vehicle/                         Work card (vehicle_work_orders_read) and statement view
  Garage/                          owner's garage, photos to organize, per-vehicle work hub
  Profile/                         provider face (provider_profile_read) and jobs on record
  Provider/                        provider standing: link evidence (actor_link_claim_evidence_read), work days and
                                   day-rate terms (provider_productivity_read), agent-signed register (owner_delegated_signs_read)
  Provider/Toolbox*.swift          Toolbox: maker pack shots, list value, owner-only paid (user_toolbox_read)
  Provider/ToolActionShots*.swift  Seen at work: photos by tool type the image analysis saw, not toolbox items
                                   (user_tool_action_shots_read)
  Contact/                         Contact via Nuke: request sheet, Work inbox, thread (in-app only)
  Explore/                         Plan the work (listing_work_plan_read) and the Order inspection Sign
  Jobs/JobCloseout*.swift + CloseoutSheets.swift  completion, invoice, payment witness, evidence Signs
  Library/JobAttachBar.swift       select mode → Attach to job (job_evidence_candidates_read + attach_job_evidence)
  Jobs/JobOffers.swift + Work/JobsLookingSection.swift  open requests, match table, offers (offer/accept Signs)
  Jobs/ProviderMatches*.swift      Choose who does it: work_order_provider_matches_read cards, city-level area map,
                                   provider_profile_read standing, the job's offers with the server's accept step
  Jobs/                            JobView over work_order_job_path_read; DTOs, readers, stage rail
  SyncEngine.swift                 PhotoKit watch + watermark + dedupe + GPS gate
  SupabaseService.swift            auth, storage upload, vehicle_images insert
  Config.swift                     public URL/anon key, shop-gate geometry, tuning
```
