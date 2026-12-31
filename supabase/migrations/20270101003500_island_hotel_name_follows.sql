-- The hotel that 20270101003000 renamed keeps its old name in the island guide: organizations holds a place's name twice, name and
-- business_name, and the guide (concierge_supply_stbarth, v_island_place) prints name. That migration changed business_name only.
--
-- SHAPE. name follows, only while it still holds the old one; what it was stays on the row (metadata.name_changed.was, written by
-- 20270101003000). The restaurant of the Hotel Baie des Anges gets the hotel's new address too: it had the one that only sends
-- visitors on.
--
-- Rows changed: two in organizations. None is added or deleted.
-- Contract: supabase/sql/test_island_links_that_left.sql. Undo: supabase/rollbacks/20270101003500_island_hotel_name_follows_down.sql.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

UPDATE public.organizations o
   SET name = o.business_name, updated_at = now()
 WHERE o.id = '9177d233-cd26-4e89-a416-f4ee88306aac' AND o.name = o.metadata -> 'name_changed' ->> 'was';

UPDATE public.organizations o
   SET website = 'https://www.hotel-baie-des-anges.com/',
       metadata = coalesce(o.metadata, '{}') || jsonb_build_object('website_moved', jsonb_build_object('was', o.website,
         'now', 'https://www.hotel-baie-des-anges.com/', 'why', 'the old address sends visitors here', 'seen', '2026-12-31')),
       updated_at = now()
 WHERE o.id = '566b9be3-f707-43ab-a85c-224e851a1061' AND o.website = 'http://www.hotelbaiedesanges.fr';

COMMIT;
