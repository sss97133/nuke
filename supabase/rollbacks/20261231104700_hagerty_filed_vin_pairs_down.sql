-- Take back the pairs filed by 20261231104700; the lots stay in revision, as the daily landing check had them.
SET lock_timeout = '3s';
SET statement_timeout = '30s';
UPDATE public.import_queue
   SET revision_detail = revision_detail - 'reason' - 'vin' - 'vin_held_by_vehicle_id' - 'filed_from',
       revision_reason = 'unlinked_capture', revision_source = 'landing_depth', updated_at = now()
 WHERE source_id = '3c195228-5553-45fa-a5fe-bc620eb0ebd9' AND revision_detail->>'filed_from' = 'kept_page_20261231104700';
