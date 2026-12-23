-- Restore the previous checked header branch without changing independent readers.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  after_arm constant text := '    bat_bound AS MATERIALIZED (';
  expected constant text := '5c1bdde355f6cd4027a180d6aef48c1a8ca6e5044a495cce1c067cdf7bc45f46';
  installed constant text := '15796654e4fa2442801fc64ec5773b531427feebb8c6ed0c9736e8c257482b27';
  replacement constant text := $section$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
       AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
       AND relist_head#>>'{price,unit}'='USD' AND relist_head#>>'{price,source,kind}'='listing'
       AND relist_head#>>'{price,source,method}' IN ('sold','bid')
       AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL),false) THEN RETURN relist_doc; END IF;

  -- Locate a public tracker or the matching dated auction before preparing
  -- the evidence joins. No fallback by VIN, matching amount or make.
  SELECT p.id, p.listing_url, p.vin
    INTO relist_candidate
    FROM public.vehicles p
   WHERE p.id=p_vehicle_id AND p.is_public AND p.deleted_at IS NULL
     AND p.listing_kind='vehicle' AND p.status IN ('active','discovered')
     AND p.merged_into_vehicle_id IS NULL AND p.is_for_sale IS NOT TRUE
     AND p.high_bid>0 AND p.listing_url IS NOT NULL AND p.auction_end_date IS NOT NULL
     AND ((p.vin IS NULL AND p.origin_metadata->>'source'='bat_auctions_page'
             AND p.listing_url=relist_head#>>'{price,source,url}'
             AND p.listing_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$')
       OR (p.vin IS NOT NULL AND EXISTS (
             SELECT FROM public.vehicle_events e WHERE e.vehicle_id=p.id
             AND e.source_platform='bat' AND e.event_type='auction'
             AND e.event_status IN ('ended','sold') AND e.ended_at<=statement_timestamp()
             AND e.source_url<>p.listing_url
             AND CASE WHEN pg_input_is_valid(p.auction_end_date,'timestamptz')
                   THEN p.auction_end_date::timestamptz=e.ended_at END)));
  IF NOT FOUND THEN RETURN relist_doc; END IF;

  relist_change := (
    WITH earlier_claim AS (SELECT relist_head->'price' AS claim),
    bat_lookup AS (SELECT relist_candidate.id, relist_candidate.listing_url, relist_candidate.vin),
    bat_lots AS MATERIALIZED (
      -- A vehicle with a VIN is looked up only by its own event. BaT's tracker
      -- has no VIN or events. Its listing slug uses the existing lot index.
      SELECT r.id request_id,x.id event_id
      FROM bat_lookup r JOIN public.vehicle_events x ON x.vehicle_id=r.id
      WHERE r.vin IS NOT NULL AND x.source_platform='bat' AND x.event_type='auction'
        AND x.event_status IN ('ended','sold') AND x.ended_at<=statement_timestamp()
      UNION ALL
      SELECT r.id,x.id FROM bat_lookup r JOIN public.vehicle_events x
        ON lower(substring(x.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
         = lower(substring(r.listing_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
      WHERE r.vin IS NULL AND r.listing_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
        AND x.source_url=rtrim(r.listing_url,'/') AND x.source_platform='bat'
        AND x.event_type='auction' AND x.event_status IN ('ended','sold') AND x.ended_at<=statement_timestamp()
    ),
$section$;
  previous_acl aclitem[];
  previous_config text[];
  before_body text;
  next_body text;
  pos int;
  arm_end int;
  signature text;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prorettype='jsonb'::regtype
    AND prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql');
  pos := strpos(before_body,first_line);
  arm_end := strpos(before_body,after_arm);
  IF pos=0 OR arm_end<=pos OR strpos(before_body,'-- bat_relisted_close_v1.')=0
     OR length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Recheck the installed vehicle header before editing direct auction results';
  END IF;
  -- Match the complete branch, including all the unchanged relisting checks.
  -- Earlier, independent projections can advance without being replaced.
  signature:=encode(sha256(convert_to(substr(before_body,pos),'UTF8')),'hex');
  IF signature=installed THEN RETURN; END IF;
  IF signature<>expected THEN RAISE EXCEPTION 'The BaT profile branch changed, rebase the patch'; END IF;
  next_body:=left(before_body,pos-1)||replacement||substr(before_body,arm_end);
  IF encode(sha256(convert_to(substr(next_body,pos),'UTF8')),'hex')<>installed THEN
    RAISE EXCEPTION 'Unexpected BaT header replacement';
  END IF;
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected change to the profile reader'; END IF;
END
$patch$;
COMMIT;
