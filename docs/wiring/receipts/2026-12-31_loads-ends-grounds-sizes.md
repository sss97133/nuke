---
change_type: design_revision
scope: the K5's harness rows (plugs, wires, wire ends, power boxes and their outputs, points, branches, parts, decisions), entered from one chat
unknowns: []
---

# Loads, wire ends, grounds and cable sizes of the whole truck

One chat worked through the harness on 30 and 31 December 2026 and wrote 4,678 single changes, each with the value it found, the value it becomes, its
source and the reason. They are entered in one step by `chat_changes_enter` (migration `20261231143500_agent_chat_changes.sql`) and can be taken back in one
step. From then on the rows lead: `k5_registry.json` is the older list, and `load_map_rows.py` stops instead of loading it over them.

Execution unknowns: none. What is not known is entered as not known (null, or an open point in `wiring_design_issues`) and is listed below.

## What changes

| rows | set | added | retired | live before | live after |
|---|---|---|---|---|---|
| plugs, `harness_endpoints` | 76 | 49 | 77 | 261 | 233 |
| wires, `vehicle_custom_circuits` | 361 | 78 | 176 | 554 | 456 |
| wire ends, `wire_termination_specs` | 465 | 360 | 282 | 999 | 1,077 |
| box outputs, `pdm_channels` | 45 | 17 | 0 | 45 | 62 |
| parts, `vehicle_build_manifest` | 107 | 1 | 0 | 141 | 142 |
| decisions, `wiring_decisions` | 52 | 11 | 8 | 70 | 73 |
| points, `harness_topology_nodes` | 1 | 0 | 5 | 175 | 170 |
| branches, `vehicle_harness_landmarks` | 2 | 1 | 9 | 206 | 198 |

Also one box (`pdm_units`), the 72 pins of the PDM32 (`device_pin_maps`), 35 library parts, 14 open points and the list of 56 splices. Six plugs of the 49 are
retired rows that come back. Everything derived from these rows (wire pieces, nets, routes, planned lengths, protection) is worked out again in the same step.

## What the plan says now

- **Loads.** Every load sits on an output inside that output's limit and every switch has an input. Limit = 1.25 × the load, at most 0.85 of what the
  thinnest wire carries (MoTeC PDM manual pp. 6, 24, 42, 48). The engine computer moves from cab output 24, set to 1 A, to output 2, set to 12 A; the radio
  and the door locks move from 8 A outputs to 20 A ones; the headlamps move to the engine box; the coils are two banks on two outputs. The engine box is the
  sealed PDM32 in place of the PDM15.
- **Relays beside the load.** Windows, tailgate and locks (a pair each, they turn both ways), the wiper, the blower's two upper speeds, the radiator fan, the
  battery switch and the rear power point. The boxes only switch plus on or off (manual p. 1).
- **Parking brake on its own 10 A fuse** at the cab stud. The kit wants battery power and does not work with the ignition on (E-Stopp ESK001 p. 1 step 5, p. 2
  lead G); the box keeps at most four outputs on with the key off and all four are taken (manual p. 24).
- **Crank sensor.** Supply on A, ground on B, signal on C (GM 19171935 sheet 6, GM 19435339 sheets 9 and 10). The rows had supply and signal the other way
  round. Crank, cam and knock take terminal 12084200 with seal 12048087, not 12110847 (Delphi Metri-Pack 150 catalog pp. 66, 84).
- **Grounds.** Ten ground points at the loads instead of three banks fed by home runs. Every sensor ground, the coil grounds and the engine computer's own
  grounds stay where they were. Four rings to a stud face is common practice and an assumption, not a maker's rule.
- **Runs.** Fifteen named runs. Each wire's run is in `routing_description`: these are planned runs, not measured ones.
- **Wire sizes.** 52 wires change size, most because they sit on another output or pin now. At the end 39 circuits were checked against 0.42 V there and
  back (0.50 V while starting), which moved seven of them: tailgate feed 14 → 12, the two backup lights 22 → 18, mirror trigger 20 → 22, parking brake
  16 → 14, radio ground 18 → 14, body strap 8 → 2 AWG.
- **Main cables.** Single 2 AWG battery cable, 1/0 at the alternator: a 200 A fuse needs 235 A of cable; 2 AWG carries 200 A in the engine space, 1/0
  carries 271 A (33 CFR 183.425 Table 5 × 0.89). Everything else stays Tefzel.
- **The plan of April leaves.** 136 of its 137 wires go; 129 of them were not Tefzel. The antenna lead stays, it is a ready-made cable.

## Decisions

Added: the owner's seven calls of 26 October 2026 (one battery; which wire is battery cable and which is Tefzel; a relay beside the load where a box output does
not do; grounds at the load; named runs; the radio drives four speakers; the rear power point), the one 61-pin firewall plug of 29 September, and the sealed
PDM32 of 30 September. That last one is an engineering call at trust T3, and so are two more: where the engine computer mounts, and the 12-way plug at the doors.

Retired, because a later call replaces them: `k5-battery-decided`, `locked-pdm-replaces-relays`, `k5-amp-decided-jl`, `opt-aud`,
`k5-body-firewall-crossing-decided`, `k5-second-pdm-decided`; and `k5-m130-location` and `opt-dpass12`, which were open and are decided now.
51 options that nobody needs for the first build are marked `deferred`. Three stay open and are the owner's: power windows, power locks, tailgate motor.

## Parts records put right

- Bought only with a paper, an order or a photo of this truck. The injectors by their flow test, the E-Stopp kit, the fuel pump and the sender by their
  papers, the intake and the throttle body by photos, the compressor, the blower motor and the pedal by paid orders on the car's own record.
- Intake: **Holley 300-129**. The number is cast into it (photo `c1062a55-66b9-4d23-bace-0a036f75c462`); a receipt line says the same. Section 1 of the state
  file said 300-131.
- Injector plugs: **EV1**, not EV6 (photo `950203fe-7a5a-4ac7-9927-191f2df61fba`, four on the driver side).
- Booster: Gen 1, 1037123-00-B (photo of its label).

## Not known, and entered that way

- 395 of 561 wire pieces have a route in the model and 456 a planned length. The places of the nine ground studs are not measured. The rest stays empty.
- 107 wire ends of the engine-start set lack only the strip length, which the maker does not print. 131 wait for a part.
- No maker's figure for the starter solenoid, coils, horn, washer, blower, booster wake, transmission computer, camera and parking brake lead.
- Battery, starter and relays are candidates until bought. The starter that was marked as bought has no paper: its mark goes to unknown.
- Two connector tags disagree with their papers: the transmission harness is tagged revision 006, the drawing in use is 009.
- 16 wires for an amplifier stay in the rows and are not built: the radio drives the speakers.

## Checks

- Every value found was compared with the live row. If one of them has changed by the time of entering, nothing is entered.
- All 72 pins of the PDM32 were compared with the maker's pin table by a second script that shares nothing with the first: 72 the same.
- No scoreboard count that must be 0 may rise, and no live row may name a row that stepped back.
- The database's own evaluator (`harness_model_compute`) was run on the copy. On the rows of before it repeats its live result, 10,174 checks. On the rows
  of after: failed checks 2 → 0, wires with an end on no piece 33 → 5, pieces with a loose link 15 → 4, pieces without a planned length 26 → 105.
- The wiring page was opened with the rows of after: every wire has both ends on a connection point. It reads its lists in pages now; one answer of the API
  holds 1,000 rows, and the truck has 1,077 wire ends.
- Entered and taken back on a private copy of the truck's rows: the way back restores every row; two port plugs keep the point they were missing.
- No name, price, address or order number stands in a value or a source that becomes public.

Supersedes, for the points named above: `2026-09-27_owner-reply-grounds-isolator-batteries-dakota.md` (grounds, batteries) and rows of section 1 of
`K5_WIRING_STATE.md`, which are marked there.
