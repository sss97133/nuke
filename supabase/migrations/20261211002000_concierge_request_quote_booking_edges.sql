-- Request -> unit -> quote -> Stripe -> booking, as foreign keys.
--
-- concierge_inquiries (a client's request, written by concierge_request or an anon insert) named
-- what was asked for only in text (subject, context.unit). It now carries the ids: villa_id,
-- unit_id and org_id, resolved once on insert from context.unit, which the app fills with the
-- pin's unit id: a villa_key ('sbh-...'), an island.unit id or unit_key, 'org:<uuid>' (a venue)
-- or 'pulse:<uuid>' (an event at an organization). Ids given explicitly are kept.
--
-- concierge_quotes gains inquiry_id (the request it answers), and its Stripe ids become unique
-- (7 quotes on 2026-12-10: 0 payment intents, 1 checkout session, no duplicates).
-- island.inquiry (an ask to an agency) gains request_id; island.booking gains quote_id; and
-- island.booking_event gains booking_id, so a declared booking folds back into the stay evidence.
--
-- No new anon reads: concierge_inquiries and concierge_quotes have no anon SELECT policy, and
-- the island schema is not granted to anon.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

ALTER TABLE public.concierge_inquiries
  ADD COLUMN villa_id uuid REFERENCES island.villa(id) ON DELETE RESTRICT,
  ADD COLUMN unit_id  uuid REFERENCES island.unit(id) ON DELETE RESTRICT,
  ADD COLUMN org_id   uuid REFERENCES public.organizations(id) ON DELETE RESTRICT;
CREATE INDEX concierge_inquiries_villa_idx ON public.concierge_inquiries (villa_id) WHERE villa_id IS NOT NULL;
CREATE INDEX concierge_inquiries_unit_idx  ON public.concierge_inquiries (unit_id)  WHERE unit_id IS NOT NULL;
CREATE INDEX concierge_inquiries_org_idx   ON public.concierge_inquiries (org_id)   WHERE org_id IS NOT NULL;
COMMENT ON COLUMN public.concierge_inquiries.villa_id IS 'The villa requested (island.villa, current after supersession), resolved on insert from context.unit.';
COMMENT ON COLUMN public.concierge_inquiries.unit_id IS 'The bookable unit requested (island.unit: a table shift, a car group, a service), resolved on insert from context.unit.';
COMMENT ON COLUMN public.concierge_inquiries.org_id IS 'The organization requested (a venue, a renter, the organization of an event or unit), resolved on insert from context.unit.';

CREATE FUNCTION public.concierge_inquiries_resolve_subject() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_unit text := nullif(btrim(NEW.context->>'unit'), '');
  v_uuid uuid;
BEGIN
  IF v_unit IS NULL THEN
    RETURN NEW;
  END IF;
  IF v_unit ~* '^(org|pulse):[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    v_uuid := split_part(v_unit, ':', 2)::uuid;
  ELSIF v_unit ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    v_uuid := v_unit::uuid;
  END IF;

  IF NEW.villa_id IS NULL AND v_unit LIKE 'sbh-%' THEN
    SELECT island.villa_current(v.id) INTO NEW.villa_id FROM island.villa v WHERE v.villa_key = v_unit;
  END IF;
  IF NEW.unit_id IS NULL AND v_unit !~* '^(org|pulse):' THEN
    SELECT u.id INTO NEW.unit_id FROM island.unit u WHERE u.id = v_uuid OR u.unit_key = v_unit LIMIT 1;
  END IF;
  IF NEW.org_id IS NULL THEN
    IF v_unit ILIKE 'org:%' THEN
      SELECT o.id INTO NEW.org_id FROM public.organizations o WHERE o.id = v_uuid;
    ELSIF v_unit ILIKE 'pulse:%' THEN
      SELECT p.org_id INTO NEW.org_id FROM public.concierge_pulse p WHERE p.id = v_uuid;
    ELSIF NEW.unit_id IS NOT NULL THEN
      SELECT u.org_id INTO NEW.org_id FROM island.unit u WHERE u.id = NEW.unit_id;
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION public.concierge_inquiries_resolve_subject() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.concierge_inquiries_resolve_subject() IS 'Resolves a request''s context.unit to villa_id / unit_id / org_id once, on insert. Never overwrites an id given by the writer.';

CREATE TRIGGER concierge_inquiries_resolve_subject
  BEFORE INSERT ON public.concierge_inquiries
  FOR EACH ROW EXECUTE FUNCTION public.concierge_inquiries_resolve_subject();

ALTER TABLE public.concierge_quotes
  ADD COLUMN inquiry_id uuid REFERENCES public.concierge_inquiries(id) ON DELETE RESTRICT;
CREATE INDEX concierge_quotes_inquiry_idx ON public.concierge_quotes (inquiry_id) WHERE inquiry_id IS NOT NULL;
CREATE UNIQUE INDEX concierge_quotes_stripe_payment_intent_key
  ON public.concierge_quotes (stripe_payment_intent_id) WHERE stripe_payment_intent_id IS NOT NULL;
CREATE UNIQUE INDEX concierge_quotes_stripe_checkout_session_key
  ON public.concierge_quotes (stripe_checkout_session_id) WHERE stripe_checkout_session_id IS NOT NULL;
COMMENT ON COLUMN public.concierge_quotes.inquiry_id IS 'The client request (concierge_inquiries) this quote answers.';

ALTER TABLE island.inquiry
  ADD COLUMN request_id uuid REFERENCES public.concierge_inquiries(id) ON DELETE RESTRICT;
CREATE INDEX inquiry_request_idx ON island.inquiry (request_id) WHERE request_id IS NOT NULL;
COMMENT ON COLUMN island.inquiry.request_id IS 'The client request (concierge_inquiries) this ask to an agency serves.';

ALTER TABLE island.booking
  ADD COLUMN quote_id uuid REFERENCES public.concierge_quotes(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX booking_quote_key ON island.booking (quote_id) WHERE quote_id IS NOT NULL;
COMMENT ON COLUMN island.booking.quote_id IS 'The quote (concierge_quotes, with its Stripe ids) this booking was paid through.';

ALTER TABLE island.booking_event
  ADD COLUMN booking_id uuid REFERENCES island.booking(id) ON DELETE RESTRICT;
CREATE INDEX booking_event_booking_idx ON island.booking_event (booking_id) WHERE booking_id IS NOT NULL;
COMMENT ON COLUMN island.booking_event.booking_id IS 'A declared booking (island.booking) that this calendar flip is; ties the stay evidence to the request that made it.';
