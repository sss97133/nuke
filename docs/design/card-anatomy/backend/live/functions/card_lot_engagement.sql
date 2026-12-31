-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_lot_engagement(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, bids integer, bids_24h integer, bidders integer, comments integer, comments_24h integer, questions integer, seller_replies integer, last_posted_at timestamp with time zone, thread_read_at timestamp with time zone, views integer, watchers integer, watch_rate numeric, page_basis text, page_read_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  SELECT r.vehicle_id, r.bids, r.bids_24h, r.bidders, r.comments, r.comments_24h,
         r.questions, r.seller_replies, r.last_posted_at, r.thread_read_at, r.views, r.watchers,
         r.watch_rate, r.page_basis, r.page_read_at
  FROM public.card_lot_engagement_read(p_vehicle_ids) AS r;
END;
$function$
