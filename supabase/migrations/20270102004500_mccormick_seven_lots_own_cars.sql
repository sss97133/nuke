-- vehicle_events, vehicle_observations, vehicle_images: seven McCormick's lots move from one Corvette to their own cars.
--
-- 2027-01-01 21:13:25 to 21:13:39Z: the first good reading of McCormick's since 16 November (#6203) filed eight lots. One was right. Seven were
-- matched by vehicle_for_listing_key, which drops the ?auctionid= that names the lot, and landed on vehicle e37cce1f, a 2015 Corvette
-- that holds the address of an older lot. #6205 (live 21:24Z) ended that. Left on the Corvette: 7 upcoming episodes, 7 listing
-- readings and the 72 photos of a 1951 Crosley, a 1959 Nash, a 1983 and a 2006 Mercedes-Benz, a 1951 and a 1956 Ford and a 2021 Chrysler.
-- Its own fields were all filled before that day, so none of them changed.
--
-- Five of the seven already have a page (read 2027-01-02 00:20Z), from an earlier sale or the house's showroom list, and go there:
--   15572 Crosley b8ddfefa: the same 8 photo files (the house typed the VIN C0304703, earlier CD304703); 15562 Nash 124c1dff: VIN and the
--   same 5 photo files; 15565 Mercedes-Benz bd97b2fb and 15553 Ford F1 3fe322b5: VIN; 15546 Ford Customline 5e93559d: no VIN there, the
--   house's text is word for word the same. The file checks that evidence again and stops when it no longer holds.
-- The other two (15554 Mercedes-Benz, 15563 Chrysler) go to the car that holds their exact address, or to a new one made as the reader does
--   (year, make and model the house states; the next daily reading fills the rest).
-- The episode moves with correct_vehicle_event_link, the reading and photos with reattribute_observation: every old row stays, superseded,
--   with its successor and reason. A photo file the car already shows is not written twice: the old row names the one it has. import_queue names the right car.
-- Needs 20270102004000 (a reading with an identifier can move). Running it twice moves nothing the second time.
-- Undo: the same two writers, from the new car back, by reattribution_audit.reason and metadata.link_corrections; for the 13 photos the car already
--   had (audit reason "superseded onto its copy") clear is_superseded and superseded_by on the old row instead.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

DO $repair$
DECLARE
  c_corvette constant uuid := 'e37cce1f-fc9b-47c1-81c4-62eec9413bce';
  c_why constant text := 'McCormick''s lot matched to this car by the catalog''s address without its lot number, 2027-01-01 21:13Z';
  r record; p record; v_car uuid; v_res jsonb; v_lots integer := 0; v_photos integer := 0;
BEGIN
  FOR r IN
    SELECT e.id AS event_id, e.source_url, o.id AS reading_id, o.raw_source_ref, o.content_text, o.structured_data ->> 'vin' AS vin, k.car AS known_car,
           (o.structured_data ->> 'year')::integer AS year,
           CASE upper(o.structured_data ->> 'make') WHEN 'MERCEDES BENZ' THEN 'Mercedes-Benz' ELSE initcap(o.structured_data ->> 'make') END AS make,
           o.structured_data ->> 'model' AS model
      FROM public.vehicle_events e
      JOIN public.vehicle_observations o ON o.vehicle_id = e.vehicle_id AND o.source_url = e.source_url
                                        AND o.kind = 'listing' AND NOT o.is_superseded
      JOIN (VALUES ('mccormicks-82:15572', 'b8ddfefa-db36-497d-9810-efe138a68190'::uuid),
                   ('mccormicks-82:15562', '124c1dff-add0-468e-a571-ffa472043ce7'), ('mccormicks-82:15565', 'bd97b2fb-a693-4a3c-9f74-7d47a3cd5471'),
                   ('mccormicks-82:15553', '3fe322b5-c133-44f4-8d3b-c18ce9f5bf17'), ('mccormicks-82:15546', '5e93559d-f461-4ab1-a970-4cc4d95c1069'),
                   ('mccormicks-82:15554', NULL), ('mccormicks-82:15563', NULL)) AS k(lot, car) ON k.lot = e.source_listing_id
     WHERE e.vehicle_id = c_corvette AND e.source_platform = 'mccormicks'
     ORDER BY e.source_listing_id
  LOOP
    SELECT v.id INTO v_car FROM public.vehicles v
     WHERE v.listing_url = r.source_url AND v.id <> c_corvette AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
     ORDER BY v.created_at LIMIT 1;
    IF v_car IS NULL AND r.known_car IS NOT NULL THEN
      SELECT v.id INTO v_car FROM public.vehicles v
       WHERE v.id = r.known_car AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.year = r.year AND v.make = r.make
         AND (v.vin = r.vin
           OR (SELECT count(*) FROM public.vehicle_images a JOIN public.vehicle_images b ON b.image_url = a.image_url
                WHERE a.vehicle_id = c_corvette AND a.source_url = r.source_url AND NOT coalesce(a.is_superseded, false)
                  AND b.vehicle_id = v.id AND NOT coalesce(b.is_superseded, false)) >= 5
           OR (length(r.content_text) > 80 AND EXISTS (SELECT 1 FROM public.vehicle_observations w
                WHERE w.vehicle_id = v.id AND w.kind = 'listing' AND NOT w.is_superseded AND w.content_text = r.content_text)));
      IF v_car IS NULL THEN RAISE EXCEPTION 'lot %: car % no longer shows the same VIN, photos or text', r.source_url, r.known_car; END IF;
    END IF;
    IF v_car IS NULL THEN
      INSERT INTO public.vehicles (year, make, model, status, sale_status, source, platform_source, listing_source, listing_url, is_public)
      VALUES (r.year, r.make, r.model, 'discovered', NULL, 'mccormicks', 'mccormicks', 'mccormicks', r.source_url, true)
      RETURNING id INTO v_car;
    END IF;

    v_res := public.correct_vehicle_event_link(jsonb_build_array(jsonb_build_object(
      'event_id', r.event_id, 'expected_vehicle_id', c_corvette, 'action', 'move', 'to_vehicle_id', v_car, 'reason', c_why,
      'source', jsonb_build_object('type', 'listing_page_snapshot', 'ref', r.raw_source_ref, 'url', r.source_url))),
      'migration 20270102004500');
    IF (v_res ->> 'moved')::integer + (v_res ->> 'retired_duplicates')::integer <> 1 THEN
      RAISE EXCEPTION 'episode % did not move: %', r.event_id, v_res;
    END IF;

    v_res := public.reattribute_observation('observation', r.reading_id, v_car, c_why || ' (' || r.raw_source_ref || ')');
    IF v_res ->> 'success' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'reading % did not move: %', r.reading_id, v_res; END IF;

    FOR p IN SELECT i.id FROM public.vehicle_images i
              WHERE i.vehicle_id = c_corvette AND i.source = 'mccormicks' AND i.source_url = r.source_url AND NOT coalesce(i.is_superseded, false)
              ORDER BY i.position, i.id
    LOOP
      v_res := public.reattribute_observation('image', p.id, v_car, c_why || ' (' || r.raw_source_ref || ')');
      IF v_res ->> 'success' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'photo % did not move: %', p.id, v_res; END IF;
      v_photos := v_photos + 1;
    END LOOP;

    UPDATE public.import_queue SET vehicle_id = v_car WHERE listing_url = r.source_url AND vehicle_id = c_corvette;
    v_lots := v_lots + 1;
  END LOOP;
  RAISE NOTICE 'moved % lots and % photos off the Corvette', v_lots, v_photos;
END
$repair$;
COMMIT;
