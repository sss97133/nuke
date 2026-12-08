-- auction_event_cross_vehicle_insert_guard_v1 (watchdog, applied 2026-12-08 09:00 AST via apply_migration; recorded-applied).
-- auction_events_canonical_url_trg also catches a new lot whose listing already belongs to another car.
create or replace function public.auction_events_canonical_url_trg()
 returns trigger language plpgsql set search_path to 'public' as $function$
declare v_dup uuid; v_h record; v_n int; v_ev record; v_ev_vin text; v_hv_vin text;
begin
  NEW.canonical_listing_url := canonical_listing_url(NEW.source_url);
  if TG_OP = 'INSERT' and NEW.duplicate_of is null and NEW.vehicle_id is not null and NEW.canonical_listing_url is not null then
    -- same vehicle already holds this listing
    select a.id into v_dup from auction_events a
     where a.vehicle_id = NEW.vehicle_id and a.duplicate_of is null and a.id <> NEW.id
       and canonical_listing_url(a.source_url) = NEW.canonical_listing_url
     order by a.created_at, a.id limit 1;
    if v_dup is not null then
      NEW.duplicate_of := v_dup;
      insert into auction_event_duplicate_mark (event_id, duplicate_of, vehicle_id, source, canonical_listing_url, run_id)
      values (NEW.id, v_dup, NEW.vehicle_id, NEW.source, NEW.canonical_listing_url, 'insert_trigger_v1');
      return NEW;
    end if;
    -- cross-vehicle guard (auction_event_cross_vehicle_insert_guard_v1_20261208): the lot is already held live by exactly one
    -- other vehicle that is native to the lot's platform and was built from this lot page, and the two VINs differ.
    -- Then this row is a string-matched copy, not this car's sale: keep it (nothing rejected) but mark it duplicate_of the holder.
    select v.id, v.source, v.vin, v.discovery_url, v.listing_url into v_ev from vehicles v where v.id = NEW.vehicle_id;
    if v_ev.id is not null and v_ev.source is distinct from NEW.source
       and canonical_listing_url(coalesce(v_ev.discovery_url,'')) is distinct from NEW.canonical_listing_url
       and canonical_listing_url(coalesce(v_ev.listing_url,'')) is distinct from NEW.canonical_listing_url then
      v_ev_vin := regexp_replace(upper(coalesce(v_ev.vin,'')),'[^A-Z0-9]','','g');
      if length(v_ev_vin) >= 11 then
        select count(*) over () n, a.id, a.vehicle_id, hv.vin, hv.discovery_url, hv.listing_url into v_h
          from auction_events a join vehicles hv on hv.id = a.vehicle_id
         where a.canonical_listing_url = NEW.canonical_listing_url and a.source = NEW.source
           and a.vehicle_id <> NEW.vehicle_id and a.duplicate_of is null
           and hv.source = NEW.source and hv.deleted_at is null
         limit 1;
        if v_h.id is not null and v_h.n = 1
           and (canonical_listing_url(coalesce(v_h.discovery_url,'')) = NEW.canonical_listing_url
                or canonical_listing_url(coalesce(v_h.listing_url,'')) = NEW.canonical_listing_url) then
          v_hv_vin := regexp_replace(upper(coalesce(v_h.vin,'')),'[^A-Z0-9]','','g');
          if length(v_hv_vin) >= 11 and v_hv_vin <> v_ev_vin then
            NEW.duplicate_of := v_h.id;
            insert into auction_event_duplicate_mark (event_id, duplicate_of, vehicle_id, source, canonical_listing_url, run_id, scope, holder_vehicle_id, basis)
            values (NEW.id, v_h.id, NEW.vehicle_id, NEW.source, NEW.canonical_listing_url, 'insert_trigger_xveh_v1', 'cross_vehicle', v_h.vehicle_id,
                    'insert guard: lot held by a '||NEW.source||'-native vehicle built from this page; VINs differ ('||v_ev_vin||' vs '||v_hv_vin||')');
          end if;
        end if;
      end if;
    end if;
  end if;
  return NEW;
end $function$;
comment on function public.auction_events_canonical_url_trg() is 'BEFORE INSERT/UPDATE OF source_url on auction_events: sets canonical_listing_url; on insert marks duplicate_of for (a) the same vehicle already holding the listing (run insert_trigger_v1) and (b) cross-vehicle copies: the lot is live on exactly one other vehicle native to the platform and built from that page, and the VINs differ (run insert_trigger_xveh_v1, scope cross_vehicle). Rows are never rejected. Reverse: restore backup_auction_events_canonical_url_trg.sql; revert_listing_duplicates_v1(''insert_trigger_xveh_v1'', <revert_run>).';