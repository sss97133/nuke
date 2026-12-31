# Reference: the graded slab

A slab label is an identity line, a judgement as a word and a number, a unique key, and a colour that says which
class of judgement it is. When no numeric grade applies, two of the three graders studied print a word in the
grade's place and leave the number out. The sheet gives the label and holder of PSA, BGS and CGC field by field,
with boxes measured on photographs and pictures, then the three side by side, then the label as a data structure.

Read: sources and slab images on the date given at the top of [finishes.md](finishes.md), which also holds the
evidence labels. No measurement comes from a grader's specification. The sources are listed in
[finishes-summary.md](finishes-summary.md).

## 6. The graded slab

A slab is a card and a printed label sealed in a clear holder by a grading company. One company describes the
steps: "Your cards are researched so they can be properly identified on the PSA label"; "PSA's LightHouse labels
are printed showing each card's information and grade"; "The card and LightHouse label are sonically sealed in
PSA's tamper-evident holder" `[via S22: psacard.com]`.

How what follows is known. The graders' own sites refused a plain client (section 0.3, [finishes.md](finishes.md)).
Two CGC announcements were read directly `[S24]`, as were one trade-press article on the 2017 PSA label `[S23]` and
three guides by one card marketplace that list what each label shows, front and back `[S25][S25b][S25c]`. The rest
of the PSA, Beckett and CGC statements are quoted from a secondary article that cites each grader's dated page `[S22]`; they are marked
`[via S22]`. Label layouts are measured on three PSA photographs (two label generations, one with its back), four
BGS photographs (one with its back), two CGC pictures from the grader's own announcement and one photograph of a
CGC slab with its back.

Measuring a slab photograph: the card inside sets the scale. In the four photographs from the hobby site it is a
standard 63.5 x 88.9 mm sports card; its width and height gave scales that differ by 2% (PSA photo) and 4% (BGS
photo), so those boxes are good to about 1.5 to 2 mm `[scan: crops/pct_slab_labels.png, crops/pct_slab_full.png]`.
In the four photographs from the marketplace guides it is a 63 x 88 mm Pokémon card at 3.3 to 3.9 px/mm, with
width and height agreeing within 1%; those boxes are good to about 1 mm (crops named `grid_rc_*.png`). Positions
are x, y, w, h in mm **from the label's own top-left corner**.

### 6.1 PSA

**The older label as seen** on `[scan: slab_avc_PSA-10-Jordan.png]` (571 x 931 px). The label is a white field
inside a red border about 1 mm wide, about 67 x 19 mm, across the top of the holder. The red band along the top
is taller than the other three sides and carries the grader's initials in light letters at its centre; the top
of this photograph is shaded, so the band is measured on the second photograph below. The card's top edge is
about 10 mm below the label's bottom edge.

| Field | Box on the label | Text seen | Encodes |
|---|---|---|---|
| Line 1, left | x 3, y 3.5, w 19, h 3 | "1986 FLEER" | year and issue |
| Line 2, left | x 3, y 7, w 30, h 3 | the subject's name | the card's subject. For a Pokémon card the grader's own listing reads year, game, number, card name, variety, e.g. a heading beginning "1999 POKEMON GAME 74" and ending "1ST EDITION" `[via S22]` |
| Card number, right of line 1 | x 58, y 3.5, w 6, h 3 | "#57" | collector number |
| Grade in words, right of line 2 | x 50, y 7, w 14, h 3 | "GEM MT" | the grade as a word |
| Grade number, right, third line | x 60, y 10.5, w 4, h 3 | "10" | the grade as a number. Since 12 February 2008 "the grade number ... will now appear directly below the description of the grade ... on the right side of the label" `[via S22]` |
| Barcode, bottom left | x 3, y 13.5, w 17, h 3.5 | bars | machine-readable certificate number |
| Hologram patch, bottom centre | x 30, y 14, w 8, h 3 | a small metallic rectangle reading "PSA" | the grader, and a security mark: "The PSA hologram in the lower center of the label's front" `[S23]`. From 2017 the LightHouse logo takes this place |
| Certificate number, bottom right | x 47, y 13.5, w 17, h 3.5 | 8 digits | the unique key to the grader's record of this copy |

A second label of the same design, on a Pokémon card: `[scan: slab_rc_psa1_example.png]` (512 x 512 px; the whole
holder lies on a table). Three description lines at the left ("2009 POKEMON PLATINUM", the card's name, the
set's name) and at the right "#110", "PR", "1"; barcode bottom left; the small rectangular patch bottom centre,
wholly inside the white field; eight digits bottom right. The label is about 70 x 22 mm including a top band
about 3.5 mm tall that carries the initials; its bottom edge is about 14 mm above the card's top edge
`[scan: crops/grid5_rc_psa1_whole.png]`. "#110" is the card's collector number: the card is number 110 of 147 in
its set `[S13]`. One guide calls this field "The card's population number" `[S25c]`; this label shows the
collector number, and so does the first one (57 is that card's number in its 1986 set `[memory]`).

Dating these two labels `[inference]`: the lower-centre patch is a small flat rectangle, the "PSA hologram in the
lower center of the label's front" that `[S23]` says "has been upgraded" on the 2017 label, and the field behind the text
is plain ("mere white behind the label copy" `[S23]`); the grade number sits under the grade words, which dates
the design after 12 February 2008 `[via S22]`. Enlarged on `[scan: crops/psa_label_zoom.png]` and
`[scan: crops/psa_labels_rc_zoom.png]`.

**The 2017 label as photographed**, front and back, on `[scan: slab_rc_psa9_example.png]` (650 x 512 px,
3.8 px/mm; the guide credits the picture to the grader `[S25c]`). The label is about 69.5 x 19.5 mm on the front
and 69.5 x 20 mm on the back `[scan: crops/grid_rc_psa_front_top.png, crops/grid_rc_psa_back_top.png]`.

| Side | Field | Box on the label | Seen | Encodes |
|---|---|---|---|---|
| Front | Red border | top 2.5 mm; sides and bottom 1.5 to 2 mm | plain red; no initials in the top band | the grader's colour |
| Front | Description, three lines | x 3, y 5, w up to 49, h 8.5; capitals about 2 mm tall | year and issue; the card's name; the variety or occasion | identity in the grader's words |
| Front | Card number, right of line 1 | x 60.5, y 5, w 3.5, h 2 | "#1" | collector number |
| Front | Grade word, right of line 2 | x 56, y 8, w 8, h 2 | "MINT" | the grade as a word |
| Front | Grade number, right of line 3 | x 62.5, y 11.5, w 1.5, h 2 | "9" | the grade as a number, the same size as the text |
| Front | Barcode, bottom left | x 3, y 15, w 17, h 2.5 | bars | "the certification number encoded in it" `[S25c]` |
| Front | Hologram logo, bottom centre | x 30, y 14.5, w 8.5, h 5.5 | a shield-shaped patch with the grader's logo in colour; it crosses the red bottom border and ends at the label's edge | the LightHouse logo `[S23]` |
| Front | Certificate number, bottom right | x 47.5, y 15, w 16.5, h 2 | 8 digits | the unique key |
| Back | Blue field | x 0.5, y 0, w 68, h 15.5 | dark navy | the grader's colour |
| Back | Stylised initials, left | x 5, y 4, w 16, h 6 | dark on dark, barely visible | "A second PSA logo with a UV pattern" `[S25c]` |
| Back | Hologram logo, top centre | x 28, y 0, w 13.5, h 11.5 | a shield-shaped patch hanging from the top edge | the LightHouse logo, "with no illumination this time" `[S25c]` |
| Back | QR code, right | x 49.5, y 1, w 13, h 13.5 | black modules on a white rounded square | opens the certificate record |
| Back | White strip | x 0, y 15.5, w 69.5, h 4.5 | white | carries the two fields below |
| Back | Barcode, in the strip | x 4, y 16.5, w 17, h 3 | bars | "The same barcode again" `[S25c]` |
| Back | Certificate number, in the strip | x 49, y 17, w 16.5, h 2 | the same 8 digits | the unique key, repeated |

The brush strokes of fugitive ink that `[S23]` describes behind the text cannot be made out at this resolution.
The front's fields sit where they sit on the older label, within about 2.5 mm. What changed is the patch (a
rectangle inside the field became a shield crossing the border), the top band (no initials) and the back.

**The 2017 label in words**, read directly in `[S23]` (26 June 2017):

| Side | Element | Where | What it does |
|---|---|---|---|
| Front | Red border | around the label | kept from the older label: "still features a red border, outlining the collectible's details" |
| Front | Fugitive-ink background | behind the label text | "the wave-like brush strokes of 'fugitive ink'" in place of "mere white"; the ink "will dissolve and wash away when exposed to cleaning chemicals" |
| Front | LightHouse logo | "lower center of the label's front" | "an 'on/off' illumination effect when rotated"; tilting left to right hides or reveals a stock-ticker text in the background pattern |
| Back | Blue field | "still spans the back of the label" | the grader's colour |
| Back | LightHouse logo | "large, centered" | flanked by a stylised "PSA" and a QR code |
| Back | UV logo | "lower left of the reverse" | under UV light it shows "additional smaller PSA logos" |
| Back | QR code | beside the central logo | opens the certificate record in the grader's verification app |
| Back | Fugitive ink | "the area below the blue background" | "Each label is adorned both front and back with this fugitive ink" |

**The grade.** Words and number travel together: GEM-MT 10, MINT 9, NM-MT 8, NM 7, EX-MT 6, EX 5, VG-EX 4, VG 3,
GOOD 2, FR 1.5, PR 1. Half points exist between 2 and 9; below 2 the only one is FR 1.5. Six qualifiers can follow a grade (OC, ST, PD, OF,
MK, MC, written like "Mint 9oc"). "AUTHENTIC" and "AUTHENTIC ALTERED" replace the number altogether. No sub-grades
are printed `[via S22]`.

**Label and holder generations** `[via S22: psacard.com articles]`, with `[S23]` for 2017:

| Date | Change |
|---|---|
| 1991 | "Since 1991, PSA has utilized a tamper-evident holder" |
| 12 Feb 2008 | Half-point grades; the grade number moves under the grade words on the right |
| 12 Nov 2013 | A new holder whose top piece "envelops the bottom"; the back of the label gets "a reflective hologram" in place of "the simple, silver foil stamp" |
| 14 Jun 2017 | The LightHouse label: "The front of the label still features a red border"; "fugitive ink" behind the label copy; the front's hologram "has been upgraded to proprietary Lighthouse" technology; a UV logo pattern and a QR code on the back |
| 1 Jan 2019 | The autograph-authentication service, after "20 years of using blue labels", moves to "red labels across the board" |
| 14 May 2024 | A new holder, starting with sports cards: a new polymer, "20% heavier", "no Mylar, no sleeve" |
| 19 Jun 2024 | A blue label for autograph-only items; red stays for item and grade |

**Security features as published** `[via S22: psacard.com/security]`. Front of the label: a "PSA LightHouse logo
with on/off illumination effect", "Classic PSA red trim connects to LightHouse", a "Fugitive ink graphic pattern to
prevent label washing". Back: a "PSA logo with UV logo pattern", the LightHouse logo, the fugitive ink, and a "QR
Code for instant access to Cert Verification". Holder: "Tamper-evident means that if someone does attempt to
violate the holder, it will leave some evidence".

**Holder as photographed.** About 80 x 137 mm on `[scan: slab_rc_psa1_example.png]`, where the whole holder is in
the picture (good to about 3 mm); `slab_rc_psa9_example.png` is cropped at the holder's edges and gives
81 x 135 mm. The card sits about 9 mm from each side (7.5 to 10), 37 to 40 mm below the holder's top edge and
about 10 mm above its bottom edge. Thickness is `[unknown]`.

**Not established.** The exact field list of the current label (the grader publishes none `[via S22]`; the tables
above are from photographs and one marketplace guide); the certificate number's length as a rule (eight digits
on the three labels seen and on every number of one sampled page `[via S22]`); any change after 2017.

### 6.2 BGS (Beckett)

**Label as seen** on `[scan: slab_avc_yzerman-black-label.png]` (475 x 739 px), checked against
`[scan: slab_avc_lebron-pristine.png]`, `[scan: slab_avc_subgrades-beckett.png]` and, on a Pokémon card with its
back, `[scan: slab_rc_beckett_example.png]` (700 x 512 px). The label is about 58 x 17 mm on the first photograph
and about 54 x 16 mm on the last, and does not span the holder: "A label will run partially across the top of the
holder" `[via S22: Beckett FAQ, capture of 26 March 2025]`. On the Pokémon slab it starts about 10.5 mm right of
the card's left edge, ends about 1.5 mm past the card's right edge, and its bottom edge is about 12.5 mm above
the card. To its left sits a "B" emblem in a laurel wreath with the company name under it: "The Beckett logo
etched straight into the plastic case" `[S25]`. On the Pokémon slab the emblem is about 9.5 mm wide and 8 mm
tall, centred about 8 mm left of the label, and the name under it is about 13 mm wide; both show mirrored from
the back, so they are in the case and not on the label
`[scan: crops/grid_rc_bgs_front_top.png, crops/grid_rc_bgs_back_top.png]`. The black label carries light type; the
gold and silver labels are brushed metallic fields with black type `[scan: crops/bgs_label_zoom.png]`. An inner
sleeve is visible around the card. The holder measures about 85 x 139 mm on the first photograph (good to about
4 mm) and about 86 x 132 mm on the Pokémon photograph, which is cropped at the holder's edges: the two disagree
in height by 7 mm.

| Field | Box on the label | Text seen | Encodes |
|---|---|---|---|
| Set line, top left | x 2, y 2, w 23, h 2 | "1984-85 O-PEE-CHEE" | year and issue. The gold example has three description lines (issue, subset, then number and subject) |
| Number and subject, second line | x 2, y 4, w 23, h 2.5 | "#67" and the subject's name | collector number, subject |
| Sub-grade grid, lower left: 2 x 2 | row 1 at y 11, row 2 at y 14; words from x 2 and x 21; values at x 16 and x 32 | CENTERING 10, CORNERS 10; EDGES 10, SURFACE 10 | four component grades. The overall grade is worked out from "the 4 sub grades on the front label of the card holder" `[via S22]` |
| Overall grade, right, large | x 45, y 1, w 8, h 8 | "10" | the grade as a number, about 8 mm tall: the largest element on this label |
| Grade word, under the numeral | x 43, y 10.5, w 11, h 2 | "PRISTINE" ("MINT" on the silver example) | the grade as a word |
| Serial number, bottom right | x 42, y 13.5, w 14, h 2.5 | 10 digits | the unique key to the grader's record |

"Each label will feature the set name, the grade and a specific id and a bar coded serial number" `[via S22]`. No
barcode is visible on the front of the four labels seen or on the one back seen; where it sits is `[unknown]`.

The same fields on the Pokémon slab (silver label, grade 9), from its own top-left corner: four description lines
at x 3, from y 0.5 to y 9 (year and issue over two lines, the card's name, then the name the card prints as its
illustrator; no "#" number); the sub-grade grid with rows at y 10 and y 12.5, words from x 3 and x 22, values at
x 15.5 and x 33 (9, 9, 9.5, 9.5); the numeral "9" at x 44, y 1, 4 mm wide and 6 mm tall; "MINT" under it at
y 8.5; ten digits at x 39.5, y 11, w 12.5. The layout is that of the table; boxes differ from it by up to 2.5 mm,
in line with the 7% difference in the label's measured size between the two photographs.

**Sub-grades are optional.** "Some card labels will not include these subgrades if they weren't included in the
card submission package" `[S25]`.

**Back of the label** on `[scan: slab_rc_beckett_example.png]`: a silver field in the same place and of the same
size (about 53 x 16 mm), with a two-line slogan in small capitals over a line that holds the emblem and the
grading service's name. The guide lists the same: the etched logo seen in reverse, "The company's motto ... with
a trademark" and "A full horizontal version of the Beckett logo on the bottom" `[S25]`. No number, barcode or QR
code is on the back.

**The scale.** Half points, from "Poor 1" to "Pristine 10" in the archived scale of 3 May 2026. The top is
Pristine 10; Gem Mint is 9.5; there is no "Gem Mint 10" `[via S22]`.

**Label colours.**

| Colour | Meaning | Evidence |
|---|---|---|
| Black, light type | Pristine 10 with all four sub-grades at 10. "Starting today, each card that reaches this quad-10 level will receive a special black label", 28 November 2014; modern cards only | `[via S22: Beckett post]`; seen on `slab_avc_yzerman-black-label.png` (10, 10, 10, 10) |
| Gold | "lesser 10s and 9.5s (Gem Mints) will be printed on gold"; a gold-label 10 has "three 10s and a 9.5" | `[S25]`; seen on `slab_avc_lebron-pristine.png` (10, 10, 9.5, 10) |
| Silver | "everything 9 (mint) and below will be silver" | `[S25]`, same in `[S26]`; seen on `slab_avc_subgrades-beckett.png` (9 MINT; 8.5, 9.5, 9, 9.5) |
| White | An older company page gave silver to 8.5 to 9 and white to lower grades | `[snippet]`; conflicts with the row above; not resolved |

How firm the colour table is. The grader's own archived pages, as read by `[S22]`, describe the black label only:
gold appears there in one reader comment of 29 November 2014 ("BGS 9.5's and 10's will always be Gold") and silver
not at all. The gold and silver rows rest on secondary sites. One of them gives the grader's "published label key"
as of April 2026 as three colours (black; gold for "Pristine 10 and Gem Mint 9.5"; silver for "all other grades")
and warns that older slabs have "different label styling" `[S26]`. `[S22]` found the grader's site offline in
autumn 2026 and read it from archive captures, each named by its date.

A secondary guide lists the label's content as the overall grade, the four subgrades, "Card details (year, set,
player name, etc.)" and "A unique certification number" `[S26]`: the same fields as measured above.

Sister services exist for vintage cards (BVG; "1980 and older" in the grader's 2014 post `[via S22]`) and for a
cheaper tier (BCCG) `[S25]`; not studied.

**Holder** `[S26]`, secondary: "ultrasonically welded to be tamper-proof and water-resistant, with a sealed
archival inner sleeve" (a sleeve is visible on the black-label photograph).

### 6.3 CGC

**Label as pictured** on `[scan: slab_cgc_2023_gemmint10_pokemon.png]` (standard label) and
`[scan: slab_cgc_2023_pristine10_pokemon.png]` (Pristine 10 label): the two pictures of a slabbed Pokémon card in
the grader's announcements of the 2023 label `[S24]`. Each is 400 px wide and looks like a rendering, not a
photograph. The card inside is a Pokémon card, so the card itself sets the scale: 5.0 px/mm, boxes good to about
1 mm `[scan: crops/mm_cgc_labels.png]`.

The label is a black rectangle of about 63 x 25.5 mm, the same width as the card, centred above it with a gap of
about 6 mm. Positions are from the label's top-left corner.

| Field | Box on the label | Seen | Encodes |
|---|---|---|---|
| Header band | x 0, y 0, w 63, h 5.5 | black | the brand row |
| Logo patch, header left | x 0.5, y 0.5, w 13.5, h 5 | the grader's emblem and initials in white on a dark blue patterned patch | the grader, and a security mark: "A holographic version of the CGC logo on the top left" `[S25b]` |
| Company name, header right | x 26, y 2, w 34, h 2 | white capitals, right-aligned | the grader, spelled out |
| Inner panel | x 2, y 6, w 59, h 17.5, rounded corners | white shading to silver on the standard label; gold on the Pristine 10 label | the class of grade, by colour |
| Description, four lines | x 4, y 7.5, w up to 35, h 11.5; type about 2 mm tall | line 1 the card's name; line 2 the game, the year in brackets, and the language when it is not English; line 3 the set, the edition and the collector number ("Base Set - 1st Edition - 4/102"); line 4 the variety ("Holo"). On the second card lines 3 and 4 name the issuer and the occasion instead | the card's identity in the grader's words |
| Barcode | x 3.5, y 20.3, w 20, h 2 | bars | machine-readable certificate number |
| Certificate number | x 25.5, y 20.5, w 13, h 1.8 | 13 digits on both pictures | the unique key |
| Divider (standard label) | vertical rule at x 46.7, from y 9.5 to y 20 | thin black line | separates identity from judgement |
| Grade word (standard label) | x 49, y 10, w 9.5, h 1.3 | "GEM MINT" in small capitals | the grade as words |
| Grade numeral (standard label) | x 50, y 12.5, w 8, h 7.5 | "10" in black | the grade as a number |
| Grade box (Pristine 10 label) | x 44, y 5.5, w 17.5, h 18.5 | a black rounded square with a gold outline that breaks out of the gold panel | the top grade as a separate object |
| Grade word (Pristine 10 label) | x 47, y 7.3, w 11.5, h 2 | "PRISTINE" in gold | the grade as words |
| Grade numeral (Pristine 10 label) | x 47, y 10.5, w 11.5, h 11.5 | "10" in gold: the largest element on any label measured | the grade as a number |

The same pictures are cropped to the holder, which measures about 80 x 135 mm at the card's scale (good to about
2 mm; a picture, not a specification): top margin about 8 mm, label 25.5, gap 6, card 88, bottom margin about 8;
side margins about 8. The front shows no sub-grades and no QR code.

**The same label on a photographed slab**, front and back: `[scan: slab_rc_cgc_example.png]` (700 x 512 px,
3.6 px/mm) `[scan: crops/grid_rc_cgc_front_top.png, crops/grid_rc_cgc_back_top.png]`. Every front field sits
within about 1.5 mm of the table above: a black label of about 63 x 26 mm, the white panel, four description
lines (here "Base Set - 1st Ed. - 4/102" on the third), the barcode, the divider, "GEM MINT" and a numeral 8 mm
tall. The certificate number has ten digits. The logo at the header's left shows a coloured sheen.

| Back field | Box on the back of the label | Seen | Encodes |
|---|---|---|---|
| Ground | x 0, y 0, w 63.5, h 25 | plain white | nothing |
| Hologram patch | x 3.5, y 3, w 19.5, h 18, rounded corners | a dark iridescent square with the grader's emblem and initials and a line of small type | "A holographic security label with the CGC logo and verification website" `[S25b]` |
| QR code | x 25.5, y 7, w 10.5, h 10.5 | black modules | "leads to the Cert Verification database" `[S25b]` |
| Right half | from x 37 to x 63 | blank on this photograph | the guide lists "The score again on the right" `[S25b]`; it is not visible here |

The holder on this photograph measures about 80 x 135 mm, with a raised clear rim and rounded corners, as in the
grader's picture.

One guide describes the earlier label colours ("blue for 'universal' items, green for 'qualified' ..., yellow
for its autographed 'signature series' ... and gold for certain items CGC considers 'pedigree'") and dates the
plain label to 2022 `[S25b]`; the grader's own announcement of it is dated 20 June 2023 `[S24]`.

What the grader says in text:

- **Current label (announced 20 June 2023)** `[S24]`, read directly: "a sleek new label that puts the spotlight
  where it should be — on the cards. Without distracting colors or design elements, the label provides a detailed
  description of the card, along with its grade, its unique CGC certification number and a QR code to facilitate
  quick verification."
- **Gold label**: "a lux, gold label worthy of the chase grade — Pristine 10" `[S24]`.
- **Scale**: "an industry-standard 10-point grading scale topped by a Gem Mint 10 and, for the best of the best, a
  Pristine 10"; cards "previously graded Gem Mint 9.5 are exactly equivalent to Gem Mint 10"; "The Perfect 10
  grade ... will no longer be assigned" `[S24]`. The current scale has a "Mint+ 9.5" below Gem Mint 10
  `[via S22]`.
- **Sub-grades**: "Sub-Grades will also no longer be offered ... fewer than 5% of submissions included a request
  for Sub-Grades" `[S24]`. Before 2023 they were printed on request `[via S22]`.
- **Other label colours**: yellow is "the iconic yellow color of the CGC Signature Series brand" `[S24]`; "Grade is
  NOT guaranteed for cards encapsulated with CGC's green Qualified Grade Label" `[via S22]`.
- **Words in place of a number**: "Authentic AU", "Authentic Altered AA" ("CGC Cards will print Authentic Altered
  in the grade box"), "Authentic ART" `[via S22]`.
- **Back of the label**: the holder article of 13 July 2020 says "On the back of the label, a unique
  certification number identifies a card". The current holder page says "On the back of the label, a QR code
  enables you to quickly look up a card and its images on the CGC Cards website" and names the certification
  number and barcode without saying which side they are on `[via S22]`. On the photographed slab with the 2023
  label the back shows the hologram patch and the QR code and no number in digits; the number and the barcode
  are on the front.
- **Certificate number**: no format is published on the pages read; ten digits in the one example found
  `[via S22]` and on the photographed slab; 13 digits on the two announcement pictures, which may be samples.
- **Security**: "the CGC Cards label features microprinting, UV ink, holographic foil and a unique certification
  number and barcode"; the case is "ultrasonically-welded" and "resists impacts and tampering" `[via S22]`.
- **Holder**: takes cards up to 2-5/8 x 3-3/4 inches (6.6 x 9.5 cm) and 7.25 mm thick; "holders stack perfectly"
  with the two predecessor brands' holders `[S24]`.

### 6.4 The three side by side

| Element | PSA | BGS | CGC |
|---|---|---|---|
| Label position | full width, top | part width, top right; emblem at left | card width, top, centred |
| Identity text | 2 or 3 lines left: year and issue; subject; variety | 2 to 4 lines left: issue; subset; number and subject | 4 lines left: name; game (year) and language; set, edition, number; variety |
| Collector number | right of line 1, with "#" | in the subject line, with "#" | end of line 3, as printed on the card ("4/102") |
| Grade as number | right, under the words, same size as the text (2 to 3 mm) | right, 6 to 8 mm tall | right, under the word: 7.5 to 8 mm, or 11.5 mm in its own box for Pristine 10 |
| Grade as words | yes, abbreviated (GEM MT) | yes, in full (PRISTINE, MINT) | yes (Gem Mint, Pristine) |
| Sub-grades | none | four, in a 2 x 2 grid on the front, when the submission included them `[S25]` | none since 2023 |
| Unique number | 8 digits on three labels, bottom right of the front; repeated on the back of the 2017 label | 10 digits on four labels, bottom right of the front | bottom of the front beside the barcode: 10 digits on the photographed slab and in one example `[via S22]`, 13 in the grader's pictures; on the back of the 2020 label |
| Machine code | barcode bottom left of the front; on the 2017 label a barcode and a QR code on the back as well | "bar coded serial number" `[via S22]`; none visible on the fronts or the back seen | barcode bottom left of the front; QR code on the back |
| Hologram | front, lower centre: a small rectangle before 2017, a shield crossing the border since; back, top centre | none seen on the label | front, the logo at the header's left; back, a patch of about 19.5 x 18 mm |
| Back of the label | navy field with hologram logo, initials and QR code; white strip with barcode and number | silver field with a slogan and the service's name | white field with a hologram patch and a QR code |
| Label colour means | red: card and grade; blue: autograph only | black, gold, silver: grade tier | plain: standard; gold: Pristine 10; yellow: signature series; green: qualified grade |
| No-number outcomes | AUTHENTIC, AUTHENTIC ALTERED | `[unknown]` | Authentic, Authentic Altered, in the grade box |
| Holder | sonically sealed, tamper-evident; no inner sleeve since 2024 | welded; inner sleeve | ultrasonically welded |
| Dimensions | about 80 x 137 mm on one photograph of the whole holder | about 85 x 132 to 139 mm on two photographs | about 80 x 135 mm in the grader's picture and on one photograph |

Holder dimensions published by one hobby site contradict each other between its own pages `[S28]`; they are treated as
unknown.

### 6.5 What a slab label is, as a data structure

`[inference]` from 6.1 to 6.4:

1. **An identity line** that re-states the card in the grader's own vocabulary: year, issue, number, subject,
   variety. It duplicates what the card prints, normalised, and the names are the grader's: one grader files the
   first Pokémon set as "1999 Pokemon Game", so "the label's set text is not the printed set name" `[via S22]`.
2. **A judgement** in two redundant forms, a word and a number, sometimes with its components (sub-grades). On
   two of the three labels the numeral is the largest element (6 to 8 mm at BGS; 7.5 to 11.5 mm at CGC); on the
   PSA label it is the size of the text (2 to 3 mm).
3. **A key**: one unique number per copy, printed in digits and, on two of the three labels, again as a machine
   code (a barcode on the front, a QR code on the back). It joins the object to a record that lives elsewhere
   (verification page, population count, images).
4. **A class colour**: the label's colour says which class of judgement this is before any text is read.
5. **Words where a number would lie.** When no numeric grade applies, two of the three graders print a word in
   the grade's place and leave the number out. This is the precedent for a label that says a card is ungraded
   without inventing a number.
6. **Two faces with two jobs.** The front carries what a person reads: identity, judgement, key. The back carries
   what proves the label and reaches the record: a hologram and a QR code on two of the three, the key again on
   one, and only the brand on the third.

---
