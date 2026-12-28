-- Show a later fixed USD quote for a search-origin eBay item through the existing
-- same-item reader. All eligibility, later history and live board checks still apply.
-- No data or permissions change. The reader does not access archived pages.
-- Revert with supabase/rollbacks/20261228142812_classified_ebay_search_quote_down.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $guard$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])';
  src text;
  settings jsonb;
  definition text;
  patched text;
  wanted text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid)
    INTO STRICT src, settings, definition FROM pg_proc p
    WHERE p.oid=target AND NOT p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres';
  -- PostgreSQL production reader and the earlier SQL fixture share the same item rule.
  CASE md5(src)
    WHEN 'f6d764498225fff0c49e9f60b3843db3' THEN wanted := '9df9ce1fbf0c68ae725d74fde871183a';
    WHEN '3a98921b915d12b1b6646436da302f0e' THEN wanted := '8d69d0f1e61c3c6731a12310e1d773c8';
    WHEN '9df9ce1fbf0c68ae725d74fde871183a', '8d69d0f1e61c3c6731a12310e1d773c8' THEN RETURN;
    ELSE RAISE EXCEPTION 'Review changed vehicle_price_facts reader %',md5(src);
  END CASE;
  patched := replace(src,$was$        AND o.extraction_method = 'ebay_browse_api_v1' AND o.observed_at < h.as_of$was$,$now$        AND o.observed_at < h.as_of
        AND (o.extraction_method = 'ebay_browse_api_v1' OR (
          -- The first quote may have arrived in a search result. Bind that exact
          -- item and position to both records, independently of the change page.
          o.extraction_method = 'ebay_browse_search_v1'
          AND o.source_identifier = e.source_listing_id AND o.superseded_by IS NULL
          AND e.metadata->>'source' = 'ebay-browse-search'
          AND e.metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
          AND e.metadata->>'snapshot_id' <> e.metadata->>'price_snapshot_id'
          AND e.metadata#>>'{page,capture}' = 'search_summary'
          AND e.metadata#>>'{page,identity_conflict}' IS NULL
          AND e.metadata#>>'{page,search_page,snapshot_id}' = e.metadata->>'snapshot_id'
          AND (o.source_snapshot_id IS NULL OR o.source_snapshot_id::text = e.metadata->>'snapshot_id')
          AND o.extraction_metadata#>>'{raw,snapshot_id}' = e.metadata->>'snapshot_id'
          AND o.extraction_metadata#>>'{raw,item_id}' = e.metadata->>'item_id'
          AND o.extraction_metadata#>>'{raw,capture}' = 'search_summary'
          AND o.extraction_metadata#>>'{raw,identity_conflict}' IS NULL
          AND o.extraction_metadata#>'{raw,search_page}' = e.metadata#>'{page,search_page}'
          AND jsonb_typeof(o.extraction_metadata#>'{raw,search_page,position}') = 'number'
          AND o.extraction_metadata#>>'{raw,search_page,position}' ~ '^(0|[1-9][0-9]?|1[0-9]{2})$'
          AND o.extraction_metadata#>'{raw,buying_options}' IN
              ('["FIXED_PRICE"]'::jsonb, '["FIXED_PRICE","BEST_OFFER"]'::jsonb, '["BEST_OFFER","FIXED_PRICE"]'::jsonb)
          AND o.extraction_metadata#>'{raw,price}' @> jsonb_build_object(
            'amount',v.asking_price,'currency','USD','kind','buy_it_now')
          AND o.extraction_metadata#>'{raw,price_original}' = e.metadata#>'{page,price_original}'
          AND o.extraction_metadata#>'{raw,price_original}' = jsonb_build_object(
            'amount',v.asking_price,'currency','USD','converted',false)
        ))$now$);
  patched := replace(patched,$was$            AND orig.as_of = o.observed_at AND orig.logged_by IS NULL AND orig.is_outlier IS FALSE$was$,$now$            AND (o.extraction_method <> 'ebay_browse_search_v1' OR orig.notes = 'ebay item ' || e.source_listing_id)
            AND orig.as_of = o.observed_at AND orig.logged_by IS NULL AND orig.is_outlier IS FALSE$now$);
  IF md5(patched) IS DISTINCT FROM wanted THEN RAISE EXCEPTION 'Unexpected eBay item patch'; END IF;
  EXECUTE replace(definition,src,patched);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=patched
      AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected price reader settings or permissions';
  END IF;
END
$guard$;
COMMIT;
