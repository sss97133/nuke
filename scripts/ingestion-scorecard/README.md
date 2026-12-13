# Ingestion scorecard v1

Run: `python3 scripts/ingestion-scorecard/scorecard.py` (env `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`). `--dry-run` skips the history write. Exit 0 ok, 1 partial, 2 failed; failures print `SCORECARD FAILED: ...` to stderr and are written to `ingestion_scorecard_history.error`.
History: table `public.ingestion_scorecard_history` (one row per run). Read-only against photo ingestion; counts only, no GPS, no file names.
Test: `cd scripts/ingestion-scorecard && python3 test_scorecard.py`.

Scope: owner's `vehicle_images` rows, excluding `is_sensitive`, `vision_gate_status` in (`rejected_personal`, `rejected_misattributed`). "Unique" = not `is_duplicate` and not `is_superseded`. Counted per created_at window (index `idx_vehicle_images_user_created`), windows split on timeout.

| measure | definition |
|---|---|
| unique_photo_coverage_pct | unique rows in Nuke / `--library-total` (default 76,000, the real library) |
| original_file_pct | unique rows whose `source` is not ssd_blast, ssd_export, hd_archive, hd_archive_unsorted, library_recovery |
| camera_exif_pct | unique rows with `exif_data` camera_make/camera_model (or Make/Model) non-empty |
| device_evidence_pct | unique rows with `documented_by_device` or `device_fingerprint` |
| origin_scored_pct | PROXY: unique rows with `ingest_kind` not null (the original definition was lost) |
| landed_on_vehicle_pct | unique rows with `vehicle_id` |
| days_since_last_auto_filing | now - max(`capture_landing_sets.applied_at`) |
| new_uploads_7d | rows created in the last 7 days (and how many are on a vehicle) |
| overwrite_bug_rows_needing_phone | null: the definition lived in the lost LOOP.md; not guessed |
