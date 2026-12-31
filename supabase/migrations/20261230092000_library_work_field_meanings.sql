-- Help a reader follow a library entry to a map day and a person's answer.
-- Inventory writers in 20261117140000_library_coverage_v1 and 20261112000000_library_inventory.
-- Place calculation in 20261222040000_library_career_map_v1, display names in 20261230033000_library_place_names.
-- The answer and standing link belong to 20261230073500_work_day_refusals.
-- Fill gaps only. Reverse with supabase/rollbacks/20261230092000_library_work_field_meanings_down.sql.
BEGIN;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';
DO $docs$
DECLARE r record; prior text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('library_inventory', 'user_id', 'Account whose library supplied the entry. Pair with asset_local_id when matching a photo. Presence alone says nothing about authorship or work.'),
    ('library_inventory', 'asset_local_id', 'Identifier within this account. Non-phone sources prefix their identifiers. Two local identifiers may still point to the same media.'),
    ('library_inventory', 'creation_date', 'Asset time reported by the library, when available. The career map uses it with coarse longitude to estimate the local day. A capture does not establish hours worked.'),
    ('library_inventory', 'media_type', 'Media category at initial inventory. A missing input defaults to image. Inventory presence does not establish that the bytes were uploaded.'),
    ('library_inventory', 'media_subtypes', 'Source bitmask of media characteristics. PhotoKit supplies PHAssetMediaSubtype flags. Zero is also the default when no flags are supplied.'),
    ('library_inventory', 'source_type', 'Library classification such as local, shared or synced, when reported. This alone cannot establish who took the picture.'),
    ('library_inventory', 'is_screenshot', 'Screenshot flag reported by the source. Defaults to false, which is insufficient to identify an original camera capture.'),
    ('library_inventory', 'pixel_width', 'Reported asset width in pixels, when known. A preview or served rendition can be smaller.'),
    ('library_inventory', 'pixel_height', 'Reported asset height in pixels, when known. A preview or served rendition can be smaller.'),
    ('library_inventory', 'has_location', 'Source reported location metadata. Placing the entry also requires usable coarse coordinates and a qualifying creation time.'),
    ('library_inventory', 'loc_lon_coarse', 'Longitude rounded to two decimal degrees. Together with loc_lat_coarse it identifies a map cell. The map estimates local time at 240 seconds per degree.'),
    ('library_inventory', 'gate_verdict', 'Intake classification used when selecting assets for upload. A pending row can be reclassified. An off-site asset may still supply a private map day.'),
    ('library_inventory', 'content_sha256', 'Optional digest supplied when already known. A missing digest does not mean the asset is absent. A match alone cannot identify its owner.'),
    ('library_inventory', 'origin_source', 'Inventory source recorded at insertion. Phone entries default to ios_photokit. Service imports identify a separate source.'),
    ('library_inventory', 'origin_device_id', 'Device identifier supplied with the latest inventory observation, if available. It cannot identify the photographer.'),
    ('library_inventory', 'inventory_run_id', 'Optional run identifier from the latest inventory upsert. Use it to trace enumeration separately from the later upload outcome.'),
    ('library_inventory', 'first_seen_at', 'Server time this account and local asset key first entered inventory. The intake clock measures new entries, including older captures.'),
    ('library_inventory', 'last_seen_at', 'Server time the inventory upsert most recently reported this key. An older value does not prove deletion or loss of access.'),
    ('library_inventory', 'drain_attempts', 'Number of retry outcomes recorded while pending. Successful and other terminal outcomes add no attempt.'),
    ('library_inventory', 'drain_reason', 'Detail from the latest processing outcome or existing server match. Interpret alongside drain_state. It does not record a decision about a work day.'),
    ('library_inventory', 'drained_at', 'Server time processing reached a terminal state, including holds and exclusions. A retry leaves this time unchanged. Check drain_state before counting uploads.'),
    ('library_places', 'place_id', 'Identifier for one place in one library. Rebuilding with the same account and seed cell keeps this ID. Another library can represent the same site under a different ID.'),
    ('library_places', 'user_id', 'Account whose private inventory produced the place. A matching site alone confers no organization role or permission to view another library.'),
    ('library_places', 'seed_lat', 'Latitude in degrees of the coarse cell anchoring the group. With user_id and seed_lon it preserves the place identity on rebuild.'),
    ('library_places', 'seed_lon', 'Longitude in degrees of the coarse cell anchoring the group. It stays fixed for this place even if its weighted center moves.'),
    ('library_places', 'active', 'True when the person’s latest map build retained this place. Inactive rows preserve earlier identities and may retain historical totals.'),
    ('library_places', 'centroid_lat', 'Photo-count-weighted mean latitude of member cells, rounded to two decimal degrees. Use only as a coarse map point.'),
    ('library_places', 'centroid_lon', 'Photo-count-weighted mean longitude of member cells, rounded to two decimal degrees. The area lookup uses this approximate center.'),
    ('library_places', 'cells', 'Number of coarse coordinate cells grouped into this place by the map builder. Multiple cells can belong to a single place.'),
    ('library_places', 'photos', 'Qualifying inventory rows in the member cells. The count can include media never uploaded and does not establish distinct jobs.'),
    ('library_places', 'days_present', 'Distinct estimated local dates across all member cells. Multiple pictures on one date count once. Presence does not establish a shift or billable labor.'),
    ('library_places', 'first_day', 'Earliest qualifying asset date after the longitude-based local time adjustment. The library may not cover earlier visits.'),
    ('library_places', 'last_day', 'Latest qualifying asset date after the longitude-based local time adjustment. This is separate from the server rebuild time.'),
    ('library_places', 'name', 'Name derived from agreement among candidate rows, with ties resolved by priority and name. v_library_places_named applies the person’s own standing name for display.'),
    ('library_places', 'name_ambiguous', 'More than one named candidate identity contributes to this place. Inspect name_rows before linking it to an organization.'),
    ('library_places', 'area', 'Nearby city and state estimate from an eligible geocode within the configured distance. An exact address or employer cannot be inferred.'),
    ('library_places', 'area_row', 'Geocode source, city and state key, and rounded distance in kilometers supporting the area label, when a qualifying match exists.'),
    ('library_places', 'first_built_at', 'Server time this account and seed cell first produced the place. Older photos may have been available at that first build.'),
    ('library_places', 'built_at', 'Build time of the latest creation, refresh or deactivation of this row. For an inactive place it can predate the latest library build.'),
    ('work_day_refusals', 'id', 'Identifier of one recorded answer. A standing answer is linked from work_sessions.refusal_id. A successor keeps the earlier answer available for review.'),
    ('work_day_refusals', 'session_id', 'Work session the answer concerns. One standing refusal is allowed per session. Undo restores the original session link when possible.'),
    ('work_day_refusals', 'user_id', 'Person whose work day was disputed. The row policy uses this account for private readback even while work_sessions.user_id is empty. Check said_via for the recording channel.'),
    ('work_day_refusals', 'recorded_at', 'Server arrival time of this refusal. Offline delivery can occur after said_at. Use the stated time to compare the person’s answers.'),
    ('work_day_refusals', 'superseded_at', 'Server time a new reason or an undo retired this refusal. Null means the refusal stands. Check taken_back_at to distinguish undo from replacement.')
  ) AS fields(rel, col, value)
  LOOP
    SELECT col_description(a.attrelid, a.attnum) INTO STRICT prior
      FROM pg_attribute a
     WHERE a.attrelid = format('public.%I',r.rel)::regclass AND a.attname = r.col AND NOT a.attisdropped;
    IF prior IS NULL THEN
      EXECUTE format('COMMENT ON COLUMN public.%I.%I IS %L',r.rel,r.col,r.value);
    END IF;
  END LOOP;
END $docs$;
COMMIT;
