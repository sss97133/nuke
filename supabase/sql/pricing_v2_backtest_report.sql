-- pricing v2 out-of-time report (read only). Run against run v2-fit-20261201.
-- 1) v2 vs live v1 on the same sold vehicles

with b as (
  select b.*, abs(exp(b.pred_lp - b.actual_lp) - 1) ape
  from pricing_v2_backtest b where b.run_id='v2-fit-20261201' and b.split='oot'),
v1 as (
  select distinct on (ne.vehicle_id) ne.vehicle_id, ne.estimated_value, ne.calculated_at, ne.model_version, ne.comp_method
  from nuke_estimates ne
  where ne.vehicle_id in (select vehicle_id from b) and ne.estimated_value > 0
    and coalesce(ne.comp_method,'') <> 'self_price_fallback'
  order by ne.vehicle_id, (ne.is_stale is not true) desc, ne.calculated_at desc),
j as (select b.*, v1.estimated_value v1v, v1.calculated_at v1at, v1.model_version v1mv,
        abs(v1.estimated_value / exp(b.actual_lp) - 1) ape1 from b left join v1 using (vehicle_id))
select json_build_object(
 'oot_n', count(*), 'oot_pred', count(pred_lp),
 'v2_mdape_all', round(percentile_cont(0.5) within group (order by ape)::numeric,4),
 'v2_within20', round(avg((ape<=0.2)::int) filter (where ape is not null)::numeric,3),
 'v2_mdape_L0', round((percentile_cont(0.5) within group (order by ape) filter (where level='L0'))::numeric,4),
 'v2_mdape_win_to_1023', round((percentile_cont(0.5) within group (order by ape) filter (where event_at < '2026-10-24'))::numeric,4),
 'n_win_to_1023', count(ape) filter (where event_at < '2026-10-24'),
 'paired_n', count(*) filter (where ape is not null and ape1 is not null),
 'paired_v2', round((percentile_cont(0.5) within group (order by ape) filter (where ape1 is not null))::numeric,4),
 'paired_v1', round((percentile_cont(0.5) within group (order by ape1) filter (where ape is not null))::numeric,4),
 'pit_n', count(*) filter (where ape is not null and ape1 is not null and v1at < event_at),
 'pit_v2', round((percentile_cont(0.5) within group (order by ape) filter (where ape1 is not null and v1at < event_at))::numeric,4),
 'pit_v1', round((percentile_cont(0.5) within group (order by ape1) filter (where ape is not null and v1at < event_at))::numeric,4),
 'post_n', count(*) filter (where ape is not null and ape1 is not null and v1at >= event_at),
 'post_v2', round((percentile_cont(0.5) within group (order by ape) filter (where ape1 is not null and v1at >= event_at))::numeric,4),
 'post_v1', round((percentile_cont(0.5) within group (order by ape1) filter (where ape is not null and v1at >= event_at))::numeric,4),
 'by_platform', (select json_object_agg(platform, json_build_array(n, md)) from (select platform, count(ape) n, round(percentile_cont(0.5) within group (order by ape)::numeric,4) md from b group by 1) p)
) r from j;

-- 2) paired, v1 computed before the sale

with b as (select vehicle_id, event_at, abs(exp(pred_lp - actual_lp) - 1) ape, actual_lp from pricing_v2_backtest where run_id='v2-fit-20261201' and split='oot' and pred_lp is not null),
v1 as (select distinct on (ne.vehicle_id) ne.vehicle_id, ne.estimated_value, ne.calculated_at from nuke_estimates ne
  where ne.vehicle_id in (select vehicle_id from b) and ne.estimated_value > 0 and coalesce(ne.comp_method,'') <> 'self_price_fallback'
  order by ne.vehicle_id, (ne.is_stale is not true) desc, ne.calculated_at desc),
j as (select b.ape, abs(v1.estimated_value/exp(b.actual_lp)-1) ape1 from b join v1 using (vehicle_id) where v1.calculated_at < b.event_at)
select count(*) n, avg((ape<ape1)::int) v2_better_share, avg(ape) - avg(ape1) mean_diff, stddev(ape-ape1)/sqrt(count(*)) se_mean_diff,
 avg(least(ape,2))-avg(least(ape1,2)) mean_diff_capped from j;
