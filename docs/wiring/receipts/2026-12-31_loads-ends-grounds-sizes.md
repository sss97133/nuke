---
change_type: substrate_correction
scope: the K5's harness rows (plugs, wires, wire ends, power boxes and their outputs, points, branches, parts, decisions), entered from one chat
unknowns: []
---

# Loads, wire ends, grounds and cable sizes of the whole truck

One chat worked through the harness on 30 and 31 December 2026 and wrote 4,673 single changes, each with the value it found, the value it becomes, its
source and the reason. They are entered in one step by `chat_changes_enter` (migration `20261231143500_agent_chat_changes.sql`) and can be taken back in one
step. From then on the rows lead: `k5_registry.json` is the older list, and `load_map_rows.py` stops instead of loading it over them.

Execution unknowns: none. What is not known is entered as not known (null, or an open point in `wiring_design_issues`) and is listed below.

## What changes

| rows | set | added | retired | live before | live after |
|---|---|---|---|---|---|
| plugs, `harness_endpoints` | 77 | 47 | 75 | 261 | 233 |
| wires, `vehicle_custom_circuits` | 362 | 82 | 175 | 554 | 461 |
| wire ends, `wire_termination_specs` | 477 | 358 | 269 | 999 | 1,088 |
| box outputs, `pdm_channels` | 45 | 17 | 0 | 45 | 62 |
| parts, `vehicle_build_manifest` | 107 | 1 | 0 | 141 | 142 |
| decisions, `wiring_decisions` | 52 | 13 | 4 | 70 | 79 |
| points, `harness_topology_nodes` | 1 | 0 | 4 | 175 | 171 |
| branches, `vehicle_harness_landmarks` | 2 | 1 | 8 | 206 | 199 |

Also one box (`pdm_units`), the 72 pins of the PDM32 (`device_pin_maps`), 35 library parts, 14 open points and the list of 56 splices. Five plugs of the 47 are
retired rows that come back. Everything derived from these rows (wire pieces, nets, routes, planned lengths, protection) is worked out again in the same step.

## Whose decisions these are

- **The owner's stand.** Grounds run in the looms (27 September). The box does the switching: "whats the point of having a pdm if you dont use it"
  (24 September). Two batteries, an amplifier and woofers (25 and 27 September). Only Tefzel (11 May). One 61-pin plug at the fuse-box hole (29 September,
  relayed word for word, so T2). None of the decisions that hold these is retired or changed.
- **The rest is engineering, trust T3.** Seven points of this design come from the note that closes the order session of 26 October 2026. That note is the
  agent's; the owner did not sign it. They are entered with that source, and where one of them went against the owner's words the design follows the owner.
- **Parts are the system's to pick** (27 September: "you can choose the parts ... i can tell u to replace later"): the battery and the starter below.

## What the plan says now

- **Loads.** Every load sits on an output inside that output's limit and every switch has an input. Limit = 1.25 × the load, at most 0.85 of what the
  thinnest wire carries (MoTeC PDM manual pp. 6, 24, 42, 48); 17 wires do not meet that yet, see Checks. The engine computer
  moves from cab output 24, set to 1 A, to output 2, set to 12 A; the radio
  and the door locks move from 8 A outputs to 20 A ones; the headlamps move to the engine box; the coils are two banks on two outputs. The engine box is the
  sealed PDM32 in place of the PDM15.
- **Relays only where a box output cannot do the job.** Four pairs that turn a motor both ways (both door windows, tailgate window, door locks) and eight
  single ones: radiator fan, blower high and M2, wiper run and high, battery switch open and close, rear power point. Each reason stands with its number and
  page in `wiring_decisions` `k5-switch-signals-decided`. The weakest is blower M2: its current has not been measured.
- **Parking brake on its own 10 A fuse** at the cab stud. The kit wants battery power and does not work with the ignition on (E-Stopp ESK001 p. 1 step 5, p. 2
  lead G); the box keeps at most four outputs on with the key off and all four are taken (manual p. 24).
- **Crank sensor.** Supply on A, ground on B, signal on C (GM 19171935 sheet 6, GM 19435339 sheets 9 and 10). The rows had supply and signal the other way
  round. Crank, cam and knock take terminal 12084200 with seal 12048087, not 12110847 (Delphi Metri-Pack 150 catalog pp. 66, 84).
- **Grounds return in the loom.** Every load lands on an insulated stud or bar nearby, and a wire in the loom takes each of these points back to battery
  negative. Body, frame and engine are bonded once each; body and frame carry no load. The engine computer and the coils stay grounded on the cylinder heads,
  as their maker asks, and the starter and the alternator return through the block.

| return | from and to | AWG | amps together for long | carries |
|---|---|---|---|---|
| GND_FRONT_L | front left to front right | 10 | 14 | 37 |
| GND_FRONT | front right to battery negative | 6 | 53 | 75 |
| GND_FW_L | firewall, driver side to passenger side | 6 | 49 | 75 |
| GND_FW | firewall to battery negative | 4 | 73 | 100 |
| GND_KICK_L, GND_KICK_R | kick panels to the dash bar | 10 | 15, 20 | 37 |
| GND_RET_REAR | rear bar to the dash bar | 6 (was 10) | 48 | 75 |
| GND_RET_CAB | dash bar to battery negative | 2 | 95; 145 with everything on | 200 |

  Studs Blue Sea 2103, bars Blue Sea 2301 and 2019. Four rings to a stud is common practice and an assumption, not a maker's rule.
- **Two stages.** First: one battery, and the radio drives the speakers. Second: the YellowTop with its charger, the amplifier and the woofers. Their 16 wires
  stay in the design, and a second bar at the battery comes with them.
- **Runs.** Fifteen named runs. Each wire's run is in `routing_description`: these are planned runs, not measured ones.
- **Wire sizes.** 51 wires change size, most because they sit on another output or pin now. 39 circuits were checked against 0.42 V there and back (0.50 V
  while starting), which moved seven of them: tailgate feed 14 → 12, the two backup lights 22 → 18, mirror trigger 20 → 22, parking brake 16 → 14, radio
  ground 18 → 14, body strap 8 → 2 AWG. Over the limit and left so: the tailgate window (0.85 V alone, it runs for seconds) and the backup lights (0.44 V).
- **Main cables.** Single 2 AWG battery cable, 1/0 at the alternator: a 200 A fuse needs 235 A of cable; 2 AWG carries 200 A in the engine space, 1/0
  carries 271 A (33 CFR 183.425 Table 5 × 0.89). Everything else stays Tefzel.
- **Battery and starter.** Odyssey ODX-AGM34M (34M-PC1500) and Powermaster 9509. The room in the battery tray is not measured, and the maker publishes no
  cranking current: the cables are sized for 200 A, an assumption.
- **The plan of April leaves.** 136 of its 137 wires go; 129 of them were not Tefzel. The antenna lead stays, it is a ready-made cable.

## Decisions

Added at T3: one battery in the first stage; wire type; switches and relays; grounds; named runs; audio in the first stage; rear power point; the sealed PDM32
(engineering call of 30 September); where the engine computer mounts; the 12-way plug at the doors; the battery; the starter. Added at T2: the one 61-pin plug.
Replaced by one of these: `k5-body-firewall-crossing-decided`, `k5-second-pdm-decided`, and `k5-m130-location` and `opt-dpass12`, which were open.
51 options that nobody needs for the first stage are marked `deferred`. Three stay open and are the owner's: power windows, power locks, tailgate motor.

## Parts records put right

- Bought only with a paper, an order or a photo of this truck. The injectors by their flow test, the E-Stopp kit, the fuel pump and the sender by their
  papers, the intake and the throttle body by photos, the compressor, the blower motor and the pedal by paid orders on the car's own record.
- Intake: **Holley 300-129**. The number is cast into it (photo `c1062a55-66b9-4d23-bace-0a036f75c462`); a receipt line says the same. Section 1 of the state
  file said 300-131.
- Injector plugs: **EV1**, not EV6 (photo `950203fe-7a5a-4ac7-9927-191f2df61fba`, four on the driver side).
- Booster: Gen 1, 1037123-00-B (photo of its label).

## Not known, and entered that way

- 408 of 566 wire pieces have a route in the model and 472 a planned length. The places of the ground studs are not measured, and GND_RET_CAB, GND_FW and
  GND_FW_L get their length on the truck. The rest stays empty.
- 107 wire ends of the engine-start set lack only the strip length, which the maker does not print. 131 wait for a part.
- No maker's figure for the starter solenoid, coils, horn, washer, blower, booster wake, transmission computer, camera and parking brake lead.
- The starter that was marked as bought has no paper: its mark goes to unknown.
- The transmission harness is tagged revision 006, the drawing in use is 009. The radiator wore a shroud with two fan openings, the design has one fan. A
  sensor already sits in the driver-side head. Two newer coils carry a number with no match on file.

## Checks

- Every value found was compared with the live row. If one of them has changed by the time of entering, nothing is entered.
- Every ground point was followed back to battery negative by a script that reads only the finished rows: each has a way back by wire.
- All 72 pins of the PDM32 were compared with the maker's pin table by a second script that shares nothing with the first: 72 the same.
- No scoreboard count that must be 0 may rise, and no live row may name a row that stepped back.
- The database's own evaluator (`harness_model_compute`) was run on the copy. On the rows of before it repeats its live result, 10,174 checks. On the rows
  of after: failed checks 2 → 0, wires with an end on no piece 33 → 6, pieces with a loose link 15 → 4, pieces without a planned length 26 → 94.
- The wiring page was opened with the rows of after: every wire has both ends on a connection point.
- Entered and taken back on a private copy of the truck's rows: the way back restores every row; two port plugs keep the point they were missing.
- **17 wires sit behind more current than they carry.** Every fed wire was held against the maker's table afterwards (p. 48, engine space at 100 °C):
  eight coil leads (18 AWG, 9 A, limit 10 A), eight injector leads (20 AWG, 6 A; three outputs of 4 A together feed one rail) and the start lead at the
  box (16 AWG, 12 A, limit 20 A). They are entered as designed; a second, small list with its own receipt changes them.
- **What falls:** ends keyed to a numbered hole 308 → 258, routed pieces 443 → 408, planned lengths 637 → 472, ends with a cited page of their own 88 → 77: new
  wires start without them. The rule checks R8 to R14 were run on the older list; 459 of the 461 wires carry no result of them until they run on the rows.
- No name, price, address or order number stands in a value or a source that becomes public.

Keeps `2026-09-27_owner-reply-grounds-isolator-batteries-dakota.md` and gives its zones a stud each and their sizes. The rows of section 1 of
`K5_WIRING_STATE.md` that this changes are marked there.
