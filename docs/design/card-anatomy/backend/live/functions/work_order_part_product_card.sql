-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.work_order_part_product_card(p_work_order_part_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT jsonb_build_object('image_url', c.product_image_url, 'product_name', c.name, 'manufacturer', c.manufacturer,
    'part_number_as_printed', c.part_number, 'source', s.provider, 'page_url', l.evidence_url, 'match_basis', l.match_basis,
    'captured_at', l.captured_at,
    'image_basis', 'seller''s product photo of the matched product; not a photo of the installed part')
  FROM public.work_order_part_products l
  JOIN public.catalog_parts c ON c.id = l.catalog_part_id
  LEFT JOIN public.catalog_sources s ON s.id = c.catalog_id
  WHERE l.work_order_part_id = p_work_order_part_id AND l.superseded_at IS NULL
$function$
