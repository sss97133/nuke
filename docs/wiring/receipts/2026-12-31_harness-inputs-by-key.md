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

**What changes.** `supabase/migrations/20261231181500_harness_inputs_by_key.sql` takes each id out of JSON first and then looks the row up by it, one small query per row. On a copy with
the live row rules, measured one after the other, a visitor waits 0.13 s in place of 1.5 s today, and in place of 2.8 s with the next design entered. The answer is the same to the byte,
for the owner and for a visitor.

**Seen on the way.** With the id taken out inside the lookup, PostgreSQL 17.6 (live) and 17.9 use the key's index and 17.12 reads the whole table again. The contract runs on 17.12, so it
noticed; the page would have stopped opening again with a later update of the database.

**What stays.** Row rules, grants and the contract of the answer. The body that ran live was in no migration; it is kept as the undo.

**Checks.** `supabase/sql/test_harness_inputs_by_key.sql`, on invented rows: the same answers as before for every car, the private one too, and no table read more than a few times over by
one visitor. 24 single changes were planted on PostgreSQL 17.12: 14 were noticed, among them every way of taking an id out inside the lookup, and the other 10 change neither an answer
nor what is read.
