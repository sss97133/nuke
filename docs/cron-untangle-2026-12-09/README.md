# Cron untangle, 2026-12-09

All changes below were applied live on qkgaybvrernstplzjaam and are logged in `public.ops_cron_change_log`
(with a `revert_sql` per row). The full pre-change state of all 312 jobs is in `public.ops_cron_job_snapshot`
(label `before-untangle-2026-12-09`) and `cron-jobs-before-2026-12-09.json`. No jobs or rows were deleted.

Generic revert for any job:
```sql
SELECT cron.alter_job(s.jobid, schedule := s.schedule, command := s.command, active := s.active)
FROM ops_cron_job_snapshot s WHERE s.label = 'before-untangle-2026-12-09' AND s.jobid = <id>;
```

| Migration | Change | Revert |
|---|---|---|
| 153000 cron_job_snapshot | snapshot + change-log tables | drop tables |
| 154000 split_sync_live_auctions_houses | 628 disabled; 893 cc, 894 pcarmarket, 895 bonhams, 896 broad-arrow, 897 gooding (one house per call, staggered) | `cron.alter_job(628, active := true)`; unschedule 893-897 |
| 155000 firecrawl_io_gate_tuned | gate open when io waiters <=8, lock waiters <=4, >15s REST queries <=3, active <=60 (all firecrawl_params) | `firecrawl_io_gate.before.sql` |
| 155500 firecrawl_capacity_bonhams | account-capacity mode for any source; bonhams=1; collecting-cars=0 | see change log id 13 |
| 160000 vehicle_events_platform_listing_index | one-shot job 904 at 06:38 UTC builds `idx_vehicle_events_platform_listing` | unschedule 904; drop index |
| 161000 dashboard_refresh_catchup | job 911 hourly :33 re-runs stalest dashboard refresh (>26h; share-movers >8h) | unschedule 911 |
| 162000 stagger_heavy_refreshes | 812 -> 06:05, 552 -> 08:00, 147 -> :45 | change log ids 7-9 |
| 163000 trigger_http_timeouts | 4 trigger functions: pg_net timeout 5s -> 30s | `trigger_*.before.sql` |
| 164000 hero_make_heat_timeout | job 791 statement_timeout 30s -> 90s | change log id 11 |

Obsolete jobs left disabled (not deleted): 628 (replaced by 893-897), 56 (duplicate of 571),
57 and 72 (superseded Mecum paths), 361/363/428/429/445 (superseded FB crons).
