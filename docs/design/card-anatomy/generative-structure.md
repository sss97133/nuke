# Generative structure: from a car's rows to a card (proposal)

Which fact about a car turns on which part of its card, which row decides it, and in what order to build that. This is a proposal: nothing in it is
built or applied. The sheets in the other folders describe what exists.

Read: production on 2026-12-31 between 05:41 and 06:01 AST; rule rows on 2026-12-30 at 23:01 AST; code at commit `2f3c49a71`. `[live 05:42]` marks the
minute of a count. The population is the 499 open lots of `market_pulse_live()`, all of them Bring a Trailer, unless a line names another. `[J]` marks a
judgment. The queries are in section 9.

## 1. In brief

1. The reference set makes 28 very different frames out of one skeleton by turning eight dials, and one fact turns each dial
   ([lessons.md](reference/anniversary-set/lessons.md), 10.1). Our tables already hold most of those facts. On 499 lots they give 252 different settings,
   and the largest group of lots that would look alike is 11 `[live 05:47]`.
2. **Our frames move the corners.** On the reference cards the corners are fixed and the middle changes. Our six frames put the name in two places and
   the power figure in four (section 3).
3. **The picture opens the wrong way round.** On the reference cards a more open picture means a higher class. By our layer rows the Commons frame opens
   its picture further (48 percent of the card) than both Foil case frames (37 and 46) and the Open shelf's creature frame (28) (section 3).
4. **The frame does not follow what the car has.** Where a case has two frames, a hash picks one. On the Open shelf it is wrong on 89 of 201 lots: 44
   without a power figure sit in the frame with a power corner, and 45 with one sit in the frame that has no place for it. In the Foil case and Premium 29
   more have an empty corner because those cases have no frame without one `[live 06:00]` (section 4).
5. **The other houses' lots are dressed by chance.** 1,379 of their 1,386 lots have no score `[live 05:42]`, so a hash of the car's id picks the frame. In a
   sample of 150, 126 got a frame with a power corner and 122 of those have no power figure `[live 05:45]`.
6. Two parts of the reference finish need something no table holds: the car's outline. Without it film cannot stop at the subject and ridges cannot
   follow the drawing (section 6).
7. One join over keyed rows can replace the choices now spread over a hash, an array and the Swift (section 7). The table changes, the frame pick and the
   join were run in an empty database holding a copy of the rule rows; nothing was run on production but reads. Only the frame pick needs a new table, five short lists turned into keyed rows
   (section 8).

## 2. The eight dials

| Dial | What it changes on a reference card | Our fact | Row that holds it | Lots with it, of 499 | What it changes on our card today |
|---|---|---|---|---|---|
| Era | border colour, plate, window, where the small marks sit | model year | `vehicles.year` through `card_foil_sets` (8 rows) | 499 | The foil pattern. Not the border, the plate or the window. |
| Kind of card | which zones exist at all | has a power figure, or not | `vehicle_card_face_fold.headline_label = 'HP'` | 334 | The corner stays empty. No frame pick reads it. |
| Class | the mark after the name, rule box, border, plate, how far the picture opens | the case the points earn | `vehicle_card_cohort.dress_tier` | 498 | The list of frames and the foil's strength |
| Stage | tab, lineage line, small picture of the earlier form | the generation and the one before it | `canonical_models.generation` | not countable: 14 of 4,566 models carry one | Nothing |
| Type | plate colour and the type mark | the make | `vehicle_card_foil.ink`, `ink_basis` | 430: 307 by make, 123 by the make's country | The field's colour. The other 69 fall to silver. |
| Group | a colour or a name that overrides type and class | the venue | `card_venue_inks` (14 rows) | 0: Bring a Trailer has no venue ink | On the other houses' lots the venue's ink replaces the make's |
| Rarity | where the film is open, texture, the last mark of the foot | a cited production count | `vehicle_card_cohort.produced`, `rarity_tier` | 17 | The last mark. On a scored lot the finish follows the case instead. |
| Occasion | one stamp, and a border turned gold | the listing's state; a print edition | `card_state_marks` (5 rows); `private.card_print_editions` (0 rows) | 499 for the state; 0 print editions exist | The state prints as a tab with the clock |

Counts: `[live 05:43]` for era, type and models, `[live 05:42]` for class, `[live 05:47]` for the power figure and the print editions; 17 cited counts are
the lots whose rarity tier is not `unrated` `[live 05:41]`.

How the settings add up on the 499 lots `[live 05:47]`: era and case give 24 different cards; with power figure or not, 41; with the state, 66; with the
rarity mark, 78; with the ink, 252.

### Three cars, dial by dial

| | 1971 Datsun 510 | 1993 Mercedes-Benz 500E | 2006 Ford GT |
|---|---|---|---|
| `vehicles.id` | `f57379b8-9170-4564-a70f-a73bb789d970` | `60fef3f9-19c4-4713-8334-32f683efe58d` | `ae2eb1be-b6db-4419-9617-b987487966c5` |
| Era | wave (1960 to 1972) | prism (1984 to 1995) | x-fractor (1996 to 2009) |
| Points | age 2, watchers 1: total 3 | age 1, price 1, watchers 1: total 3 | price 5, watchers 1: total 6 |
| Case | 4, Open shelf | 4, Open shelf | 2, Premium |
| Power figure | none on record | 315 HP | 550 HP |
| Frame today | creature, picked by hash | house, picked by hash | tech, the only one |
| What goes wrong | the corner for the figure is empty | the figure has no place to print | nothing |
| Frame by section 4 | house | creature | tech |
| Last mark | none: no cited production count | none: no cited production count | none: no cited production count |

Read `[live 05:45]`. No amounts are repeated here; the price axis is named by its points.

## 3. One skeleton: the corners first

What the reference holds still, on 24 upright creature faces from 1999 to 2023 ([lessons.md](reference/anniversary-set/lessons.md), 10.2, rules 1 and 2):
name top left and headline number top right inside y 3 to 11 mm; number, rarity and rights inside y 80 to 87; the name 2.84 to 2.99 mm high in every year.
Our frames, by the boxes in `card_frame_layers` and the type sizes in [ours/frames/](ours/frames/README.md):

| Frame | Name | Name size (mm) | Power figure | Its size (mm) | Picture, share of the card |
|---|---|---|---|---|---|
| creature | top left, y 5.6 | 3.4, or 2.6 on two lines | top right | 3.8 | 28 % |
| arcane | top left, y 4.2 | 2.9 | bottom right, and only when torque is known too | 2.4 | 37 % |
| stages | top, pushed right by the badge, y 3.6 | 3.0 | top left, on a badge | 2.6 | 37 % |
| battle | under the picture, y 55.5 | 3.4 | top right | 5.2 | 46 % |
| house | top left, y 3.2 | 3.3 | none | none | 48 % |
| tech | under the picture, y 43.6 | 2.7, 2.3 or 2.0 | top left, on a hexagon | 2.6 | 57 % |

The share is `w_mm * h_mm` of the art row over 63 x 88. On the phone the picture's height gives way to the rows around it, so a drawn window can differ.

What the proposal fixes, for every new frame `[J]`:

| Rule | Value | Why |
|---|---|---|
| Name | top left, one size on every frame | the one size that never changes in 24 years of the reference |
| Headline number | top right, or no corner at all | a zone is printed because its fact exists (10.2, rule 4) |
| Type mark (the make's mark) | right of the headline number, in the corner | the top right corner on 27 of the set's 29 faces ([matrix.md](reference/anniversary-set/matrix.md), 4.1); to the right of the number on all 31 upright faces measured that carry both ([zone 9](zones/09-kind.md), [zone 10](zones/10-headline.md)) |
| Middle | picture, then price and clock, then what the price means | the reference's moves sit between y 41.8 and 76.9. The price starts there on all six of our frames, between y 46.6 (creature) and 64.6 (battle) |
| Foot | number, last mark, rights: one order, one baseline | the 2026 frames share one foot for every rarity ([frames-2026.md](reference/anniversary-set/frames-2026.md), 9.2) |
| Type | three sizes: display, reading, small print | 10.2, rule 3 |

How far the picture opens should say the class and nothing else. The reference has four steps: 26 to 34 percent of the card, 52 to 55, 69 to 77, and 86 to
100 (10.2, rule 6). Ours run 28 and 48 on the Open shelf, 48 on Commons, 37 and 46 in the Foil case and 57 in the Premium case, so an open picture says
nothing today.

| Case | Picture opens to | Film shows | Ridges |
|---|---|---|---|
| 5 Commons | 26 to 34 % | nowhere | none |
| 4 Open shelf | 26 to 34 % | behind the car, inside the window | none |
| 3 Foil case | 52 to 55 % | behind the car and in the border | on the border |
| 2 Premium | 69 to 77 % | border, picture and plates | border and the ground behind the car |
| 1 Top case | 86 to 100 % | everywhere but the type | every drawn part its own direction |

This table is a proposal `[J]`: the steps are the reference's, the match to our cases is not. The six frames stay as they are until he has looked at a new one.

## 4. The frame follows what the car has

| Case (`dress_tier`) | Frames allowed | Lots | With a power figure | In a frame whose power corner is empty | Has a figure, given the frame without the corner |
|---|---|---|---|---|---|
| 5 `plain` | house | 231 | 169 | 0 | 169, no other frame allowed |
| 4 `standard` | house, creature | 201 | 128 | 44 | 45 |
| 3 `foil` | stages, battle | 61 | 35 | 26 | 0 |
| 2 `premium` | tech | 5 | 2 | 3 | 0 |
| 1 `grail` | tech | 0 | 0 | 0 | 0 |
| no score | hash of the id | 1 | 0 | not read | 0 |

`[live 05:44]`

The rule: **a frame may be used only when the zone it needs is ready. A frame that uses the fact goes before one that has no place for it. A tie keeps
today's hash.**

Run over the same 498 scored lots `[live 06:00]`:

- Open shelf: 89 of 201 lots change frame, 44 to house and 45 to creature. Empty corners go from 44 to 0, and no lot with a figure is left without a place for it.
- Foil case and Premium: 29 of 66 lots have no figure and no allowed frame without the corner. The reference solves this with a sibling: a Trainer card is
  the same family with the headline number and the type mark left out (10.1, "Kind of card"). So each family needs one sibling without the corner.
- 81 of the 165 lots without a power figure have an engine size instead (51 in litres, 30 in cubic inches) `[live 05:47]`. The stored rule says "Horsepower
  only" (`card_zone_requirements`, zone `figure`), so this proposal does not print them there.

The other houses first need a score. Until they have one, a lot without a row in `vehicle_card_cohort` should take the plain dress (house, no foil), which
needs no fact it does not have. In the sample of 150 of their 1,385 lots `[live 05:45]`: 4 have a power figure, 19 have four specs or more, 86 have none, 143 have a
photo; the hash gave tech to 28, battle to 33, stages to 24, creature to 41 and house to 24.

## 5. The 34 zones: which fact turns each one on

"Ready" counts are from `card_zone_readiness` on the 499 lots `[live 05:41]`, or from the stored face row `[live 05:47]`. The numbers are the zone numbers of
[zones/README.md](zones/README.md).

### Turned on for nearly every lot

| Zone | Fact | Row | Lots |
|---|---|---|---|
| 1 stock, 33 coat | none: the same on every card | `card_frame_layers`, `*` rows `board`, `varnish` | all |
| 2 border, 31 foil | era and case | `card_foil_sets`, `card_foil_parallels` | 499 era, 498 case |
| 3 plate | make | `vehicle_card_foil.ink` | 430 |
| 4 class line, 29 event | the listing's state | `card_state_marks` | 499 |
| 6 name | year and model line | `vehicles`; the taxonomy and lettering checks pass on 421 | 421 |
| 12 cost | bids, bidders, comments, watchers | `card_lot_engagement_read` | 498 |
| 13 art | a photo | the gallery reader | 494 |
| 16 ability | where the price sits | `live_finish_estimates`, the similar-sales band | 490 |
| 17 moves | price and clock | `market_pulse_live` | 485 have a bid |
| 18 match-ups | the spec cells | `vehicle_card_face.stats` | 488 have four or more |
| 23 number | the car's number in its family | `vehicle_card_numbers` | 494 |
| 26 rights | the imprint | the notice that ships in the app; `card_print_credit` when its panel opens | 499 |

### Turned on for some

| Zone | Fact | Row | Lots | What is missing on the rest |
|---|---|---|---|---|
| 7 subclass | the trim, as the mark after the name | `vehicle_card_face_fold.trim` | 183 | 316 have none. Some values are a catalogue's list of choices ("Carrera S / 4S / GTS / 4 GTS"), which names no single car: it must fail the gate and not print. |
| 9 kind | the make's mark of the car's own period | `brand_marks` | 232 | a vetted vector mark for that make and decade |
| 10 headline | horsepower | `vehicle_card_face_fold.headline_*` | 334 | a cited figure |
| 15 info | trim, body, weight | `vehicle_card_face_fold` | 393 | the three facts |
| 24 rarity | cited production count | `vehicle_card_scarcity` | 17 | a cited count for 482 |
| 20 flavor | the listing's own words | the ask's `facts` on the board row | 0 of these; asks only | a live lot's `facts` is "No reserve", which the state mark already prints, or empty. The gate counts something else, a claim row, on 10 |
| 25 regulation | title status: may it be registered `[J]` | `vehicle_card_face_fold.title_status` | 24 | a witnessed status for 475 |

### Has no fact yet, so it stays off

| Zone | Why |
|---|---|
| 5 lineage | 14 of 4,566 model rows carry a generation, and none names the one before it |
| 8 faction | no venue ink for Bring a Trailer; the seller's type is known on 10 lots |
| 11 level | the stages frame prints horsepower there, which is the headline's fact |
| 14 credit | needs a photo that passed the gate; 0 of 499 lots have one read. No frame draws the zone today; the venue's mark prints on its own |
| 19 rule | nothing prints; the state's own rule text (`card_state_marks.rule`) is the nearest candidate `[J]` |
| 21 brand | belongs to the back, which the phone draws as its own panel |
| 27 code | no code is made |
| 28 edition, 30 serial | the print tables hold 0 rows |
| 32 texture | needs the car's outline (section 6) |
| 34 own | photos, times seen and VIN confidence are on the row for 494 to 498 lots, and no frame prints them, on his word of 2026-12-04: "photos 1 seen 1 is not good data" (`TradingCard.swift:2311`). They stay in the panel |

22, the set mark, prints on every scored lot today as the case number; which of the three meanings of "set" it should carry is open (section 10).

No zone is filled to balance a layout. A zone without its fact is left out, and the frame is chosen so that nothing looks missing.

## 6. Fabrication: what each pass needs from the data

The order of the passes is the reference's ([finishes.md](reference/finishes.md), 1.2; [fabrication.md](reference/fabrication.md)).

| Pass | On the reference cards | What would decide it for a car | Row today | Missing |
|---|---|---|---|---|
| Film | over the whole sheet, one pattern per period | era | `card_foil_sets.pattern` | nothing |
| White | stops the film wherever it must not show: subject, name bar, text panels | case (section 3) and the car's outline | none: the foil is keyed to the photo's brightness | the outline; a "film shows here" flag on each layer |
| Inks | clear ones let film through, solid ones hide it | make, else its country | `card_foil_inks` (31 rows), `card_venue_inks` | a "clear or solid" flag on each layer |
| Black plate | every word and number | the facts of section 5 | the readers | nothing |
| Ridges | each drawn part ruled in its own direction, 0.40 to 0.48 mm apart on 2019 cards | case, and the photo cut into parts | none | direction and spacing on each layer; the parts |
| Coat | one gloss coat | nothing | `varnish` row | nothing |
| Stamp | one, printed last, covering what is under it | a print edition | 0 rows | the first edition |

Type and rule plates are never cut: on the 2019 ridge maps outlines, lettering and rule plates carry no lines ([fabrication.md](reference/fabrication.md), finding 3).
That is what keeps them readable at every angle.

**The outline.** `vehicle_images` has a box (`bbox`) and no outline, and none of the 499 lots has a photo read for its frame `[live 05:41]`. The phone's own subject
mask is free and runs on the device. Used only to draw, it states nothing about the car, so it needs no row, no reader and no trust `[J]`. If it is ever stored, it
belongs to the photo's own row, not to a new table.

## 7. The rows

### 7.1 What is only text today

| Relation | Rows | Link held as text or an array | Should point at |
|---|---|---|---|
| `card_frame_zones` | 43 | `frame_key` (with `*` for "every frame"), `zone_key`: a pattern check only | `card_frames`, `card_zone_doctrine` |
| `card_frame_layers` | 105, 97 live | `frame_key`, `zone_key`: a pattern check only; `driven_by` is a sentence | the same two, and the row that drives the layer |
| `card_zone_requirements` | 31 | `zone_key`: no check | `card_zone_doctrine` |
| `card_dress_tiers` | 5 | `frames text[]` | `card_frames` |

Constraints read `[live 05:45]`. A `*` is not a frame, so a plain foreign key would refuse those rows; the generated column in 7.2 leaves them out. The three
tables use 35 zone keys. 22 of them have no row in `card_zone_doctrine`, which holds 13 `[live 05:48]`. His rule of 2026-12-04 is
that zones are "doctrined and established concepts before they are used". Those 22 rows come first, before any key is enforced.

### 7.2 Additions, by table

The nearest table exists in every case, so each change extends it. The one new table replaces an array.

```sql
-- the frames a case may use: a keyed row each, in place of card_dress_tiers.frames text[]
CREATE TABLE public.card_tier_frames (
  tier_key  text NOT NULL REFERENCES public.card_dress_tiers (tier_key),
  frame_key text NOT NULL REFERENCES public.card_frames (key),
  PRIMARY KEY (tier_key, frame_key)
);
INSERT INTO public.card_tier_frames (tier_key, frame_key)
SELECT t.tier_key, u.frame_key
FROM   public.card_dress_tiers t CROSS JOIN LATERAL unnest(t.frames) AS u(frame_key);

-- the zone whose fact a frame cannot do without; null when it can do without any
ALTER TABLE public.card_frames
  ADD COLUMN needs_zone text REFERENCES public.card_zone_doctrine (zone_key);
UPDATE public.card_frames SET needs_zone = 'figure' WHERE key IN ('creature', 'battle', 'stages', 'tech', 'arcane');

-- why this car has this frame
ALTER TABLE public.vehicle_card_cohort
  ADD COLUMN frame_basis text CHECK (frame_basis IN ('only_fit', 'tie_hash', 'no_fit'));

-- a layer prints when every key it names equals the car's; a null key means "any"
ALTER TABLE public.card_frame_layers
  ADD COLUMN era_key     text REFERENCES public.card_foil_sets (key),
  ADD COLUMN tier_key    text REFERENCES public.card_dress_tiers (tier_key),
  ADD COLUMN state_key   text REFERENCES public.card_state_marks (state_key),
  ADD COLUMN rarity_tier text REFERENCES public.card_production_rarity_scale (tier),
  ADD COLUMN needs_zone  text REFERENCES public.card_zone_doctrine (zone_key),
  -- how it is made
  ADD COLUMN film_shows  boolean NOT NULL DEFAULT false,                       -- no white under it
  ADD COLUMN cut         text CHECK (cut IN ('straight', 'rings', 'fan', 'by_part')),
  ADD COLUMN pitch_mm    numeric(3,2) CHECK (pitch_mm BETWEEN 0.30 AND 0.60),
  ADD COLUMN angle_deg   smallint CHECK (angle_deg BETWEEN 0 AND 179),
  ADD CONSTRAINT type_is_never_cut  CHECK (material <> 'type' OR cut IS NULL),
  ADD CONSTRAINT a_cut_has_a_pitch  CHECK ((cut IS NULL) = (pitch_mm IS NULL));

-- step 4, once the 22 missing doctrine rows exist: every frame and zone a row names is a real one
ALTER TABLE public.card_frame_zones
  ADD COLUMN frame_ref text GENERATED ALWAYS AS (nullif(frame_key, '*')) STORED REFERENCES public.card_frames (key),
  ADD FOREIGN KEY (zone_key) REFERENCES public.card_zone_doctrine (zone_key);
ALTER TABLE public.card_frame_layers
  ADD COLUMN frame_ref text GENERATED ALWAYS AS (nullif(frame_key, '*')) STORED REFERENCES public.card_frames (key),
  ADD FOREIGN KEY (zone_key) REFERENCES public.card_zone_doctrine (zone_key);
ALTER TABLE public.card_zone_requirements
  ADD FOREIGN KEY (zone_key) REFERENCES public.card_zone_doctrine (zone_key);
```

`pitch_mm` takes 0.30 to 0.60 because those are the smallest and the largest spacing found: a plate maker's setting and one filmed gold card
([fabrication.md](reference/fabrication.md), finding 2).

### 7.3 The frame pick, inside `card_cohort_fold_run`

```sql
SELECT DISTINCT ON (s.vehicle_id)
       s.vehicle_id, tf.frame_key,
       CASE WHEN NOT f.fits THEN 'no_fit'
            WHEN count(*) FILTER (WHERE f.fits) OVER (PARTITION BY s.vehicle_id, cf.needs_zone IS NULL) > 1 THEN 'tie_hash'
            ELSE 'only_fit' END AS frame_basis
FROM   scored s
JOIN   public.card_tier_frames tf ON tf.tier_key = s.dress_tier
JOIN   public.card_frames cf      ON cf.key = tf.frame_key
CROSS JOIN LATERAL (SELECT cf.needs_zone IS NULL OR cf.needs_zone = ANY (s.zones_ready) AS fits) f
ORDER BY s.vehicle_id, f.fits DESC, (cf.needs_zone IS NOT NULL) DESC, md5(s.make_model_key || tf.frame_key);
```

`scored` is the set the job already builds, with one more column: `zones_ready`, the zones whose fact the car has. Today the only one the pick asks about is
`figure`, and the stored face row answers it (`headline_label = 'HP'`), so the job does not have to call `card_zone_readiness`, which took 100 to 200 ids inside a
9 s limit in these reads. A lot that no allowed frame fits keeps one of its case's frames and says so (`no_fit`), so the gap can be counted: 29 lots tonight.

### 7.4 The reader

```sql
-- one row per layer a car's card prints, back to front
SELECT car.vehicle_id, l.ord, l.layer_key, l.material, l.x_mm, l.y_mm, l.w_mm, l.h_mm, l.film_shows, l.cut, l.pitch_mm, l.angle_deg
FROM   car
JOIN   public.card_frame_layers l ON l.frame_key IN (car.frame_key, '*') AND l.retired_at IS NULL
WHERE (l.era_key     IS NULL OR l.era_key     = car.era_key)
  AND (l.tier_key    IS NULL OR l.tier_key    = car.dress_tier)
  AND (l.state_key   IS NULL OR l.state_key   = car.state_key)
  AND (l.rarity_tier IS NULL OR l.rarity_tier = car.rarity_tier)
  AND (l.needs_zone  IS NULL OR l.needs_zone  = ANY (car.zones_ready))
ORDER BY car.vehicle_id, l.ord;
```

The phone draws the list it is given. Today every box of every frame is a number in the Swift ([decided-in-swift.md](ours/decided-in-swift.md), 9.1); the phone reads the boxes of
`card_frame_layers` only for its zone map, its gallery list and the order of the small card's blocks.

### 7.5 What recomputes when a row lands

| A row lands in | What changes | When |
|---|---|---|
| `auction_events_canonical` (watchers), a bid, a new similar sale | points, case, frame, foil | the hourly score ([cohort-score.md](backend/cohort-score.md)) |
| `vehicle_card_claims` | the zones that are ready, so the frame | for a live card, near the front of the next face run. A run starts every 30 minutes and writes nothing when finding the work takes its whole 25 s: 6 of 13 runs on the morning of 2026-12-31 ([jobs.md](backend/jobs.md), 10.3). The frame follows at the next score |
| `vehicles.horsepower`, `trim`, `body_style` | the same | 18 to 20 hours for a live card at best: no signal watches `vehicles`, and the sweep is late while runs end early ([face-fold.md](backend/face-fold.md), 6.2). An ask can come sooner, when its own fold checks it again. Step 3 needs that signal |
| a reviewed production count | rarity mark and points | the next time the car is scored |
| the clock passing `ends_at` | the state | on the phone at once |

### 7.6 Tests

| Test | Passes when |
|---|---|
| Frame fits | no scored lot sits in a frame whose `needs_zone` is not ready, except rows whose `frame_basis` is `no_fit`; that count only falls (29 tonight) |
| Corners | on every frame built on the skeleton the `name` row starts at the same x and y, inside y 3 to 11 |
| Picture says the class | the art row's share of the card never falls as the case rises |
| No orphan key | every `zone_key` and `frame_key` in the four tables resolves |
| Type is never cut | the constraint above |

## 8. Order of work

Each step is one change with its own count before and after. Later steps do not start until he has looked at the one before that changes what he sees.

| Step | Change | New table | Before | After |
|---|---|---|---|---|
| 0 | The face job gets to the end of its list: the frame and every zone wait on it | none | 6 of 13 runs wrote no face; 162 of 19,793 live cards had none (05:23 AST) | 0 runs; under 50 cards, the limit the job's own check allows |
| 1 | A lot without a score takes the plain dress, and the panel says it has no score yet | none | 126 of 150 sampled lots in a decorated frame, 122 with an empty corner | 0 |
| 2 | Inside a case the frame is the one the car can fill (`needs_zone`, `frame_basis`) | `card_tier_frames` | 44 empty corners and 45 figures with no place, on the Open shelf | 0 and 0 |
| 3 | Score the other houses' lots; add a signal on `vehicles` for the facts the face prints | none | 7 of 1,386 scored | all that have a year and a make |
| 4 | Doctrine rows for the 22 keys without one, then the foreign keys | none | 22 | 0 |
| 5 | One frame drawn from rows on the skeleton of section 3, in SwiftUI, for him to look at | none | 0 frames drawn from rows | 1 |
| 6 | Its sibling without the power corner | none | 29 lots with no frame that fits | 0 |
| 7 | Film, white, cut and pitch on its layers; the subject mask on the phone | none | foil keyed to brightness | film stops at the car |
| 8 | The other families as new rows of the same skeleton, one at a time | none | | |

Limits on step 3: the other houses' reader carries no similar-sales band and no watchers, so their points can come only from the bid, the age and a cited count.

## 9. The queries

All reads are `SELECT` with a statement timeout of 9 s.

```sql
-- section 4: case, frame, and whether the power corner has its figure. One row of lot per open lot.
WITH lot AS (
  SELECT DISTINCT (x->>0)::uuid AS id
  FROM   jsonb_array_elements(public.market_pulse_live() -> 'auctions') x
  WHERE  pg_input_is_valid(x->>0, 'uuid'))
SELECT k.dress_tier, k.frame_key, count(*) AS lots, count(*) FILTER (WHERE f.headline_label = 'HP') AS with_figure
FROM   lot
LEFT JOIN LATERAL (SELECT z.dress_tier, z.frame_key FROM public.vehicle_card_cohort z
                   WHERE z.vehicle_id = lot.id ORDER BY z.as_of DESC LIMIT 1) k ON true
LEFT JOIN public.vehicle_card_face_fold f ON f.vehicle_id = lot.id
GROUP BY 1, 2 ORDER BY 1, 2;

-- section 5: ready zones, at most 200 ids a call; the 499 lots were read in three calls
WITH lot AS (
  SELECT DISTINCT (x->>0)::uuid AS id
  FROM   jsonb_array_elements(public.market_pulse_live() -> 'auctions') x
  WHERE  pg_input_is_valid(x->>0, 'uuid'))
SELECT zone_key, count(*) FILTER (WHERE status = 'ready') AS ready, count(*) AS lots
FROM   public.card_zone_readiness(ARRAY(SELECT id FROM lot ORDER BY md5(id::text) LIMIT 200))
GROUP BY 1 ORDER BY 1;

-- the other houses: 150 of their lots, the frame each is given and whether it has a figure
WITH house_lot AS (
  SELECT DISTINCT (x->>0)::uuid AS id
  FROM   jsonb_array_elements(public.market_pulse_live_houses() -> 'auctions') x
  WHERE  pg_input_is_valid(x->>0, 'uuid'))
SELECT face.frame_key, count(*) AS lots, count(*) FILTER (WHERE face.headline_label = 'HP') AS with_figure
FROM   public.vehicle_card_face(ARRAY(SELECT id FROM house_lot ORDER BY md5(id::text) LIMIT 150)) face
GROUP BY 1 ORDER BY 1;
```

## 10. Not decided

- **What a set mark says.** The cohort, the foil era or a print edition: three things carry the word "set" today.
- **Stage.** A generation chain (which model came before which) would turn on three zones. It is a data job of its own: 14 of 4,566 model rows carry a generation.
- **Group.** A venue's ink overrides the make's today. A collection or a consignor's sale is the closer match to an owner's name on the reference cards, and no row holds one.
- **An engine size in the headline corner.** The stored rule allows horsepower only.
- **Which of the six frames stay.** They follow the layouts of several card games (`card_frames.school`); only `creature` uses the skeleton of section 3. Retiring one is his call.
