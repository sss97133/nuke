-- Help a reader follow a library entry to a map day and a person's answer.
-- Inventory writers in 20261117140000_library_coverage_v1 and 20261112000000_library_inventory.
-- Place calculation in 20261222040000_library_career_map_v1, display names in 20261230033000_library_place_names.
-- The answer and standing link belong to 20261230073500_work_day_refusals.
-- Remove only these exact comments, preserving subsequent corrections.
BEGIN;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';
DO $docs$
DECLARE r record; prior text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('library_inventory', 'user_id', 'ae43ef83ba959f48b7a46c34b4b21fa3'),
    ('library_inventory', 'asset_local_id', '80b9d0d7086d50546956a21589a9b58f'),
    ('library_inventory', 'creation_date', '18f13a8e75a8977e129768c22dad2b24'),
    ('library_inventory', 'media_type', 'd8645e558c45d9acb6589e006c32cf6f'),
    ('library_inventory', 'media_subtypes', '77cd865e786e6dbdb4cd5e6a48a3a582'),
    ('library_inventory', 'source_type', '516822403f2124d880609ff369713fb0'),
    ('library_inventory', 'is_screenshot', '7ec600f63af877e23790b0387c74c57d'),
    ('library_inventory', 'pixel_width', '159392cbc60a6ef866b1d359961712fe'),
    ('library_inventory', 'pixel_height', 'f1f6ffcbea6b1be2bdde18b00eb67fd3'),
    ('library_inventory', 'has_location', '09de5330f1e7eb746c3c4c265262df44'),
    ('library_inventory', 'loc_lon_coarse', '9a381d4c5dec20d4d85071e581831727'),
    ('library_inventory', 'gate_verdict', '9b228c4fb622f5dfc186419fb12ed1aa'),
    ('library_inventory', 'content_sha256', 'db2c3a76554cb652fb61824622ed3401'),
    ('library_inventory', 'origin_source', 'fe76ef4edb7ee967e3850a38a7e4d89f'),
    ('library_inventory', 'origin_device_id', 'c421d3df40892481de4948a712c892dc'),
    ('library_inventory', 'inventory_run_id', '8d1562137a0d87474a07a83393db2a80'),
    ('library_inventory', 'first_seen_at', '704be9c9625471c4df69adf62b833c67'),
    ('library_inventory', 'last_seen_at', '2a861be913624ee60a4c2c2754a2e912'),
    ('library_inventory', 'drain_attempts', 'c104519d3950102649a53cb608c390c8'),
    ('library_inventory', 'drain_reason', 'fb2ccbb93d4d1e798d58a1ba402aacf3'),
    ('library_inventory', 'drained_at', '2469b978fc01bc7efee4017df3304d93'),
    ('library_places', 'place_id', '63a50dd6839afeee645aee8be65453dc'),
    ('library_places', 'user_id', '4ac03e9fcd7ad69ddc8221ba9751f5a1'),
    ('library_places', 'seed_lat', '5b6409f1e9b5774a2be879d7976fd34b'),
    ('library_places', 'seed_lon', '8218a87d7c2d983d6c6061e76e1b832e'),
    ('library_places', 'active', '704788ae4dcbf58b7f7b41fc1ea417ab'),
    ('library_places', 'centroid_lat', '4aefde937cf1d9b6e8fc06e0091a386d'),
    ('library_places', 'centroid_lon', '7e340c3058228218b38ccd97468c0d3b'),
    ('library_places', 'cells', '10389764c523d4f654b33b670a25b2b7'),
    ('library_places', 'photos', 'fc69cebc52447f1dd2c5e18bcf39b0fa'),
    ('library_places', 'days_present', '5363df98993822201b87133d73f4ec21'),
    ('library_places', 'first_day', 'b243218eccbbf540db35046c72f3dd8b'),
    ('library_places', 'last_day', 'd73c7d4940a9d24730200d598c71e3d8'),
    ('library_places', 'name', 'cc43b4eff3e8554f55631ec3c57b288f'),
    ('library_places', 'name_ambiguous', '16a2a27929f44b060c35be1df03efcb4'),
    ('library_places', 'area', 'c445b6b52e232ffb4dff117af23436cd'),
    ('library_places', 'area_row', '51b933903826c5f5a0c916a9b95ae028'),
    ('library_places', 'first_built_at', 'a2636a80bdec6228b7062e97afb02f8f'),
    ('library_places', 'built_at', 'e967dfc5114eb391e56347b50b957b19'),
    ('work_day_refusals', 'id', '36340869d5f5cff48dc9272eb5c67b45'),
    ('work_day_refusals', 'session_id', 'a1d52ebb6da2f1d2699fb762614de8e4'),
    ('work_day_refusals', 'user_id', 'f51ddbb2b27265a6ddc5fdfb65c60987'),
    ('work_day_refusals', 'recorded_at', 'c4510cf46710f06426a61c46cee0df5c'),
    ('work_day_refusals', 'superseded_at', '526aa528cbc295bda0e66c0f5a19af8d')
  ) AS fields(rel, col, value)
  LOOP
    SELECT col_description(a.attrelid, a.attnum) INTO STRICT prior
      FROM pg_attribute a
     WHERE a.attrelid = format('public.%I',r.rel)::regclass AND a.attname = r.col AND NOT a.attisdropped;
    IF md5(prior) = r.value THEN
      EXECUTE format('COMMENT ON COLUMN public.%I.%I IS NULL',r.rel,r.col);
    END IF;
  END LOOP;
END $docs$;
COMMIT;
