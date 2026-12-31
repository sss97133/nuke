-- Run after the calendar's terminal-clock contract in its empty PG17 DB.
-- The same live supersession writer handles both clocks and cancellations.
DO $$ BEGIN
  IF current_database()<>'dm_refinement_calendar_prior_source_clock'
     OR (SELECT count(*) FROM public.vehicle_events)>100 THEN
    RAISE EXCEPTION 'Requires the synthetic calendar contract';
  END IF;
END $$;
CREATE TRIGGER trg_guard_vehicle_event_clock_locks
  BEFORE UPDATE OF sold_at, ended_at, metadata ON public.vehicle_events
  FOR EACH ROW WHEN (OLD.metadata ? 'clock_locked_by_supersession' OR OLD.metadata ? 'episode_supersessions')
  EXECUTE FUNCTION public.guard_vehicle_event_clock_locks();
ALTER TABLE public.vehicle_events
  ADD COLUMN event_type text, ADD COLUMN high_bid numeric, ADD COLUMN buyer_identifier text,
  ADD COLUMN buyer_external_identity_id uuid, ADD COLUMN duplicate_of_event_id uuid,
  ADD COLUMN merged_from_vehicle_id uuid, ADD COLUMN sale_outcome text, ADD COLUMN price_kind text,
  ADD COLUMN hammer_price numeric, ADD COLUMN gross_price numeric, ADD COLUMN extraction_source text;
ALTER TABLE public.auction_events
  ADD COLUMN source text, ADD COLUMN source_listing_id text, ADD COLUMN outcome text,
  ADD COLUMN high_bid numeric, ADD COLUMN winning_bid numeric, ADD COLUMN winning_bidder text,
  ADD COLUMN duplicate_of uuid, ADD COLUMN merged_from_vehicle_id uuid, ADD COLUMN raw_data jsonb;
ALTER TABLE public.listing_page_snapshots
  ADD COLUMN html text, ADD COLUMN html_sha256 text, ADD COLUMN success boolean;
CREATE TEMP TABLE writer_access AS
  SELECT oid,proacl,prosecdef,proconfig FROM pg_proc
  WHERE oid IN ('public.supersede_vehicle_event_episode(uuid,jsonb,jsonb,text)'::regprocedure,'public.guard_vehicle_event_clock_locks()'::regprocedure);
\ir ../../migrations/20261222084130_supersede_cancelled_listing_price.sql
\ir ../../migrations/20261222084130_supersede_cancelled_listing_price.sql

SET statement_timeout = '8s';
DO $contract$
DECLARE
  car uuid:=gen_random_uuid();
  episode uuid:=gen_random_uuid();
  lot uuid:=gen_random_uuid();
  doc uuid:=gen_random_uuid();
  url text:='https://carsandbids.com/auctions/3xYp1AxQ/1971-example';
  page text:='<div class="bid-bar  ended"><div class="bar-bg "><ul class="bid-stats"><li class="ended">'
    '<span class="tag d-none">Auction Ended</span><span class="value">Auction Canceled</span></li></ul></div></div>'
    '<div class="bid-bar mini ended sold "><div class="bar-bg"><ul class="bid-stats"><li class="ended">'
    '<span class="value">Sold for <span class="bid-value">$21,500</span></span></li></ul></div></div>'
    '<a href="https://carsandbids.com/auctions/3xYp1AxR/other-lot">Other lot</a>'
    '<div class="current-bid ended d-flex flex-column flex-shrink-1 cancelled"><div class="bid-value">Canceled</div></div>';
  digest text:=encode(sha256(convert_to(page,'UTF8')),'hex');
  citation jsonb:=jsonb_build_object('type','listing_page_snapshot','ref',url,
    'basis','cab_cancelled_recommendation_v1','snapshot_id',doc,'lot_row_id',lot,'sha256',digest,'other_lot','3xYp1AxR');
  correction jsonb:='{"event_status":{"expected":"ended","value":"cancelled"},"current_price":{"expected":21500,"value":null}}';
  why text:='The amount belongs to an adjacent auction.';
  sample jsonb;
  result jsonb;
  replacement uuid;
BEGIN
  ASSERT (SELECT count(*)=2 FROM writer_access a JOIN pg_proc b USING (oid)
    WHERE (a.proacl,a.prosecdef,a.proconfig) IS NOT DISTINCT FROM (b.proacl,b.prosecdef,b.proconfig)), 'access drift';
  INSERT INTO public.vehicles(id,is_public,listing_kind) VALUES(car,true,'vehicle');
  INSERT INTO public.listing_page_snapshots(id,listing_url,http_status,html,html_sha256,success)
    VALUES(doc,url||'/',200,page,digest,true);
  INSERT INTO public.auction_events(id,vehicle_id,source_url,source,source_listing_id,outcome,raw_data)
    VALUES(lot,car,url,'cars_and_bids','3xYp1AxQ','cancelled',jsonb_build_object('cab_cancelled_recommendation_v1',
      jsonb_build_object('previous_outcome','pending','previous_high_bid',21500,'vehicle_event_id',episode,
                         'snapshot_id',doc,'sha256',digest,'other_lot','3xYp1AxR')));
  INSERT INTO public.vehicle_events(id,vehicle_id,source_url,source_platform,source_listing_id,
    event_status,event_type,current_price,extraction_source,created_at)
    VALUES(episode,car,url,'cars_and_bids','3xYp1AxQ','ended','auction',21500,'carsandbids_snapshot',now());

  FOR sample IN SELECT * FROM jsonb_array_elements(jsonb_build_array(
    correction-'event_status', jsonb_set(correction,'{current_price,value}','42'),
    jsonb_set(correction,'{event_status,value}','"sold"'),
    jsonb_set(correction,'{current_price,expected}','22000')))
  LOOP
    BEGIN
      PERFORM public.supersede_vehicle_event_episode(episode,sample,citation,why);
      RAISE EXCEPTION 'Accepted malformed price request';
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM NOT LIKE '%current_price requires%' AND SQLERRM NOT LIKE '%missing cancellation proof%' THEN RAISE; END IF;
    END;
  END LOOP;
  FOR sample IN SELECT * FROM jsonb_array_elements(jsonb_build_array(
    citation-'lot_row_id',citation-'snapshot_id',citation||'{"other_lot":"3xYp1AxQ"}',
    citation||jsonb_build_object('ref',lower(url)),citation||'{"repoint_references":true}'))
  LOOP
    BEGIN
      PERFORM public.supersede_vehicle_event_episode(episode,correction,sample,why);
      RAISE EXCEPTION 'Accepted wrong citation';
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM NOT LIKE '%current_price requires%' AND SQLERRM NOT LIKE '%missing cancellation proof%' THEN RAISE; END IF;
    END;
  END LOOP;
  UPDATE listing_page_snapshots SET html=page||' ' WHERE id=doc;
  BEGIN
    PERFORM public.supersede_vehicle_event_episode(episode,correction,citation,why);
    RAISE EXCEPTION 'Accepted changed bytes';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE '%missing cancellation proof%' THEN RAISE; END IF;
  END;
  UPDATE listing_page_snapshots SET html=page WHERE id=doc;
  INSERT INTO public.hammer_predictions(id,external_listing_id) VALUES(gen_random_uuid(),episode);
  result:=public.supersede_vehicle_event_episode(episode,correction,citation,why);
  ASSERT result->>'status'='referenced', 'cannot retire a referenced episode';
  UPDATE public.hammer_predictions SET external_listing_id=NULL WHERE external_listing_id=episode;
  ASSERT NOT EXISTS (SELECT FROM public.superseded_rows WHERE row_id=episode), 'preflight wrote history';

  result:=public.supersede_vehicle_event_episode(episode,correction,citation,why);
  ASSERT result->>'status'='superseded', 'cited price retraction';
  replacement:=(result->>'replacement_event_id')::uuid;
  ASSERT EXISTS (SELECT FROM public.superseded_rows WHERE row_id=episode
    AND row_data->>'current_price'='21500' AND row_data->>'event_status'='ended'
    AND source->>'sha256'=digest AND source->>'replacement_event_id'=replacement::text), 'before image';
  ASSERT EXISTS (SELECT FROM public.vehicle_events WHERE id=replacement AND current_price IS NULL AND event_status='cancelled'
    AND vehicle_id=car AND source_url=url AND source_listing_id='3xYp1AxQ'), 'replacement';
  UPDATE public.vehicle_events SET event_status='sold' WHERE id=replacement;
  UPDATE public.vehicle_events SET current_price=21500 WHERE id=replacement;
  ASSERT EXISTS (SELECT FROM public.vehicle_events WHERE id=replacement AND current_price IS NULL AND event_status='cancelled'
    AND jsonb_array_length(metadata->'clock_lock_hits')=2), 'retired values cannot return on single field updates';
  result:=public.supersede_vehicle_event_episode(episode,correction,citation,why);
  ASSERT result->>'replacement_event_id'=replacement::text
    AND (SELECT count(*) FROM public.vehicle_events WHERE vehicle_id=car)=1, 'replay';
END $contract$;
RESET statement_timeout;
