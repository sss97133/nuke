-- get_make_model_sentiment_points: read the cohort's comments once, from public cars, with read-ahead.
--
-- WHY (prod, 2026-12-30, logged out, as the iPhone cohort terminal calls it).
--   1967 Corvette: 500 twice, at 15.2 s. 1987 Porsche 911: 500 cold, 8.6 s on the second call.
--   1. cohort_members took 9.0 s cold for the Corvette. cohort_members_public, which get_make_model_terminal already uses,
--      took 0.04 s for the same cohort.
--   2. The comments were read three times, for the points, their averages and the second axis. Each pass opens every comment
--      of every car to test it: 44,601 to keep 2,200 for the Corvette, 63,000 blocks, 11.8 s cold.
--   3. That pass was an index scan, one block at a time from disk (0.55 ms a block). A bitmap scan of the same index asks
--      for its blocks ahead (0.2 to 0.3 ms), and the planner does not choose it: it expects 86 rows.
-- WHAT. The same answer from one pass, over cohort_members_public, as a bitmap scan. Points with equal sentiment now come in
--   id order. Row security on auction_comments still applies to the caller; nothing is stored.
-- CHANGED ANSWER. A signed-in person's own private cars no longer add points here, as they add none to the terminal's counts.
-- NOT DONE: an index holding only scored comments would remove the rest of the cost. It is a build on a 25.6 M row table.
-- Reversal: supabase/rollbacks/20261231001300_sentiment_points_one_pass_down.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.get_make_model_sentiment_points(p_make text, p_model text, p_year integer DEFAULT NULL::integer, p_grain text DEFAULT 'year'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET enable_indexscan TO on
AS $function$
declare v_subject uuid; v_ids uuid[]; v_canon text; v_points jsonb; v_agg jsonb; v_2axis jsonb;
begin
  select cm.canonical_model into v_canon from public.canonical_models cm
   where lower(cm.make)=lower(p_make)
     and (lower(cm.canonical_model)=lower(p_model) or lower(p_model)=any(select lower(a) from unnest(cm.aliases) a)) limit 1;
  v_canon := coalesce(v_canon, p_model);
  select subject_id into v_subject from public.make_model_profiles
   where lower(canonical_make)=lower(p_make) and lower(canonical_model)=lower(v_canon)
     and grain=p_grain and (p_grain<>'year' or year=p_year) limit 1;
  if v_subject is null then return jsonb_build_object('resolved',false,'note','No subject registered — intake gap, not a verdict.'); end if;
  select array_agg(vehicle_id) into v_ids from public.cohort_members_public(v_subject);

  -- read ahead: a bitmap scan for the one large read below. The SET clause above puts the setting back on return.
  perform set_config('enable_indexscan', 'off', true);
  with c as materialized (
    select ac.id, ac.vehicle_id, ac.sentiment_score, ac.community_stance_score, ac.comment_type, ac.is_seller,
           ac.author_username, ac.comment_likes, ac.comment_text, ac.source_url
      from public.auction_comments ac
     where ac.vehicle_id = any(v_ids) and (ac.sentiment_score is not null or ac.community_stance_score is not null)
       and ac.comment_type <> 'bid' and ac.bid_amount is null
  )
  select
    (select jsonb_build_object('populated', count(*)>0, 'source','auction_comments', 'n', count(*),
       'n_vehicles', count(distinct c.vehicle_id),
       'n_stance', count(*) filter (where c.community_stance_score is not null),
       'points', coalesce(jsonb_agg(jsonb_build_object(
          'comment_id', c.id, 'vehicle_id', c.vehicle_id,
          'sentiment', round((c.sentiment_score/100.0)::numeric,3),       -- -1..1
          'stance', round(c.community_stance_score::numeric,3),           -- -1..1 (null = unscored)
          'kind', c.comment_type, 'is_seller', c.is_seller, 'author', c.author_username,
          'likes', c.comment_likes, 'text', c.comment_text,   -- the whole comment
          'source_url', c.source_url) order by c.sentiment_score, c.id), '[]'::jsonb))   -- drill: where it was said
       from c where c.sentiment_score is not null),
    (select jsonb_build_object('populated', count(*)>0,
       'mean', round((avg(c.sentiment_score)/100.0)::numeric,3),
       'stddev', round((stddev(c.sentiment_score)/100.0)::numeric,3),
       'n_positive', count(*) filter (where c.sentiment_score>10),
       'n_negative', count(*) filter (where c.sentiment_score<-10),
       'n_neutral', count(*) filter (where c.sentiment_score between -10 and 10))
       from c where c.sentiment_score is not null),
    (select jsonb_build_object('populated', count(*)>0, 'axis','community_stance',
       'label','challenges ↔ vouches the car''s claims',
       'n', count(*), 'mean', round(avg(c.community_stance_score)::numeric,3),
       'stddev', round(stddev(c.community_stance_score)::numeric,3),
       'n_vouch', count(*) filter (where c.community_stance_score>0.2),
       'n_challenge', count(*) filter (where c.community_stance_score<-0.2))
       from c where c.community_stance_score is not null)
    into v_points, v_agg, v_2axis;

  return jsonb_build_object('resolved',true,'subject_id',v_subject,
    'cohort', jsonb_build_object('make',p_make,'model',v_canon,'year',p_year,'grain',p_grain),
    'spectrum', coalesce(v_agg, jsonb_build_object('populated',false)),
    'comment_points', coalesce(v_points, jsonb_build_object('populated',false)),
    'second_axis', coalesce(v_2axis, jsonb_build_object('populated',false)));
end; $function$;

COMMIT;
