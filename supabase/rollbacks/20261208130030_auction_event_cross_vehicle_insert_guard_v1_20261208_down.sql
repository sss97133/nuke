-- Rollback of 20261208130030: restores the previous auction_events_canonical_url_trg() body (verbatim backup taken before the change).
CREATE OR REPLACE FUNCTION public.auction_events_canonical_url_trg()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare v_dup uuid;
begin
  NEW.canonical_listing_url := canonical_listing_url(NEW.source_url);
  if TG_OP = 'INSERT' and NEW.duplicate_of is null and NEW.vehicle_id is not null and NEW.canonical_listing_url is not null then
    select a.id into v_dup from auction_events a
     where a.vehicle_id = NEW.vehicle_id and a.duplicate_of is null and a.id <> NEW.id
       and canonical_listing_url(a.source_url) = NEW.canonical_listing_url
     order by a.created_at, a.id limit 1;
    if v_dup is not null then
      NEW.duplicate_of := v_dup;
      insert into auction_event_duplicate_mark (event_id, duplicate_of, vehicle_id, source, canonical_listing_url, run_id)
      values (NEW.id, v_dup, NEW.vehicle_id, NEW.source, NEW.canonical_listing_url, 'insert_trigger_v1');
    end if;
  end if;
  return NEW;
end $function$
;
