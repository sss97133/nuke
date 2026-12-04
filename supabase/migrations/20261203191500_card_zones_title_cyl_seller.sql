-- Card zones for the listing's claims: seller, title, cylinders. vehicle_card_face already returns seller_type,
-- title_status and cylinders (20261203124500); until now no frame printed seller_type, and cylinders and title showed
-- only where the bar's spec list reached them (Title is the fifth spec; most frames print four).
--
--   card_frame_zones  three '*' rows (seller, title, cylinders) and three frame rows (house, tech, battle; zone 'claims') saying
--                     where those frames print them; a tap on a claim still reads its '*' row. The iOS card (TradingCard.swift) prints the claims line on every frame where it
--                     has room and on the feed and board card (NukeCardClaims); a tap opens the zone panel, which reads
--                     these rows for the rule and vehicle_card_face's claim columns for the source and date.
--   'state' row       restated: the stage tab never printed the seller; it has its own zone now.
--
-- Rows only: no reader, fold or job changes. Tables touched: card_frame_zones.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

INSERT INTO public.card_frame_zones (frame_key, zone_key, ord, school_element, conversion, reader, reasoning, run_id)
VALUES
  ('*', 'seller', 15, 'Trainer / owner line',
   'Who the listing says sells the car, in the seller''s words ("Dealer", "Private seller"). Printed on the claims line under the specs, label beside value; left out when the listing does not say.',
   'vehicle_card_face.seller_type; vehicle_card_claims.seller_type (eBay "For Sale By")',
   'A card names who holds it. The listing''s own statement of who is selling is the only witness we have, so it prints as the seller''s claim with its listing, date and trust, never as a verified identity.',
   'card-zones-title-cyl-seller-20261203'),
  ('*', 'title', 16, 'Status condition marker',
   'The title status: the vehicle row''s, else the listing''s ("Clean", "Salvage", "Rebuilt"). Printed on the claims line when the frame''s specs did not already print it; left out when neither says.',
   'vehicle_card_face.stats Title (field title_status, basis record or listing); vehicles.title_status; vehicle_card_claims.title_status',
   'A title brand changes what the car is worth and whether it can be registered; like a status marker it qualifies everything else on the card. Its basis says whether the record or the seller states it.',
   'card-zones-title-cyl-seller-20261203'),
  ('*', 'cylinders', 17, 'Energy type symbol',
   'The cylinder count the listing states ("Cyl 8"). Printed on the claims line unless the printed engine or the headline already names it; left out when the listing does not say.',
   'vehicle_card_face.cylinders; vehicle_card_claims.cylinders (eBay "Number of Cylinders")',
   'The engine''s layout is the car''s type in one number. It is the seller''s statement, so it opens the listing; it is not repeated where "V8" or the headline already says it.',
   'card-zones-title-cyl-seller-20261203'),
  ('house', 'claims', 18, 'Right corner of the price row',
   'On an ask (no clock) the corner the clock takes on a live lot prints seller, title and cylinders, one a line, right-aligned.',
   '*',
   'The house frame has no spare line under its counts; the clock corner is empty on an ask.',
   'card-zones-title-cyl-seller-20261203'),
  ('tech', 'claims', 18, 'Last hex cells',
   'Up to two claims (seller, title, cylinders) take the last two of the four hex cells, in place of the least telling specs (drive, then transmission, colour, interior, fuel, body); engine and miles stay.',
   '*',
   'The tech frame''s only spec room is its four hex cells.',
   'card-zones-title-cyl-seller-20261203'),
  ('battle', 'claims', 18, 'Skill panel spec grid',
   'Up to two claims (seller, title, cylinders) take the second row of the 2 x 2 spec grid, in place of the least telling specs (drive, then transmission, colour, interior, fuel, body); engine and miles stay.',
   '*',
   'The skill panel is full at two rows of specs; a third line would print over the panel''s edge.',
   'card-zones-title-cyl-seller-20261203')
ON CONFLICT (frame_key, zone_key) DO UPDATE
  SET ord = EXCLUDED.ord, school_element = EXCLUDED.school_element, conversion = EXCLUDED.conversion,
      reader = EXCLUDED.reader, reasoning = EXCLUDED.reasoning, run_id = EXCLUDED.run_id, retired_at = NULL;

UPDATE public.card_frame_zones
   SET conversion = 'Trim and body, then the price state: Live · high bid, For sale · asking, Sold · date. The seller prints in its own zone (seller).',
       run_id = 'card-zones-title-cyl-seller-20261203'
 WHERE frame_key = '*' AND zone_key = 'state' AND retired_at IS NULL;
