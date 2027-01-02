-- orb_car_read(car): what the orb says when it is held over a car. One call, rows only, no model: where the price stands, what the ad says and
-- leaves out, and a question to the seller made of what is missing.
-- Reads what is kept already: classified_asks_live.card (the ask and its place among asks and sales), vehicle_events (the running lot, the last sale),
-- live_finish_estimates (the estimate of a running lot), listing_read (the ad's facts in order of worth to a buyer). It works out no value of its own.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.orb_car_read(p_car uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE
  v record; ask record; lot record; sale record; est jsonb; ad jsonb; place jsonb; said jsonb := '[]'; missing text[]; name text; url text; house text; n int; most int := 0; gone boolean := false;
  usd constant text := 'FM$999,999,999';
BEGIN
  SELECT x.id, x.year, x.make, x.model INTO v FROM vehicles x
   WHERE x.id = p_car AND x.deleted_at IS NULL AND x.merged_into_vehicle_id IS NULL AND (x.is_public OR (auth.uid() IS NOT NULL AND vehicle_user_has_access(x.id, auth.uid())));
  IF NOT FOUND THEN RETURN NULL; END IF;
  name := nullif(concat_ws(' ', v.year, v.make, v.model), '');

  SELECT e.current_price, e.ended_at, e.source_url, e.source_platform INTO lot FROM vehicle_events e
   WHERE e.vehicle_id = p_car AND e.event_type = 'auction' AND e.event_status IN ('active', 'live') AND e.sold_at IS NULL AND e.duplicate_of_event_id IS NULL AND e.ended_at > now()
   ORDER BY e.ended_at LIMIT 1;
  IF FOUND THEN
    url := lot.source_url; house := lot.source_platform;
    est := live_finish_estimates(ARRAY[p_car]) #> '{rows,0}';
    said := said || jsonb_build_object('key', 'bid', 'says', CASE WHEN lot.current_price > 0 THEN format('Bid is at %s.', to_char(lot.current_price, usd)) ELSE 'No bid yet.' END
      || CASE WHEN (est ->> 2)::numeric > 0 AND (est ->> 3)::numeric > 0 THEN format(' Estimated to end between %s and %s.', to_char((est ->> 2)::numeric, usd), to_char((est ->> 3)::numeric, usd)) ELSE '' END);
  ELSE
    SELECT a.current_price, a.card, a.source_platform INTO ask FROM classified_asks_live a WHERE a.vehicle_id = p_car AND a.live_until > now();
    IF FOUND THEN
      url := ask.card ->> 'url'; house := ask.source_platform; place := nullif(ask.card -> 'position', 'null');
      n := (place #>> '{asked,n}')::int;
      said := said || jsonb_build_object('key', 'ask', 'says', format('Asking %s.', to_char(ask.current_price, usd))
        || CASE WHEN n >= 5 THEN format(' %s of %s like it ask this much or less; the middle ask is %s.', (place #>> '{asked,at_or_below}')::int, n, to_char((place #>> '{asked,p50}')::numeric, usd)) ELSE '' END);
      n := (place #>> '{sold,n}')::int;
      IF n >= 5 THEN
        said := said || jsonb_build_object('key', 'sold', 'says', format('%s sold, model years %s to %s: half went between %s and %s.', n, place #>> '{sold,year_from}', place #>> '{sold,year_to}',
          to_char((place #>> '{sold,p25}')::numeric, usd), to_char((place #>> '{sold,p75}')::numeric, usd)));
      END IF;
    ELSE
      SELECT e.final_price, e.sold_at, e.source_url, e.source_platform INTO sale FROM vehicle_events e
       WHERE e.vehicle_id = p_car AND e.event_status = 'sold' AND e.final_price > 0 AND e.sold_at IS NOT NULL AND e.duplicate_of_event_id IS NULL ORDER BY e.sold_at DESC LIMIT 1;
      IF FOUND THEN
        gone := true; url := sale.source_url; house := sale.source_platform;
        said := said || jsonb_build_object('key', 'sale', 'says', format('Sold for %s on %s.', to_char(sale.final_price, usd), to_char(sale.sold_at, 'FMMonth FMDD, YYYY')));
      END IF;
    END IF;
  END IF;

  IF NOT gone THEN
    SELECT listing_read(m.id, 4) INTO ad FROM marketplace_listings m WHERE m.vehicle_id = p_car AND m.removed_at IS NULL ORDER BY m.last_seen_at DESC NULLS LAST, m.id LIMIT 1;
    SELECT said || coalesce(jsonb_agg(jsonb_build_object('key', f ->> 'key', 'says', f ->> 'says', 'quote', f -> 'quote') ORDER BY o), '[]') INTO said
      FROM jsonb_array_elements(ad -> 'facts') WITH ORDINALITY x(f, o);
    missing := ARRAY(SELECT jsonb_array_elements_text(ad -> 'not_said')); most := cardinality(missing);
    IF most > 0 THEN
      said := said || jsonb_build_object('key', 'not_said', 'says', format('The ad doesn''t mention %s.', CASE WHEN most = 1 THEN missing[1] ELSE array_to_string(missing[1:most - 1], ', ') || ' or ' || missing[most] END));
    END IF;
  END IF;

  RETURN jsonb_build_object('car', p_car, 'name', name, 'says', said, 'url', CASE WHEN url ~ '^https://' THEN url END, 'house', house,
    -- only to someone who still has it for sale
    'ask_seller', CASE WHEN url IS NOT NULL AND NOT gone THEN concat_ws(' ', format('Hi, is the %s still available?', coalesce(name, 'car')),
      CASE WHEN most > 0 THEN format('Your ad doesn''t mention %s. Can you tell me about that?', CASE WHEN most = 1 THEN missing[1] ELSE array_to_string(missing[1:most - 1], ', ') || ' or ' || missing[most] END) END,
      'Could you send a photo of the VIN plate and the title? Thanks.') END);
END $$;
COMMENT ON FUNCTION public.orb_car_read(uuid) IS
  'What the orb says over one car, from kept rows and without a model: its ask or bid against asks, sales or the estimate; the ad''s facts and what it leaves out; a question to the seller. Null for a car the caller may not see.';
REVOKE ALL ON FUNCTION public.orb_car_read(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.orb_car_read(uuid) TO anon, authenticated, service_role;
