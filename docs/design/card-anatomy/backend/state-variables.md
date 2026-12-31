# Backend: the card's state as a list of variables

What a card looks like is set by the variables in this table, and they are not all set in one place: some by a SQL fold or a reader, some by rule rows applied in Swift, and some, such as the listing state, the position and the slab, by the Swift alone. For each variable the table gives its values, who sets it today and the section that documents it. The contents table in [README.md](README.md) links each section number to its file.

Read: in the repository and in production, as the sections named in the table state. The commit, the date and the times are in [README.md](README.md).

## 14. The card's state, as a list of variables

For whoever builds the [generative structure](../generative-structure.md): these are the variables that change what a card looks like, their values, and who sets each today. Every one is documented in the section its row names ([README.md](README.md) links each section to its file).

| Variable | Values | Set by | Section |
|---|---|---|---|
| Kind | live, classified | which board returned the row | 1 |
| House | none (Bring a Trailer), or a house | reader | 1 |
| Listing state | status_unknown, live_no_reserve, live, ended, for_sale | Swift | 1 |
| State palette case | the five above, plus final_day | Swift | 1 |
| Clock | on a state plate: running or hidden (no end time, the end has passed, or status unknown). On House and the slab's lot line: the countdown, then "Closing" for 15 minutes after the end, then "Status unknown"; "Status unavailable" when the feed dropped the lot; hidden only with no end time | Swift | 1 |
| Amount | a number; no bids (with or without an opening price); unavailable; none | reader, then Swift | 2 |
| Currency | USD, other | reader | 2 |
| Price label | Current bid, Opens at, Asking, Bid on record | Swift | 2 |
| Analysis source | estimate, band, sold slice, none | Swift | 2 |
| Position | below_low, low_half, high_half, above_high, no_band | Swift | 2 |
| Low-ask marker | on, off | reader grant, Swift re-test | 2 |
| Six axis cases | 7 price, 3 age, 7 rarity, 3 condition, 4 engagement, 2 identity | SQL fold | 3 |
| Dress tier and cabinet | grail 1, premium 2, foil 3, standard 4, plain 5; none (cabinet 0) | SQL fold | 3 |
| Frame | by rule: tech, stages, battle, house, creature; by pin: arcane; by the phone: graded; none: the classic photo card (4:3 in the grid, 5:4 one across, `[code S/DesignSystem.swift:64, :711]`) | SQL fold and reader, then Swift | 3 |
| Production tier | one_off, grail, ultra, rare, uncommon, common, unrated | reader | 4 |
| Foil set | brass, deco, atomic, wave, stripe, prism, xfractor, speckle; none | reader | 5 |
| Ink basis | make, country, none (Silver) | reader | 5 |
| Parallel | none, base, refractor, ink, gold, superfractor, one_of_one | reader | 5 |
| Starlight | off; 0.4 to 1.0 | Swift | 5 |
| Metal | gold or silver by the foil on Creature and Stages; always silver on Tech; tinted on Battle, by the venue's ink (else the make's) at full size and the make's in the compact body; none on House and Arcane | Swift | 5 |
| Art | the cover fitted; gate-chosen photo; shimmer; photo unavailable | Swift | 6.8 |
| Figure | horsepower present, absent | reader, Swift filter | 6 |
| Specs | 0 to 8 cells | reader, Swift filters | 6 |
| Claims | seller, title, cylinders: each present or absent | SQL fold | 6, 9.5 |
| Counts | photos, seen, VIN: returned, and printed on no face (panel and gallery text only) | reader | 6 |
| Card number | present, absent | SQL fold, reader | 9.3 |
| Engagement | four cells, each a number or a dash; or empty | reader, Swift | 7 |
| Imprint | the strip "NUKE" with "Digital design" or "Linked print"; on the slab "ID" and a barcode; edition and serial (not reachable today) | Swift; the reader only with a copy id or an open imprint panel | 6.7 |
| Density step | full, mid, thumb | rule rows, applied in Swift | 8.3 |
| Slab | on, off | Swift | 9.2 |
| Venue's ink and mark | 14 inks; a venue with none leaves the make's ink. The mark, or the venue's name | rule rows, applied in Swift | 8.6 |
| Make's mark | managed artwork, a wordmark that ships in the app, or the name as text | reader, then Swift | 6.7 |
| Location | present, absent | reader | 6.7 |
| Torque | present beside horsepower (Battle, Arcane), absent | reader | 6 |
| Listing's own words | `facts` present (asks only), absent; the listing's qualifier marks on House and Tech | reader, Swift filter | 6.7 |
| Trim, body, weight | Creature's metal strip, at full size | reader | 6 |
| Evidence letter | C or E, on Creature | Swift | 8.7 |
| Age of an ask | posted or first seen, on House | reader | 6.7 |
| Median of asks | "$X median · N asks", present, absent | reader's `position`, Swift gate | 2 |

---
