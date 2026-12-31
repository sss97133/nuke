-- Rows kept from visitors since 2026-12-30 are read as a visitor every four hours. private-row-exposure-watch already does this for 48
-- probes (assay_private_row_exposure over private_row_probes: sample rows that are private, read them back as anon and as a signed-in
-- stranger, fail when one comes back). It did not cover the kinds closed on 2026-12-29 and 12-30:
--   vehicle_observations, description_discoveries, comment_discoveries: rows whose text holds a contact, kept on contact_withheld_rows
--     (20261230031500, 20261230064500)
--   vehicle_notes: a shop's own notes on a car
-- Two probes for the first three. One samples 40 rows of the register at random: it fails when a policy, grant or view gives a listed row back.
-- The other asks the rule itself about rows that just landed: it fails when a row that holds a contact was never listed, which the register
-- cannot show, because the trigger that lists it warns and lets the row land when it cannot. No description reading has landed since 12-23, so
-- that table has the first probe only.
-- Measured 2026-12-30: the watch takes 5 to 9 s of its 20 s; the six samples add 2.1 s cold and 0.6 s warm, nearly all of it the two that ask
-- the rule.
-- Touches: private_row_probes (6 rows). No table a visitor reads. Undo: supabase/rollbacks/20261230083000_withheld_rows_probed_down.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_size, sample_filter)
SELECT p.rank, p.relation, 'id', 'user', p.col, 'contact-withheld', p.note, 10,
       coalesce(p.fresh, CASE WHEN p.relation <> 'vehicle_notes' THEN
         format('x.id IN (SELECT w.row_id FROM public.contact_withheld_rows w WHERE w.relation = %L ORDER BY random() LIMIT 40)', p.relation) END)
  FROM (VALUES
  (52, 'vehicle_observations', 'id', NULL, 'a listing whose text holds a contact is read only by those tied to its car'),
  (53, 'description_discoveries', 'id', NULL, 'an AI reading that repeats a contact is read only by those tied to its car'),
  (54, 'comment_discoveries', 'id', NULL, 'an AI reading that repeats a contact is read only by those tied to its car'),
  (55, 'vehicle_observations', 'vehicle_id', $f$x.kind = 'listing' AND x.ingested_at > now() - interval '2 hours' AND public.listing_labels_hold_contact(x.structured_data, x.extraction_metadata)$f$,
   'a listing that just landed with a contact is withheld as it lands'),
  (56, 'comment_discoveries', 'vehicle_id', $f$x.discovered_at > now() - interval '1 day' AND public.reading_holds_contact(x.raw_extraction)$f$,
   'an AI reading that just landed with a contact is withheld as it lands'),
  (57, 'vehicle_notes', 'id', NULL, 'a shop''s own notes on a car are for the people tied to it')) p (rank, relation, col, fresh, note)
ON CONFLICT (relation, subject_kind, subject_column, reader) DO UPDATE
   SET active = true, rank = EXCLUDED.rank, owner_lane = EXCLUDED.owner_lane, note = EXCLUDED.note, sample_size = EXCLUDED.sample_size, sample_filter = EXCLUDED.sample_filter;

RESET statement_timeout;
RESET lock_timeout;
