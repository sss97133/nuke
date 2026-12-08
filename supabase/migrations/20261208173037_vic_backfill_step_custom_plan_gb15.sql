-- vic_backfill_step: always plan the id-batch query with the real make/model/after_id values.
-- GB-15 cron load fix, 2026-12-08 (Skylar: "Do more on the jobs so our whole db isn't fucked up"). Applied to
-- production by hand via apply_migration before merge and listed in supabase/recorded-applied-migrations.tsv, so the
-- deploy does not re-run it. The patch is guarded: it applies only to the exact prior body (md5) and no-ops if already applied.
-- WHY: after 5 calls plpgsql switched to a generic plan for (v_after IS NULL OR id > v_after) and timed out at 10 s even
-- with idx_vehicles_lower_make_model_id (PR #4575); custom plans use that index (54 buffers, 28 ms).
ALTER FUNCTION public.vic_backfill_step(text, integer) SET plan_cache_mode = force_custom_plan;
