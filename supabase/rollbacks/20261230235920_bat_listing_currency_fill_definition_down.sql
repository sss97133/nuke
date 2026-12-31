-- Undo 20261230235920: nothing to undo. That migration records objects production already ran (since 2026-11-08) and changes
-- none of them, so dropping them here would remove live behaviour the migration did not add. To retire the fill itself, drop
-- trigger trg_vehicle_events_bat_listing_currency, then the function, then the register, in a migration of its own.
SELECT 1;
