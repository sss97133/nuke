---
change_type: data_model
scope: two functions around the harness rows, what the evaluator is told about a change and what a chat's step counts as living rows; no harness row changes with this
unknowns: []
---

# One mark per step, and stored evaluations are history

**What was found.** The first rehearsal of a chat's changes on the live database (2026-12-31 09:24 UTC, 4,673 lines) changed nothing and stopped itself. It showed two faults in the
way the step is checked, none in the list:

- The step counts live rows that name a row which stepped back, and is undone when there are more than before. Twenty of the keys it followed belong to what the evaluator keeps.
  Each such row records one evaluation, or one sealed operating case, and names the plugs, wires and ends it looked at then.
- Every changed row told the evaluator again that the car had changed, some 9,700 times in one step. The rehearsal took 38.7 s of the 60 s one call has.

**What changes.**

- `supabase/migrations/20261231173000_harness_model_marks_once.sql`: `harness_model_signal` marks a car once in a transaction. After an evaluation, an error or a rolled back part the
  next change marks it again. On a copy, at the same load, entering takes about 10 s in place of 16 s, and taking back about 7 s in place of 20 s.
- `supabase/migrations/20261231173100_harness_stands_past_evaluations.sql`: `_harness_stands` leaves out the tables that hang, key by key, on `harness_model_evaluations` or
  `harness_operating_case_revisions`. A table whose own rows can step back is always counted.

**What stays.** The evaluator still works a changed car out anew after every step, and a sealed operating case whose wire or end stepped back is held by its own check
(`selected_piece_not_in_current_source`), as before.

**Checks.** `supabase/sql/test_harness_model_evaluation.sql`, the other contracts on its setup and `supabase/sql/test_agent_chat_changes.sql`, on invented rows. 17 single faults were
planted in the two functions and each was noticed. The undo files bring both functions back exactly.
