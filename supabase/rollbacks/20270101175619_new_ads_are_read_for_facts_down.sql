-- New ads are no longer read. What was read stays, and so do the type and its rule, which rows point to; the rule is switched off.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.listing_obs_backfill_next(p_limit integer DEFAULT 800)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'public'
 SET statement_timeout TO '170s'
AS $function$
DECLARE v_src text; v_n int;
BEGIN
  SELECT source INTO v_src FROM public.listing_obs_cursors WHERE NOT done
  -- Keep the v3 baseline first. Alternate the two remaining lanes on the existing
  -- five-minute schedule even if the previous transaction rolled back its cursor.
  ORDER BY CASE WHEN source = 'v3bt' THEN 0
                WHEN source = 'fb' AND mod(floor(extract(epoch FROM statement_timestamp()) / 300), 2) = 0 THEN 1
                WHEN source = 'sales' THEN 2 WHEN source = 'held' THEN 4 ELSE 3 END
  LIMIT 1;
  IF v_src IS NULL THEN RETURN 'all done'; END IF;
  IF v_src = 'fb' THEN v_n := public.listing_obs_backfill_fb(p_limit);
  ELSIF v_src = 'held' THEN v_n := public.listing_obs_read_held(p_limit);  -- never done: new lots come in every day
  ELSE v_n := public.listing_obs_backfill_lots(v_src, p_limit); END IF;
  RETURN v_src || ':' || v_n;
END $function$;
DROP FUNCTION IF EXISTS public.listing_obs_read_new_ads(integer);
DELETE FROM public.listing_obs_cursors WHERE source = 'new_ads';
UPDATE public.listing_observation_rules SET active = false WHERE type_key = 'orig.tribute' OR version = 'txt-v2';
UPDATE public.listing_observation_rules o SET active = true
 WHERE o.version = 'txt-v1' AND EXISTS (SELECT FROM public.listing_observation_rules n WHERE n.type_key = o.type_key AND n.value_text = o.value_text AND n.version = 'txt-v2');
DROP INDEX IF EXISTS public.idx_marketplace_listings_created;
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'undone with its migration' WHERE key = 'new-ads-are-read-for-facts' AND closed_at IS NULL;
