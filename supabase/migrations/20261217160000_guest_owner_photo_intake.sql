-- The invited owner (owner, 2026-12-17; case ledger section 23): a person who is not a mechanic adds one car and puts its
-- photos together. Two things were missing. Nothing on the phone could start a car from what its owner types, and a new
-- account inherited the "land as taken" rule written for one account, which sends every vehicle photo, and the time and
-- rough place of every other photo, as soon as the first run ends.
--
--   photo_intake_ways       one row per way a person's photos may reach a car: what it does, its risk, whether it is open
--   photo_sharing_choices   which way a person is on. No row = by_hand: nothing leaves the phone unless it was picked
--   my_photo_sharing()      the phone asks this before any pass over the library
--   set_photo_sharing(way)  the person changes it; a way that is not open is refused
--   owner_confirmed_photo(image, vehicle, person)  did this person put this photo of theirs on this car, and is it still there
--   start_my_vehicle(text)  one input: "1995 Land Rover Defender 90" starts a private, unverified car; a VIN only looks one up
--   file_my_photos(...)     the photos they picked, onto a car of theirs, through attribute_testimony
--
-- Accounts whose phone already sends the library keep doing so (seeded below from the rows they landed).
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.photo_intake_ways (
  way text PRIMARY KEY CHECK (way ~ '^[a-z_]+$'),
  label text NOT NULL,
  what_it_does text NOT NULL,
  risk text NOT NULL,
  reads_library boolean NOT NULL,
  sends_unpicked boolean NOT NULL,
  files_without_yes boolean NOT NULL,
  is_open boolean NOT NULL,
  closed_because text,
  sort smallint NOT NULL,
  CHECK (is_open OR closed_because IS NOT NULL),
  CHECK (NOT sends_unpicked OR reads_library)
);
COMMENT ON TABLE public.photo_intake_ways IS
  'The ways a person''s photos may reach a car, with what each may do and its risk in plain words (grain: way). Rule rows: read by my_photo_sharing, enforced by set_photo_sharing and by the phone''s library pass.';
INSERT INTO public.photo_intake_ways VALUES
 ('by_hand', 'I pick them', 'You choose the photos. Only those leave your phone.',
  'None beyond the photos you choose.', false, false, false, true, NULL, 1),
 ('helper', 'Find them for me', 'Your phone looks for photos of this car and shows you what it found. Only the ones you say yes to leave your phone.',
  'It can miss some, or show you one of another car.', true, false, false, false,
  'the phone''s finder has not been measured on anyone else''s library', 2),
 ('library', 'Automatic', 'Vehicle photos leave your phone as you take them and are filed on your cars. For other photos, the time and rough place are sent, not the picture.',
  'A photo can land on the wrong car, and photos of other people''s cars are sent too.', true, true, true, false,
  'automatic filing has not been measured on anyone else''s library', 3)
ON CONFLICT (way) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.photo_sharing_choices (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  way text NOT NULL REFERENCES public.photo_intake_ways(way),
  basis text NOT NULL CHECK (basis IN ('person', 'already_sending')),
  chosen_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.photo_sharing_choices IS
  'Which way a person''s phone may send photos: one row per person who is not on the default, no row = by_hand (grain: person). Written by set_photo_sharing; seeded once for accounts whose phone already sent its library.';

ALTER TABLE public.photo_intake_ways ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.photo_sharing_choices ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.photo_intake_ways, public.photo_sharing_choices FROM PUBLIC, anon, authenticated;

INSERT INTO public.photo_sharing_choices (user_id, way, basis)
SELECT u.id, 'library', 'already_sending' FROM auth.users u
 WHERE EXISTS (SELECT 1 FROM public.vehicle_images i WHERE i.user_id = u.id AND i.source = 'capture_relay_ios')
ON CONFLICT (user_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.my_photo_sharing() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE uid uuid := auth.uid(); v_way text; v_basis text;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'sign in first' USING ERRCODE = '42501'; END IF;
  SELECT c.way, c.basis INTO v_way, v_basis FROM public.photo_sharing_choices c WHERE c.user_id = uid;
  v_way := coalesce(v_way, 'by_hand');
  RETURN (SELECT jsonb_build_object('way', w.way, 'reads_library', w.reads_library, 'sends_unpicked', w.sends_unpicked)
            FROM public.photo_intake_ways w WHERE w.way = v_way)
    || jsonb_build_object('ways', (SELECT jsonb_agg(jsonb_build_object('way', w.way, 'label', w.label,
         'what_it_does', w.what_it_does, 'risk', w.risk, 'is_open', w.is_open OR w.way = v_way OR (w.way = 'library' AND v_basis IS NOT DISTINCT FROM 'already_sending')) ORDER BY w.sort)
         FROM public.photo_intake_ways w));
END $$;

CREATE OR REPLACE FUNCTION public.set_photo_sharing(p_way text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' SET lock_timeout TO '5s' AS $$
DECLARE uid uuid := auth.uid();
BEGIN
  IF uid IS NULL OR coalesce(auth.jwt() ->> 'is_anonymous', 'false') = 'true' THEN
    RAISE EXCEPTION 'sign in first' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.photo_intake_ways w WHERE w.way = p_way
                  AND (w.is_open OR EXISTS (SELECT 1 FROM public.photo_sharing_choices c WHERE c.user_id = uid
                        AND (c.way = p_way OR (p_way = 'library' AND c.basis = 'already_sending'))))) THEN
    RAISE EXCEPTION 'that way is not open' USING ERRCODE = '22023';
  END IF;
  -- basis stays as it was: a person whose phone already sent its library can turn it off and on again
  INSERT INTO public.photo_sharing_choices AS c (user_id, way, basis) VALUES (uid, p_way, 'person')
  ON CONFLICT (user_id) DO UPDATE SET way = excluded.way, chosen_at = now() WHERE c.way <> excluded.way;
  RETURN public.my_photo_sharing();
END $$;

-- One input. A year, a make the make table knows, and the rest as the model, in the owner's words, start a car. A VIN only
-- finds one: typing it proves nothing, and a row minted from it would hold that VIN against the real owner and the listings.
CREATE OR REPLACE FUNCTION public.start_my_vehicle(p_text text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '2s' AS $$
DECLARE
  c_per_hour constant integer := 5;
  uid uuid := auth.uid();
  v_text text := btrim(regexp_replace(coalesce(p_text, ''), '\s+', ' ', 'g'));
  v_vin text; v_year integer; v_make text; v_model text; v_rest text; v_id uuid; v_mine boolean;
BEGIN
  IF uid IS NULL OR coalesce(auth.jwt() ->> 'is_anonymous', 'false') = 'true' THEN
    RAISE EXCEPTION 'sign in first' USING ERRCODE = '42501';
  END IF;
  IF length(v_text) NOT BETWEEN 3 AND 120 THEN RETURN jsonb_build_object('status', 'unreadable'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('start_my_vehicle:' || uid::text, 0));
  -- Background photo reading runs on the owner's plan and claims every account's new photos. A guest has no payer yet, so
  -- it starts off for them, whichever car they go on to add photos to; nobody's existing choice changes.
  IF NOT EXISTS (SELECT 1 FROM photo_sharing_choices c WHERE c.user_id = uid AND c.way = 'library')
     AND EXISTS (SELECT 1 FROM profiles p WHERE p.id = uid) THEN
    INSERT INTO photo_reading_switches (user_id, is_on) VALUES (uid, false) ON CONFLICT (user_id) DO NOTHING;
  END IF;

  IF upper(replace(v_text, ' ', '')) ~ '^[A-HJ-NPR-Z0-9]{17}$' AND v_text ~ '[0-9]' THEN
    v_vin := upper(replace(v_text, ' ', ''));
    -- 'yours' offers the photo picker, so it means exactly what file_my_photos accepts; having uploaded the record is less.
    SELECT v.id, v.user_id IS NOT DISTINCT FROM uid OR v.owner_id IS NOT DISTINCT FROM uid
      INTO v_id, v_mine FROM vehicles v
     WHERE upper(btrim(v.vin)) = v_vin AND v.status IS DISTINCT FROM 'merged' AND v.deleted_at IS NULL
       AND (v.is_public IS TRUE OR v.user_id = uid OR v.owner_id = uid OR v.uploaded_by = uid)
     ORDER BY v.created_at LIMIT 1;
    -- Someone else's private car answers exactly like a VIN nobody has.
    RETURN CASE WHEN v_id IS NULL THEN jsonb_build_object('status', 'vin_not_found')
                ELSE jsonb_build_object('status', CASE WHEN v_mine THEN 'yours' ELSE 'on_record' END, 'vehicle_id', v_id) END;
  ELSE
    v_year := substring(v_text from '(?:^|\s)((?:18|19|20)[0-9]{2})(?:\s|$)')::integer;
    IF v_year IS NULL OR v_year NOT BETWEEN 1885 AND extract(year FROM now())::integer + 1 THEN
      RETURN jsonb_build_object('status', 'needs_year');
    END IF;
    v_rest := btrim(regexp_replace(v_text, '(^|\s)' || v_year || '(\s|$)', ' '));
    -- 'range rover' is listed as a name of the make Land Rover, and it is also the model: keep those words.
    SELECT coalesce(m.display_name, m.canonical_name),
           CASE WHEN lower(a.name) LIKE 'range%' THEN v_rest ELSE btrim(substr(v_rest, length(a.name) + 1)) END INTO v_make, v_model
      FROM canonical_makes m CROSS JOIN LATERAL unnest(coalesce(m.aliases, '{}') || ARRAY[m.canonical_name, m.display_name]) a(name)
     WHERE nullif(btrim(a.name), '') IS NOT NULL
       AND (lower(v_rest) = lower(a.name) OR starts_with(lower(v_rest), lower(a.name) || ' '))
     ORDER BY length(a.name) DESC, m.canonical_name LIMIT 1;
    IF v_make IS NULL THEN RETURN jsonb_build_object('status', 'needs_make', 'year', v_year); END IF;
    v_model := nullif(v_model, '');
    IF v_model IS NULL THEN RETURN jsonb_build_object('status', 'needs_model', 'year', v_year, 'make', v_make); END IF;
    -- The same words twice are the same car (a retry, a second tap), not a second one.
    SELECT v.id INTO v_id FROM vehicles v
     WHERE v.user_id = uid AND v.deleted_at IS NULL AND v.profile_origin = 'owner_typed'
       AND v.origin_metadata #>> '{owner_typed,text}' = lower(v_text) LIMIT 1;
    IF FOUND THEN RETURN jsonb_build_object('status', 'yours', 'vehicle_id', v_id); END IF;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM profiles p WHERE p.id = uid) THEN RETURN jsonb_build_object('status', 'no_profile'); END IF;
  IF (SELECT count(*) FROM vehicles v WHERE v.user_id = uid AND v.profile_origin = 'owner_typed'
        AND v.created_at > now() - interval '1 hour') >= c_per_hour THEN
    RETURN jsonb_build_object('status', 'too_many');
  END IF;
  INSERT INTO vehicles (user_id, uploaded_by, created_by_user_id, year, make, model, is_public, status, is_draft,
    entry_type, verification_status, source, profile_origin, import_method, content_source_type,
    year_source, make_source, model_source, origin_metadata)
  VALUES (uid, uid, uid, v_year, v_make, v_model, false, 'active', false,
    'contributor_data', 'unverified', 'owner_typed', 'owner_typed', 'manual', 'user',
    'owner_typed', 'owner_typed', 'owner_typed',
    jsonb_build_object('owner_typed', jsonb_build_object('text', lower(v_text), 'at', now())))
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('status', 'started', 'vehicle_id', v_id);
END $$;

-- The one reader of "the owner confirmed this photo on this car": the filing audit names the photo, the car and the person,
-- and the photo is still on that car, still theirs, and neither private nor replaced. Not for browsers: callers are writers.
CREATE OR REPLACE FUNCTION public.owner_confirmed_photo(p_image_id uuid, p_vehicle_id uuid, p_user_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.vehicle_images i JOIN public.reattribution_audit a
      ON a.old_observation_id = i.id AND a.new_observation_id = i.id AND a.new_vehicle_id = i.vehicle_id AND a.actor_user_id = i.user_id
   WHERE i.id = p_image_id AND i.vehicle_id = p_vehicle_id AND i.user_id = p_user_id
     AND i.is_sensitive IS NOT TRUE AND i.is_superseded IS NOT TRUE
     AND a.observation_type = 'image' AND -- The whole text, not its tail: relink_testimony lets a signed-in person write the end of a reason.
     a.reason IN ('first_attribution: picked by the photo''s owner; confidence=1; signal=owner_pick',
                  'confirms existing filing: picked by the photo''s owner; signal=owner_pick'))
$$;

-- The person's own pick is the witness. Their photo, their car; never moves a photo that is already on another one.
CREATE OR REPLACE FUNCTION public.file_my_photos(p_vehicle_id uuid, p_image_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET lock_timeout TO '2s' AS $$
DECLARE uid uuid := auth.uid(); r record; v_res jsonb; v_status text; v_out jsonb := '[]'::jsonb;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'sign in first' USING ERRCODE = '42501'; END IF;
  IF p_image_ids IS NULL OR cardinality(p_image_ids) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION '1 to 100 photos a call' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
                  AND v.status IS DISTINCT FROM 'merged' AND (v.user_id = uid OR v.owner_id = uid)) THEN
    RAISE EXCEPTION 'that is not a car of yours' USING ERRCODE = '42501';
  END IF;
  -- Hold each photo before reading where it is, so a filer working on the same one cannot be overwritten.
  PERFORM 1 FROM vehicle_images i WHERE i.id = ANY (p_image_ids) AND i.user_id = uid ORDER BY i.id FOR UPDATE;
  FOR r IN SELECT i.id, x.id AS asked, i.user_id, i.vehicle_id, i.is_superseded
             FROM (SELECT DISTINCT unnest(p_image_ids) AS id) x LEFT JOIN vehicle_images i ON i.id = x.id ORDER BY x.id LOOP
    v_status := CASE
      WHEN r.id IS NULL OR r.user_id IS DISTINCT FROM uid OR r.is_superseded IS TRUE THEN 'not_found'
      WHEN r.vehicle_id = p_vehicle_id THEN 'already'
      WHEN r.vehicle_id IS NOT NULL THEN 'on_another_car' END;
    IF v_status IS NULL THEN
      v_res := public.attribute_testimony('image', r.id, p_vehicle_id, 'picked by the photo''s owner', uid, 1, 'owner_pick');
      v_status := CASE WHEN (v_res ->> 'success')::boolean THEN 'filed'
                       WHEN v_res ->> 'error' = 'file_hash_exists_on_target' THEN 'already' ELSE 'on_another_car' END;
    END IF;
    -- The photo gate puts a rejected photo back without an error: say what the row says, not what the call said.
    IF v_status = 'filed' AND NOT EXISTS (SELECT 1 FROM vehicle_images i WHERE i.id = r.id AND i.vehicle_id = p_vehicle_id) THEN
      v_status := 'refused';
    END IF;
    -- A pick of a photo that some filer had already put here is the person's confirmation of it: same audit, same signal.
    IF v_status = 'already' AND r.vehicle_id = p_vehicle_id AND NOT public.owner_confirmed_photo(r.id, p_vehicle_id, uid) THEN
      INSERT INTO reattribution_audit (observation_type, old_observation_id, old_vehicle_id, new_observation_id, new_vehicle_id, reason, actor_user_id)
      VALUES ('image', r.id, p_vehicle_id, r.id, p_vehicle_id, 'confirms existing filing: picked by the photo''s owner; signal=owner_pick', uid);
    END IF;
    v_out := v_out || jsonb_build_object('image_id', r.asked, 'status', v_status);
  END LOOP;
  RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'photos', v_out);
END $$;

REVOKE ALL ON FUNCTION public.owner_confirmed_photo(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.owner_confirmed_photo(uuid, uuid, uuid) TO service_role;
REVOKE ALL ON FUNCTION public.my_photo_sharing(), public.set_photo_sharing(text), public.start_my_vehicle(text),
  public.file_my_photos(uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_photo_sharing(), public.set_photo_sharing(text), public.start_my_vehicle(text),
  public.file_my_photos(uuid, uuid[]) TO authenticated, service_role;
