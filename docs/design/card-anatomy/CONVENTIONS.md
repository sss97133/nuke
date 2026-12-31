# Conventions for the card anatomy set

This file fixes the words, the coordinates, the evidence labels, the plate format and what may not enter the
repository. Every sheet in `docs/design/card-anatomy/` follows it.

## 1. What the set is for

The owner's words (2026-12-30): he wants "all the detail layers that are found in all the pokemon style cards ...
tech sheeted out like an sdk", "super detailed anatomy design documentation first, and its backend documentation
as to what triggers each state", using "modern card sets like the 30th" because it holds "famous card styles that
are all quite different yet carry the same zones". Order: "first full discection and labeling of cards", then a
generative structure built from the source data.

The set has five parts:

| Folder | Holds |
|---|---|
| `reference/` | Trading cards dissected: every layer and zone, measured in millimetres, labelled, with what it encodes and what makes it appear or change. |
| `zones/` | One sheet per zone, 34 of them. A zone sheet joins the reference cards, our card and our backend for that one zone. This is the part that reads like an SDK reference. |
| `ours/` | Nuke's printed vehicle card dissected the same way, from the Swift that draws it and the live rule rows. |
| `backend/` | For every state our card can show, the chain from source rows to the zone it changes, and where the decision is made. `backend/live/` is a read-only copy of the function bodies and rule rows the sheets cite. |
| `generative-structure.md` | A proposal, not a description: how the zones become a structure the data fills. |

## 2. Words

| Word | Meaning |
|---|---|
| card | the whole printed object, 63 x 88 mm unless a sheet says otherwise |
| face | the front of the card |
| zone | a part of a card with one job, which cards of different styles share: the name, the headline number, the collector number. This set counts 34 and numbers them. The same number means the same zone on every plate and in every table. The list is in `zones/README.md` |
| element | one measured thing on one card: a box with content. An element fills a zone |
| zone key | a key in our own rule tables (`card_zone_doctrine.zone_key`, `card_frame_zones.zone_key`). Our tables hold two vocabularies of zone keys; `ours/vocabulary.md` reconciles them |
| layer | one pass in the printed or drawn stack, back to front |
| layer kind | one of the eight kinds in section 4 |
| frame family | reference cards: one layout a publisher used for a period or a sub-class |
| frame | our card: one layout of the face (`creature`, `battle`, `stages`, `tech`, `house`, `arcane`), plus the slab (`graded`) |
| finish | a reflective or textured layer that is separate from the printed content |
| treatment | another print of the same subject: same zones, different finish, artwork or identity line |
| stamp | a mark added to a print to say when or for what it was printed |
| slab | the hard case a grading company seals a card in, with its label |
| state | one of the forms a zone or layer can take: present or absent, a wording, a colour, a variant, a finish |
| trigger | the fact that puts a zone or layer in a state. On a reference card: what about the card (its stage, its sub-class, its print run). On our card: the rows, the condition on them, and where that condition is evaluated (a SQL function, a rule row, or the Swift) |
| lot | one car at one auction |
| ask | one car offered at a stated price in a classified listing |
| case | one of the five display cases a scored card is filed in (`card_dress_tiers.cabinet`) |

Words that collide in our own system, and the form to use:

- "tier": say which ladder: dress tier (`card_dress_tiers.tier_key`), production tier
  (`card_production_rarity_scale.tier`) or parallel (`card_foil_parallels`).
- "live": say which population: the Bring a Trailer board (`market_pulse_live()`), the houses board
  (`market_pulse_live_houses()`), or open lots on `auction_events`.
- "set": say which: the cohort (`vehicle_card_cohort.cohort_key`), the foil era set (`card_foil_sets`), or a
  print edition's `set_code`.

## 3. Coordinates

- Millimetres on the card, origin at the top-left corner of the card, x to the right, y down.
- A box is `x, y, w x h`. Some measured tables keep x, y, w and h in four columns.
- Each reference document states its own accuracy once, in its opening.
- Sizes of type are cap heights or line heights in millimetres, and the sheet says which.

## 4. Layer kinds

Eight kinds, back to front. Plates that colour by kind use this list.

| Key | Kind | Holds |
|---|---|---|
| `stock` | Stock and border | the cut card, its corner, its core, the outer printed margin |
| `plate` | Frame plate and panels | the coloured or metallic field inside the border, and panels, bands, bars and boxes on it |
| `art` | Art window | the picture and its bevel or frame; small inset pictures |
| `finish` | Foil and texture | any element whose identity is a reflective, textured or coated layer |
| `ink` | Rules and keylines | printed lines that separate or outline, with no content of their own |
| `type` | Type | words and numbers |
| `mark` | Marks and symbols | icons, symbols, logos, glyphs, pips |
| `stamp` | Stamps and serials | edition, event, promo and anniversary marks; serial numbers; anything added per print run or per copy |

Our own materials (`card_frame_layers.material`) map to them: board, field -> `stock`; plate, metal -> `plate`;
window -> `art`; foil, varnish -> `finish`; ink -> `ink`; type -> `type`; mark -> `mark`.

## 5. Evidence labels

Every fact keeps the label of how it is known. A fact is never moved without its label, and a label is never
upgraded.

Each document family was measured in its own study and keeps that study's labels. The table of labels is at the
top of the family's first file (`backend/README.md`, `ours/README.md`, `ours/vocabulary.md`, and each file in
`reference/`). The labels share these meanings:

| Kind of label | Meaning |
|---|---|
| measured on a scan | the box or size was measured on the named card image |
| seen on a scan | read by eye from the named card image; position good to about 1 mm |
| read in a source | read in the numbered source of that document's source list |
| from memory | not checked in the study; treat as unverified |
| code | read in the repository at the commit named at the top of the document; `file:line` |
| live row, with a time | a row or catalog entry read from production at that AST time |
| live function body | the body running in production, read with `pg_get_functiondef`; a copy is in `backend/live/functions/`. This is not the migration file |
| computed | arithmetic from constants in code or rows |
| reading | what follows from a body or from code, not measured on rows or on a device |
| not observed | would need a phone or a simulator; none was used |
| unknown | not established. Never a guess |

The condition is quoted, not just located. Where a state is decided by a SQL expression or a Swift statement,
the sheet carries the expression itself.

## 6. What may not enter the repository

The repository is public.

- No scan, crop or photograph of any third-party card.
- No third-party artwork, logo, symbol drawing or typeface. A plate is boxes, numbers and our own labels.
- No rule text or flavour text from a third-party card beyond the two or three words needed to name an element
  ("Evolves from", "weakness").
- Names of publishers, games, sets and cards are used as plain facts to say what was measured.
- Nothing about a private person, and no amount from a private record.
- No path on anyone's machine.

## 7. Writing

- Plain words. Short declarative sentences. Present tense for what is so.
- First the fact, in a table when there are several of the same kind; then what it means.
- Every number has its source next to it.
- "Unknown" is an answer. A guess is not. Where two studies disagree, both are written and marked `[conflict]`.
- No account of how the set was produced beyond the method paragraph of a document.
- Dates as 2026-12-30. Times in AST (UTC-4), marked "AST".
- One name for one thing. A thing is said in full before its short name is used.
- Tables carried from a study keep their columns and their line length.

## 8. Plates

A plate is drawn only from a list of measured boxes. Nothing on a plate is invented.

- A flat plate shows one card with every element boxed and numbered, and a legend.
- A layers plate shows one small card per layer kind.
- A matrix shows many cards side by side. On a matrix the number in a box is the zone's number, 1 to 34.
- A dashed outline means the box was carried over from another card's sheet and not measured on this card. The
  plate's foot line names the sheet it came from.
- A plate of one of our frames draws the boxes of `card_frame_layers`, the rule table. The Swift lays most of
  the face out as a vertical stack and does not read those boxes (`ours/frames/README.md`), so such a plate
  shows what the rows say, not a measurement of the screen.
- The boxes of every reference plate were checked by drawing them over the card image they were measured on.
  Those overlays hold third-party artwork and stay out of the repository.

## 9. A zone sheet

Every zone sheet has the same parts in the same order:

1. The number and the name, then what the zone is for in one or two sentences.
2. A table of its properties: number, key and group; its job; its typical box in millimetres; what the reference cards call it; what our card calls it;
   on how many cards of each study it was counted; how many of our six frames have a layer row for it; which rows of `card_frame_zones` name it.
3. **On the reference cards**: the forms it takes, where it sits, what changes it. The measured boxes follow, one table per study.
4. **How it is made**: its layers, inks, film, texture and coat. The pieces drawn for it follow, one row each.
5. **On our card**: what fills it, in which frames. The live layer rows and zone rows follow.
6. **What triggers it on our card**: one row per state, with the test, where it is decided and how soon it is computed again; then what prints when the fact is
   missing.
7. **Gaps**: where the rows, the code and the reference differ.

The measured tables come from the studies' boxes, the drawn pieces and the live rule rows. The prose cites the reference, face and backend sheets. A figure in it
carries its time or stands in the sheet it cites.
