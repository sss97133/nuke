---
change_type: data_model
scope: one reader, the function that puts a car's harness together for the wiring page and the evaluator; no harness row changes with this
unknowns: []
---

# A visitor can open the wiring manual again

**What was found.** On the wiring page of the one car with a whole harness, "Read the manual" stayed on "Reading the physical wiring model" for a visitor (pictures of 2026-12-31
08:13 and 09:07 UTC). The page asks `harness_source_workspace`, which asks `harness_model_inputs`; signed out, four calls of four ran into the 15 s limit at 10:12 UTC. Run as the
owner of the tables the same function takes under 2 s, so nothing that runs as the owner had shown it.

**Why.** The function takes ids out of JSON and joins them back to their tables. Under row rules PostgreSQL may use a key's index only when the comparison leaks nothing, and reading a
value out of JSON does not count as such. So a visitor's call read the whole wire table again for each of 460 wires.

**What changes.** `supabase/migrations/20261231181500_harness_inputs_by_key.sql` looks each row up by its key, one small query per row. On a copy with the live row rules a visitor waits
0.25 s in place of 3.0 s today, and in place of 5.4 s with the next design entered. The answer is the same to the byte, for the owner and for a visitor.

**What stays.** Row rules, grants and the contract of the answer. The body that ran live was in no migration; it is kept as the undo.

**Checks.** `supabase/sql/test_harness_inputs_by_key.sql`, on invented rows: the same answers as before for every car, the private one too, and no table read more than a few times over by
one visitor. 16 single faults were planted: 12 were noticed, and the other 4 cannot change an answer or a cost.
