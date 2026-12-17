# A question worth coming back to

Show a real car. Give someone a reason to look twice. Keep their question within reach.

A first-time visitor can enjoy a photograph and a story without doing anything. Someone checking a seller’s dates needs the title and the relevant sentence together. Someone who compared two trucks needs those exact ads back, even after looking at a third truck. A writer needs the sources they chose and space for their own conclusion.

## What the visitor did

The web homepage uses deliberate actions as evidence of the work in progress. It has no model of the visitor’s emotions or identity. Show one optional action. If the car is already on screen, use its existing action area.

| Action | Useful response | What stays true |
| --- | --- | --- |
| Arrive, scroll or change photos | Let the car speak for itself. | No history entry for an impression. |
| Open a car | Offer to check the source. | Resolve the exact listing, including the event or lot. |
| Check an ownership claim | Put the title, seller’s account and original link together. Offer a question for a note. | Keep an apparent discrepancy open to investigation. |
| Choose a filter or compare two cars | Preserve the filters and pair in order. A related car can lead a later visit. | A seller’s “parts only” label and Nuke’s assessment are independent. Show the sample’s limits. |
| Choose “Running engine” under “Looking for” | Ask which sellers can show a cold start. Keep that question above the comparison and in the empty editor. | The selection describes what the viewer wants to check. Each seller's claim still needs evidence. |
| Stop at a bid | Resume that bid in that auction, paused. | A different auction of the same vehicle is a different record. |
| Save a note | Reopen that version or start a field note with the source selected. | The writer chooses the words and which evidence to include. |

## Follow one claim all the way through

A listing title says 26 years of ownership. The description reports a purchase in 1986. By the 2026 auction the two calendar years are 40 years apart. Neither statement establishes continuous ownership. Place them together and ask what record could confirm the dates. A person may follow the source, dismiss the question, or write a thought.

For a new save, keep the short purchase phrase only when the existing ownership check matches the displayed description, vehicle, title, observation, purchase year and auction. Carry the title, that phrase and Nuke’s question into the cited note. Preserve the previous receipt when editing. A saved thought stays private to the notebook unless the author chooses to include it in the file.

When reopening a comparison, show the question and both car names while the ads are checked. Prices, seller language and assessments must come from the current sample. Distinguish an interrupted check, which can be retried, from a current sample missing one of the listings.

## Keep the visit private and reversible

[The guide](../../nuke_frontend/src/pages/market/discoveryGuide.ts) keeps one step in [the tab’s existing history](../../nuke_frontend/src/pages/market/useFinds.ts). It separates guest and account activity, keeps up to 24 distinct opens and expires activity after seven days. It does not record dwell time, a stream of actions or the contents of a note. Closing the tab can end the trail. Keep work for later by saving it in the browser notebook.

Dismissing a question keeps recent cars. Clearing history removes both. Pausing clears them and stops new history until resumed. All three preserve saved work. The reminder adds no analytics events.

## Verify the experience

1. Open a clean tab. Follow a car to its source. Verify the quoted words against that listing. Leave the suggested note blank and close it. Nothing should have been written.
2. Compare two current ads. Return home, look at a third car and reopen the same two sources. Hold the opening data requests and verify that the comparison link still works. Interrupt the check once and retry. If one ad disappears, explain the gap and let the visitor continue with their filters.
3. Start a field note from the comparison. Verify both sources and an empty editor. Write, save and reopen the draft. Clear history and confirm the draft remains.
4. Check a bright photo, a dark photo and an unavailable photo on a narrow phone and a wide display. [PhotoGlass](../../nuke_frontend/src/pages/market/PhotoGlass.tsx) refracts the displayed photograph inside web controls. Keep the source image untouched. Verify reduced transparency, keyboard focus, a stationary shelf on Back, and usable controls when drawing is unavailable. See the [native card reference](LIQUID_GLASS_CARD.md).
5. Compare two ads that say the engine runs. If one reports a dead battery and the other a fuel pump issue, check that each question reflects its own ad. Switch to bodywork and verify that the reminder now asks about panels. Clear the choice and check that the question changes with it.

A successful walkthrough establishes that the paths work. A separate observation of a person using the page can tell us whether the car made them curious and whether the question helped.
