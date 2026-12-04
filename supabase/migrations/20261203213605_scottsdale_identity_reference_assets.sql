-- Source-backed Scottsdale references in the existing immutable artwork owner.
-- No vehicle testimony, catalog claim, grants, policy or artwork binding changes.
-- The legacy catalogue's YE8 claim remains preserved; consumers display the cited
-- factory reference separately. Supplier reproduction applicability is not installation.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
DO $$ BEGIN
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.vehicle_identity_artwork(uuid)'::regprocedure)
    NOT IN ('cc5ceef9847f1c571a4a2b417d2f873b','20884821b5adb1bfdd944db94312fb8f') THEN
   RAISE EXCEPTION 'Identity artwork reader drift; rebase the source-year filter on the live reader';
 END IF;
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.record_vehicle_identity_mark_asset(jsonb)'::regprocedure)
    IS DISTINCT FROM 'a322a4b7f85d142fb517ffbb7a36577f' THEN
   RAISE EXCEPTION 'Identity artwork admission drift; inspect the sanctioned writer';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.vehicle_identity_marks WHERE id='09842404-d1cd-4ca2-a882-8a3e1bd4f053'
   AND brand='Chevrolet' AND family='Pickup' AND series_code='C10' AND trim_package='Scottsdale'
   AND mark_kind='trim_badge' AND display_label='SCOTTSDALE 10' AND vetted
   AND year_start=1975 AND year_end=1987 AND source_asset_id IS NULL) THEN
   RAISE EXCEPTION 'Scottsdale catalogue scope drift; recheck reference attachment';
 END IF;
END $$;

CREATE OR REPLACE FUNCTION public.vehicle_identity_artwork(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
 WITH subject AS MATERIALIZED (
   SELECT id,make,normalized_model,model,year,series,trim,body_style,canonical_make_id FROM public.vehicles
   WHERE id=p_vehicle_id AND is_public AND deleted_at IS NULL
 ), eligible AS MATERIALIZED (
   SELECT b.*, catalogue.id AS catalogue_id, catalogue.display_label, catalogue.provenance_note,
     catalogue.source_asset_id AS catalogue_source_id, to_jsonb(catalogue) AS catalogue,
     to_jsonb(a) AS image, to_jsonb(original) AS original
   FROM subject v JOIN public.vehicle_identity_artwork_bindings b ON b.vehicle_id=v.id
   JOIN public.vehicle_identity_mark_assets a ON a.id=b.asset_id
   JOIN public.vehicle_identity_marks catalogue ON catalogue.id=a.identity_mark_id
   JOIN public.vehicle_identity_mark_assets original ON original.id=a.source_asset_id
   WHERE b.state='usable' AND catalogue.public_reference IS TRUE AND catalogue.reference_state='reference'
     AND catalogue.canonical_make_id=v.canonical_make_id AND catalogue.source_asset_id=a.source_asset_id
     AND b.role=CASE catalogue.mark_kind WHEN 'year_wordmark' THEN 'year' WHEN 'marque_emblem' THEN 'make' WHEN 'model_wordmark' THEN 'model' END
     AND v.year BETWEEN catalogue.year_start AND catalogue.year_end
     AND lower(btrim(catalogue.brand))=lower(btrim(v.make))
     AND lower(btrim(catalogue.family))=lower(btrim(coalesce(v.normalized_model,v.model)))
     AND lower(btrim(catalogue.display_label))=lower(btrim(CASE b.role
       WHEN 'year' THEN v.year::text WHEN 'make' THEN v.make WHEN 'model' THEN coalesce(v.normalized_model,v.model) END))
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_marks successor WHERE successor.supersedes_id=catalogue.id)
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_artwork_bindings successor WHERE successor.supersedes_id=b.id)
     AND a.asset_kind IN ('raster','vector') AND a.review_state='usable'
     AND original.asset_kind='source' AND original.review_state IN ('reference','usable')
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=a.id)
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=original.id)
 ), slots AS (
   SELECT role, count(e.id) AS n,
     coalesce(jsonb_agg(e.id ORDER BY e.id) FILTER (WHERE e.id IS NOT NULL),'[]'::jsonb) AS binding_ids,
     CASE WHEN count(e.id)=1 THEN (jsonb_agg(jsonb_build_object('binding_id',e.id,'label',e.display_label,
       'asset',e.image,'original',e.original,
       'catalogue',e.catalogue,'basis',jsonb_build_object('kind','catalogue_reference','note',e.provenance_note,'reference_id',e.catalogue_id,'source_asset_id',e.catalogue_source_id),
       'assignment',jsonb_build_object('kind',e.basis_kind,'note',e.basis_note))))->0 END AS selected
   FROM (VALUES ('year'),('make'),('model')) roles(role) LEFT JOIN eligible e USING(role) GROUP BY role
 )
 SELECT jsonb_build_object('vehicle_id',v.id,'marks',coalesce((
   SELECT jsonb_agg(jsonb_build_object('identity_mark_id',m.id,'kind',m.mark_kind,
     'label',m.display_label,'assets',assets.rows) ORDER BY m.mark_kind,m.id)
   FROM public.resolve_vehicle_identity_marks(v.make,coalesce(v.normalized_model,v.model),v.year,v.series,v.trim,v.body_style) m
   CROSS JOIN LATERAL (
     SELECT jsonb_agg(to_jsonb(a) ORDER BY a.asset_kind,a.id) AS rows FROM public.vehicle_identity_mark_assets a
     WHERE a.identity_mark_id=m.id AND a.review_state='usable'
       -- identity_artwork_source_year_bounds_v1: source scope can be narrower than a legacy catalogue era.
       AND CASE
         WHEN NOT (a.method_parameters ? 'applicable_year_start')
          AND NOT (a.method_parameters ? 'applicable_year_end') THEN true
         WHEN a.method_parameters->>'applicable_year_start' ~ '^[1-9][0-9]{3}$'
          AND a.method_parameters->>'applicable_year_end' ~ '^[1-9][0-9]{3}$'
         THEN v.year BETWEEN (a.method_parameters->>'applicable_year_start')::integer
                         AND (a.method_parameters->>'applicable_year_end')::integer
         ELSE false
       END
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=a.id)
       AND (a.asset_kind='source' OR EXISTS (
         SELECT 1 FROM public.vehicle_identity_mark_assets original WHERE original.id=a.source_asset_id
           AND original.review_state<>'withdrawn'
           -- A derivative cannot broaden the original reference's year scope.
           AND CASE
             WHEN NOT (original.method_parameters ? 'applicable_year_start')
              AND NOT (original.method_parameters ? 'applicable_year_end') THEN true
             WHEN original.method_parameters->>'applicable_year_start' ~ '^[1-9][0-9]{3}$'
              AND original.method_parameters->>'applicable_year_end' ~ '^[1-9][0-9]{3}$'
             THEN v.year BETWEEN (original.method_parameters->>'applicable_year_start')::integer
                             AND (original.method_parameters->>'applicable_year_end')::integer
             ELSE false
           END
           AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=original.id)))
   ) assets WHERE assets.rows IS NOT NULL AND v.year IS NOT NULL AND v.make IS NOT NULL AND coalesce(v.normalized_model,v.model) IS NOT NULL
 ),'[]'::jsonb),'presentation',jsonb_build_object('version',1,
   'managed',EXISTS(SELECT 1 FROM public.vehicle_identity_artwork_bindings b WHERE b.vehicle_id=v.id),
   'identity_snapshot',jsonb_build_object('canonical_make_id',v.canonical_make_id,'year',v.year,'make',v.make,'model',coalesce(v.normalized_model,v.model)),
   'roles',(SELECT jsonb_agg(jsonb_build_object('role',role,'status',CASE WHEN n=0 THEN 'missing' WHEN n=1 THEN 'selected' ELSE 'conflict' END,
     'eligible_bindings',n,'binding_ids',binding_ids,'selected',selected) ORDER BY role) FROM slots))) FROM subject v;
$function$;

SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"57d1cef2-7918-58aa-bcca-309eb4c358be","identity_mark_id":"09842404-d1cd-4ca2-a882-8a3e1bd4f053","source_asset_id":null,"supersedes_id":null,"asset_kind":"source","label":"Scottsdale 10 reproduction emblems — NPD / OER","asset_path":"/stacks/makes/emblems/scottsdale-10-npd-product-40f960d68250.jpg","sha256_base64":"QPlg1oJQOAKsalY8/4WfmuE15WLhKOdb6mGsWTk4NUc=","mime_type":"image/jpeg","width":640,"height":480,"source_url":"https://www.npdlink.com/product/front-fender-emblems-scottsdale-10-pair-includes-fasteners-gm-licensed-restoration-part/210307","source_context":"National Parts Depot lists this OER reproduction pair for Chevrolet C/K half-ton pickups, 1981–1986, and R/V half-ton pickups, 1987. Fasteners included. This product photograph does not establish which emblems are fitted to this vehicle.","observed_at":null,"method":"retained_supplier_original","method_parameters":{"purpose":"replacement_product","supplier":"National Parts Depot","manufacturer":"OER","part_number":"K-8147-81S","unit":"pair","fitment_basis":"Supplier lists Chevrolet C/K 1/2-ton 1981–1986 and R/V 1/2-ton 1987. Check vehicle and mounting details with the supplier.","manufacturer_reference_url":"https://www.oerparts.com/product/14026445.html","manufacturer_part_number":"14026445","manufacturer_unit":"each","manufacturer_required_quantity":2,"source_image_url":"https://d2zl5tj7gmc4tr.cloudfront.net/images/products/k-8147-81s_20241012061032.jpg","retrieved_on":"2026-12-03","reference_only":true,"applicable_year_start":1981,"applicable_year_end":1987},"review_state":"usable","applicability_evidence":"https://www.npdlink.com/product/front-fender-emblems-scottsdale-10-pair-includes-fasteners-gm-licensed-restoration-part/210307; National Parts Depot product photograph of an OER reproduction pair. Supplier catalog reference, not a factory-original photograph or evidence that these parts are fitted to this vehicle. Supplier lists Chevrolet C/K half-ton 1981–1986 and R/V half-ton 1987."}$artwork$::jsonb);

SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"b4813f91-8339-5bc7-9a10-10cc2ecc130e","identity_mark_id":"09842404-d1cd-4ca2-a882-8a3e1bd4f053","source_asset_id":null,"supersedes_id":null,"asset_kind":"source","label":"1984 Chevrolet factory reference — Scottsdale Z62","asset_path":"/stacks/makes/emblems/chevrolet-1984-scottsdale-reference-p53-87a8f3f40b10.png","sha256_base64":"h6jz9AsQW1asvstMatyMdVNLC+6UHP5JVP2s2gaq0sQ=","mime_type":"image/png","width":1237,"height":1600,"source_url":"https://news.chevrolet.com/content/dam/company/no_search/heritage-archive-docs/vehicle-information-kits/chevrolet-trucks/1984-Chevrolet-Truck.pdf#page=53","source_context":"The 1984 Chevrolet factory reference identifies Scottsdale as RPO Z62 and includes front-fender nameplates with the series designation. Published September 1983. This specification does not confirm this vehicle’s original configuration or fitted parts.","observed_at":null,"method":"pdf_page_render","method_parameters":{"purpose":"factory_reference","publisher":"General Motors","document_title":"1984 Chevrolet Truck information kit","page":53,"published":"September 1983","rpo_code":"Z62","rpo_label":"Scottsdale model option","document_sha256_base64":"vTrpYTA3rEz8Ae8AbiaL9AgSYDydop0TfrRKtl/pEgA=","render_method":"pdftoppm -f 53 -singlefile -scale-to 1600 -png","catalog_claim_status":"The legacy catalog label YE8 is not supported by this factory reference.","retrieved_on":"2026-12-03","reference_only":true,"applicable_year_start":1984,"applicable_year_end":1984,"capture_note":"Full-page PNG rendering of PDF page 53, not extracted original emblem artwork; original PDF retained by source URL and SHA-256."},"review_state":"usable","applicability_evidence":"https://news.chevrolet.com/content/dam/company/no_search/heritage-archive-docs/vehicle-information-kits/chevrolet-trucks/1984-Chevrolet-Truck.pdf#page=53; Full-page rendering of PDF page 53 from the 1984 Chevrolet Truck information kit, published September 1983. The factory page identifies the Scottsdale model option as RPO Z62 and specifies front-fender nameplates with series designation. A reference specification does not establish this vehicle’s fitted parts. This retained PNG is a rendered page capture, not extracted original emblem artwork."}$artwork$::jsonb);

COMMIT;
