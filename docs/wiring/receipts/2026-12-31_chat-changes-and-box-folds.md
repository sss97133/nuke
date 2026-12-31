---
change_type: data_model
scope: how a chat's changes get into a car's harness rows and out again, and how the derived rows are worked out; no harness row changes with this
unknowns: []
---

# One way in and one way back for what a chat changes on a harness

**Before.** The only way from a chat's findings into the harness rows was `docs/wiring/calc-data/load_map_rows.py`: some twenty calls from a list in the
repository. A run that broke off left the harness half changed, no row named the chat it came from, and nothing could be undone.

**Now** (`supabase/migrations/20261231143500_agent_chat_changes.sql`)

- A chat's list lands as proposals, one line per row and value: what it was, what it becomes, the source, the reason. It is rehearsed, entered as one step
  and taken back as one step. A line whose found value has changed since stops the whole step.
- A part is called bought or installed only with a paper, a receipt, a photo or an observation of that car.
- A decision at trust T1 is the owner's own (`20260927030100_wiring_map_typed_rows.sql`). A line that adds one, changes one that is decided or sets one aside
  names the message in which the owner said so, or a paper or photo of the car. An agent's note about what the owner wants does not do.
- No scoreboard count that must be 0 may rise, and no live row may name a row that stepped back.
- `load_map_rows.py` stops once a chat's changes are entered: from then on the rows lead and `k5_registry.json` is the older list.

**The derived rows** (`supabase/migrations/20261231143000_harness_boxes_by_unit.sql`)

- Which contact of which power box is an output comes from the car's own boxes and their pin tables (`v_harness_box_outputs`), not from two names in the code.
- Wire pieces, nets, routes, option links and citations step back with the rows they stood on. Several of these steps only ever added.

**Checks.** For the K5's rows of today the answers stay the same: 39 nets with a protection, 0 disagreements. Contracts:
`supabase/sql/test_harness_boxes_by_unit.sql` and `supabase/sql/test_agent_chat_changes.sql`, on an invented car. Single faults were planted in both
migrations and each was noticed. Both undo files bring the schema back exactly.
