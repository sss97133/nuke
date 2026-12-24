-- guardrail-allow(testimony-write): ingest_bat_live_events: the existing BaT live writer, as production runs it; no new writer, no row touched here.
-- ingest_bat_live_events: give a database built from this repository the body production had before 20261224235900.
--
-- Production took a rewrite of this function outside the repository: one write per lot per call instead of one per frame,
-- and plan_cache_mode = force_generic_plan. Main's last definition is 20261014060000_bat_live_fold_relisted_lot.sql
-- (md5 of prosrc 982ba9f16f9538e0e0dec379f21bcf97). 20261224235900_bat_live_recovery_cursor.sql accepts only
-- 2984020e4ddb4d72864a405d53c43bda and stops on main's, so a database built from main stops there.
-- NUMBER: it must sort before 20261224235900, which then gives 53c996994733b2edeffff610be1d3bf6, production's body today.
-- On production, which already has 53c99699, this changes nothing. Any body not named here is refused.
--
-- KNOWN DIFFERENCE, kept as production has it: when one call holds two sold frames for one lot with different amounts,
-- main's body keeps the first amount in both tables. This one keeps the first in auction_events.winning_bid and writes the
-- last to vehicle_events.final_price. Measured on production 2026-12-24: of 1,693 BaT results sold in the last 14 days,
-- 0 have a vehicle_events price different from the auction_events winning bid.
-- Contract: supabase/sql/test_bat_live_ingest_main_level.sql. Undo: supabase/sql/revert_20261224235870_bat_live_ingest_main_level.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = "$user", public, extensions;  -- pg_get_functiondef's text, and so its md5, depends on this
-- The body is defined in this session's temporary schema, then copied to public only when public still has main's.
CREATE FUNCTION pg_temp.ingest_bat_live_events(p_frames jsonb, p_heartbeats jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'extensions'
 SET plan_cache_mode TO 'force_generic_plan'
-- house-ok: ingest job for one house; it lands BaT's live frames, service_role only
AS $function$
DECLARE
  f jsonb; raw jsonb; c jsonb; m public.monitored_auctions; v public.vehicles;
  cur_ma_id uuid; prev_ma_id uuid := NULL; prev_source_url text := NULL; prev_fold_ready boolean := false;
  fold_vehicle uuid; lot_vehicles integer;
  v_source_id uuid; v_live_source_id uuid; observation_id uuid; auction_id uuid; identity_id uuid;
  frame_time timestamptz; last_metadata_time timestamptz; last_stats_time timestamptz; new_end timestamptz;
  prior_outcome text; prior_winning_bid numeric; final_request_id bigint;
  recorded integer := 0; duplicates integer := 0; n integer; stream jsonb;
  frame_outcome text; terminal boolean;
  metadata_fresh boolean; stats_fresh boolean;
  -- Coalesced per-monitored_auction_id accumulators (flushed once per auction)
  p_dirty boolean := false;
  p_source_url text := NULL;
  p_current_bid numeric := NULL;
  p_bid_count integer := NULL;
  p_high_bidder text := NULL;
  p_ext_delta integer := 0;
  p_last_ext_at timestamptz := NULL;
  p_views integer := NULL;
  p_watchers integer := NULL;
  p_comment_count integer := NULL;
  p_terminal boolean := false;
  p_ae_has_outcome boolean := false;
  p_ae_outcome text := NULL;
  p_ae_winning_bid numeric := NULL;
  p_ae_winning_bidder text := NULL;
  p_ve_outcome text := NULL;
  p_ve_sale_amount numeric := NULL;
  p_ve_buyer text := NULL;
  p_ve_sale_at timestamptz := NULL;
  p_last_obs_id uuid := NULL;
  p_last_received_at text := NULL;
  p_last_clock_basis text := NULL;
  p_max_frame_time timestamptz := NULL;
  cur_seq integer := NULL;
BEGIN
  IF jsonb_typeof(p_frames) IS DISTINCT FROM 'array' OR jsonb_array_length(p_frames)>50
    OR jsonb_typeof(p_heartbeats) IS DISTINCT FROM 'array' OR jsonb_array_length(p_heartbeats)>200 THEN
    RAISE EXCEPTION 'invalid live admission size';
  END IF;
  SELECT id INTO STRICT v_source_id FROM public.observation_sources WHERE slug='bat';
  SELECT id INTO STRICT v_live_source_id FROM public.live_auction_sources WHERE slug='bat';
  -- Fixed lock ordering across overlapping workers; entire admission is atomic.
  -- FOR NO KEY UPDATE avoids blocking FK-referencing operations while serializing stream_state/bid updates.
  PERFORM 1 FROM public.monitored_auctions
    WHERE id IN (SELECT (x->>'monitored_auction_id')::uuid FROM jsonb_array_elements(p_frames||p_heartbeats) x)
    ORDER BY id FOR NO KEY UPDATE;

  FOR f IN SELECT x FROM jsonb_array_elements(p_frames) WITH ORDINALITY a(x,i)
    ORDER BY x->>'monitored_auction_id', (x->>'received_at')::timestamptz, i
  LOOP
    cur_ma_id := (f->>'monitored_auction_id')::uuid;
    IF cur_ma_id IS DISTINCT FROM prev_ma_id THEN
      -- Flush previous auction's coalesced projection updates before switching auctions.
      IF p_dirty THEN
        UPDATE public.monitored_auctions SET
          current_bid_cents=coalesce((p_current_bid*100)::bigint,current_bid_cents),
          bid_count=coalesce(p_bid_count,bid_count),
          high_bidder_username=coalesce(p_high_bidder,high_bidder_username),
          auction_end_time=m.auction_end_time,
          is_live=NOT p_terminal,
          extension_count=coalesce(extension_count,0)+p_ext_delta,
          last_extension_at=coalesce(p_last_ext_at,last_extension_at),
          is_in_soft_close=NOT p_terminal AND m.auction_end_time<=clock_timestamp()+interval '2 minutes',
          stream_state=m.stream_state
        WHERE id=m.id;

        UPDATE public.auction_events SET
          high_bid=coalesce(p_current_bid,high_bid),
          total_bids=coalesce(p_bid_count,total_bids),
          outcome=CASE WHEN p_ae_has_outcome THEN p_ae_outcome ELSE outcome END,
          winning_bid=CASE WHEN p_ae_has_outcome AND p_ae_outcome='sold' THEN p_ae_winning_bid ELSE winning_bid END,
          winning_bidder=CASE WHEN p_ae_has_outcome AND p_ae_outcome='sold' THEN p_ae_winning_bidder ELSE winning_bidder END,
          auction_end_date=m.auction_end_time,
          updated_at=clock_timestamp(),
          page_views=coalesce(p_views,page_views),
          watchers=coalesce(p_watchers,watchers),
          comments_count=coalesce(p_comment_count,comments_count),
          raw_data=coalesce(raw_data,'{}'::jsonb)||jsonb_build_object('live_stream',jsonb_build_object(
            'observation_id',p_last_obs_id,'received_at',p_last_received_at,
            'last_frame_received_at',greatest((raw_data#>>'{live_stream,last_frame_received_at}')::timestamptz,
              (raw_data#>>'{live_stream,received_at}')::timestamptz,(m.stream_state->>'last_frame_received_at')::timestamptz,p_max_frame_time),
            'admitted_at',clock_timestamp(),'clock_basis',p_last_clock_basis))
        WHERE id=auction_id;

        UPDATE public.vehicle_events e SET
          ended_at=m.auction_end_time,
          current_price=coalesce(p_current_bid,e.current_price),
          bid_count=coalesce(p_bid_count,e.bid_count),
          view_count=coalesce(p_views,e.view_count),
          watcher_count=coalesce(p_watchers,e.watcher_count),
          event_status=CASE WHEN p_ve_outcome='sold' THEN 'sold' WHEN p_ve_outcome='reserve_not_met' AND e.event_status<>'sold' THEN 'ended'
            WHEN NOT p_terminal THEN 'active' ELSE e.event_status END,
          final_price=CASE WHEN p_ve_outcome='sold' AND (e.final_price IS NULL OR e.final_price=p_ve_sale_amount)
            THEN p_ve_sale_amount ELSE e.final_price END,
          sold_at=CASE WHEN p_ve_outcome='sold' AND (e.final_price IS NULL OR e.final_price=p_ve_sale_amount)
            THEN p_ve_sale_at ELSE e.sold_at END,
          metadata=coalesce(e.metadata,'{}'::jsonb)||jsonb_build_object('live_stream',m.stream_state)
            ||CASE WHEN p_comment_count IS NOT NULL THEN jsonb_build_object('comment_count',p_comment_count) ELSE '{}'::jsonb END
            ||CASE WHEN p_ve_outcome='sold' THEN jsonb_build_object('buyer_username',p_ve_buyer,'sale_time_basis','native_system_comment_timestamp') ELSE '{}'::jsonb END,
          updated_at=clock_timestamp()
        WHERE e.vehicle_id=fold_vehicle AND e.source_platform='bat' AND rtrim(e.source_url,'/')=p_source_url;
        GET DIAGNOSTICS n=ROW_COUNT;
        IF n=0 THEN RAISE EXCEPTION 'canonical vehicle auction event missing'; END IF;
      END IF;

      SELECT * INTO STRICT m FROM public.monitored_auctions WHERE id=cur_ma_id;
      SELECT * INTO STRICT v FROM public.vehicles WHERE id=m.vehicle_id AND deleted_at IS NULL;
      prev_ma_id := cur_ma_id;
      prev_fold_ready := false;
      prev_source_url := NULL;
      cur_seq := NULL;
      p_dirty := false;
      p_source_url := NULL;
      p_current_bid := NULL;
      p_bid_count := NULL;
      p_high_bidder := NULL;
      p_ext_delta := 0;
      p_last_ext_at := NULL;
      p_views := NULL;
      p_watchers := NULL;
      p_comment_count := NULL;
      p_terminal := false;
      p_ae_has_outcome := false;
      p_ae_outcome := NULL;
      p_ae_winning_bid := NULL;
      p_ae_winning_bidder := NULL;
      p_ve_outcome := NULL;
      p_ve_sale_amount := NULL;
      p_ve_buyer := NULL;
      p_ve_sale_at := NULL;
      p_last_obs_id := NULL;
      p_last_received_at := NULL;
      p_last_clock_basis := NULL;
      p_max_frame_time := NULL;
    END IF;

    IF m.source_id IS DISTINCT FROM v_live_source_id
      OR v.origin_metadata->>'source' IS DISTINCT FROM 'bat_auctions_page'
      OR v.origin_metadata->>'external_id' IS DISTINCT FROM f->>'post_id'
      OR m.vehicle_id IS DISTINCT FROM (f->>'vehicle_id')::uuid
      OR rtrim(m.external_auction_url,'/') IS DISTINCT FROM f->>'source_url'
      OR rtrim(v.listing_url,'/') IS DISTINCT FROM f->>'source_url'
      OR f->>'event' !~ '^[a-z][a-z0-9-]{0,80}$' OR f->>'content_hash' !~ '^[0-9a-f]{64}$'
      OR f->>'transport' NOT IN ('public_pusher','missed_comments','direct_html') THEN
      RAISE EXCEPTION 'live source/parent binding mismatch';
    END IF;
    raw := (f->>'raw_frame_json')::jsonb;
    IF raw->>'event' IS DISTINCT FROM f->>'event'
      OR coalesce(raw#>>'{data,post_id}',raw#>>'{data,comment,post}',f->>'post_id') IS DISTINCT FROM f->>'post_id' THEN
      RAISE EXCEPTION 'live raw frame mismatch';
    END IF;
    frame_time := (f->>'received_at')::timestamptz;
    IF frame_time > clock_timestamp()+interval '30 seconds' THEN RAISE EXCEPTION 'future live receipt'; END IF;
    frame_outcome := nullif(f->>'outcome','');
    IF frame_outcome IS NOT NULL AND (f->>'event'<>'comment-added'
      OR raw#>>'{data,comment,type}' NOT IN ('bat-bid-reserve','bat-rnm-accepted')
      OR frame_outcome NOT IN ('sold','reserve_not_met')) THEN RAISE EXCEPTION 'unqualified live result'; END IF;

    -- Fast duplicate pre-check via unique index before vehicle_events lookup and speculative INSERT/BEFORE triggers.
    IF EXISTS (
      SELECT 1 FROM public.vehicle_observations vo
      WHERE vo.source_id = v_source_id
        AND vo.source_identifier = f->>'source_identifier'
        AND vo.kind = (f->>'kind')::public.observation_kind
        AND vo.content_hash = f->>'content_hash'
    ) THEN
      duplicates := duplicates + 1;
      CONTINUE;
    END IF;

    IF NOT prev_fold_ready OR prev_source_url IS DISTINCT FROM (f->>'source_url') THEN
      fold_vehicle:=m.vehicle_id;
      IF NOT EXISTS(SELECT 1 FROM public.vehicle_events e WHERE e.vehicle_id=m.vehicle_id AND e.source_platform='bat'
        AND rtrim(e.source_url,'/')=f->>'source_url') THEN
        SELECT (array_agg(DISTINCT e.vehicle_id))[1],count(DISTINCT e.vehicle_id) INTO fold_vehicle,lot_vehicles
          FROM public.vehicle_events e JOIN public.vehicles cv ON cv.id=e.vehicle_id AND cv.deleted_at IS NULL
          WHERE e.source_platform='bat'
            AND lower(substring(e.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
              =lower(substring(f->>'source_url' FROM 'bringatrailer\.com/listing/([^/?#]+)'));
        IF lot_vehicles IS DISTINCT FROM 1 THEN fold_vehicle:=m.vehicle_id; END IF;
      END IF;
      auction_id := NULL;
      prev_fold_ready := true;
      prev_source_url := f->>'source_url';
      cur_seq := NULL;
    END IF;

    INSERT INTO public.vehicle_observations
      (vehicle_id,vehicle_match_confidence,vehicle_match_signals,source_id,source_url,source_identifier,kind,observed_at,content_text,content_hash,
       structured_data,extraction_method,raw_source_ref,extraction_metadata,confidence,confidence_score)
    VALUES (fold_vehicle,0.95,jsonb_build_object('source_url_match',true,'native_post_id',f->>'post_id','binding','bat_auctions_page')
      ||CASE WHEN fold_vehicle IS DISTINCT FROM m.vehicle_id
        THEN jsonb_build_object('monitor_vehicle_id',m.vehicle_id,'binding_resolved_by','lot_slug') ELSE '{}'::jsonb END,
      v_source_id,f->>'source_url',f->>'source_identifier',(f->>'kind')::public.observation_kind,
      (f->>'observed_at')::timestamptz,f->>'content_text',f->>'content_hash',
      jsonb_build_object('public_live_frame',raw,'native_post_id',(f->>'post_id')::bigint,
        'received_at',f->>'received_at','transport',f->>'transport','clock_basis',f->>'clock_basis',
        'previous_scheduled_end',m.auction_end_time,'projection_error',f->>'projection_error'),
      'bat_public_live_v1','bat:public-live:post:'||(f->>'post_id'),
      jsonb_build_object('producer','extract-bat-core','schema','bat_public_live_v1','paid_model_calls',0), 'high',0.9)
    ON CONFLICT (source_id,source_identifier,kind,content_hash) DO NOTHING RETURNING id INTO observation_id;
    IF observation_id IS NULL THEN duplicates:=duplicates+1; CONTINUE; END IF;

    recorded:=recorded+1;
    stream:=m.stream_state;
    IF f->>'projection_error' IS NOT NULL THEN
      stream:=stream||jsonb_build_object('unqualified_frames',coalesce((stream->>'unqualified_frames')::integer,0)+1,
        'last_projection_error',f->>'projection_error','unqualified_observation_id',observation_id);
    END IF;
    new_end:=greatest(m.auction_end_time,(f->>'end_at')::timestamptz);

    IF auction_id IS NULL THEN
      SELECT id, outcome, winning_bid INTO auction_id, prior_outcome, prior_winning_bid
        FROM public.auction_events
        WHERE vehicle_id=fold_vehicle AND rtrim(source_url,'/')=f->>'source_url'
        ORDER BY updated_at DESC LIMIT 1;
      IF auction_id IS NULL THEN
        INSERT INTO public.auction_events(vehicle_id,source,source_url,outcome,auction_end_date)
          VALUES(fold_vehicle,'bat',f->>'source_url','live',new_end)
          RETURNING id, outcome, winning_bid INTO auction_id, prior_outcome, prior_winning_bid;
      END IF;
    END IF;

    c:=f->'comment_row';
    IF jsonb_typeof(c)='object' THEN
      IF c->>'bat_comment_id' IS DISTINCT FROM raw#>>'{data,comment,id}'
        OR c->>'posted_at' IS DISTINCT FROM f->>'observed_at' THEN RAISE EXCEPTION 'native comment proof mismatch'; END IF;
      IF NOT EXISTS(SELECT 1 FROM public.auction_comments WHERE vehicle_id=fold_vehicle AND platform='bat'
        AND bat_comment_id=(c->>'bat_comment_id')::bigint) THEN
        identity_id:=NULL;
        IF c->>'author_username' NOT IN ('','Unknown') AND
          (lower(c->>'author_username')<>'anonymous' OR coalesce((c->>'bat_author_id')::bigint,0)>0) THEN
          INSERT INTO public.external_identities(platform,handle,profile_url)
            VALUES('bat',c->>'author_username',f->>'author_profile_url')
            ON CONFLICT (platform,handle) DO NOTHING;
          SELECT id INTO identity_id FROM public.external_identities WHERE platform='bat' AND handle=c->>'author_username';
        END IF;
        IF cur_seq IS NULL THEN
          SELECT coalesce(max(sequence_number),0) INTO cur_seq FROM public.auction_comments WHERE vehicle_id=fold_vehicle;
        END IF;
        cur_seq := cur_seq + 1;
        INSERT INTO public.auction_comments(auction_event_id,vehicle_id,platform,source_url,content_hash,
          sequence_number,posted_at,hours_until_close,author_username,is_seller,comment_type,comment_text,
          word_count,has_question,has_media,media_urls,bid_amount,comment_likes,bat_author_id,bat_comment_id,
          bat_author_likes,author_total_likes,likers_count,external_identity_id)
        VALUES (auction_id,fold_vehicle,'bat',f->>'source_url',c->>'content_hash',
          cur_seq,
          (c->>'posted_at')::timestamptz,(c->>'hours_until_close')::numeric,
          c->>'author_username',(c->>'is_seller')::boolean,c->>'comment_type',c->>'comment_text',
          (c->>'word_count')::integer,(c->>'has_question')::boolean,(c->>'has_media')::boolean,
          CASE WHEN jsonb_typeof(c->'media_urls')='array' THEN ARRAY(SELECT jsonb_array_elements_text(c->'media_urls')) END,
          (c->>'bid_amount')::numeric,(c->>'comment_likes')::integer,(c->>'bat_author_id')::bigint,(c->>'bat_comment_id')::bigint,
          (c->>'bat_author_likes')::integer,(c->>'author_total_likes')::integer,(c->>'likers_count')::integer,identity_id)
        ON CONFLICT (vehicle_id,content_hash) DO NOTHING;
      END IF;
      stream:=stream||jsonb_build_object('last_comment_id',greatest(coalesce((stream->>'last_comment_id')::bigint,0),(f->>'native_comment_id')::bigint));
      stream:=stream||jsonb_build_object('last_comment_at',greatest((stream->>'last_comment_at')::timestamptz,(f->>'observed_at')::timestamptz));
      IF f->>'kind'='bid' THEN
        stream:=stream||jsonb_build_object('last_bid_at',greatest((stream->>'last_bid_at')::timestamptz,(f->>'observed_at')::timestamptz));
      END IF;
    END IF;

    last_metadata_time:=(stream->>'last_metadata_received_at')::timestamptz;
    metadata_fresh := (f->>'event'='metadata-updated' AND (last_metadata_time IS NULL OR frame_time>=last_metadata_time));
    IF metadata_fresh THEN
      stream:=stream||jsonb_build_object('last_metadata_received_at',f->>'received_at');
      IF f->>'current_bid' IS NOT NULL THEN p_current_bid := (f->>'current_bid')::numeric; END IF;
      IF f->>'bid_count' IS NOT NULL THEN p_bid_count := (f->>'bid_count')::integer; END IF;
      IF f->>'high_bidder' IS NOT NULL THEN p_high_bidder := f->>'high_bidder'; END IF;
    END IF;

    terminal := prior_outcome IN ('sold','reserve_not_met','cancelled');
    IF frame_outcome IS NOT NULL THEN
      IF prior_outcome IS DISTINCT FROM frame_outcome OR
        (frame_outcome='sold' AND prior_winning_bid IS DISTINCT FROM (f->>'sale_amount')::numeric) THEN
        final_request_id:=net.http_post(url:=public.get_service_url()||'/functions/v1/extract-bat-core',
          headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||public.get_service_role_key_for_cron()),
          body:=jsonb_build_object('url',f->>'source_url','vehicle_id',fold_vehicle,'prefer_snapshot',false),timeout_milliseconds:=150000);
        stream:=stream||jsonb_build_object('final_read_request_id',final_request_id,'final_read_requested_at',clock_timestamp());
      END IF;
      terminal:=true;
      stream:=stream||jsonb_build_object('terminal_observation_id',observation_id,
        'terminal_received_at',coalesce(stream->>'terminal_received_at',f->>'received_at'));

      IF prior_outcome IS DISTINCT FROM 'sold' OR (frame_outcome='sold' AND prior_winning_bid=(f->>'sale_amount')::numeric) THEN
        p_ae_has_outcome := true;
        p_ae_outcome := frame_outcome;
        prior_outcome := frame_outcome;
        IF frame_outcome='sold' THEN
          p_ae_winning_bid := (f->>'sale_amount')::numeric;
          p_ae_winning_bidder := f->>'buyer';
          prior_winning_bid := p_ae_winning_bid;
        END IF;
      END IF;

      IF p_ve_outcome IS DISTINCT FROM 'sold' OR frame_outcome='sold' THEN
        p_ve_outcome := frame_outcome;
        IF frame_outcome='sold' THEN
          p_ve_sale_amount := (f->>'sale_amount')::numeric;
          p_ve_buyer := f->>'buyer';
          p_ve_sale_at := (f->>'sale_at')::timestamptz;
        END IF;
      END IF;
    END IF;

    stream:=stream||jsonb_build_object('last_frame_received_at',greatest((stream->>'last_frame_received_at')::timestamptz,frame_time),
      'last_admitted_at',clock_timestamp(),'last_observation_id',observation_id);

    last_stats_time:=(stream->>'last_stats_received_at')::timestamptz;
    stats_fresh := (last_stats_time IS NULL OR frame_time>=last_stats_time);
    IF f->>'event'='stats-updated' AND stats_fresh THEN
      stream:=stream||jsonb_build_object('last_stats_received_at',f->>'received_at');
    END IF;
    IF stats_fresh THEN
      IF f->>'views' IS NOT NULL THEN p_views := (f->>'views')::integer; END IF;
      IF f->>'watchers' IS NOT NULL THEN p_watchers := (f->>'watchers')::integer; END IF;
    END IF;
    IF f->>'comment_count' IS NOT NULL THEN p_comment_count := (f->>'comment_count')::integer; END IF;

    IF new_end > m.auction_end_time THEN
      p_ext_delta := p_ext_delta + 1;
      p_last_ext_at := frame_time;
    END IF;
    m.auction_end_time := new_end;
    m.stream_state := stream;

    p_dirty := true;
    p_source_url := f->>'source_url';
    p_terminal := coalesce(terminal, false);
    p_last_obs_id := observation_id;
    p_last_received_at := f->>'received_at';
    p_last_clock_basis := f->>'clock_basis';
    p_max_frame_time := greatest(p_max_frame_time, frame_time);
  END LOOP;

  -- Final flush for the last auction in p_frames.
  IF p_dirty THEN
    UPDATE public.monitored_auctions SET
      current_bid_cents=coalesce((p_current_bid*100)::bigint,current_bid_cents),
      bid_count=coalesce(p_bid_count,bid_count),
      high_bidder_username=coalesce(p_high_bidder,high_bidder_username),
      auction_end_time=m.auction_end_time,
      is_live=NOT p_terminal,
      extension_count=coalesce(extension_count,0)+p_ext_delta,
      last_extension_at=coalesce(p_last_ext_at,last_extension_at),
      is_in_soft_close=NOT p_terminal AND m.auction_end_time<=clock_timestamp()+interval '2 minutes',
      stream_state=m.stream_state
    WHERE id=m.id;

    UPDATE public.auction_events SET
      high_bid=coalesce(p_current_bid,high_bid),
      total_bids=coalesce(p_bid_count,total_bids),
      outcome=CASE WHEN p_ae_has_outcome THEN p_ae_outcome ELSE outcome END,
      winning_bid=CASE WHEN p_ae_has_outcome AND p_ae_outcome='sold' THEN p_ae_winning_bid ELSE winning_bid END,
      winning_bidder=CASE WHEN p_ae_has_outcome AND p_ae_outcome='sold' THEN p_ae_winning_bidder ELSE winning_bidder END,
      auction_end_date=m.auction_end_time,
      updated_at=clock_timestamp(),
      page_views=coalesce(p_views,page_views),
      watchers=coalesce(p_watchers,watchers),
      comments_count=coalesce(p_comment_count,comments_count),
      raw_data=coalesce(raw_data,'{}'::jsonb)||jsonb_build_object('live_stream',jsonb_build_object(
        'observation_id',p_last_obs_id,'received_at',p_last_received_at,
        'last_frame_received_at',greatest((raw_data#>>'{live_stream,last_frame_received_at}')::timestamptz,
          (raw_data#>>'{live_stream,received_at}')::timestamptz,(m.stream_state->>'last_frame_received_at')::timestamptz,p_max_frame_time),
        'admitted_at',clock_timestamp(),'clock_basis',p_last_clock_basis))
    WHERE id=auction_id;

    UPDATE public.vehicle_events e SET
      ended_at=m.auction_end_time,
      current_price=coalesce(p_current_bid,e.current_price),
      bid_count=coalesce(p_bid_count,e.bid_count),
      view_count=coalesce(p_views,e.view_count),
      watcher_count=coalesce(p_watchers,e.watcher_count),
      event_status=CASE WHEN p_ve_outcome='sold' THEN 'sold' WHEN p_ve_outcome='reserve_not_met' AND e.event_status<>'sold' THEN 'ended'
        WHEN NOT p_terminal THEN 'active' ELSE e.event_status END,
      final_price=CASE WHEN p_ve_outcome='sold' AND (e.final_price IS NULL OR e.final_price=p_ve_sale_amount)
        THEN p_ve_sale_amount ELSE e.final_price END,
      sold_at=CASE WHEN p_ve_outcome='sold' AND (e.final_price IS NULL OR e.final_price=p_ve_sale_amount)
        THEN p_ve_sale_at ELSE e.sold_at END,
      metadata=coalesce(e.metadata,'{}'::jsonb)||jsonb_build_object('live_stream',m.stream_state)
        ||CASE WHEN p_comment_count IS NOT NULL THEN jsonb_build_object('comment_count',p_comment_count) ELSE '{}'::jsonb END
        ||CASE WHEN p_ve_outcome='sold' THEN jsonb_build_object('buyer_username',p_ve_buyer,'sale_time_basis','native_system_comment_timestamp') ELSE '{}'::jsonb END,
      updated_at=clock_timestamp()
    WHERE e.vehicle_id=fold_vehicle AND e.source_platform='bat' AND rtrim(e.source_url,'/')=p_source_url;
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n=0 THEN RAISE EXCEPTION 'canonical vehicle auction event missing'; END IF;
  END IF;

  IF jsonb_array_length(p_heartbeats) > 0 THEN
    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p_heartbeats) hb
      LEFT JOIN public.monitored_auctions ma ON ma.id = (hb->>'monitored_auction_id')::uuid
      WHERE ma.id IS NULL
         OR ma.source_id IS DISTINCT FROM v_live_source_id
         OR (hb->>'at')::timestamptz > clock_timestamp() + interval '30 seconds'
    ) THEN
      RAISE EXCEPTION 'invalid stream heartbeat';
    END IF;

    WITH hb_grouped AS (
      SELECT
        (x->>'monitored_auction_id')::uuid AS id,
        jsonb_object_agg(x->>'session_id', x - 'monitored_auction_id' - 'session_id' ORDER BY ord) AS incoming_sessions
      FROM jsonb_array_elements(p_heartbeats) WITH ORDINALITY a(x, ord)
      GROUP BY 1
    )
    UPDATE public.monitored_auctions ma
    SET stream_state = ma.stream_state || jsonb_build_object(
      'sessions',
      coalesce((
        SELECT jsonb_object_agg(e.key, e.value)
        FROM jsonb_each(coalesce(ma.stream_state->'sessions', '{}'::jsonb)) e
        WHERE (e.value->>'at')::timestamptz > clock_timestamp() - interval '2 minutes'
      ), '{}'::jsonb) || g.incoming_sessions
    )
    FROM hb_grouped g
    WHERE ma.id = g.id;
  END IF;
  RETURN jsonb_build_object('recorded',recorded,'duplicates',duplicates,'heartbeats',jsonb_array_length(p_heartbeats));
END;
$function$;
DO $level$
DECLARE
  target constant regprocedure := 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  previous constant text := '982ba9f16f9538e0e0dec379f21bcf97';
  wanted constant text := '2984020e4ddb4d72864a405d53c43bda';
  before_fn pg_proc;
  new_def constant text := regexp_replace(pg_get_functiondef('pg_temp.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),
    '^CREATE OR REPLACE FUNCTION pg_temp\w*\.', 'CREATE OR REPLACE FUNCTION public.');
BEGIN
  DROP FUNCTION pg_temp.ingest_bat_live_events(jsonb,jsonb);
  SELECT * INTO STRICT before_fn FROM pg_proc WHERE oid = target;
  IF md5(before_fn.prosrc) IN (wanted, '53c996994733b2edeffff610be1d3bf6') THEN RETURN; END IF;
  IF md5(before_fn.prosrc) <> previous THEN
    RAISE EXCEPTION 'ingest_bat_live_events is not a body this file knows (md5 %)', md5(before_fn.prosrc);
  END IF;
  EXECUTE new_def;
  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid = target AND md5(p.prosrc) = wanted
      AND md5(pg_get_functiondef('public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure)) = '1e37a85a4d5aeac2a1cfdba6bae76282'
      AND p.proacl IS NOT DISTINCT FROM before_fn.proacl AND p.proowner = before_fn.proowner
      AND p.prosecdef = before_fn.prosecdef AND p.provolatile = before_fn.provolatile
  ) THEN RAISE EXCEPTION 'ingest_bat_live_events did not become the expected body'; END IF;
END
$level$;
COMMIT;
