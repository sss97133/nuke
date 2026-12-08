# Personal research and expertise

A member who spends several evenings examining Bronco listings should be able to see which vehicles they studied, what they opened, and the dates they came back. If the same person has diagnosed a Bronco ignition fault, their work record should show which diagnosis, whose vehicle, who performed the work and what confirmed the outcome. Both activities belong on the person's profile. They answer different questions.

## First path

| Stage | Implementation |
| --- | --- |
| Capture | iOS Explore emits visibility, foreground viewing intervals, page and photo depth, profile/listing/comment opens and explicit actions. Web records a visible, loaded, public vehicle profile after the person enables saving for their account in that browser. |
| Admission | `record_my_research_signals` checks the capture account against the authenticated account. Events keep their original UUID across retries. Postgres assigns the checked marker on fresh inserts only. Existing clients keep their legacy writer. |
| Storage | One `feed_signals` row per account and event UUID. The event clock describes the action. The receipt clock describes when the server learned about it. An offline iOS batch can arrive later. Historical ownerless queue entries are ineligible for the new reader. |
| Topics | A vehicle UUID joins to the current visible vehicle and its make/model. Blank values remain unknown. An impression counts once per captured visibility event. A photo-depth event records browsing photos. A share event records opening the share sheet. A signed completion lives with work evidence. |
| Read | `get_my_research_activity()` returns the latest 50 topics in a rolling 30-day window and the full topic count. `get_my_research_activity_detail(make,model)` returns up to 50 vehicles and five latest events per vehicle. Both responses name the account, window and full group count. Active days use UTC. The vehicle's current visibility applies on every read. |
| Consumer | Own Profile → Research activity on iOS. Own profile or Settings → Research activity on web. A topic opens its vehicles, event counts, viewing intervals and dated actions. The vehicle link opens the existing profile. |

Start with Postgres, the existing authenticated Supabase RPC transport, the native bounded queue and the web client. At this stage the indexed account/time read can calculate the map when the user opens it. Measure account-window size and query plans before adding caches, a warehouse, event streaming or a model service.

## What the person opened on a card

Explore records a deliberate opening of a seller, title, cylinder, catalogue or publisher panel on any of the six rendered frames. The user can return to Profile → Research activity → make/model and see the number of opens, distinct vehicles, UTC days, and the most recent vehicle for each field. The overview can group the same fields across all vehicles and model families. The same account can read these measurements on the web. A panel opened by the app itself contributes zero. The period covers 30 days, including events older than the five shown in each vehicle’s recent history.

| Relationship | Evidence |
| --- | --- |
| Account and event → vehicle | The admitted event keys the panel receipt by account and event UUID. A retry retains the original receipt. Current public visibility of the vehicle governs the reader. |
| Rendered frame → printed slot | The panel reports the frame actually painted, including a user-pinned frame, and the selected zone. The server identifies the active frame-specific rule or the shared rule at admission. |
| Slot → field | Seller can carry the registered seller type. Title can carry title status. The publisher panel opens the design credit. The catalogue panel can contain several sources, so it supplies only a slot. A cylinder panel has its own slot; its field ID stays empty until an appropriate datum is registered. The history stores no displayed seller, title or engine values. |
| Recorded actions → research focus | Six seller opens across two cars on two dates yield six opens, two vehicles and two active days. The grouped counts use the whole eligible window. The last-vehicle link opens the current profile. |
| Research → work evidence | Research establishes which public vehicle the person inspected. A skill claim needs its own attributable assessment, direction and underlying work record. |

## Teams and delivery order

The first path supplies a shared acceptance case for the following work. These are implementation responsibilities. Rows after the first path describe expansion.

| Team | Deliverable and dependency | How the team demonstrates it |
| --- | --- | --- |
| Mobile capture | Own the meaning of each Explore event, source-account binding, offline replay, foreground timing and the account activity switch. Extend next into deliberate vehicle evidence opens through their existing native entry points. | Two accounts share a device. An offline action recorded by A can reach only A. Signed-out or disabled actions stay local. Backgrounding stops the timer. Replayed events count once. |
| Web capture | Extend the public profile opening into deliberate evidence opens from the photo gallery, timeline and comparables. Pass a typed subject, client and surface from the action that succeeded. | A prefetched route, a hovered make, a hidden tab and a failed load each produce zero qualified profile opens. A person opens a visible source and sees one event with the correct subject. |
| Search and market | Represent a selected canonical search result, saved cohort or compared lot using its subject keys and the existing search/market reader. Establish which click means “compare” before recording comparisons. | A search result impression, an opened vehicle and two vehicles actually compared can be told apart. The map can reopen each eligible record. Raw search text, URLs, pasted identifiers, seller names and unsaved filter values stay outside the personal event shape. |
| Vehicle identity and topic taxonomy | Add registered keys for generation, component, operation, condition descriptor or market cohort where the subject has that evidence. Preserve original IDs when a model alias or generation changes. | Two vehicles with the same marketing name but different generations resolve to different evidenced topics. An unresolved component contributes to the unknown count. A vehicle-wide open establishes make/model scope only. |
| Contributions and work | Join each attributed contribution through the relevant signed or assessed work source, actor linkage and vehicle. Use existing capability evidence, including corrective or contradicted assessments. | Someone who looked at an ignition diagram, someone who supplied the diagram, and the technician whose diagnosis was assessed receive three distinct descriptions with their own witnesses. A duplicate witness does not increase qualification. |
| Personal analytics and design | Extend the account map across topics, recent changes, distinct subjects, days returned, direct actions, and source drills. Put self-described skills and evidenced skills within reach. | A person can answer “What did I study this month?”, “Which vehicles did I return to?” and “Which work supports this skill?” from the relevant records. A quiet week, disconnected device and unavailable reader have distinct explanations. |
| Identity and privacy | Own surface eligibility, account switches, visibility withdrawal, export and the existing deletion request path. Review the two-year usage-log retention commitment against actual enforcement for each store. | Tests cover opt-out followed by opt-in, offline sign-out, a shared browser, an invisible vehicle and withdrawal. An ordinary visitor cannot read a person's research through their public profile or a shared link. |
| Database and operations | Maintain one vocabulary and replay key, receiver and event clocks, indexed bounded reads, aggregate-only coverage and latency. Decide on daily summaries from measured volume and query cost. | Monitor eligible subjects and latest receipts by client/surface. Exercise the largest observed account window. A dropped writer or reader shows up independently. Simulated duplicates, bad rows and delayed uploads reconcile. |
| Quality and research | Own a surface register with event definition, writer, visibility, owner, negative case, source drill, evidence and release version. Grade topic relevance against subjects independently checked by the person or through work. | A test covers each supported surface and its negative case. A part-level interest needs a part-level action. Publish coverage with a denominator of inventoried surfaces or eligible subjects, and display unknown coverage explicitly. |

## Meaning of expertise

Keep four facts available for a subject. **Explored** carries attention evidence such as foreground exposure, depth and return days. **Contributed** carries an attributed correction, photograph, comparison or source. **Self-described** carries the member's own stated specialty. **Demonstrated** carries the existing assessed work or independently corroborated record with direction, date, context and basis.

The next cross-team query should start from one known work order and one research topic. Resolve the member to an actor through the approved identity relation. Follow each basis row to its work order, line item or vehicle event and then to the exact vehicle, operation and component. A user can read or document work done by someone else. Preserve the performer, recorder and assessor as distinct roles. An inference built from browsing stays private to the member. Existing public capability reads continue to use their own evidence rules.

An illustrative acceptance case uses a member who opened two Bronco profiles, browsed an ignition diagram twice, and has a signed diagnosis on one of the vehicles. The finished topic should show two distinct vehicles explored, the dated diagram actions, and the diagnosed vehicle with its assessed work. The claims should survive a duplicate upload, a switch to another account, and withdrawal of the vehicle's public visibility. The implemented first path covers vehicle research. Component attribution and the topic-to-work join require the keyed evidence described above.

## Coverage and growth

Run `supabase/sql/measure_personal_research_activity.sql` through the repository's read-only database path. It reports receipts and resolved subjects by admitted client and surface without selecting identity or event payloads. The numerator is qualified, visible, vehicle-linked events. The denominator is account-checked events received in that window. A tune action without a vehicle is a valid received event. Uninstrumented surfaces, device-only events and failed deliveries require separate client or fixture evidence.

For a rollout, inspect distinct participating surfaces, qualified receipts per surface, the last receipt clock, duplicate/refused counts from test batches, reader latency and the fraction of qualified records with a resolvable subject. Begin the next surface with a real user action that anyone can repeat on a designated test account. Test coverage for that action before aggregating it into expertise. A growth decision should cite observed writes/day, bytes/row and the longest indexed monthly read. A new service needs a measured bottleneck and an owner.
