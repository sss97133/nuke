-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.receipt_item_product_card(p_item uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE c public.catalog_parts%ROWTYPE; meta jsonb; supplier text; pn text; line_code text; image_available boolean;
BEGIN
 SELECT public.receipt_product_supplier(r.vendor_name),public.receipt_product_number(i.part_number),substring(upper(i.description) from '\(([A-Z0-9]{2,3})(?:,|\))') INTO supplier,pn,line_code
 FROM public.receipt_items i JOIN public.receipts r ON r.id=i.receipt_id
 WHERE i.id=p_item AND r.is_superseded IS NOT TRUE AND r.duplicate_of IS NULL
 AND public.receipt_product_eligible(i.part_number,i.description);
 IF supplier IS NULL OR (supplier='oreilly' AND line_code IS NULL) THEN RETURN NULL; END IF;
 SELECT * INTO c FROM public.catalog_parts WHERE part_number=pn
 AND application_data#>>'{receipt_product_v1,supplier_key}'=supplier
 AND (supplier<>'oreilly' OR application_data#>>'{receipt_product_v1,line_code}'=line_code) ORDER BY created_at DESC,id DESC LIMIT 1;
 IF NOT FOUND THEN RETURN NULL; END IF;
 meta:=c.application_data->'receipt_product_v1';
 -- Withdrawal of the latest source does not fall back to a superseded capture.
 IF NOT EXISTS(SELECT 1 FROM public.listing_page_snapshots s WHERE s.id=(meta->>'snapshot_id')::uuid
 AND s.success IS TRUE AND s.http_status=200 AND s.html_sha256=meta->>'page_sha256' AND s.listing_url=c.supplier_url) THEN RETURN NULL; END IF;
 -- Image withdrawal is independent of the retained primary product/quote.
 -- Every published image still needs the original stock-source and byte proof.
 image_available:=coalesce(
 c.product_image_url=public.get_service_url()||'/storage/v1/object/public/catalog-images/'||(meta->>'image_storage_path')
 AND meta->>'image_sha256' ~ '^[0-9a-f]{64}$'
 AND meta->>'image_storage_path' ~ ('^receipt-products/'||(meta->>'image_sha256')||'\.(jpeg|png|webp)$')
 AND meta->>'image_source_url' ~ '^https://(cdn\.oerparts\.com|cdn\.classicindustries\.com|images(-prod)?\.oreillyauto\.com)/'
 AND EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='catalog-images' AND name=meta->>'image_storage_path'),false);
 RETURN jsonb_build_object('catalog_part_id',c.id,'name',c.name,'manufacturer',c.manufacturer,'part_number',c.part_number,
 'image_url',CASE WHEN image_available THEN c.product_image_url END,'page_url',c.supplier_url,'captured_at',meta->>'captured_at','source_role',meta->>'source_role',
 'quote_price',c.price_current,'currency',c.currency,'price_stale',(meta->>'captured_at')::timestamptz<now()-interval '7 days',
 'price_basis','current_supplier_quote','image_basis',CASE WHEN image_available THEN 'catalog_stock_image' END,
 'image_status',CASE WHEN image_available THEN 'retained' WHEN meta->>'image_status' IN ('not_provided','unqualified') THEN meta->>'image_status' ELSE 'unavailable' END);
END $function$
