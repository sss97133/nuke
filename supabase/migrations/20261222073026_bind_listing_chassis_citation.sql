-- Return the cited URL only when it is already the vehicle's public listing.
-- Do not infer the lot from a domain or expose private and historical URLs.
-- Preserve the access gate, source withdrawal, ranking and reader grants.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='10s';

DO $guard$
BEGIN
  IF md5(pg_get_functiondef('public.identifier_consensus(uuid,text)'::regprocedure))
     NOT IN ('56528612688c161bd18e77288c92d551','c096ac798e2c5caa8e13209c9d80d57b') THEN
    RAISE EXCEPTION 'identifier_consensus has changed. Review the current reader first';
  END IF;
END $guard$;

DO $bind$
DECLARE
  reader regprocedure := 'public.identifier_consensus(uuid,text)'::regprocedure;
  before_sql text := pg_get_functiondef(reader);
  after_sql text;
BEGIN
  IF md5(before_sql)='c096ac798e2c5caa8e13209c9d80d57b' THEN RETURN; END IF;
  after_sql := replace(before_sql,
    $old$'rule_flags', to_jsonb(s.rule_flags)) order by s.pos$old$,
    $new$'rule_flags', to_jsonb(s.rule_flags))
      || case when p_kind='vin' and s.citations=1 and s.images=0 and s.evidence_mix='{"listing_text":1}'::jsonb
         then coalesce((
           select jsonb_build_object('current_chassis_listing', w.source_url)
           from weighted w join public.vehicles v on v.id=w.vehicle_id
           where w.grp=s.grp and w.value_norm=s.grp and w.value=s.display_value
             and w.kind='chassis' and w.source_kind='listing_text'
             and w.extractor='cab_quick_facts_chassis_v1' and w.quote='VIN '||w.value
             and w.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
             and w.source_url=rtrim(v.listing_url,'/') and v.is_public and v.deleted_at is null
             and v.vin is null and v.year between 1886 and 1980
         ), '{}'::jsonb) else '{}'::jsonb end order by s.pos$new$);
  IF md5(after_sql)<>'c096ac798e2c5caa8e13209c9d80d57b' THEN
    RAISE EXCEPTION 'Unexpected chassis reader definition';
  END IF;
  EXECUTE after_sql;
  IF md5(pg_get_functiondef(reader))<>md5(after_sql) THEN
    RAISE EXCEPTION 'Chassis reader verification failed';
  END IF;
END $bind$;
COMMIT;
