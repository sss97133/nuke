-- Episode-keyed inputs for the existing model-33 writer. No source, fold,
-- prediction or schedule writes. The original vehicle-only reader is untouched.
BEGIN;
SET LOCAL lock_timeout = '2s';
SELECT set_config('statement_timeout', CASE WHEN current_setting('statement_timeout')::interval = interval '0'
  OR current_setting('statement_timeout')::interval > interval '10 seconds' THEN '10s'
  ELSE current_setting('statement_timeout') END, true);

DO $$ BEGIN
 IF md5((SELECT prosrc FROM pg_proc WHERE oid='public.live_finish_33_inputs(uuid[])'::regprocedure))
      IS DISTINCT FROM '3df80cd473e07f3ee98cdd427015a961' THEN
   RAISE EXCEPTION 'Existing model-33 input owner changed; review before adding episode input';
 END IF;
 IF NOT EXISTS (SELECT FROM pg_index WHERE indexrelid=to_regclass('public.auction_events_bat_source_key_idx')
      AND indisvalid AND indisready AND indislive
      AND pg_get_indexdef(indexrelid)='CREATE INDEX auction_events_bat_source_key_idx ON public.auction_events USING btree (canonical_listing_url(source_url)) WHERE ((source = ANY (ARRAY[''bat''::text, ''bringatrailer''::text])) AND (duplicate_of IS NULL))') THEN
   RAISE EXCEPTION 'The reviewed BaT source key index must be valid before installing this reader';
 END IF;
 IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('public.canonical_listing_url(text)')
      AND md5(prosrc)='d94bc36a0ded40eb30ae2cd9a42d88e8' AND provolatile='i' AND proparallel='s'
      AND proconfig @> ARRAY['search_path=pg_catalog']::text[]) THEN
   RAISE EXCEPTION 'The indexed canonical URL normalizer changed; review before installing this reader';
 END IF;
 IF to_regprocedure('public.live_finish_33_episode_inputs(jsonb,timestamptz)') IS NOT NULL
    AND md5((SELECT prosrc FROM pg_proc WHERE oid=to_regprocedure('public.live_finish_33_episode_inputs(jsonb,timestamptz)')))
        IS DISTINCT FROM 'bcb3f09995aecbc7b48ff6a759560087' THEN
   RAISE EXCEPTION 'Episode input reader changed; review before replacing';
 END IF;
END $$;

CREATE OR REPLACE FUNCTION public.live_finish_33_episode_inputs(p_lots jsonb, p_as_of timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $reader$
DECLARE n integer; distinct_vehicles integer; distinct_urls integer; named_events integer; distinct_events integer;
BEGIN
 PERFORM set_config('statement_timeout', CASE WHEN current_setting('statement_timeout')::interval = interval '0'
   OR current_setting('statement_timeout')::interval > interval '10 seconds' THEN '10s'
   ELSE current_setting('statement_timeout') END, true);
 IF jsonb_typeof(p_lots) IS DISTINCT FROM 'array' THEN
   RAISE EXCEPTION 'Episode inputs require an array' USING ERRCODE='22023';
 END IF;
 IF jsonb_array_length(p_lots) NOT BETWEEN 1 AND 100 OR p_as_of IS NULL
    OR NOT isfinite(p_as_of) OR p_as_of > statement_timestamp()
    OR p_as_of <= statement_timestamp() - interval '2 hours' THEN
   RAISE EXCEPTION 'Episode inputs require 1-100 lots and a current source clock' USING ERRCODE='22023';
 END IF;
 IF EXISTS (SELECT FROM jsonb_array_elements(p_lots) x
   WHERE jsonb_typeof(x) IS DISTINCT FROM 'object' OR jsonb_typeof(x->'vehicle_id') IS DISTINCT FROM 'string'
     OR jsonb_typeof(x->'listing_url') IS DISTINCT FROM 'string'
     OR NOT pg_input_is_valid(x->>'vehicle_id','uuid')
     OR (x ? 'auction_event_id' AND (jsonb_typeof(x->'auction_event_id') IS DISTINCT FROM 'string'
         OR NOT pg_input_is_valid(x->>'auction_event_id','uuid')))
     OR x->>'listing_url' !~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$') THEN
   RAISE EXCEPTION 'Malformed episode input' USING ERRCODE='22023';
 END IF;
 SELECT count(*),count(DISTINCT (x->>'vehicle_id')::uuid),count(DISTINCT x->>'listing_url'),
        count(x->>'auction_event_id'),count(DISTINCT (x->>'auction_event_id')::uuid)
   INTO n,distinct_vehicles,distinct_urls,named_events,distinct_events FROM jsonb_array_elements(p_lots) x;
 IF n <> distinct_vehicles OR n <> distinct_urls OR named_events <> distinct_events THEN
   RAISE EXCEPTION 'A batch may name each vehicle, URL and named episode only once' USING ERRCODE='22023';
 END IF;

 RETURN (
 WITH requested AS MATERIALIZED (
   SELECT (x->>'vehicle_id')::uuid AS vehicle_id,(x->>'auction_event_id')::uuid AS event_id,
          x->>'listing_url' AS listing_url FROM jsonb_array_elements(p_lots) x
 ), requested_urls AS MATERIALIZED (
   SELECT array_agg(listing_url) AS urls FROM requested
 ), aliases AS MATERIALIZED (
   -- Normalize the retained source itself, using the matching partial index;
   -- the cached canonical_listing_url column can be missing or stale.
   SELECT e.id,public.canonical_listing_url(e.source_url) AS listing_url
   FROM public.auction_events_canonical e CROSS JOIN requested_urls u
   WHERE e.source IN ('bat','bringatrailer') AND public.canonical_listing_url(e.source_url)=ANY(u.urls)
 ), eligible AS MATERIALIZED (
   SELECT r.vehicle_id,e.id AS event_id,r.listing_url,v.mileage,v.transmission,v.vin,v.image_count,v.title
   FROM requested r JOIN public.vehicles v ON v.id=r.vehicle_id
   JOIN public.auction_events_canonical e ON e.vehicle_id=r.vehicle_id
     AND (r.event_id IS NULL OR e.id=r.event_id)
   WHERE v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
     AND v.status IS DISTINCT FROM 'merged' AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
     AND e.source IN ('bat','bringatrailer')
     AND e.source_url IN (r.listing_url,r.listing_url||'/',replace(r.listing_url,'https://','https://www.'),
                          replace(r.listing_url,'https://','https://www.')||'/')
     AND NOT EXISTS (SELECT FROM aliases a WHERE a.id<>e.id AND a.listing_url=r.listing_url)
     AND NOT EXISTS (SELECT FROM public.auction_events_canonical other
       WHERE other.id<>e.id AND other.source IN ('bat','bringatrailer')
         AND lower(substring(other.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))=split_part(r.listing_url,'/',5))
     AND NOT EXISTS (SELECT FROM public.auction_events_canonical other
       WHERE other.id<>e.id AND other.vehicle_id=r.vehicle_id AND other.source IN ('bat','bringatrailer')
         AND substring(lower(other.source_url) FROM 'bringatrailer\.com/listing/([^/?#]+)')=split_part(r.listing_url,'/',5))
 ), checked AS MATERIALIZED (
   SELECT e.*, audit.n, audit.conflict
   FROM eligible e CROSS JOIN LATERAL (
     SELECT count(*) AS n,coalesce(bool_or(c.vehicle_id IS DISTINCT FROM e.vehicle_id OR
       CASE WHEN c.source_url IS NULL THEN false WHEN octet_length(c.source_url)>2048 THEN true ELSE
         c.source_url !~ '^https://(www[.])?bringatrailer[.]com/listing/[a-z0-9-]+/?(#comment-[0-9]+)?$'
         OR rtrim(regexp_replace(regexp_replace(c.source_url,'^https://www[.]','https://'),'#comment-[0-9]+$',''),'/')<>e.listing_url END),false) AS conflict
     FROM (SELECT vehicle_id,source_url FROM public.auction_comments WHERE auction_event_id=e.event_id LIMIT 5001) c
   ) audit
 ), previous AS MATERIALIZED (
   SELECT c.*,p.predicted_at AS previous_at,p.current_bid AS previous_bid,p.notes AS previous_notes,p.next_at
   FROM checked c LEFT JOIN LATERAL (
     SELECT h.predicted_at,h.current_bid,h.notes,
       lead(h.predicted_at) OVER (ORDER BY h.predicted_at DESC) AS next_at
     FROM public.hammer_predictions h WHERE h.vehicle_id=c.vehicle_id AND h.model_version=33
     ORDER BY h.predicted_at DESC LIMIT 1
   ) p ON true
 ), safe AS MATERIALIZED (
   SELECT p.* FROM previous p WHERE p.n<=5000 AND NOT p.conflict
     AND (p.previous_at IS NULL OR (isfinite(p.previous_at) AND p.previous_at<=p_as_of
                                   AND p.previous_at IS DISTINCT FROM p.next_at))
 )
 SELECT jsonb_build_object(
   'as_of',p_as_of,'source_basis','canonical_episode_and_recording_cutoff',
   'lot_columns',jsonb_build_array('vehicle_id','mileage','transmission','vin','image_count','title'),
   'comment_columns',jsonb_build_array('vehicle_id','posted_at','comment_type','author_key','is_seller','has_question','bid_amount','word_count'),
   'lots',coalesce((SELECT jsonb_agg(jsonb_build_array(s.vehicle_id,s.mileage,s.transmission,s.vin,s.image_count,s.title)
                                    ORDER BY s.vehicle_id) FROM safe s),'[]'::jsonb),
   'comments',coalesce((SELECT jsonb_agg(jsonb_build_array(c.vehicle_id,c.posted_at,c.comment_type,md5(lower(c.author_username)),
      c.is_seller,c.has_question,c.bid_amount,c.word_count) ORDER BY c.vehicle_id,c.posted_at,c.id)
      FROM safe s JOIN public.auction_comments c ON c.auction_event_id=s.event_id AND c.vehicle_id=s.vehicle_id
      WHERE c.posted_at IS NOT NULL AND isfinite(c.posted_at) AND c.posted_at<=p_as_of
        AND c.created_at IS NOT NULL AND isfinite(c.created_at) AND c.created_at<=p_as_of),'[]'::jsonb),
   'accepted',coalesce((SELECT jsonb_agg(jsonb_build_object('vehicle_id',s.vehicle_id,'auction_event_id',s.event_id,
                        'listing_url',s.listing_url) ORDER BY s.vehicle_id) FROM safe s),'[]'::jsonb),
   'prior',coalesce((SELECT jsonb_agg(jsonb_build_object('vehicle_id',s.vehicle_id,'estimated_at',s.previous_at,
                        'bid_at_estimate',s.previous_bid) ORDER BY s.vehicle_id)
     FROM safe s CROSS JOIN LATERAL (SELECT CASE WHEN s.previous_notes IS JSON OBJECT
       THEN s.previous_notes::jsonb ELSE '{}'::jsonb END AS doc) j
     WHERE s.previous_at IS NOT NULL AND j.doc->>'source_event_id'=s.event_id::text
       AND j.doc->>'source_listing_url'=s.listing_url
       AND j.doc->>'source_identity_basis' IN ('canonical_event_url_match','retained_native_current_episode','canonical_native_fold')),'[]'::jsonb),
   'withheld_count',(SELECT count(*) FROM requested)-(SELECT count(*) FROM safe))
 );
END
$reader$;
COMMENT ON FUNCTION public.live_finish_33_episode_inputs(jsonb,timestamptz) IS
 'Service-only model-33 inputs for up to 100 distinct vehicle and BaT URL pairs at a current source clock. Each must match a canonical event; batch-wide original source URLs are normalized through the existing canonical URL function and checked for conflicts, alongside indexed BaT slugs and same-vehicle case-folded slugs. Any supplied event must agree. Conflicting, private, over-limit or future/tied-previous episodes are withheld. Only keyed comments posted and recorded by that clock are returned; usernames and text never leave. Previous predictions count only with matching source receipts. Missing or unkeyed captures remain incomplete.';
REVOKE ALL ON FUNCTION public.live_finish_33_episode_inputs(jsonb,timestamptz) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.live_finish_33_episode_inputs(jsonb,timestamptz) TO service_role;
COMMIT;
