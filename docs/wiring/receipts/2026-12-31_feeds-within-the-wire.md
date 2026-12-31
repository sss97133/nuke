---
change_type: design_revision
scope: feeds of the injectors, coils and starter solenoid at the engine-bay box; the fuse of every battery-side wire on its own row; how the wire check follows a fuse
amends: 2026-12-31_loads-ends-grounds-sizes
unknowns: []
---

# The feeds of injectors, coils and starter stay within their wire, and each fuse stands on its wire

**What was found.** The database's own check of 31 December 2026 (receipt `2026-12-31_wire-checks-in-the-database`) names 17 wires that hang behind more current than their gauge
carries. The maker of the boxes: "The wire used must be capable of carrying the current specified in the maximum current setting" (MoTeC PDM User Manual PN63029, October 2021,
p. 25); the figures below are its table for M22759/16 at 100 °C (p. 48).

| wires | before | the wire carries | now |
|---|---|---|---|
| `INJ1_PWR` to `INJ8_PWR`, 20 AWG | outputs 11, 12 and 13 of the PDM32 side by side, 12 A together | 6 A | two banks of four, each on an output of its own at 6 A: injectors 1-3-5-7 on output 11 (`INJ_PWR`), 2-4-6-8 on output 12 (`INJ_PWR_B`), 20 AWG from the box to the injector; output 13 is free |
| `COIL1_PWR` to `COIL8_PWR`, 18 AWG | outputs 2 and 6 at 10 A, one bank each | 9 A | both at 9 A |
| `START_TRIG_PT1`, 16 AWG | output 1 at 20 A | 12 A | 12 A |

**Why the limit is the whole figure of the wire.** The amended receipt says "at most 0.85 of what the thinnest wire carries". That factor is build policy without a source for a DC
circuit (canon chapter 17, §17.1.3). The maker sets the limit to the wire's rating: "use a wire that is rated at 8 ampere and set the maximum current to 8 ampere to give a clear
margin" (p. 25), and warns that a limit close to what the device draws "could result in an inadvertent shutdown". These five outputs follow the maker. At 0.85 the injectors of a
bank would have 5 A for the 4.45 A they draw when all four are open.

- **Injectors.** 8.9 A for all eight Siemens Deka 650 cc injectors when all are open (row of output 11 before this change), so 4.45 A a bank. If one output fails, four injectors stop and not all eight.
- **Coils.** No maker publishes the current of these coils. The estimate on the row stays (about 3 A on average a bank, peak about 8 A, p. 11). To be read at the highest engine speed, as p. 11 asks.
- **Starter.** No thicker wire goes in: the box's contact there (38943-16) takes 20 to 16 AWG. The solenoid's current is not published. By the maker's trip curve (p. 39, read by eye) the
  box then holds 20 A for about 12 s, 24 A for about 8 s and 40 A for about 2 s. To be read at the first cranking. If it trips, the maker allows two 20 A outputs side by side for a starter solenoid (p. 11).

**Each fuse on its wire.** 42 wires on the battery side stayed open because no fuse was recorded for them. Where one stood in the words of a plug or a note, the wire's row now carries it (`fuse_type`,
`fuse_rating_amps`), with the row it was read from as source: at the distribution bar MEGA 200 (`59`), 125 (`PDM_BPOS`) and 80 (`PDM32_BPOS`), MIDI 40 (`52`, `FAN_FEED`, `RPP_FEED`), 30
(`BLW_FEED`) and 60 (`DCDC_IN`); MIDI 60 at the YellowTop (`32`); six in-line holders and the three ways of the rear fuse block. The lead of a holder itself has no fuse before it, and its row says so.
No fuse was chosen or changed by this.

**How the check follows a fuse.** `supabase/migrations/20261231213000_harness_wire_fuses.sql`:

- `vehicle_custom_circuits.fuse_type` and `fuse_rating_amps` are open to a chat's change list.
- The rule took the distribution bar and everything on it for one wire net, so one cable without a fuse left every feed open, also those behind a fuse of their own. The net is now cut at
  each battery post, stud and fuse, and a wire answers for the fuse it hangs behind, through splices and relays.
- The maker's table is for Tefzel wire. A battery cable is no longer judged by it: it stays open until its own maker's figure is on file.

**Also in the list** (141 lines, entered with `scripts/agent-chats/changes.mjs`): the Blue Sea 7700 is filed as the relay it is and not as a source of current (its two studs are rows of their
own); the posts of the amplifier block are named + and −; four wires get the section their neighbours have. The decision `k5-box-limits-within-the-wire-decided` stands at T3: it is an
engineering call of the system, not a word of the owner.

**What it says of this truck.** On a private copy of the live rows, before and after the list:

| | wires checked | right | open | wrong |
|---|---|---|---|---|
| before | 460 | 344 | 99 | 17 |
| after | 458 | 376 | 82 | 0 |

The eight coil wires and the starter lead are open, not right, because the current of coil and starter is not known. After the list the truck has 459 live wires, 233 plugs and 1,084 wire ends.

**What stays open, by rule.** Protected 18: no fuse is recorded for `3`, `6`, `63`, `ISO_OUT` and `DCDC_OUT` (the charger's maker asks for 60 A at that battery, Orion-Tr Smart manual p. 7,
figure 6; it belongs to the second stage); no maker's figure is on file for the battery cables `59` and `PDM_BPOS`; the table leaves out 8 and 10 AWG (11 wires behind a MIDI 30, a MIDI 40 or the
30 A way). Box output 27: the load is not known. Both ends 29: a contact is not known. Way through 12: the hole is not recorded. The two door-jamb switches (`DOOR-JAMB-L`, `DOOR-JAMB-R`) still have
one terminal and no ground wire. The receipt of the checks said that would go with this change. It does not: the driver's row calls it a factory pin switch that grounds through the body
(trust T3) and cites no paper or photo.

**What stays.** Bundling, voltage drop, measured lengths, crimps and the real route are not checked by this. The maker calls its table "an indication only".

**Checks.** `supabase/sql/test_harness_wire_checks.sql` goes on with a made-up stud bar: 30 more wires, each with the result and the words it has to get, among them two fuses that meet, a fuse
that meets a box output, a wire behind a relay, one with no shared contact, a battery cable, twisted and screened Tefzel and a wire of no recorded kind. 37 single mistakes were planted in the migration and
all were noticed. The two undo files are run one after the other and leave the first bodies. On the private copy the facts of the truck's wires take 156 ms in place of 151.
