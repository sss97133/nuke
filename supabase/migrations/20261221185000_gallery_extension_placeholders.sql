-- A legacy import wrote bare extensions as URLs. These cannot be loaded
-- or updated: the NOT VALID URL check still applies to every UPDATE.
-- Leave the original rows, one-primary index and scheme check intact.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

DO $guard$
DECLARE
  f regprocedure;
  src text;
  def text;
  anchor constant text := $a$AND ($1).image_url NOT LIKE 'file://%'$a$;
  extra constant text := $a$AND lower(btrim(($1).image_url)) NOT IN ('jpg','jpeg','png')$a$;
  tier constant text := $a$AND image_url IS NOT NULL AND image_url <> ''$a$;
  before_rank constant text := '  -- Tier 1 (quality-first):';
BEGIN
  -- Keep the two inlinable readers identical on URL eligibility. All
  -- custody, source, approval and privacy checks remain in their bodies.
  FOREACH f IN ARRAY ARRAY[
    'public.vehicle_image_gallery_eligible(public.vehicle_images)'::regprocedure,
    'public.vehicle_image_gallery_eligible(public.vehicle_images_public)'::regprocedure
  ] LOOP
    SELECT prosrc,pg_get_functiondef(oid) INTO STRICT src,def FROM pg_proc WHERE oid=f;
    IF strpos(src,extra)>0 THEN CONTINUE; END IF;
    IF md5(src) NOT IN ('6789186d57fa52bb4770a2fe3c355647','2460acf4209dae50a1c9771b48fffb33')
       OR strpos(src,anchor)=0 THEN RAISE EXCEPTION 'Gallery eligibility drift for %', f; END IF;
    EXECUTE replace(def,anchor,anchor || chr(10) || '    ' || extra);
  END LOOP;

  f := 'public.recompute_vehicle_primary_image(uuid)'::regprocedure;
  SELECT prosrc,pg_get_functiondef(oid) INTO STRICT src,def FROM pg_proc WHERE oid=f;
  IF strpos(src,'legacy_extension_cover_v1')>0 THEN RETURN; END IF;
  IF md5(src)<>'22ee550bb24692d8b2b241e836ebf438' OR strpos(src,before_rank)=0
     OR array_length(string_to_array(src,tier),1)<>6 THEN
    RAISE EXCEPTION 'Cover selector drift';
  END IF;
  def := replace(def,tier,tier || $a$ AND lower(btrim(image_url)) NOT IN ('jpg','jpeg','png')$a$);
  -- An invalid primary cannot be demoted, and the unique index correctly
  -- forbids a second primary. Derive only the vehicle cover and count in
  -- this case. Use the gallery reader and an external web image, with no
  -- uploader, no sensitive flag and no document flag.
  EXECUTE replace(def,before_rank,$patch$
  IF EXISTS (SELECT FROM public.vehicle_images x WHERE x.vehicle_id=p_vehicle_id
             AND x.is_primary IS TRUE AND lower(btrim(x.image_url)) IN ('jpg','jpeg','png')) THEN
    SELECT i.id,i.image_url INTO v_id,v_url
    FROM public.vehicle_images i
    WHERE i.vehicle_id=p_vehicle_id AND i.is_external AND i.user_id IS NULL
      AND i.is_sensitive IS NOT TRUE AND i.doc_flag IS NOT TRUE
      AND i.image_url ~ '^https?://[^/[:space:]]' AND public.vehicle_image_gallery_eligible(i)
    ORDER BY coalesce(i.taken_at,i.created_at) DESC NULLS LAST,i.id LIMIT 1;
    UPDATE public.vehicles SET primary_image_url=v_url,
      image_count=(SELECT count(*) FROM public.vehicle_images i
                   WHERE i.vehicle_id=p_vehicle_id AND public.vehicle_image_gallery_eligible(i))
    WHERE id=p_vehicle_id AND (primary_image_url IS DISTINCT FROM v_url
      OR lower(btrim(v_old)) IN ('jpg','jpeg','png'));
    RETURN jsonb_build_object('vehicle_id',p_vehicle_id,'changed',v_old IS DISTINCT FROM v_url,
      'tier','legacy_extension_cover_v1','chosen_image_id',v_id,'was',left(v_old,40),'now',left(v_url,40));
  END IF;

$patch$ || before_rank);
END
$guard$;

-- Recompute the public record that exposed the broken primary. Future
-- changes use the same selector through the installed image triggers.
DO $backfill$
DECLARE target constant uuid :='cdd1843a-d2db-4165-b99e-4e09ece4ebe6';
BEGIN
  IF EXISTS (SELECT FROM public.vehicles WHERE id=target AND is_public
      AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND lower(btrim(primary_image_url)) IN ('jpg','jpeg','png') FOR UPDATE) THEN
    PERFORM public.recompute_vehicle_primary_image(target);
    IF NOT EXISTS (
      SELECT FROM public.vehicles v JOIN public.vehicle_images i
        ON i.vehicle_id=v.id AND i.image_url=v.primary_image_url
      WHERE v.id=target AND v.primary_image_url ~ '^https?://' AND public.vehicle_image_gallery_eligible(i)
        AND v.image_count=(SELECT count(*) FROM public.vehicle_images g
                           WHERE g.vehicle_id=target AND public.vehicle_image_gallery_eligible(g))
    ) THEN RAISE EXCEPTION 'No eligible replacement cover or gallery count mismatch'; END IF;
  END IF;
END
$backfill$;
COMMIT;
