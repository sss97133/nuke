-- Only undo this exact index. Other prediction readers and rows are unchanged.
SET statement_timeout = '110s';
SET lock_timeout = '25s';
SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid = to_regclass('public.idx_hammer_predictions_external_listing_id')
   AND i.indrelid = 'public.hammer_predictions'::regclass
   AND pg_get_indexdef(i.indexrelid) =
       'CREATE INDEX idx_hammer_predictions_external_listing_id ON public.hammer_predictions USING btree (external_listing_id) WHERE (external_listing_id IS NOT NULL)'
\gexec
RESET lock_timeout;
RESET statement_timeout;
