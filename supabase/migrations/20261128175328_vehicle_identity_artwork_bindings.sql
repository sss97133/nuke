-- A vehicle points to shared artwork revisions; the files and mark catalogue are
-- not copied. These are curated presentation relationships, not factory identity
-- or physical installation evidence. Exact vehicle scope is deliberate: this
-- does not pick a winner among ambiguous canonical model rows.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '2s';

DO $$ BEGIN
 IF md5((SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_identity_artwork(uuid)'::regprocedure))
   IS DISTINCT FROM '69f140ae6bdbb252a14b48ae951672cc' THEN
   RAISE EXCEPTION 'Vehicle artwork reader drift; inspect before adding presentation bindings';
 END IF;
 IF md5((SELECT prosrc FROM pg_proc WHERE oid='public.guard_vehicle_identity_mark_asset()'::regprocedure))
   IS DISTINCT FROM 'd6296214b21018e14848a9ba851a5524' THEN
   RAISE EXCEPTION 'Identity artwork derivative-format dependency is not installed';
 END IF;
END $$;

CREATE TABLE public.vehicle_identity_artwork_bindings (
 id uuid PRIMARY KEY,
 vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
 canonical_make_id uuid NOT NULL REFERENCES public.canonical_makes(id),
 asset_id uuid NOT NULL REFERENCES public.vehicle_identity_mark_assets(id),
 supersedes_id uuid UNIQUE REFERENCES public.vehicle_identity_artwork_bindings(id),
 role text NOT NULL CHECK (role IN ('year','make','model')),
 display_label text NOT NULL CHECK (length(btrim(display_label)) BETWEEN 1 AND 120),
 make_text_guard text NOT NULL CHECK (length(btrim(make_text_guard)) BETWEEN 1 AND 120),
 model_text_guard text NOT NULL CHECK (length(btrim(model_text_guard)) BETWEEN 1 AND 120),
 year_start integer NOT NULL CHECK (year_start BETWEEN 1000 AND 9999),
 year_end integer NOT NULL CHECK (year_end BETWEEN year_start AND 9999),
 basis_kind text NOT NULL CHECK (basis_kind = 'catalogue_reference'),
 basis_note text NOT NULL CHECK (btrim(basis_note) <> ''),
 state text NOT NULL CHECK (state IN ('usable','withdrawn')),
 recorded_at timestamptz NOT NULL DEFAULT now(),
 CHECK (id IS DISTINCT FROM supersedes_id)
);
COMMENT ON TABLE public.vehicle_identity_artwork_bindings IS
 'Immutable exact-vehicle presentation edges to shared artwork. Canonical make key plus current make/model text and year guards prevent stale identity selection. Catalogue reference only, never factory trim, engine identity or installed-badge proof. Multiple eligible current edges for a role produce a conflict, never a newest-row winner.';
COMMENT ON COLUMN public.vehicle_identity_artwork_bindings.model_text_guard IS
 'Current vehicle display-value guard, not a canonical model link or cohort membership. Exact subject is vehicle_id; ambiguous canonical model resolution remains open.';
CREATE INDEX vehicle_identity_artwork_bindings_vehicle_role_idx ON public.vehicle_identity_artwork_bindings(vehicle_id,role);
CREATE INDEX vehicle_identity_artwork_bindings_make_idx ON public.vehicle_identity_artwork_bindings(canonical_make_id);
CREATE INDEX vehicle_identity_artwork_bindings_asset_idx ON public.vehicle_identity_artwork_bindings(asset_id);
ALTER TABLE public.vehicle_identity_artwork_bindings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Read visible vehicle artwork bindings" ON public.vehicle_identity_artwork_bindings
 FOR SELECT TO anon, authenticated USING (EXISTS (
   SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_identity_artwork_bindings.vehicle_id AND v.is_public AND v.deleted_at IS NULL));
REVOKE ALL ON public.vehicle_identity_artwork_bindings FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.vehicle_identity_artwork_bindings TO anon, authenticated, service_role;

CREATE FUNCTION public.guard_vehicle_identity_artwork_binding() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
DECLARE image public.vehicle_identity_mark_assets;
BEGIN
 IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Artwork applicability is immutable; record a superseding binding'; END IF;
 SELECT * INTO image FROM public.vehicle_identity_mark_assets WHERE id=NEW.asset_id;
 IF NOT FOUND OR image.asset_kind NOT IN ('raster','vector') THEN
   RAISE EXCEPTION 'Presentation requires a source-linked image derivative';
 END IF;
 IF NEW.supersedes_id IS NOT NULL AND NOT EXISTS (
   SELECT 1 FROM public.vehicle_identity_artwork_bindings previous WHERE previous.id=NEW.supersedes_id
     AND previous.vehicle_id=NEW.vehicle_id AND previous.role=NEW.role) THEN
   RAISE EXCEPTION 'A binding revision must supersede the same vehicle and role';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER vehicle_identity_artwork_binding_guard BEFORE INSERT OR UPDATE OR DELETE
 ON public.vehicle_identity_artwork_bindings FOR EACH ROW EXECUTE FUNCTION public.guard_vehicle_identity_artwork_binding();
REVOKE ALL ON FUNCTION public.guard_vehicle_identity_artwork_binding() FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.record_vehicle_identity_artwork_binding(p_binding jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE candidate public.vehicle_identity_artwork_bindings; previous public.vehicle_identity_artwork_bindings;
BEGIN
 candidate := jsonb_populate_record(NULL::public.vehicle_identity_artwork_bindings,p_binding);
 IF candidate.id IS NULL THEN RAISE EXCEPTION 'An explicit binding idempotency id is required'; END IF;
 SELECT * INTO previous FROM public.vehicle_identity_artwork_bindings WHERE id=candidate.id;
 IF FOUND THEN
   IF (to_jsonb(previous)-'recorded_at') IS DISTINCT FROM (to_jsonb(candidate)-'recorded_at') THEN
     RAISE EXCEPTION 'Binding id already records different evidence';
   END IF;
   RETURN previous.id;
 END IF;
 candidate.recorded_at := now();
 INSERT INTO public.vehicle_identity_artwork_bindings SELECT candidate.*;
 RETURN candidate.id;
END $$;
REVOKE ALL ON FUNCTION public.record_vehicle_identity_artwork_binding(jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.record_vehicle_identity_artwork_binding(jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.vehicle_identity_artwork(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$
 WITH subject AS MATERIALIZED (
   SELECT id,make,normalized_model,model,year,series,trim,body_style,canonical_make_id FROM public.vehicles
   WHERE id=p_vehicle_id AND is_public AND deleted_at IS NULL
 ), eligible AS MATERIALIZED (
   SELECT b.*, to_jsonb(a) AS image, to_jsonb(original) AS original
   FROM subject v JOIN public.vehicle_identity_artwork_bindings b ON b.vehicle_id=v.id
   JOIN public.vehicle_identity_mark_assets a ON a.id=b.asset_id
   JOIN public.vehicle_identity_mark_assets original ON original.id=a.source_asset_id
   WHERE b.state='usable' AND b.canonical_make_id=v.canonical_make_id
     AND v.year BETWEEN b.year_start AND b.year_end
     AND lower(btrim(b.make_text_guard))=lower(btrim(v.make))
     AND lower(btrim(b.model_text_guard))=lower(btrim(coalesce(v.normalized_model,v.model)))
     AND lower(btrim(b.display_label))=lower(btrim(CASE b.role
       WHEN 'year' THEN v.year::text WHEN 'make' THEN v.make WHEN 'model' THEN coalesce(v.normalized_model,v.model) END))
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
       'basis',jsonb_build_object('kind',e.basis_kind,'note',e.basis_note))))->0 END AS selected
   FROM (VALUES ('year'),('make'),('model')) roles(role) LEFT JOIN eligible e USING(role) GROUP BY role
 )
 SELECT jsonb_build_object('vehicle_id',v.id,'marks',coalesce((
   SELECT jsonb_agg(jsonb_build_object('identity_mark_id',m.id,'kind',m.mark_kind,
     'label',m.display_label,'assets',assets.rows) ORDER BY m.mark_kind,m.id)
   FROM public.resolve_vehicle_identity_marks(v.make,coalesce(v.normalized_model,v.model),v.year,v.series,v.trim,v.body_style) m
   CROSS JOIN LATERAL (
     SELECT jsonb_agg(to_jsonb(a) ORDER BY a.asset_kind,a.id) AS rows FROM public.vehicle_identity_mark_assets a
     WHERE a.identity_mark_id=m.id AND a.review_state='usable'
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=a.id)
       AND (a.asset_kind='source' OR EXISTS (
         SELECT 1 FROM public.vehicle_identity_mark_assets original WHERE original.id=a.source_asset_id
           AND original.review_state<>'withdrawn'
           AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=original.id)))
   ) assets WHERE assets.rows IS NOT NULL AND v.year IS NOT NULL AND v.make IS NOT NULL AND coalesce(v.normalized_model,v.model) IS NOT NULL
 ),'[]'::jsonb),'presentation',jsonb_build_object('version',1,
   'managed',EXISTS(SELECT 1 FROM public.vehicle_identity_artwork_bindings b WHERE b.vehicle_id=v.id),
   'identity_snapshot',jsonb_build_object('canonical_make_id',v.canonical_make_id,'year',v.year,'make',v.make,'model',coalesce(v.normalized_model,v.model)),
   'roles',(SELECT jsonb_agg(jsonb_build_object('role',role,'status',CASE WHEN n=0 THEN 'missing' WHEN n=1 THEN 'selected' ELSE 'conflict' END,
     'eligible_bindings',n,'binding_ids',binding_ids,'selected',selected) ORDER BY role) FROM slots))) FROM subject v;
$$;
COMMENT ON FUNCTION public.vehicle_identity_artwork(uuid) IS
 'Public visible-vehicle artwork: preserves legacy vetted marks and adds exact-subject, year/make/model-guarded presentation roles. Empty/missing/conflict remain explicit. Shared source and asset withdrawal propagate; catalogue presentation does not establish factory identity or installation.';

-- Shared public catalogue files are retained as content-addressed copies.
-- Register custody through the existing service writer, without any vehicle binding.
-- Capture dates remain unknown; catalogue retrieval dates are separate metadata.
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"522a0142-5fa6-40a1-b672-6dbeb668fcfe","identity_mark_id":null,"source_asset_id":null,"supersedes_id":null,"asset_kind":"source","label":"Pontiac year reference 1973\u20131973","asset_path":"/stacks/makes/emblems/pontiac-1973-full-line-cover-c59bf2b93096.jpg","sha256_base64":"xZvyuTCWjIRkGRvqR3XUMxEZkr/nDTwNaS4fTKs280E=","mime_type":"image/jpeg","width":1659,"height":1892,"source_url":"https://oldcarbrochures.org/United%20States/Pontiac/1973%20Pontiac/1973-Pontiac-Full-Line-Brochure/1973_Pontiac_Full_Line-01.jpg","source_context":"Retained catalogue reference. \"1973\" from the cover of the US 1973 Pontiac full-line brochure (\"Pontiac 1973\"), white serif on black. One printed year, 1973 only. The same brochure is also hosted at lov2xlr8.no. Single-colour print, so the cutout is a monochrome mark set in the text colour. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. The headline year (2026-11-11): the heaviest period numeral in the library, filled in the identity's ink. Re-cut with specks under 50 px dropped (--min-area), which also tightened its crop. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Period literature scan, reference identification; not evidence of what is installed on a specific car.","observed_at":null,"method":"retained_catalogue_original","method_parameters":{"retained_file":"pontiac-1973-full-line-cover.jpg","retrieved_on":"2026-11-11","publisher_page":"https://oldcarbrochures.org/United%20States/Pontiac/1973%20Pontiac/1973-Pontiac-Full-Line-Brochure/slides/1973_Pontiac_Full_Line-01.html","evidence_url":"https://www.lov2xlr8.no/brochures/pontiac/73pfull/73pfull.html"},"review_state":"reference","applicability_evidence":null}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"4f0860cb-0122-4946-9567-672b95c62bfe","identity_mark_id":null,"source_asset_id":"522a0142-5fa6-40a1-b672-6dbeb668fcfe","supersedes_id":null,"asset_kind":"raster","label":"Pontiac year reference 1973\u20131973","asset_path":"/stacks/makes/emblems/pontiac-1973-full-line-year-cut-65db6ae9627c.png","sha256_base64":"Zdtq6WJ8I+d+4emUpkSPUtPrX/fdtVFzTPgS0t+Rz0k=","mime_type":"image/png","width":341,"height":172,"source_url":"https://oldcarbrochures.org/United%20States/Pontiac/1973%20Pontiac/1973-Pontiac-Full-Line-Brochure/1973_Pontiac_Full_Line-01.jpg","source_context":"Retained catalogue reference. \"1973\" from the cover of the US 1973 Pontiac full-line brochure (\"Pontiac 1973\"), white serif on black. One printed year, 1973 only. The same brochure is also hosted at lov2xlr8.no. Single-colour print, so the cutout is a monochrome mark set in the text colour. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. The headline year (2026-11-11): the heaviest period numeral in the library, filled in the identity's ink. Re-cut with specks under 50 px dropped (--min-area), which also tightened its crop. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Period literature scan, reference identification; not evidence of what is installed on a specific car.","observed_at":null,"method":"retained_catalogue_cutout","method_parameters":{"retained_file":"pontiac-1973-full-line-year-cut.png","cutout":{"from":"pontiac-1973-full-line-cover.jpg","viewport":"988 223 341 172","command":"node nuke_frontend/scripts/cut-identity-lettering.cjs mono nuke_frontend/public/stacks/makes/pontiac-1973-full-line-cover.jpg \"979 201 359 202\" nuke_frontend/public/stacks/makes/pontiac-1973-full-line-year-cut.png l light 90 220 --min-area=50 --cap=1-60"},"presentation":{"tone":"monochrome","cap_height":0.936,"baseline":0.029}},"review_state":"usable","applicability_evidence":null}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"8f0032d2-bbf3-492b-9e97-018c1861bb12","identity_mark_id":null,"source_asset_id":null,"supersedes_id":null,"asset_kind":"source","label":"Pontiac make reference 1970\u20131973","asset_path":"/stacks/makes/emblems/pontiac-firebird-tail-letters-1970-1973-ac7ff6dd89d5.jpg","sha256_base64":"rH/23YnVOvIB1+R8RXf7Ix457T1zAq2UmimtyybQyRI=","mime_type":"image/jpeg","width":1000,"height":1000,"source_url":"https://cdn.oerparts.com/assets/images/ProductImg/K/K1049.jpg","source_context":"Retained catalogue reference. OER K1049: reproduction of the original \"PONTIAC\" rear tail panel letters for all 1970-73 Firebird models (GM 9855976-9855982), chrome die-cast with white painted faces. OER's installed photo (evidence) shows the letters on the tail panel. Firebird 1970-73 only. The cutout keeps the photographed chrome and painted faces and drops the white catalogue ground (enclosed counters too), with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: isolated specks under 200 px dropped (--min-area) and the rim pulled in 1 px with its colour taken from the chrome beside it (--defringe), so no crumbs sit between the letters and no ground rims them. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","observed_at":null,"method":"retained_catalogue_original","method_parameters":{"retained_file":"pontiac-firebird-tail-letters-1970-1973.jpg","retrieved_on":"2026-11-11","publisher_page":"https://www.oerparts.com/product/1973/pontiac/firebird/parts/k1049.html","evidence_url":"https://cdn.oerparts.com/assets/images/ProductImg/K/K1049_V2.JPG"},"review_state":"reference","applicability_evidence":null}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"c17fd861-7753-4221-95c3-3d1087da6398","identity_mark_id":null,"source_asset_id":"8f0032d2-bbf3-492b-9e97-018c1861bb12","supersedes_id":null,"asset_kind":"raster","label":"Pontiac make reference 1970\u20131973","asset_path":"/stacks/makes/emblems/pontiac-firebird-tail-letters-1970-1973-cut-ee82c2a1ec37.png","sha256_base64":"7oLCoew3F9BB3iLJ8gsKI46/WRh44gCPVsbP2DY6gZk=","mime_type":"image/png","width":1000,"height":87,"source_url":"https://cdn.oerparts.com/assets/images/ProductImg/K/K1049.jpg","source_context":"Retained catalogue reference. OER K1049: reproduction of the original \"PONTIAC\" rear tail panel letters for all 1970-73 Firebird models (GM 9855976-9855982), chrome die-cast with white painted faces. OER's installed photo (evidence) shows the letters on the tail panel. Firebird 1970-73 only. The cutout keeps the photographed chrome and painted faces and drops the white catalogue ground (enclosed counters too), with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: isolated specks under 200 px dropped (--min-area) and the rim pulled in 1 px with its colour taken from the chrome beside it (--defringe), so no crumbs sit between the letters and no ground rims them. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","observed_at":null,"method":"retained_catalogue_cutout","method_parameters":{"retained_file":"pontiac-firebird-tail-letters-1970-1973-cut.png","cutout":{"from":"pontiac-firebird-tail-letters-1970-1973.jpg","viewport":"0 456 1000 87","command":"node nuke_frontend/scripts/cut-identity-lettering.cjs chrome nuke_frontend/public/stacks/makes/pontiac-firebird-tail-letters-1970-1973.jpg \"0 445 1000 110\" nuke_frontend/public/stacks/makes/pontiac-firebird-tail-letters-1970-1973-cut.png --min-area=200 --defringe=1 --cap=0-999"},"presentation":{"tone":"chrome","cap_height":0.954,"baseline":0.023}},"review_state":"usable","applicability_evidence":null}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"e767a28e-aab8-4d4e-ae72-773e96fc4509","identity_mark_id":null,"source_asset_id":null,"supersedes_id":null,"asset_kind":"source","label":"Pontiac model reference 1971\u20131981","asset_path":"/stacks/makes/emblems/pontiac-firebird-fender-script-1971-1981-fafb65c3e1dc.jpg","sha256_base64":"+vtlw+HcI+2IMG535sfKECaJpiRIqXQ/YcE1xcfOcZ0=","mime_type":"image/jpeg","width":800,"height":156,"source_url":"https://cdn.oerparts.com/assets/images/ProductImg/4/486904.JPG","source_context":"Retained catalogue reference. OER 486904: reproduction \"Firebird\" front fender script, 1971-81 Pontiac Firebird (OER fitment includes 1973; Classic Industries Firebird catalogue p.1 lists 486904 for 1971-81). Viewport excludes the mounting nuts. The cutout keeps the photographed chrome and drops the white catalogue ground, with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: the counters seen through the part (F loop, both e counters, b and d bowls; --ground points) are ground, not metal; specks dropped and the rim pulled in 1 px with chrome-coloured edges (--defringe), so it sits clean on night and day surfaces. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","observed_at":null,"method":"retained_catalogue_original","method_parameters":{"retained_file":"pontiac-firebird-fender-script-1971-1981.jpg","retrieved_on":"2026-11-11","publisher_page":"https://www.oerparts.com/product/1973/pontiac/firebird/parts/486904.html","evidence_url":"https://promo2.classicindustries.com/hubfs/Classic_Industries/pdf-catalogs/Firebird/F_SEC_F.pdf?hsLang=en#page=1"},"review_state":"reference","applicability_evidence":null}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"a9be3f2f-0118-4b44-943b-eb5fd66c2d95","identity_mark_id":null,"source_asset_id":"e767a28e-aab8-4d4e-ae72-773e96fc4509","supersedes_id":null,"asset_kind":"raster","label":"Pontiac model reference 1971\u20131981","asset_path":"/stacks/makes/emblems/pontiac-firebird-fender-script-1971-1981-cut-f04ac7e29325.png","sha256_base64":"8ErH4pMlPI1s4GuPaH82x+aRV4qwjOrK50uaxP5zv5M=","mime_type":"image/png","width":800,"height":114,"source_url":"https://cdn.oerparts.com/assets/images/ProductImg/4/486904.JPG","source_context":"Retained catalogue reference. OER 486904: reproduction \"Firebird\" front fender script, 1971-81 Pontiac Firebird (OER fitment includes 1973; Classic Industries Firebird catalogue p.1 lists 486904 for 1971-81). Viewport excludes the mounting nuts. The cutout keeps the photographed chrome and drops the white catalogue ground, with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: the counters seen through the part (F loop, both e counters, b and d bowls; --ground points) are ground, not metal; specks dropped and the rim pulled in 1 px with chrome-coloured edges (--defringe), so it sits clean on night and day surfaces. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","observed_at":null,"method":"retained_catalogue_cutout","method_parameters":{"retained_file":"pontiac-firebird-fender-script-1971-1981-cut.png","cutout":{"from":"pontiac-firebird-fender-script-1971-1981.jpg","viewport":"0 0 800 114","command":"node nuke_frontend/scripts/cut-identity-lettering.cjs chrome nuke_frontend/public/stacks/makes/pontiac-firebird-fender-script-1971-1981.jpg \"0 0 800 118\" nuke_frontend/public/stacks/makes/pontiac-firebird-fender-script-1971-1981-cut.png \"--ground=100,27;350,55;350,84;462,71;730,72\" --min-area=50 --defringe=1 --cap=0-135"},"presentation":{"tone":"chrome","cap_height":0.974,"baseline":0.018}},"review_state":"usable","applicability_evidence":null}$artwork$::jsonb);
COMMIT;
