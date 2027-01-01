-- Marketplace ads are read for facts as they arrive, and an ad that calls its car a tribute is no longer silent.
--
-- listing_obs_backfill_fb() walked marketplace_listings once by id, finished on 2026-12-14 and marked itself done. On 2027-01-01 16,741 of
-- the 16,757 ads in feed_pool were newer than that, and of 400 sampled none had a row in listing_observations.
--   listing_obs_read_new_ads()  reads ads by the day they came in, newest first, with the same rules (listing_text_observe) and the same
--                               field facts. An ad is read when it has its length bucket (listing.desc_len); one without a text waits a
--                               day for it. Cursor row new_ads holds the day before which all are read; it stays 3 days behind. Days on
--                               the market is not written: for a new ad it is always 0, and a reader can take it from the ad's dates.
--   job listing-obs-backfill    gives it every second run. 6 ms an ad, 800 a run.
--   orig.tribute                new type and rule. In feed_pool 94 ads hold the words; the rule takes 70 and leaves out 'not a clone',
--                               'would make a good clone', 'pace car replica' and the like. It was fitted on those 94.
--   seven rules                 get a second version; the first stays on file, switched off. Read against the feed's ads, frame rot had meant
--                               dry-rotted tires and 'no frame rust' (69 ads, now 20), an engine swap any swapped part (282, now 141), and
--                               numbers matching also 'non matching numbers'. Facts read before today keep the first version's reading.
-- A done_checks row alarms when new ads stop being read; nothing did in December. No model and no page is read. Undo: supabase/rollbacks/20270101175619_new_ads_are_read_for_facts_down.sql. Contract: supabase/sql/test_listing_obs_new_ads.sql.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

-- Second versions of seven rules that took an ad's word for its opposite.
INSERT INTO public.listing_observation_rules (type_key, value_text, field, pattern, neg_pattern, confidence, version, active, citation) VALUES
  ('cond.frame', 'rot', 'any', $p$\mframe (rot|rust|damaged?)\M|\m(frame|floors?|floor ?(pans?|boards?)|rockers?|cab corners?|rocker panels?) (is |are |has |have )?(some |badly |completely |all )?(rotted|rotten|rot|rust holes?|rusted (out|through|thru))\M|\mfloor ?(pans?|boards?) (need|have rust)|\mfloors? needs? (replac|repair|weld)$p$,
   $p$\m(no|not|without|never|zero|nor|any) ([[:alnum:]'/&-]+ ){0,5}(frame|floors?|rockers?) ?(rot|rust|damaged?)\M|\mwithout the frame rust|\m(frame|floors?|rockers?) (is |are |has |have )?(not|no) $p$,
   0.85, 'txt-v2', true, 'Read against samples of the ads in feed_pool 2027-01-01; replaces txt-v1'),
  ('orig.numbers_matching', 'true', 'any', $p$\mnumbers[- ]matching\M|\mmatching[- ]numbers\M$p$,
   $p$\m(non|not|isn.?t|aren.?t|no longer|never)[- ]+([[:alnum:]]+ )?(numbers[- ]matching|matching[- ]numbers|matching)\M$p$,
   0.9, 'txt-v2', true, 'Read against samples of the ads in feed_pool 2027-01-01; replaces txt-v1'),
  ('doc.title', 'no_title', 'any', $p$\m(no title|bill of sale only|lost title|title (is )?(missing|lost))\M$p$,
   $p$\mno title (brands?|issues?|problems?|status)\M|\mtitle or no title\M$p$,
   0.9, 'txt-v2', true, 'Read against samples of the ads in feed_pool 2027-01-01; replaces txt-v1'),
  ('doc.title', 'branded', 'any', $p$\m(salvage|rebuilt|reconstructed|branded|flood)[ /]+(rebuilt )?title\M$p$,
   $p$\m(no|not an?|never an?|non|isn.?t an?) (salvage|rebuilt|branded|flood)\M$p$,
   0.9, 'txt-v2', true, 'Read against samples of the ads in feed_pool 2027-01-01; replaces txt-v1'),
  ('mod.engine_swap', 'true', 'any', $p$\m(ls[0-9]?|engine|motor|coyote|cummins|hemi|2jz|k20|k24|v8)[- ]swap(ped)?\M|\m(engine|motor) (was |has been |been )?swapped\M$p$,
   $p$\m(for|into|ready for|need|needs|perfect for) (an? )?([[:alnum:]]+ )?(engine|motor|ls|v8|coyote)[- ]swap|\mswap (oil|kits?|parts|rims|mounts?|headers?)\M|\m(could|would|want(ed)? to|going to|gonna|plan(s|ned)?|intend(ed)?|end up) ([[:alnum:],]+ ){0,8}swap$p$,
   0.85, 'txt-v2', true, 'Read against samples of the ads in feed_pool 2027-01-01; replaces txt-v1'),
  ('cond.rust', 'present', 'any', $p$\mrust(y|ed|ing)?\M$p$,
   $p$\m(no|zero|without|minimal|free of|never any|not any)\s+([[:alnum:]]+\s+){0,3}rust|\mrust[- ]free\M$p$,
   0.8, 'txt-v2', true, 'Read against samples of the ads in feed_pool 2027-01-01; replaces txt-v1'),
  ('cond.running', 'non_running', 'any', $p$\m(not running|non[- ]?runn?(ing|er)|does ?n.?t run|does not run|won.?t start|no start|seized|blown (engine|motor|head gasket))\M$p$,
   $p$\m(not|never|isn.?t) seized\M|\mrun (properly|right|hot|rough)\M|\m(was|were) not running\M|\mno blown\M$p$,
   0.9, 'txt-v2', true, 'Read against samples of the ads in feed_pool 2027-01-01; replaces txt-v1')
ON CONFLICT (type_key, value_text, version) DO NOTHING;
UPDATE public.listing_observation_rules o SET active = false
 WHERE o.version = 'txt-v1' AND o.active AND EXISTS (SELECT FROM public.listing_observation_rules n WHERE n.type_key = o.type_key AND n.value_text = o.value_text AND n.version = 'txt-v2' AND n.active);

INSERT INTO public.listing_observation_types (type_key, family, value_type, allowed_values, description) VALUES
  ('orig.tribute', 'originality', 'enum', ARRAY['stated'], 'The ad says the car is a tribute, clone, replica or kit car of another model')
ON CONFLICT (type_key) DO NOTHING;
INSERT INTO public.listing_observation_rules (type_key, value_text, field, pattern, neg_pattern, confidence, version, active, citation) VALUES
  ('orig.tribute', 'stated', 'any', $p$\m(tribute|clone|re-creation)\M(?!\s+(headers?|engines?|wheels?|parts?|to (one|a|the|those)))|\mrecreation of\M|\mreplica\M(?!\s+(\S+\s+){0,2}(wheels?|rims?|bumpers?|cowl|hood|spoiler|wing|seats?|body ?kit))|\mkit car\M$p$,
   $p$\mnot an? ([[:alnum:]-]+ ){0,2}(clone|tribute|replica|re-?creation|kit)|\mno (clone|tribute|replica)|\m(make|making|makes|build|building|be|finish|finishing) (an?|into|your) ([[:alnum:]/-]+ ){0,4}(clone|tribute|replica)|\m(for|candidate|candidates|perfect|ready) (an? )?([[:alnum:]/-]+ ){0,3}(clone|tribute)\M|\mto clone\M|\mclone it\M|\mpace car replica|\m(tribute|clone), (a )?resto-?mod,? or\M|\measy ([[:alnum:]/-]+ ){1,5}clone|\m(get|buy|want) an? ([[:alnum:]/-]+ ){1,4}clone|\m(intention|plan|planned) (was|to)\M$p$,
   0.9, 'txt-v1', true, 'Wording of the 94 ads in feed_pool that hold these words, read one by one 2027-01-01')
ON CONFLICT (type_key, value_text, version) DO NOTHING;

CREATE INDEX IF NOT EXISTS idx_marketplace_listings_created ON public.marketplace_listings (created_at);
INSERT INTO public.listing_obs_cursors (source, last_key, done) VALUES ('new_ads', '2026-12-14 00:00:00+00', false) ON CONFLICT (source) DO NOTHING;

INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('new-ads-are-read-for-facts', 'Every marketplace ad older than a day has been read for facts.', 'migration 20270101175619', 2,
   $q$SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT FROM public.listing_observations o WHERE o.marketplace_listing_id = m.id AND o.auction_event_id IS NULL
               AND o.read_id IS NULL AND o.type_key = 'listing.desc_len' AND o.extractor = 'derived-v1')) AS left_n, count(*) AS of_n
        FROM public.marketplace_listings m WHERE m.created_at > now() - interval '8 days' AND m.created_at < now() - interval '1 day'$q$)
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.listing_obs_read_new_ads(p_limit integer DEFAULT 800)
RETURNS integer
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_from timestamptz; v_ids uuid[];
BEGIN
  SELECT last_key::timestamptz INTO STRICT v_from FROM public.listing_obs_cursors WHERE source = 'new_ads' FOR UPDATE;
  SELECT array_agg(x.id) INTO v_ids FROM (
    SELECT m.id FROM public.marketplace_listings m
     WHERE m.created_at > v_from
       AND (length(coalesce(m.description, '')) > 0 OR m.created_at < now() - interval '1 day')
       AND NOT EXISTS (SELECT FROM public.listing_observations o
                        WHERE o.marketplace_listing_id = m.id AND o.auction_event_id IS NULL AND o.read_id IS NULL AND o.extractor = 'derived-v1'
                          AND o.type_key = 'listing.desc_len' AND o.value_text = public.listing_bucket('listing.desc_len', length(coalesce(m.description, ''))))
     ORDER BY m.created_at DESC, m.id LIMIT greatest(p_limit, 0)) x;
  IF v_ids IS NULL THEN
    UPDATE public.listing_obs_cursors SET last_key = greatest(v_from, now() - interval '3 days')::text, updated_at = now() WHERE source = 'new_ads' AND p_limit > 0;
    RETURN 0;
  END IF;

  INSERT INTO public.listing_observations (marketplace_listing_id, vehicle_id, type_key, value_text, evidence_kind, source_field,
         span_start, excerpt, confidence, extractor, rule_id)
  SELECT m.id, v.id, t.type_key, t.value_text, 'text_span', t.source_field, t.span_start, t.excerpt, t.confidence, 'txt-v1', t.rule_id
  FROM public.marketplace_listings m LEFT JOIN public.vehicles v ON v.id = m.vehicle_id
  CROSS JOIN LATERAL public.listing_text_observe(m.title, left(coalesce(m.description, ''), 6000)) t
  WHERE m.id = ANY (v_ids)
  ON CONFLICT (marketplace_listing_id, type_key, value_text, extractor)
    WHERE marketplace_listing_id IS NOT NULL AND auction_event_id IS NULL AND read_id IS NULL DO NOTHING;

  INSERT INTO public.listing_observations (marketplace_listing_id, vehicle_id, type_key, value_text, value_num, evidence_kind, source_field, confidence, extractor)
  SELECT m.id, v.id, d.type_key, d.value_text, d.value_num, 'field', d.source_field, 1.0, 'derived-v1'
  FROM public.marketplace_listings m LEFT JOIN public.vehicles v ON v.id = m.vehicle_id
  CROSS JOIN LATERAL (VALUES
      ('listing.desc_len', public.listing_bucket('listing.desc_len', length(coalesce(m.description, ''))), length(coalesce(m.description, ''))::numeric, 'marketplace_listings.description'),
      ('photo.count', public.listing_bucket('photo.count', cardinality(m.all_images)), cardinality(m.all_images)::numeric, 'marketplace_listings.all_images'),
      ('data.mileage', CASE WHEN m.mileage IS NULL OR m.mileage IN (0, 999999, 123456) THEN 'unknown' ELSE 'known' END, m.mileage::numeric, 'marketplace_listings.mileage'),
      ('market.channel', 'private', NULL::numeric, 'marketplace_listings.platform')
  ) d(type_key, value_text, value_num, source_field)
  WHERE m.id = ANY (v_ids) AND d.value_text IS NOT NULL
  ON CONFLICT (marketplace_listing_id, type_key, value_text, extractor)
    WHERE marketplace_listing_id IS NOT NULL AND auction_event_id IS NULL AND read_id IS NULL DO NOTHING;

  UPDATE public.listing_obs_cursors SET updated_at = now() WHERE source = 'new_ads';
  RETURN cardinality(v_ids);
END
$fn$;
COMMENT ON FUNCTION public.listing_obs_read_new_ads(integer) IS
  'Lane new_ads of the job listing-obs-backfill: reads marketplace ads as they come in, newest first, into listing_observations by the rules of listing_text_observe. Returns the ads read. Never done.';
REVOKE ALL ON FUNCTION public.listing_obs_read_new_ads(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.listing_obs_read_new_ads(integer) TO service_role;

CREATE OR REPLACE FUNCTION public.listing_obs_backfill_next(p_limit integer DEFAULT 800)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'public'
 SET statement_timeout TO '170s'
AS $function$
DECLARE v_src text; v_n int;
BEGIN
  -- New ads come in all day, so their lane is never done: every second run, and the other lanes the rest and whenever no ad waits.
  IF mod(floor(extract(epoch FROM statement_timestamp()) / 300), 2) = 1 THEN
    v_n := public.listing_obs_read_new_ads(p_limit);
    IF v_n > 0 THEN RETURN 'new_ads:' || v_n; END IF;
  END IF;
  SELECT source INTO v_src FROM public.listing_obs_cursors WHERE NOT done AND source <> 'new_ads'
  -- Keep the v3 baseline first. Alternate the two remaining lanes on the existing
  -- five-minute schedule even if the previous transaction rolled back its cursor.
  ORDER BY CASE WHEN source = 'v3bt' THEN 0
                WHEN source = 'fb' AND mod(floor(extract(epoch FROM statement_timestamp()) / 300), 2) = 0 THEN 1
                WHEN source = 'sales' THEN 2 WHEN source = 'held' THEN 4 ELSE 3 END
  LIMIT 1;
  IF v_src IS NULL THEN RETURN 'all done'; END IF;
  IF v_src = 'fb' THEN v_n := public.listing_obs_backfill_fb(p_limit);
  ELSIF v_src = 'held' THEN v_n := public.listing_obs_read_held(p_limit);  -- never done: new lots come in every day
  ELSE v_n := public.listing_obs_backfill_lots(v_src, p_limit); END IF;
  RETURN v_src || ':' || v_n;
END $function$;
