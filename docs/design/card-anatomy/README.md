# Card anatomy

Trading cards taken apart, layer by layer and zone by zone; our printed card taken apart the same way; and, for every state our card can show, the rows and the
rule that trigger it. The last page proposes how a car's own data can pick and fill the parts.

It answers five questions:

| Question | Start here |
|---|---|
| What is this part of a card for, where does it sit, how is it made, what fills it on ours and what triggers it? | [zones/](zones/README.md): 34 sheets, one per zone. Each one works alone, like a page of an SDK reference |
| How do the famous cards do it? | [reference/](reference/README.md): the 30th set's 28 frame families, the frames of 1996 to 2026, finishes, texture, marks, slabs |
| What does our card draw today? | [ours/](ours/README.md): the layers, the six frames, the slab, every state of every zone, and what the phone decides on its own |
| Which rows, which job and which rule put a zone in a state? | [backend/](backend/README.md): the chain for each state. Its section 12 lists all of them in one table |
| How could the data pick and fill the parts? | [generative-structure.md](generative-structure.md): a proposal, with its SQL and its tests |

The words, the coordinates, the evidence labels and what may not enter this folder are in [CONVENTIONS.md](CONVENTIONS.md).

## What it found

1. **One skeleton carries every style.** 28 frames of 1999 to 2023 share the same zones. Eight dials, each turned by one fact about the card, make them look
   different ([lessons.md](reference/anniversary-set/lessons.md), 10.1).
2. **The corners stay still on the reference cards and move on ours.** Our six frames put the name in two places and the power figure in four
   ([generative-structure.md](generative-structure.md), section 3).
3. **Where a case has two frames, a hash picks one.** On the Open shelf it was the wrong one for 89 of 201 live lots at 06:00 AST on 2026-12-31: the frame with
   an empty power corner, or the frame with no place for the power figure the car has (section 4 there).
4. **The data already separates the cards.** The stored facts gave 252 different settings on 499 live lots at 05:47 AST that day; the largest group that would
   look alike was 11 lots (section 2 there).
5. **The words of the rule tables are not keyed.** 22 of the 35 zone keys the rule tables use have no row in `card_zone_doctrine`, the table that defines a zone
   (section 7.1 there).
6. **The phone still decides a good part of the face.** [decided-in-swift.md](ours/decided-in-swift.md) lists what no rule row holds.

## How far to trust it

- The reference boxes were measured on scans, to about 0.2 to 0.7 mm. What a flat scan cannot show, such as texture, is known only where a card was filmed in
  tilted light or its texture map could be read.
- Our card was read in code at commit `2f3c49a71`. Nothing was watched on a phone.
- The rule rows and function bodies are a copy of 2026-12-30, 22:53 to 23:08 AST ([backend/live/](backend/live/README.md)). The live tables are the rule.
  Counts carry the minute they were read.
- Each folder ends with what it does not cover.

No scan, photograph, artwork, logo, symbol or typeface of a reference card is in this folder. Names of cards and sets are used only to say what was measured.
