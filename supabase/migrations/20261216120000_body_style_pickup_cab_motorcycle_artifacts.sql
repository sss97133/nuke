-- No-op. This migration's deploy (2026-12-16 12:19Z, Supabase Deploy run 49794179164) hit the 50 s statement limit in its
-- one-shot scan of vehicles to queue a taxonomy recompute, and the whole transaction rolled back: nothing from it is live.
-- Its content moved to 20261216123000_body_style_nameplate_artifacts_enforce.sql, which queues the recompute through
-- queue_body_style_artifact_recompute() in bounded primary-key batches instead.
SELECT 1;
