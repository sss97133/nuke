-- Original source -> registered catalogue reference -> image derivative -> exact
-- vehicle assignment. Role and era scope belong to the source-keyed catalogue,
-- not self-declared vehicle bindings. References do not certify factory identity
-- or installation, and do not choose among ambiguous canonical model rows.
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
 IF (SELECT md5(pg_get_constraintdef(oid,false)) FROM pg_constraint
   WHERE conrelid='public.vehicle_identity_marks'::regclass AND conname='vehicle_identity_marks_mark_kind_check')
   IS DISTINCT FROM '37aecc8264e58f359fdbed491427cc07' THEN
   RAISE EXCEPTION 'Identity mark catalogue drift; inspect before adding source references';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_attribute a JOIN pg_attrdef d
   ON d.adrelid=a.attrelid AND d.adnum=a.attnum
   WHERE a.attrelid='public.vehicle_identity_marks'::regclass AND a.attname='unique_identity_mark_idx'
     AND a.attgenerated='s' AND md5(pg_get_expr(d.adbin,d.adrelid))='6be3e327283f7a45484c5fef28421e70')
   OR NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.vehicle_identity_marks'::regclass
     AND conname='vehicle_identity_marks_unique_identity_mark_idx_key' AND contype='u'
     AND pg_get_constraintdef(oid)='UNIQUE (unique_identity_mark_idx)') THEN
   RAISE EXCEPTION 'Legacy generated catalogue key drift; inspect before adding source references';
 END IF;
END $$;

-- Extend the existing mark catalogue with an explicitly public, source-keyed
-- reference class. Reference artwork is not a vetted factory/installation claim.
ALTER TABLE public.vehicle_identity_marks
 ADD COLUMN canonical_make_id uuid REFERENCES public.canonical_makes(id),
 ADD COLUMN source_asset_id uuid REFERENCES public.vehicle_identity_mark_assets(id),
 ADD COLUMN supersedes_id uuid UNIQUE REFERENCES public.vehicle_identity_marks(id),
 ADD COLUMN reference_state text,
 ADD COLUMN public_reference boolean NOT NULL DEFAULT false,
 ALTER COLUMN typography_style DROP NOT NULL,
 ALTER COLUMN border_treatment DROP NOT NULL,
 ALTER COLUMN primary_color DROP NOT NULL,
 ALTER COLUMN secondary_color DROP NOT NULL,
 ALTER COLUMN svg_markup DROP NOT NULL,
 DROP CONSTRAINT vehicle_identity_marks_mark_kind_check;
-- Keep the original UNIQUE constraint and every legacy generated key intact,
-- including existing ON CONFLICT (unique_identity_mark_idx) writers. Immutable
-- source references use their row IDs and explicit supersession edges; they do
-- not occupy the legacy one-row-per-scope slot. NULLs remain distinct in this
-- unchanged UNIQUE constraint, allowing a same-scope reference successor.
ALTER TABLE public.vehicle_identity_marks ALTER COLUMN unique_identity_mark_idx SET EXPRESSION AS (
 CASE WHEN source_asset_id IS NULL THEN
   lower(brand) || '|' || lower(COALESCE(family, '')) || '|' ||
   lower(COALESCE(series_code, '')) || '|' || lower(COALESCE(trim_package, '')) || '|' ||
   lower(COALESCE(body_style, '')) || '|' || year_start::text || '|' || year_end::text || '|' || mark_kind
 ELSE NULL END
);
ALTER TABLE public.vehicle_identity_marks
 ADD CONSTRAINT vehicle_identity_marks_mark_kind_check CHECK
   (mark_kind IN ('marque_emblem','series_badge','trim_badge','model_wordmark','body_silhouette','year_wordmark')),
 ADD CONSTRAINT vehicle_identity_marks_reference_class_check CHECK (
   (source_asset_id IS NULL AND canonical_make_id IS NULL AND reference_state IS NULL AND supersedes_id IS NULL
     AND public_reference IS FALSE AND mark_kind<>'year_wordmark'
     AND typography_style IS NOT NULL AND border_treatment IS NOT NULL
     AND primary_color IS NOT NULL AND secondary_color IS NOT NULL AND svg_markup IS NOT NULL)
   OR (source_asset_id IS NOT NULL AND canonical_make_id IS NOT NULL AND reference_state IS NOT NULL
     AND reference_state IN ('reference','withdrawn') AND public_reference IS TRUE AND vetted IS FALSE
     AND btrim(brand)<>'' AND length(btrim(coalesce(family,''))) BETWEEN 1 AND 120
     AND btrim(provenance_note)<>'' AND year_start BETWEEN 1000 AND 9999 AND year_end BETWEEN year_start AND 9999
     AND typography_style IS NULL AND border_treatment IS NULL AND primary_color IS NULL
     AND secondary_color IS NULL AND svg_markup IS NULL AND accent_color IS NULL AND sub_label IS NULL
     AND series_code IS NULL AND trim_package IS NULL AND body_style IS NULL AND rpo_code IS NULL AND fender_placement IS NULL
     AND id IS DISTINCT FROM supersedes_id
     AND CASE mark_kind
       WHEN 'year_wordmark' THEN year_start=year_end AND display_label=year_start::text
       WHEN 'marque_emblem' THEN lower(btrim(display_label))=lower(btrim(brand))
       WHEN 'model_wordmark' THEN lower(btrim(display_label))=lower(btrim(family))
       ELSE false END));
COMMENT ON COLUMN public.vehicle_identity_marks.reference_state IS
 'Source-keyed catalogue reference only, never factory fitment or installation. Current reference rows are immutable; correction/withdrawal appends a successor. Legacy vetted marks have NULL reference fields.';
COMMENT ON COLUMN public.vehicle_identity_marks.public_reference IS
 'Explicit publication of the complete source-linked reference class. Defaults false; no legacy unvetted row becomes publicly readable.';
COMMENT ON COLUMN public.vehicle_identity_marks.canonical_make_id IS
 'Canonical maker of a source-reference label; NULL for untouched legacy catalogue rows. No canonical model winner is inferred.';
COMMENT ON COLUMN public.vehicle_identity_marks.source_asset_id IS
 'Exact original artwork witness, checked to have asset_kind source. A selected derivative must cite this same source revision.';
COMMENT ON COLUMN public.vehicle_identity_marks.supersedes_id IS
 'Immutable source-reference correction or withdrawal within the same maker, family and role. Current readers exclude a predecessor even when its successor is withdrawn.';
CREATE INDEX vehicle_identity_marks_reference_source_idx ON public.vehicle_identity_marks(source_asset_id) WHERE source_asset_id IS NOT NULL;
CREATE INDEX vehicle_identity_marks_reference_make_idx ON public.vehicle_identity_marks(canonical_make_id) WHERE canonical_make_id IS NOT NULL;
CREATE POLICY "Read explicitly public source-linked mark references" ON public.vehicle_identity_marks
 FOR SELECT TO anon,authenticated USING (public_reference IS TRUE AND source_asset_id IS NOT NULL
   AND canonical_make_id IS NOT NULL AND reference_state IN ('reference','withdrawn'));

CREATE FUNCTION public.guard_vehicle_identity_mark_reference() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
 IF TG_OP='DELETE' THEN
   IF OLD.source_asset_id IS NOT NULL THEN RAISE EXCEPTION 'Source-linked mark references are immutable; record a successor'; END IF;
   RETURN OLD;
 END IF;
 IF TG_OP='UPDATE' AND (OLD.source_asset_id IS NOT NULL OR NEW.source_asset_id IS NOT NULL) THEN
   RAISE EXCEPTION 'Source-linked mark references are immutable; record a successor';
 END IF;
 IF NEW.source_asset_id IS NOT NULL THEN
   IF NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets source
     WHERE source.id=NEW.source_asset_id AND source.asset_kind='source') THEN
     RAISE EXCEPTION 'A mark reference must cite an original artwork source';
   END IF;
   IF NOT EXISTS (SELECT 1 FROM public.canonical_makes make WHERE make.id=NEW.canonical_make_id
     AND lower(btrim(make.canonical_name))=lower(btrim(NEW.brand))) THEN
     RAISE EXCEPTION 'Mark reference make key and label disagree';
   END IF;
   IF NEW.supersedes_id IS NOT NULL AND NOT EXISTS (
     SELECT 1 FROM public.vehicle_identity_marks previous WHERE previous.id=NEW.supersedes_id
       AND previous.source_asset_id IS NOT NULL AND previous.canonical_make_id=NEW.canonical_make_id
       AND previous.mark_kind=NEW.mark_kind AND lower(btrim(previous.family))=lower(btrim(NEW.family))) THEN
     RAISE EXCEPTION 'A mark reference must supersede the same make, family and role';
   END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER vehicle_identity_mark_reference_guard BEFORE INSERT OR UPDATE OR DELETE ON public.vehicle_identity_marks
 FOR EACH ROW EXECUTE FUNCTION public.guard_vehicle_identity_mark_reference();
REVOKE ALL ON FUNCTION public.guard_vehicle_identity_mark_reference() FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.record_vehicle_identity_mark_reference(p_reference jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE candidate public.vehicle_identity_marks; previous public.vehicle_identity_marks; expected jsonb;
BEGIN
 IF jsonb_typeof(p_reference) IS DISTINCT FROM 'object' THEN
   RAISE EXCEPTION 'Only source-reference catalogue fields may be registered';
 END IF;
 IF EXISTS (
   SELECT 1 FROM jsonb_object_keys(p_reference) key WHERE key<>ALL(ARRAY[
     'id','brand','family','year_start','year_end','mark_kind','display_label','provenance_note',
     'canonical_make_id','source_asset_id','supersedes_id','reference_state','public_reference'])) THEN
   RAISE EXCEPTION 'Only source-reference catalogue fields may be registered';
 END IF;
 candidate := jsonb_populate_record(NULL::public.vehicle_identity_marks,p_reference);
 IF candidate.id IS NULL OR candidate.source_asset_id IS NULL OR candidate.public_reference IS DISTINCT FROM true THEN
   RAISE EXCEPTION 'An explicit id, original source and public-reference decision are required';
 END IF;
 expected := jsonb_build_object('id',candidate.id,'brand',candidate.brand,'family',candidate.family,
   'year_start',candidate.year_start,'year_end',candidate.year_end,'mark_kind',candidate.mark_kind,
   'display_label',candidate.display_label,'provenance_note',candidate.provenance_note,
   'canonical_make_id',candidate.canonical_make_id,
   'source_asset_id',candidate.source_asset_id,'supersedes_id',candidate.supersedes_id,
   'reference_state',candidate.reference_state,'public_reference',candidate.public_reference,'vetted',false);
 SELECT * INTO previous FROM public.vehicle_identity_marks WHERE id=candidate.id;
 IF FOUND THEN
   IF expected IS DISTINCT FROM (SELECT jsonb_object_agg(key,to_jsonb(previous)->key) FROM jsonb_object_keys(expected) key) THEN
     RAISE EXCEPTION 'Mark reference id already records different evidence';
   END IF;
   RETURN previous.id;
 END IF;
 INSERT INTO public.vehicle_identity_marks(id,brand,family,year_start,year_end,mark_kind,display_label,
   provenance_note,canonical_make_id,source_asset_id,supersedes_id,reference_state,public_reference,
   vetted,typography_style,border_treatment,primary_color,secondary_color,svg_markup)
 VALUES(candidate.id,candidate.brand,candidate.family,candidate.year_start,candidate.year_end,candidate.mark_kind,candidate.display_label,
   candidate.provenance_note,candidate.canonical_make_id,candidate.source_asset_id,candidate.supersedes_id,
   candidate.reference_state,candidate.public_reference,false,NULL,NULL,NULL,NULL,NULL);
 RETURN candidate.id;
END $$;
REVOKE ALL ON FUNCTION public.record_vehicle_identity_mark_reference(jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.record_vehicle_identity_mark_reference(jsonb) TO service_role;


CREATE TABLE public.vehicle_identity_artwork_bindings (
 id uuid PRIMARY KEY,
 vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
 asset_id uuid NOT NULL REFERENCES public.vehicle_identity_mark_assets(id),
 supersedes_id uuid UNIQUE REFERENCES public.vehicle_identity_artwork_bindings(id),
 role text NOT NULL CHECK (role IN ('year','make','model')),
 basis_kind text NOT NULL CHECK (basis_kind = 'curator_assignment'),
 basis_note text NOT NULL CHECK (btrim(basis_note) <> ''),
 state text NOT NULL CHECK (state IN ('usable','withdrawn')),
 recorded_at timestamptz NOT NULL DEFAULT now(),
 CHECK (id IS DISTINCT FROM supersedes_id)
);
COMMENT ON TABLE public.vehicle_identity_artwork_bindings IS
 'Immutable exact-vehicle assignments to source-keyed catalogue artwork. Role, label, make, family and era scope are inherited through the derivative identity_mark_id. No factory or installation assertion. Multiple eligible current assignments produce a conflict without a winner.';
CREATE INDEX vehicle_identity_artwork_bindings_vehicle_role_idx ON public.vehicle_identity_artwork_bindings(vehicle_id,role);
CREATE INDEX vehicle_identity_artwork_bindings_asset_idx ON public.vehicle_identity_artwork_bindings(asset_id);
ALTER TABLE public.vehicle_identity_artwork_bindings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Read visible vehicle artwork bindings" ON public.vehicle_identity_artwork_bindings
 FOR SELECT TO anon, authenticated USING (EXISTS (
   SELECT 1 FROM public.vehicles v WHERE v.id=vehicle_identity_artwork_bindings.vehicle_id AND v.is_public AND v.deleted_at IS NULL));
REVOKE ALL ON public.vehicle_identity_artwork_bindings FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.vehicle_identity_artwork_bindings TO anon, authenticated, service_role;

CREATE FUNCTION public.guard_vehicle_identity_artwork_binding() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
DECLARE image public.vehicle_identity_mark_assets; catalogue public.vehicle_identity_marks; target public.vehicles; expected_role text;
BEGIN
 IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Artwork applicability is immutable; record a superseding binding'; END IF;
 SELECT * INTO image FROM public.vehicle_identity_mark_assets WHERE id=NEW.asset_id;
 IF NOT FOUND OR image.asset_kind NOT IN ('raster','vector') THEN
   RAISE EXCEPTION 'Presentation requires a source-linked image derivative';
 END IF;
 SELECT * INTO catalogue FROM public.vehicle_identity_marks WHERE id=image.identity_mark_id;
 IF NOT FOUND OR catalogue.source_asset_id IS DISTINCT FROM image.source_asset_id
   OR catalogue.reference_state IS NULL OR catalogue.public_reference IS DISTINCT FROM true THEN
   RAISE EXCEPTION 'Artwork must inherit a public catalogue reference from its exact original';
 END IF;
 expected_role := CASE catalogue.mark_kind WHEN 'year_wordmark' THEN 'year' WHEN 'marque_emblem' THEN 'make' WHEN 'model_wordmark' THEN 'model' END;
 IF NEW.role IS DISTINCT FROM expected_role THEN RAISE EXCEPTION 'Artwork catalogue role does not match assignment'; END IF;
 IF NEW.state='usable' THEN
   IF image.review_state<>'usable' OR catalogue.reference_state<>'reference'
     OR EXISTS (SELECT 1 FROM public.vehicle_identity_marks newer WHERE newer.supersedes_id=catalogue.id)
     OR EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=image.id)
     OR NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets original WHERE original.id=image.source_asset_id
       AND original.asset_kind='source' AND original.review_state IN ('reference','usable')
       AND NOT EXISTS (SELECT 1 FROM public.vehicle_identity_mark_assets newer WHERE newer.supersedes_id=original.id)) THEN
     RAISE EXCEPTION 'Catalogue artwork or source is not current and usable';
   END IF;
   SELECT * INTO target FROM public.vehicles WHERE id=NEW.vehicle_id;
   IF NOT FOUND OR target.canonical_make_id IS DISTINCT FROM catalogue.canonical_make_id
     OR target.year IS NULL OR target.year NOT BETWEEN catalogue.year_start AND catalogue.year_end
     OR lower(btrim(coalesce(target.make,'')))<>lower(btrim(catalogue.brand))
     OR lower(btrim(coalesce(target.normalized_model,target.model,'')))<>lower(btrim(catalogue.family))
     OR lower(btrim(catalogue.display_label))<>lower(btrim(CASE expected_role
       WHEN 'year' THEN target.year::text WHEN 'make' THEN target.make WHEN 'model' THEN coalesce(target.normalized_model,target.model) END)) THEN
     RAISE EXCEPTION 'Vehicle is outside the registered catalogue applicability';
   END IF;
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
 IF jsonb_typeof(p_binding) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'A binding object is required'; END IF;
 IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_binding) key WHERE key<>ALL(ARRAY[
   'id','vehicle_id','asset_id','supersedes_id','role','basis_kind','basis_note','state'])) THEN
   RAISE EXCEPTION 'Binding scope belongs to the registered catalogue, not assignment fields';
 END IF;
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

-- Previously retained public files; immutable copies and source-keyed references.
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"522a0142-5fa6-40a1-b672-6dbeb668fcfe","identity_mark_id":null,"source_asset_id":null,"supersedes_id":null,"asset_kind":"source","label":"Pontiac year reference 1973\u20131973","asset_path":"/stacks/makes/emblems/pontiac-1973-full-line-cover-c59bf2b93096.jpg","sha256_base64":"xZvyuTCWjIRkGRvqR3XUMxEZkr/nDTwNaS4fTKs280E=","mime_type":"image/jpeg","width":1659,"height":1892,"source_url":"https://oldcarbrochures.org/United%20States/Pontiac/1973%20Pontiac/1973-Pontiac-Full-Line-Brochure/1973_Pontiac_Full_Line-01.jpg","source_context":"Retained catalogue reference. \"1973\" from the cover of the US 1973 Pontiac full-line brochure (\"Pontiac 1973\"), white serif on black. One printed year, 1973 only. The same brochure is also hosted at lov2xlr8.no. Single-colour print, so the cutout is a monochrome mark set in the text colour. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. The headline year (2026-11-11): the heaviest period numeral in the library, filled in the identity's ink. Re-cut with specks under 50 px dropped (--min-area), which also tightened its crop. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Period literature scan, reference identification; not evidence of what is installed on a specific car.","observed_at":null,"method":"retained_catalogue_original","method_parameters":{"retained_file":"pontiac-1973-full-line-cover.jpg","retrieved_on":"2026-11-11","publisher_page":"https://oldcarbrochures.org/United%20States/Pontiac/1973%20Pontiac/1973-Pontiac-Full-Line-Brochure/slides/1973_Pontiac_Full_Line-01.html","evidence_url":"https://www.lov2xlr8.no/brochures/pontiac/73pfull/73pfull.html"},"review_state":"reference","applicability_evidence":null}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"8f0032d2-bbf3-492b-9e97-018c1861bb12","identity_mark_id":null,"source_asset_id":null,"supersedes_id":null,"asset_kind":"source","label":"Pontiac make reference 1970\u20131973","asset_path":"/stacks/makes/emblems/pontiac-firebird-tail-letters-1970-1973-ac7ff6dd89d5.jpg","sha256_base64":"rH/23YnVOvIB1+R8RXf7Ix457T1zAq2UmimtyybQyRI=","mime_type":"image/jpeg","width":1000,"height":1000,"source_url":"https://cdn.oerparts.com/assets/images/ProductImg/K/K1049.jpg","source_context":"Retained catalogue reference. OER K1049: reproduction of the original \"PONTIAC\" rear tail panel letters for all 1970-73 Firebird models (GM 9855976-9855982), chrome die-cast with white painted faces. OER's installed photo (evidence) shows the letters on the tail panel. Firebird 1970-73 only. The cutout keeps the photographed chrome and painted faces and drops the white catalogue ground (enclosed counters too), with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: isolated specks under 200 px dropped (--min-area) and the rim pulled in 1 px with its colour taken from the chrome beside it (--defringe), so no crumbs sit between the letters and no ground rims them. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","observed_at":null,"method":"retained_catalogue_original","method_parameters":{"retained_file":"pontiac-firebird-tail-letters-1970-1973.jpg","retrieved_on":"2026-11-11","publisher_page":"https://www.oerparts.com/product/1973/pontiac/firebird/parts/k1049.html","evidence_url":"https://cdn.oerparts.com/assets/images/ProductImg/K/K1049_V2.JPG"},"review_state":"reference","applicability_evidence":null}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"e767a28e-aab8-4d4e-ae72-773e96fc4509","identity_mark_id":null,"source_asset_id":null,"supersedes_id":null,"asset_kind":"source","label":"Pontiac model reference 1971\u20131981","asset_path":"/stacks/makes/emblems/pontiac-firebird-fender-script-1971-1981-fafb65c3e1dc.jpg","sha256_base64":"+vtlw+HcI+2IMG535sfKECaJpiRIqXQ/YcE1xcfOcZ0=","mime_type":"image/jpeg","width":800,"height":156,"source_url":"https://cdn.oerparts.com/assets/images/ProductImg/4/486904.JPG","source_context":"Retained catalogue reference. OER 486904: reproduction \"Firebird\" front fender script, 1971-81 Pontiac Firebird (OER fitment includes 1973; Classic Industries Firebird catalogue p.1 lists 486904 for 1971-81). Viewport excludes the mounting nuts. The cutout keeps the photographed chrome and drops the white catalogue ground, with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: the counters seen through the part (F loop, both e counters, b and d bowls; --ground points) are ground, not metal; specks dropped and the rim pulled in 1 px with chrome-coloured edges (--defringe), so it sits clean on night and day surfaces. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","observed_at":null,"method":"retained_catalogue_original","method_parameters":{"retained_file":"pontiac-firebird-fender-script-1971-1981.jpg","retrieved_on":"2026-11-11","publisher_page":"https://www.oerparts.com/product/1973/pontiac/firebird/parts/486904.html","evidence_url":"https://promo2.classicindustries.com/hubfs/Classic_Industries/pdf-catalogs/Firebird/F_SEC_F.pdf?hsLang=en#page=1"},"review_state":"reference","applicability_evidence":null}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_reference($reference${"id":"7db4fb75-49a3-451a-8fef-88d0a549a709","brand":"Pontiac","family":"Firebird","year_start":1973,"year_end":1973,"mark_kind":"year_wordmark","display_label":"1973","provenance_note":"Retained catalogue reference: https://oldcarbrochures.org/United%20States/Pontiac/1973%20Pontiac/1973-Pontiac-Full-Line-Brochure/slides/1973_Pontiac_Full_Line-01.html. \"1973\" from the cover of the US 1973 Pontiac full-line brochure (\"Pontiac 1973\"), white serif on black. One printed year, 1973 only. The same brochure is also hosted at lov2xlr8.no. Single-colour print, so the cutout is a monochrome mark set in the text colour. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. The headline year (2026-11-11): the heaviest period numeral in the library, filled in the identity's ink. Re-cut with specks under 50 px dropped (--min-area), which also tightened its crop. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Period literature scan, reference identification; not evidence of what is installed on a specific car.","canonical_make_id":"28df05cf-f835-48fc-81c9-2780f80ea252","source_asset_id":"522a0142-5fa6-40a1-b672-6dbeb668fcfe","supersedes_id":null,"reference_state":"reference","public_reference":true}$reference$::jsonb);
SELECT public.record_vehicle_identity_mark_reference($reference${"id":"381150e6-5a84-4f1c-9b62-5fc21bf1af59","brand":"Pontiac","family":"Firebird","year_start":1970,"year_end":1973,"mark_kind":"marque_emblem","display_label":"PONTIAC","provenance_note":"Retained catalogue reference: https://www.oerparts.com/product/1973/pontiac/firebird/parts/k1049.html. OER K1049: reproduction of the original \"PONTIAC\" rear tail panel letters for all 1970-73 Firebird models (GM 9855976-9855982), chrome die-cast with white painted faces. OER's installed photo (evidence) shows the letters on the tail panel. Firebird 1970-73 only. The cutout keeps the photographed chrome and painted faces and drops the white catalogue ground (enclosed counters too), with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: isolated specks under 200 px dropped (--min-area) and the rim pulled in 1 px with its colour taken from the chrome beside it (--defringe), so no crumbs sit between the letters and no ground rims them. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","canonical_make_id":"28df05cf-f835-48fc-81c9-2780f80ea252","source_asset_id":"8f0032d2-bbf3-492b-9e97-018c1861bb12","supersedes_id":null,"reference_state":"reference","public_reference":true}$reference$::jsonb);
SELECT public.record_vehicle_identity_mark_reference($reference${"id":"5e066899-5840-4f83-bbe9-98b21184e662","brand":"Pontiac","family":"Firebird","year_start":1971,"year_end":1981,"mark_kind":"model_wordmark","display_label":"Firebird","provenance_note":"Retained catalogue reference: https://www.oerparts.com/product/1973/pontiac/firebird/parts/486904.html. OER 486904: reproduction \"Firebird\" front fender script, 1971-81 Pontiac Firebird (OER fitment includes 1973; Classic Industries Firebird catalogue p.1 lists 486904 for 1971-81). Viewport excludes the mounting nuts. The cutout keeps the photographed chrome and drops the white catalogue ground, with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: the counters seen through the part (F loop, both e counters, b and d bowls; --ground points) are ground, not metal; specks dropped and the rim pulled in 1 px with chrome-coloured edges (--defringe), so it sits clean on night and day surfaces. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","canonical_make_id":"28df05cf-f835-48fc-81c9-2780f80ea252","source_asset_id":"e767a28e-aab8-4d4e-ae72-773e96fc4509","supersedes_id":null,"reference_state":"reference","public_reference":true}$reference$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"4f0860cb-0122-4946-9567-672b95c62bfe","identity_mark_id":"7db4fb75-49a3-451a-8fef-88d0a549a709","source_asset_id":"522a0142-5fa6-40a1-b672-6dbeb668fcfe","supersedes_id":null,"asset_kind":"raster","label":"Pontiac year reference 1973\u20131973","asset_path":"/stacks/makes/emblems/pontiac-1973-full-line-year-cut-65db6ae9627c.png","sha256_base64":"Zdtq6WJ8I+d+4emUpkSPUtPrX/fdtVFzTPgS0t+Rz0k=","mime_type":"image/png","width":341,"height":172,"source_url":"https://oldcarbrochures.org/United%20States/Pontiac/1973%20Pontiac/1973-Pontiac-Full-Line-Brochure/1973_Pontiac_Full_Line-01.jpg","source_context":"Retained catalogue reference. \"1973\" from the cover of the US 1973 Pontiac full-line brochure (\"Pontiac 1973\"), white serif on black. One printed year, 1973 only. The same brochure is also hosted at lov2xlr8.no. Single-colour print, so the cutout is a monochrome mark set in the text colour. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. The headline year (2026-11-11): the heaviest period numeral in the library, filled in the identity's ink. Re-cut with specks under 50 px dropped (--min-area), which also tightened its crop. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Period literature scan, reference identification; not evidence of what is installed on a specific car.","observed_at":null,"method":"retained_catalogue_cutout","method_parameters":{"retained_file":"pontiac-1973-full-line-year-cut.png","cutout":{"from":"pontiac-1973-full-line-cover.jpg","viewport":"988 223 341 172","command":"node nuke_frontend/scripts/cut-identity-lettering.cjs mono nuke_frontend/public/stacks/makes/pontiac-1973-full-line-cover.jpg \"979 201 359 202\" nuke_frontend/public/stacks/makes/pontiac-1973-full-line-year-cut.png l light 90 220 --min-area=50 --cap=1-60"},"presentation":{"tone":"monochrome","cap_height":0.936,"baseline":0.029}},"review_state":"usable","applicability_evidence":"Source-keyed catalogue reference 7db4fb75-49a3-451a-8fef-88d0a549a709; not factory fitment or installation."}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"c17fd861-7753-4221-95c3-3d1087da6398","identity_mark_id":"381150e6-5a84-4f1c-9b62-5fc21bf1af59","source_asset_id":"8f0032d2-bbf3-492b-9e97-018c1861bb12","supersedes_id":null,"asset_kind":"raster","label":"Pontiac make reference 1970\u20131973","asset_path":"/stacks/makes/emblems/pontiac-firebird-tail-letters-1970-1973-cut-ee82c2a1ec37.png","sha256_base64":"7oLCoew3F9BB3iLJ8gsKI46/WRh44gCPVsbP2DY6gZk=","mime_type":"image/png","width":1000,"height":87,"source_url":"https://cdn.oerparts.com/assets/images/ProductImg/K/K1049.jpg","source_context":"Retained catalogue reference. OER K1049: reproduction of the original \"PONTIAC\" rear tail panel letters for all 1970-73 Firebird models (GM 9855976-9855982), chrome die-cast with white painted faces. OER's installed photo (evidence) shows the letters on the tail panel. Firebird 1970-73 only. The cutout keeps the photographed chrome and painted faces and drops the white catalogue ground (enclosed counters too), with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: isolated specks under 200 px dropped (--min-area) and the rim pulled in 1 px with its colour taken from the chrome beside it (--defringe), so no crumbs sit between the letters and no ground rims them. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","observed_at":null,"method":"retained_catalogue_cutout","method_parameters":{"retained_file":"pontiac-firebird-tail-letters-1970-1973-cut.png","cutout":{"from":"pontiac-firebird-tail-letters-1970-1973.jpg","viewport":"0 456 1000 87","command":"node nuke_frontend/scripts/cut-identity-lettering.cjs chrome nuke_frontend/public/stacks/makes/pontiac-firebird-tail-letters-1970-1973.jpg \"0 445 1000 110\" nuke_frontend/public/stacks/makes/pontiac-firebird-tail-letters-1970-1973-cut.png --min-area=200 --defringe=1 --cap=0-999"},"presentation":{"tone":"chrome","cap_height":0.954,"baseline":0.023}},"review_state":"usable","applicability_evidence":"Source-keyed catalogue reference 381150e6-5a84-4f1c-9b62-5fc21bf1af59; not factory fitment or installation."}$artwork$::jsonb);
SELECT public.record_vehicle_identity_mark_asset($artwork${"id":"a9be3f2f-0118-4b44-943b-eb5fd66c2d95","identity_mark_id":"5e066899-5840-4f83-bbe9-98b21184e662","source_asset_id":"e767a28e-aab8-4d4e-ae72-773e96fc4509","supersedes_id":null,"asset_kind":"raster","label":"Pontiac model reference 1971\u20131981","asset_path":"/stacks/makes/emblems/pontiac-firebird-fender-script-1971-1981-cut-f04ac7e29325.png","sha256_base64":"8ErH4pMlPI1s4GuPaH82x+aRV4qwjOrK50uaxP5zv5M=","mime_type":"image/png","width":800,"height":114,"source_url":"https://cdn.oerparts.com/assets/images/ProductImg/4/486904.JPG","source_context":"Retained catalogue reference. OER 486904: reproduction \"Firebird\" front fender script, 1971-81 Pontiac Firebird (OER fitment includes 1973; Classic Industries Firebird catalogue p.1 lists 486904 for 1971-81). Viewport excludes the mounting nuts. The cutout keeps the photographed chrome and drops the white catalogue ground, with a feathered rim and no halo. Headline file: a cutout of the unmodified original (committed beside it), background removed; `cutout` records the command. Re-cut 2026-11-11: the counters seen through the part (F loop, both e counters, b and d bowls; --ground points) are ground, not metal; specks dropped and the rim pulled in 1 px with chrome-coloured edges (--defringe), so it sits clean on night and day surfaces. Pontiac, Firebird and Trans Am trademarks belong to General Motors. Photograph: OER (GM Restoration Parts licensee) reproduction part, reference identification; not an original factory photograph or evidence of installation.","observed_at":null,"method":"retained_catalogue_cutout","method_parameters":{"retained_file":"pontiac-firebird-fender-script-1971-1981-cut.png","cutout":{"from":"pontiac-firebird-fender-script-1971-1981.jpg","viewport":"0 0 800 114","command":"node nuke_frontend/scripts/cut-identity-lettering.cjs chrome nuke_frontend/public/stacks/makes/pontiac-firebird-fender-script-1971-1981.jpg \"0 0 800 118\" nuke_frontend/public/stacks/makes/pontiac-firebird-fender-script-1971-1981-cut.png \"--ground=100,27;350,55;350,84;462,71;730,72\" --min-area=50 --defringe=1 --cap=0-135"},"presentation":{"tone":"chrome","cap_height":0.974,"baseline":0.018}},"review_state":"usable","applicability_evidence":"Source-keyed catalogue reference 5e066899-5840-4f83-bbe9-98b21184e662; not factory fitment or installation."}$artwork$::jsonb);
COMMIT;
