-- supersede_vehicle_event_episode checks this reference before it can
-- retire an episode. The index keeps all non-null references, including
-- multiple predictions for the same listing.
-- psql autocommit. A failed concurrent build can leave an invalid copy.
SET statement_timeout = '110s';
SET lock_timeout = '25s';

SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.idx_hammer_predictions_external_listing_id')
   AND i.indrelid = 'public.hammer_predictions'::regclass
   AND NOT i.indisvalid
   AND pg_get_indexdef(i.indexrelid) =
       'CREATE INDEX idx_hammer_predictions_external_listing_id ON public.hammer_predictions USING btree (external_listing_id) WHERE (external_listing_id IS NOT NULL)'
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_hammer_predictions_external_listing_id
  ON public.hammer_predictions (external_listing_id)
  WHERE external_listing_id IS NOT NULL;

DO $check$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index i
                 WHERE i.indexrelid = to_regclass('public.idx_hammer_predictions_external_listing_id')
                   AND i.indrelid = 'public.hammer_predictions'::regclass
                   AND i.indisvalid AND i.indisready AND i.indislive
                   AND pg_get_indexdef(i.indexrelid) =
                       'CREATE INDEX idx_hammer_predictions_external_listing_id ON public.hammer_predictions USING btree (external_listing_id) WHERE (external_listing_id IS NOT NULL)') THEN
    RAISE EXCEPTION 'Missing or incompatible prediction reference index';
  END IF;
END $check$;

RESET lock_timeout;
RESET statement_timeout;
