-- fold_craigslist_post_duplicates_v1: one Craigslist post held by several live vehicles is folded by rule.
--
-- WHY. A Craigslist post id names one listing, but 500 post ids sat on 1,063 live vehicles (2026-12-04 ~22:20Z,
-- vehicle_events WHERE source_platform = 'craigslist', post id by craigslist_event_post_id from 20261204211700).
-- Each vehicle holds its own episode for the post. Read side by side, the groups are three kinds:
--   * the same car minted again (the title was edited, the share token changed, a sighting missed the old vehicle);
--   * a different car: the seller edited the post into another vehicle (same post id and share token, new title,
--     disjoint photos; e.g. a 1978 Nova retitled to a 1988 G20 camper). Both vehicles are right; nothing moves;
--   * undecided: the listing is the same but the extracted fields disagree (1996 vs 1998 SL500 with the same photos),
--     or the fields agree but the photos do not, or the agreement rests on missing fields.
--
-- WHAT. Two functions, service_role only. The decision table is vehicle_merge_proposals (match_reasoning holds the
-- rule's evidence, detected_by the run id); the merge is merge_into_primary (soft delete, merged_into_vehicle_id ->
-- survivor, journaled, reversible with unmerge_vehicle).
--   1. craigslist_post_duplicate_verdict(post): the post's live vehicles, the class, the survivor and the evidence.
--      Rules, in order (fields normalized: make/model lowercased alphanumerics; VIN >= 11 chars; photo = the
--      images.craigslist.org image id of a vehicle_images row; slug = the title part of the episode URL):
--        conflict  = two VINs, two years, two canonical makes (or two make texts where one has no canonical make),
--                    or two models where neither contains the other and neither's word set holds the other's;
--        strongly different pair = the two vehicles' photos are disjoint AND (their years differ, their slugs name
--                    different years, or their slugs share under half their non-year words);
--        weak      = a member lacks year, make or model, the slugs share under half their non-year words, or the
--                    slugs name different years;
--        conflict and every pair shares a photo          -> undecided_same_listing
--        conflict and every pair strongly different      -> different_car
--        conflict otherwise                                -> undecided_conflict
--        no conflict, some pair has disjoint photo sets    -> undecided_photos_differ
--        no conflict, weak, not every pair shares a photo  -> undecided_weak_identity
--        no conflict otherwise                             -> same_car (same_car_owned when a member is owned)
--      Survivor: the vehicle whose Craigslist episode was seen last (it carries the current listing_url), then a
--      VIN, then more photos, then the oldest.
--   2. fold_craigslist_post_duplicates(run_id, execute, max_groups, posts): walks posts with more than one live
--      vehicle that this rule has not decided. same_car: propose_vehicle_merge then merge_into_primary for each
--      other member (a pair with an earlier rejected or unmerged decision is skipped, never overridden).
--      same_car_owned: proposed and left for the owner (merge_into_primary refuses owned vehicles without approval).
--      Every other class: one decision row per survivor-member pair, judged on that pair's own evidence: 'rejected'
--      when the group's fields conflict and the pair is strongly different (a rejection blocks every later proposal for the pair, so it needs the
--      strong test), else 'detected' (the review queue).
--      app.writer carries the run id only around propose_vehicle_merge (its detected_by); merges run without it.
--      execute = false returns the verdict counts and changes nothing.
-- Measured live before this migration (this verdict's SQL over the 500 posts, 2026-12-04 ~22:40Z): 272 same_car,
-- 2 same_car_owned, 70 different_car, 92 undecided_same_listing, 25 undecided_conflict, 27 undecided_photos_differ,
-- 12 undecided_weak_identity; 92 survivor-member pairs strongly different (rejected rows).
-- Tables touched by running it: vehicle_merge_proposals (new rows), and through merge_into_primary the duplicate's
-- children and its vehicles row. This migration itself changes no rows.
-- REVERT: DROP FUNCTION public.fold_craigslist_post_duplicates(text, boolean, integer, text[]),
--   public.craigslist_post_duplicate_verdict(text); a merge is undone with unmerge_vehicle(proposal_id, reason).
DO $guard$
BEGIN
  IF to_regprocedure('public.craigslist_event_post_id(text,text)') IS NULL
     OR to_regclass('public.idx_vehicle_events_craigslist_post_id') IS NULL THEN
    RAISE EXCEPTION 'fold_craigslist_post_duplicates_v1 needs 20261204211700 (craigslist_event_post_id and its index)';
  END IF;
  IF to_regprocedure('public.merge_into_primary(uuid,uuid)') IS NULL
     OR to_regprocedure('public.propose_vehicle_merge(uuid,uuid,text,integer,jsonb,text,text,uuid)') IS NULL
     OR to_regprocedure('public.classified_listing_seen_at(text,jsonb,timestamp with time zone,timestamp with time zone)') IS NULL THEN
    RAISE EXCEPTION 'fold_craigslist_post_duplicates_v1 needs merge_into_primary, propose_vehicle_merge and classified_listing_seen_at';
  END IF;
END
$guard$;

SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.craigslist_post_duplicate_verdict(p_post text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  with ev as (
    select e.vehicle_id, e.source_url,
           public.classified_listing_seen_at(e.extraction_method, e.metadata, e.extracted_at, e.created_at) as seen
    from public.vehicle_events e
    where e.source_platform = 'craigslist' and e.vehicle_id is not null
      and public.craigslist_event_post_id(e.source_listing_id, e.source_url) = p_post
  ), m as (
    select v.id, v.year,
           nullif(lower(regexp_replace(coalesce(v.make, ''), '[^a-zA-Z0-9]', '', 'g')), '') as mk,
           v.canonical_make_id as cm,
           nullif(lower(regexp_replace(coalesce(v.model, ''), '[^a-zA-Z0-9]', '', 'g')), '') as md,
           coalesce((select array_agg(t) from regexp_split_to_table(lower(coalesce(v.model, '')), '[^a-z0-9]+') t
                     where t <> ''), '{}'::text[]) as mtok,
           case when length(btrim(coalesce(v.vin, ''))) >= 11 then upper(btrim(v.vin)) end as vin,
           (v.user_id is not null or v.owner_id is not null or v.uploaded_by is not null
             or exists (select 1 from public.vehicle_user_permissions p
                        where p.vehicle_id = v.id and p.is_active and p.role in ('owner', 'co_owner'))) as owned,
           coalesce(v.image_count, 0) as image_count, v.created_at,
           (select max(ev.seen) from ev where ev.vehicle_id = v.id) as seen,
           (select lower((regexp_match(ev.source_url, '/d/([^/]+)/'))[1]) from ev where ev.vehicle_id = v.id
             order by ev.seen desc nulls last limit 1) as slug,
           coalesce((select array_agg(distinct k) from (
              select (regexp_match(i.image_url, 'images\.craigslist\.org/([0-9A-Za-z]+_[0-9A-Za-z]+)'))[1] as k
              from public.vehicle_images i where i.vehicle_id = v.id) x where k is not null), '{}'::text[]) as imgs
    from public.vehicles v
    where v.id in (select vehicle_id from ev) and v.deleted_at is null and v.status is distinct from 'merged'
  ), mt as (
    select m.*,
           coalesce((select array_agg(t) from unnest(string_to_array(coalesce(m.slug, ''), '-')) t
                     where t <> '' and t !~ '^(19|20)[0-9]{2}$'), '{}'::text[]) as words,
           coalesce((select array_agg(t) from unnest(string_to_array(coalesce(m.slug, ''), '-')) t
                     where t ~ '^(19[0-9]{2}|20[0-3][0-9])$'), '{}'::text[]) as slug_years
    from m
  ), pairs as (
    select a.id as a, b.id as b,
           (a.imgs && b.imgs) as share_photo,
           (cardinality(a.imgs) > 0 and cardinality(b.imgs) > 0 and not (a.imgs && b.imgs)) as disjoint_photos,
           (a.md is not null and b.md is not null and position(a.md in b.md) = 0 and position(b.md in a.md) = 0
             and not (a.mtok <@ b.mtok) and not (b.mtok <@ a.mtok)) as model_conflict,
           (a.year is not null and b.year is not null and a.year <> b.year) as year_differs,
           (cardinality(a.slug_years) > 0 and cardinality(b.slug_years) > 0 and not (a.slug_years && b.slug_years)) as slug_year_conflict,
           (select count(*) from (select unnest(a.words) intersect select unnest(b.words)) i)::numeric
             / greatest(1, (select count(*) from (select unnest(a.words) union select unnest(b.words)) u)) as jaccard
    from mt a join mt b on a.id < b.id
  ), ps as (
    select pairs.*, (disjoint_photos and (year_differs or slug_year_conflict or jaccard < 0.5)) as strongly_different
    from pairs
  ), f as (
    select
      (select count(distinct vin) from mt where vin is not null) > 1 as vin_conflict,
      (select count(distinct year) from mt where year is not null) > 1 as year_conflict,
      ((select count(distinct cm) from mt where cm is not null) > 1
        or ((select bool_or(cm is null) from mt) and (select count(distinct mk) from mt where mk is not null) > 1)) as make_conflict,
      coalesce((select bool_or(model_conflict) from pairs), false) as model_conflict,
      coalesce((select bool_and(strongly_different) from ps), false) as all_strongly_different,
      coalesce((select bool_or(year is null or (cm is null and mk is null) or md is null) from mt), false) as missing,
      coalesce((select bool_and(share_photo) from pairs), false) as shared_all,
      coalesce((select bool_or(disjoint_photos) from pairs), false) as disjoint,
      coalesce((select bool_or(slug_year_conflict) from pairs), false) as slug_year_conflict,
      coalesce((select min(jaccard) from pairs), 1) as min_jaccard,
      coalesce((select bool_or(owned) from mt), false) as owned,
      (select count(*) from mt) as n
  ), c as (
    select f.*,
           (f.vin_conflict or f.year_conflict or f.make_conflict or f.model_conflict) as conflict,
           (f.missing or f.min_jaccard < 0.5 or f.slug_year_conflict) as weak
    from f
  )
  select jsonb_build_object(
    'post_id', p_post,
    'class', case
      when c.n < 2 then 'single'
      when c.conflict and c.shared_all then 'undecided_same_listing'
      when c.conflict and c.all_strongly_different then 'different_car'
      when c.conflict then 'undecided_conflict'
      when c.disjoint then 'undecided_photos_differ'
      when c.weak and not c.shared_all then 'undecided_weak_identity'
      when c.owned then 'same_car_owned'
      else 'same_car' end,
    'survivor', (select id from mt order by seen desc nulls last, (vin is not null) desc, cardinality(imgs) desc,
                 image_count desc, created_at, id limit 1),
    'members', (select coalesce(jsonb_agg(jsonb_build_object('vehicle_id', id, 'year', year, 'make', mk, 'model', md,
                  'vin', vin, 'owned', owned, 'seen', seen, 'slug', slug, 'photos', cardinality(imgs)) order by id), '[]'::jsonb) from mt),
    'pairs', (select coalesce(jsonb_agg(jsonb_build_object('a', a, 'b', b, 'shares_a_photo', share_photo,
                'strongly_different', strongly_different, 'slug_word_jaccard', round(jaccard, 2)) order by a, b), '[]'::jsonb) from ps),
    'evidence', jsonb_build_object('vin_conflict', c.vin_conflict, 'year_conflict', c.year_conflict,
                  'make_conflict', c.make_conflict, 'model_conflict', c.model_conflict, 'missing_fields', c.missing,
                  'every_pair_shares_a_photo', c.shared_all, 'a_pair_has_disjoint_photos', c.disjoint,
                  'slug_year_conflict', c.slug_year_conflict, 'min_slug_word_jaccard', round(c.min_jaccard, 2)),
    'rule', 'fold_craigslist_post_duplicates_v1')
  from c
$function$;

COMMENT ON FUNCTION public.craigslist_post_duplicate_verdict(text) IS
  'Verdict for the live vehicles holding one Craigslist post id: same_car, same_car_owned, different_car or undecided_*, with the survivor, pair evidence and group evidence. Rules in 20261204223700.';

CREATE OR REPLACE FUNCTION public.fold_craigslist_post_duplicates(
  p_run_id text, p_execute boolean DEFAULT false, p_max_groups integer DEFAULT 10, p_posts text[] DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_post text;
  v_verdict jsonb;
  v_class text;
  v_survivor uuid;
  v_member uuid;
  v_pid uuid;
  v_res jsonb;
  v_counts jsonb := '{}'::jsonb;
  v_merged int := 0;
  v_skipped jsonb := '[]'::jsonb;
  v_groups int := 0;
  v_summary text;
  v_writer text;
  v_strong boolean;
BEGIN
  IF coalesce(btrim(p_run_id), '') = '' THEN
    RAISE EXCEPTION 'fold_craigslist_post_duplicates: a run id is required' USING ERRCODE = '22023';
  END IF;
  IF p_max_groups IS NULL OR p_max_groups < 1 OR p_max_groups > 50 THEN
    RAISE EXCEPTION 'fold_craigslist_post_duplicates: max_groups must be 1 to 50' USING ERRCODE = '22023';
  END IF;

  FOR v_post IN
    -- posts on more than one vehicle (index on the post-id expression), then their live members by primary key
    WITH d AS MATERIALIZED (
      SELECT public.craigslist_event_post_id(e.source_listing_id, e.source_url) AS post, array_agg(DISTINCT e.vehicle_id) AS ids
      FROM public.vehicle_events e
      WHERE e.source_platform = 'craigslist' AND e.vehicle_id IS NOT NULL
        AND (p_posts IS NULL OR public.craigslist_event_post_id(e.source_listing_id, e.source_url) = ANY (p_posts))
      GROUP BY 1 HAVING count(DISTINCT e.vehicle_id) > 1
    ), grp AS (
      SELECT d.post, (SELECT array_agg(v.id) FROM public.vehicles v
                      WHERE v.id = ANY (d.ids) AND v.deleted_at IS NULL AND v.status IS DISTINCT FROM 'merged') AS ids
      FROM d WHERE d.post IS NOT NULL
    )
    SELECT g.post FROM grp g
    WHERE cardinality(g.ids) > 1
    -- a group is decided once every live member carries a decision with another member; it is not walked again
      AND EXISTS (
      SELECT 1 FROM unnest(g.ids) a(id)
      WHERE NOT EXISTS (
        SELECT 1 FROM public.vehicle_merge_proposals p
        WHERE p.primary_vehicle_id = a.id AND p.duplicate_vehicle_id = ANY (g.ids))
        AND NOT EXISTS (
        SELECT 1 FROM public.vehicle_merge_proposals p
        WHERE p.primary_vehicle_id = ANY (g.ids) AND p.duplicate_vehicle_id = a.id))
    ORDER BY g.post
    LIMIT p_max_groups
  LOOP
    v_groups := v_groups + 1;
    v_verdict := public.craigslist_post_duplicate_verdict(v_post);
    v_class := v_verdict ->> 'class';
    v_survivor := (v_verdict ->> 'survivor')::uuid;
    v_counts := jsonb_set(v_counts, ARRAY[v_class], to_jsonb(coalesce((v_counts ->> v_class)::int, 0) + 1));
    IF NOT p_execute OR v_class = 'single' THEN CONTINUE; END IF;
    v_summary := format('Craigslist post %s held by %s live vehicles: %s', v_post,
                        jsonb_array_length(v_verdict -> 'members'), v_class);

    FOR v_member IN SELECT (m ->> 'vehicle_id')::uuid FROM jsonb_array_elements(v_verdict -> 'members') m
                    WHERE (m ->> 'vehicle_id')::uuid <> v_survivor LOOP
      IF v_class IN ('same_car', 'same_car_owned') THEN
        v_writer := current_setting('app.writer', true);
        PERFORM set_config('app.writer', btrim(p_run_id), true);
        v_pid := public.propose_vehicle_merge(v_survivor, v_member, 'exact_listing_url', 95, v_verdict, v_summary,
                   'survivor: the vehicle whose Craigslist episode was seen last');
        PERFORM set_config('app.writer', coalesce(v_writer, ''), true);
        IF v_pid IS NULL THEN
          v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('post_id', v_post, 'dup', v_member, 'skipped', 'prior_decision'));
          CONTINUE;
        END IF;
        IF v_class = 'same_car_owned' THEN
          v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('post_id', v_post, 'dup', v_member, 'skipped', 'owned_requires_approval', 'proposal_id', v_pid));
          CONTINUE;
        END IF;
        v_res := public.merge_into_primary(v_survivor, v_member);
        IF v_res ? 'skipped' THEN
          v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('post_id', v_post, 'dup', v_member, 'skipped', v_res ->> 'skipped', 'proposal_id', v_pid));
        ELSIF EXISTS (SELECT 1 FROM public.vehicles WHERE id = v_member AND merged_into_vehicle_id = v_survivor) THEN
          v_merged := v_merged + 1;
        END IF;
      ELSE
        -- a decision without a merge, from this pair's own evidence: rejected when strongly different, else detected
        v_strong := v_class IN ('different_car', 'undecided_conflict') AND coalesce((SELECT (x ->> 'strongly_different')::boolean FROM jsonb_array_elements(v_verdict -> 'pairs') x
                              WHERE (x ->> 'a')::uuid IN (v_survivor, v_member) AND (x ->> 'b')::uuid IN (v_survivor, v_member)), false);
        INSERT INTO public.vehicle_merge_proposals (
          primary_vehicle_id, duplicate_vehicle_id, match_type, confidence_score, match_reasoning, ai_summary,
          recommendation_reason, status, detected_at, detected_by, reviewed_at, review_notes)
        VALUES (
          v_survivor, v_member, 'exact_listing_url',
          CASE WHEN v_strong THEN 5 ELSE 50 END, v_verdict, v_summary,
          CASE WHEN v_strong
               THEN 'the post was edited into another vehicle: the photos are disjoint and the years or titles differ; both records stand'
               ELSE 'same post, but identity and photos do not agree enough to merge by rule; left for review' END,
          CASE WHEN v_strong THEN 'rejected' ELSE 'detected' END,
          now(), btrim(p_run_id),
          CASE WHEN v_strong THEN now() END,
          CASE WHEN v_strong THEN 'rule fold_craigslist_post_duplicates_v1: strongly different pair in a ' || v_class || ' group' END)
        ON CONFLICT (primary_vehicle_id, duplicate_vehicle_id) DO NOTHING;
      END IF;
    END LOOP;
  END LOOP;

  RETURN jsonb_build_object('run_id', p_run_id, 'execute', p_execute, 'groups', v_groups, 'classes', v_counts,
                            'merged', v_merged, 'skipped', v_skipped);
END
$function$;

COMMENT ON FUNCTION public.fold_craigslist_post_duplicates(text, boolean, integer, text[]) IS
  'Folds Craigslist post ids held by several live vehicles, by craigslist_post_duplicate_verdict: same_car through propose_vehicle_merge + merge_into_primary, different_car as rejected and undecided as detected vehicle_merge_proposals rows. execute=false is a dry run. Rules in 20261204223700.';

REVOKE ALL ON FUNCTION public.craigslist_post_duplicate_verdict(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fold_craigslist_post_duplicates(text, boolean, integer, text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.craigslist_post_duplicate_verdict(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.fold_craigslist_post_duplicates(text, boolean, integer, text[]) TO service_role;
