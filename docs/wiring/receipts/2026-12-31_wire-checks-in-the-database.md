---
change_type: data_model
scope: the harness evaluator and what the wiring page says of each wire; no harness row changes with this
amends: 2026-12-31_loads-ends-grounds-sizes
unknowns: []
---

# The database checks every wire of a harness by itself

**What was found.** 459 of the 461 live wires carried no result of a check. The wiring page took RIGHT, WRONG and INCOMPLETE from `vehicle_custom_circuits.checks`, a column
that a script filled by hand from the older list, and every change of a wire empties it. The database has an evaluator (`harness_model_fold`) that reads the whole harness again
after each change and keeps its rules as rows. None of its 16 rules asked whether a wire is right.

**Why.** Skylar, 27 September 2026: "need to ensure all our wires are right". A result that waits for somebody to run a script cannot say so.

**What changes.** `supabase/migrations/20261231200000_harness_wire_checks.sql` gives the evaluator five more rules, each about one wire. Its result lands with the reason in words.

| rule | what it holds the wire against | source |
|---|---|---|
| Both ends | a plug and a known contact at each end; a shield tied to ground at one end passes | the wire, plug and wire-end rows |
| Pin fits | the maker's pin table, and what else is on the wire's net | `device_pin_maps`: MoTeC M1 ECU Hardware Tech Note p. 16 (M130); MoTeC PDM User Manual p. 39 (PDM30), pp. 41 and 42 (PDM32) |
| Box output | the output's load, limit and switch, what the output can give, and paralleled outputs of one kind | `pdm_channels`; MoTeC PDM User Manual p. 6 |
| Protected | what the box limit or the fuse lets through, against what the gauge carries | MoTeC PDM User Manual p. 25 ("The wire used must be capable of carrying the current specified in the maximum current setting") and the table on p. 48, read from the stored page |
| Way through | the plug, hole or grommet it names between two parts of the truck, the same contact on both halves, and the gauges that contact takes | `harness_topology_nodes`, `vehicle_harness_landmarks`, `connector_cavity_layouts` |

What is not recorded leaves a wire open. Only what contradicts itself fails. A wire a rule does not apply to gets no line of that rule. The page shows the count on its first
screen, all five lines on each wire's record, and the wires that fail or stay open under "What's still missing", to everyone. The old column stays, and the page does not read it any more.

**What it says of this truck.** Measured on a private copy of the rows entered on 31 December 2026: of 460 decided wires 344 pass every rule, 99 have a point that is not
settled, 17 go against a rule. The 17 are the ones the amended receipt names: `COIL1_PWR` to `COIL8_PWR` (18 AWG, 9 A, limit 10 A), `INJ1_PWR` to `INJ8_PWR` (20 AWG, 6 A, three
outputs of 4 A together) and `START_TRIG_PT1` (16 AWG, 12 A, limit 20 A). The change that mends them has its own receipt.

**Corrected in the amended receipt.** It says that every ground point has a way back to battery negative by wire. Two points filed as a ground have none: `COIL-GROUND-RINGS`, the
ring terminals on the cylinder heads (the amended receipt says the coils stay grounded there), and `DOOR-JAMB-L`, the driver's door-jamb switch. The row of that switch (trust T3) calls it a "factory pin
switch, grounds through the body" with one terminal. `DOOR-JAMB-R` is filed as a switch and not as a ground, so the search did not look at it; it has one terminal and no ground
wire either. Whether these two switches keep the body as their way back is not settled here. It goes with the change that mends the 17 wires.

**The rules run by hand until now.** `docs/wiring/calc-data/check_plug_ends.py` holds R8 to R15. Carried on: R8 ends in Both ends, R9 pin in Pin fits and Box output, R11 command in
Box output, R12 firewall in Way through, R15 protected in Protected. Not carried on: R10 (a device has every wire its signal needs), R13 (nothing contradicts a locked decision) and
R14 (the wire's row and the wire end name the same contact). For R14 the live rows were compared once on 31 December 2026. Of 920 sides 903 name a contact on the wire: 899 name the
same one at the wire end and none a different one. The other 4 are shields (`99s`, `101s`, `103s`, `104s`) that are cut back at the sensor, so there is no end. No rule keeps the two
together yet.

**Seen on the way.** 42 wires on the battery side stay open because no fuse is recorded for them: some have one that stands only in words, in a name or a note, and the main
cables have none and no row says why. The maker's table leaves out 8, 10 and 12 AWG and the 1/0 battery cable. A wire of such a size passes when the next thinner size in the
table would carry the current, and stays open otherwise.

**What stays.** The 16 rules on structure answer as before: on the copy all 11,936 of their results came out the same, and the new ones are 1,244 more. A run took 1.62 s
there in place of 1.38 s. The rating is for a single wire; the maker calls it "an indication only". Bundling, voltage drop, measured length, crimps and the real route are not checked by this.

**Checks.** `supabase/sql/test_harness_wire_checks.sql`: a made-up car with 61 wires, each with the result and the words it has to get, for the owner, for a visitor and for a private
car; every table a rule reads marks the harness as changed; the way back restores the old bodies.
73 single mistakes were planted in the migration and all were noticed. The whole migration was applied to a private copy with the live functions, the live row rules and the truck's rows:
a visitor's read takes 5 to 9 ms there. The page was opened on the live rows with that copy's answer, on a desk and a phone width, and without the function: then no wire shows
a verdict and the rest of the page stands.
