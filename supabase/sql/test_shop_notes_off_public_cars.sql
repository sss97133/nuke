-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_shop_notes -f this-file.sql
-- Proves 20261230014500: a shop's note about a customer never stands on a public car, on insert, on update or when the car is made
-- public, and is kept once in vehicle_notes; auction and advert text stays, without its contacts; a private car keeps its notes;
-- the writer takes the two other note columns only for the rule's own result. Every name and number here is invented.
\set ON_ERROR_STOP on
-- The car table and the writer, as the label contract builds them; that file ends by undoing its own migration.
\ir test_vehicle_label_contact.sql
ALTER TABLE public.vehicles ADD COLUMN relationship_notes text, ADD COLUMN maintenance_notes text;
CREATE TABLE public.vehicle_notes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,
  note text NOT NULL, source text DEFAULT 'manual', created_by text, created_at timestamptz DEFAULT now());
CREATE FUNCTION public.text_redact_contact(p_text text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT regexp_replace(p_text, '(\(\d{3}\)|\m\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])', '[contact through Nuke]', 'g') $$;
-- One car from before the rule.
INSERT INTO public.vehicles (id, is_public, relationship_notes) VALUES ('20000000-0000-0000-0000-000000000001', true, 'Listed by Ann Example, 702-555-0134');

\ir ../migrations/20261230013500_vehicle_label_contact.sql
\ir ../migrations/20261230014500_shop_notes_off_public_cars.sql
\ir ../migrations/20261230014500_shop_notes_off_public_cars.sql
SET statement_timeout = '30s';
SELECT public.t_assert((SELECT count(*) FROM public.vehicle_notes) = 0 AND (SELECT relationship_notes ~ '0134' FROM public.vehicles WHERE id = '20000000-0000-0000-0000-000000000001'), 'the migration itself changes no row');

DO $$
DECLARE v text; f text; v_id uuid; v_got text; n integer := 0;
BEGIN
  FOREACH v IN ARRAY ARRAY['Customer-owned. Ann paid for paint and storage.', 'Blue body. Customer vehicle. AC retrofit.', 'Client car at the upholstery shop.',
    'Owner: Ann Example (702-555-0134). Job 12.', 'Inventory ID: INV_7. Status: In Progress. Owner: Ann', '[2026-04-28 A/R sweep] corrected', 'Ann owes us $400 for the axle',
    'Stored here. Outstanding work $1,200', 'Linked discovered_persons: 1234'] LOOP
    PERFORM public.t_assert(public.visitor_note('notes', v) IS NULL, 'a shop note: ' || v);
    FOREACH f IN ARRAY ARRAY['notes', 'relationship_notes', 'maintenance_notes'] LOOP
      EXECUTE format('INSERT INTO public.vehicles (%I) VALUES ($1) RETURNING id, %1$I', f) INTO v_id, v_got USING v;
      PERFORM public.t_assert(v_got IS NULL AND (SELECT count(*) FROM public.vehicle_notes WHERE vehicle_id = v_id AND note = v AND source = 'vehicles.' || f AND created_by = 'trg_00_shop_note') = 1, 'moved on insert: ' || f || ', ' || v);
      EXECUTE format('UPDATE public.vehicles SET %I = $1 WHERE id = $2 RETURNING %1$I', f) INTO v_got USING v, v_id;
      PERFORM public.t_assert(v_got IS NULL AND (SELECT count(*) FROM public.vehicle_notes WHERE vehicle_id = v_id) = 1, 'moved on update, kept once: ' || f);
      n := n + 1;
    END LOOP;
  END LOOP;
  PERFORM public.t_assert(n = 27, 'nine notes in three columns');
  FOREACH v IN ARRAY ARRAY['1977 Porsche 935 | Result: bid-goes-on | Event: Monterey 2012 | Lot: S115 | Engine: Factory Built Customer Car', '{"status": "sold", "event_id": 4417, "owner": "unknown"}',
    'For sale by actual owner, private party sale. Two-owner car.', 'Inventory ID: INV_7. Status: In Stock', 'One owner: garage kept since new', 'Original owners manual; customers welcome'] LOOP
    PERFORM public.t_assert(public.visitor_note('notes', v) = v AND public.visitor_note('relationship_notes', v) IS NULL, 'stays whole: ' || v);
  END LOOP;
  PERFORM public.t_assert(public.visitor_note('notes', 'Runs well. Call Ann 702-555-0134') = 'Runs well. Call Ann [contact through Nuke]', 'an advert loses only its contact');
  PERFORM public.t_assert(public.visitor_note('notes', NULL) IS NULL, 'no note, no answer');
END $$;

-- A private car keeps its notes; making it public moves them, with an update that names only is_public.
INSERT INTO public.vehicles (id, is_public, notes, maintenance_notes) VALUES ('20000000-0000-0000-0000-000000000002', false, 'Owner: Ann Example', 'oil at 12,000');
SELECT public.t_assert((SELECT notes FROM public.vehicles WHERE id = '20000000-0000-0000-0000-000000000002') = 'Owner: Ann Example', 'a private car keeps its note');
UPDATE public.vehicles SET is_public = true WHERE id = '20000000-0000-0000-0000-000000000002';
SELECT public.t_assert((SELECT notes IS NULL AND maintenance_notes = 'oil at 12,000' FROM public.vehicles WHERE id = '20000000-0000-0000-0000-000000000002')
  AND (SELECT note = 'Owner: Ann Example' AND source = 'vehicles.notes' FROM public.vehicle_notes WHERE vehicle_id = '20000000-0000-0000-0000-000000000002'), 'made public, the note moves and the rest stays');

-- The writer: the rule's own result and nothing else.
SELECT public.t_assert(public.correct_vehicle_text_field('20000000-0000-0000-0000-000000000001', 'relationship_notes', 'Listed by Ann Example, 702-555-0134', NULL,
  '{"type":"t","ref":"r","title":"t"}', 'the rule''s own result') ->> 'status' = 'corrected', 'the writer stores what the rule makes of it');
SELECT public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('20000000-0000-0000-0000-000000000001', 'maintenance_notes', NULL, 'mine now',
  '{"type":"t","ref":"r","title":"t"}', 'some other text here')$q$) ~ 'not correctable here', 'and refuses any other text');

-- A signed-in person's own edit goes through; nobody but the service role reads where the note went or runs the rule.
GRANT INSERT, UPDATE, SELECT ON public.vehicles TO authenticated;
SET ROLE authenticated;
UPDATE public.vehicles SET notes = 'Customer-owned. Ann.' WHERE id = '20000000-0000-0000-0000-000000000001';
SELECT notes IS NULL AS moved FROM public.vehicles WHERE id = '20000000-0000-0000-0000-000000000001' \gset
RESET ROLE;
SELECT public.t_assert(:'moved'::boolean, 'a signed-in edit is moved, not refused');
SELECT public.t_assert(NOT has_function_privilege(r, f, 'EXECUTE'), r || ' may not run ' || f)
  FROM unnest(ARRAY['anon', 'authenticated']) r, unnest(ARRAY['public.visitor_note(text,text)', 'public.trg_shop_note()']) f;

\ir ../rollbacks/20261230014500_shop_notes_off_public_cars_down.sql
SET statement_timeout = '30s';
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_00_shop_note') AND to_regprocedure('public.visitor_note(text,text)') IS NULL, 'the undo removes the rule');
SELECT public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('20000000-0000-0000-0000-000000000001', 'maintenance_notes', NULL, 'x', '{"type":"t","ref":"r","title":"t"}', 'ten characters')$q$) ~ 'not correctable here'
  AND position('vehicle_label_rule' IN pg_get_functiondef('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure)) > 0, 'and leaves the writer as the label rule had it');
