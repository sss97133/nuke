-- auction_event_cross_vehicle_twin_v1 (watchdog, applied 2026-12-08 ~08:41 AST via execute_sql; recorded-applied by routine proof).
-- Marks auction lots attached to the wrong car (cross-vehicle listing twins); marks only, no deletes.

alter table public.auction_event_duplicate_mark
  add column if not exists scope text not null default 'same_vehicle',
  add column if not exists holder_vehicle_id uuid,
  add column if not exists basis text;
alter table public.auction_event_duplicate_mark drop constraint if exists auction_event_duplicate_mark_scope_chk;
alter table public.auction_event_duplicate_mark add constraint auction_event_duplicate_mark_scope_chk
  check (scope in ('same_vehicle','cross_vehicle') and (scope='same_vehicle' or (holder_vehicle_id is not null and coalesce(length(basis),0)>=20)));
comment on column public.auction_event_duplicate_mark.scope is 'same_vehicle: two rows of one vehicle are the same listing. cross_vehicle: this row is a copy of a lot (same source, same canonical_listing_url) that another vehicle (holder_vehicle_id) holds natively, i.e. the lot was attached to this vehicle by a string match, not by identity. Added by migration auction_event_cross_vehicle_twin_v1_20261208. Reverse: revert_listing_duplicates_v1(run_id, revert_run); drop the columns and mark_cross_vehicle_listing_twin_v1.';
comment on column public.auction_events.duplicate_of is 'Set when this row is the same listing as another row; counters use rows where duplicate_of is null. Same vehicle (same canonical_listing_url) or, when auction_event_duplicate_mark.scope = cross_vehicle, a copy of a lot natively held by another vehicle. See auction_event_duplicate_mark.';

create or replace function public.mark_cross_vehicle_listing_twin_v1(p_run text, p_rows jsonb)
returns jsonb language plpgsql set search_path to 'public','pg_temp' as $f$
declare r jsonb; e auction_events%rowtype; h auction_events%rowtype; ev vehicles%rowtype; hv vehicles%rowtype;
  v_marked int:=0; v_skip jsonb:='[]'::jsonb;
begin
  if coalesce(length(p_run),0)<8 then raise exception 'run id required'; end if;
  if jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows)>500 then raise exception 'p_rows: array of at most 500'; end if;
  for r in select value from jsonb_array_elements(p_rows) loop
    if coalesce(length(r->>'basis'),0)<20 then raise exception 'event % needs a basis (>=20 chars)', r->>'event_id'; end if;
    select * into e from auction_events where id=(r->>'event_id')::uuid for update;
    select * into h from auction_events where id=(r->>'holder_event_id')::uuid;
    if e.id is null or h.id is null then v_skip:=v_skip||jsonb_build_object('event_id',r->>'event_id','why','missing'); continue; end if;
    if e.vehicle_id is distinct from (r->>'expected_vehicle_id')::uuid or e.duplicate_of is not null then
      v_skip:=v_skip||jsonb_build_object('event_id',e.id,'why','stale or already duplicate'); continue; end if;
    select * into ev from vehicles where id=e.vehicle_id; select * into hv from vehicles where id=h.vehicle_id;
    -- the holder must be a different vehicle, native to the lot's platform, holding the same lot as a live row
    if h.vehicle_id=e.vehicle_id or h.duplicate_of is not null or h.source is distinct from e.source
       or canonical_listing_url(h.source_url) is distinct from canonical_listing_url(e.source_url)
       or hv.source is distinct from e.source or ev.source = e.source then
      v_skip:=v_skip||jsonb_build_object('event_id',e.id,'why','holder not native/same lot'); continue; end if;
    -- same VIN means same car: that is a vehicle merge, not a misattached copy
    if nullif(regexp_replace(upper(coalesce(ev.vin,'')),'[^A-Z0-9]','','g'),'') = nullif(regexp_replace(upper(coalesce(hv.vin,'')),'[^A-Z0-9]','','g'),'') then
      v_skip:=v_skip||jsonb_build_object('event_id',e.id,'why','same vin: merge review'); continue; end if;
    update auction_events set duplicate_of=h.id where id=e.id;
    insert into auction_event_duplicate_mark(event_id,duplicate_of,vehicle_id,source,canonical_listing_url,run_id,scope,holder_vehicle_id,basis)
      values (e.id,h.id,e.vehicle_id,e.source,canonical_listing_url(e.source_url),p_run,'cross_vehicle',h.vehicle_id,r->>'basis');
    insert into vehicle_listing_photo_summary_queue(vehicle_id,run_id) values (e.vehicle_id,p_run) on conflict (vehicle_id) do nothing;
    v_marked:=v_marked+1;
  end loop;
  return jsonb_build_object('marked',v_marked,'skipped',v_skip);
end $f$;
comment on function public.mark_cross_vehicle_listing_twin_v1(text,jsonb) is 'Marks auction_events rows that are copies of a lot natively held by another vehicle (string-matched attachment, e.g. the Feb 2026 aggregator import attaching Barrett-Jackson lots to VIN-less Kruse/Leake/Shannons records by year+make). Sets duplicate_of to the holder row and records scope=cross_vehicle with a basis. Nothing is deleted. Reverse: revert_listing_duplicates_v1(run_id, revert_run).';
