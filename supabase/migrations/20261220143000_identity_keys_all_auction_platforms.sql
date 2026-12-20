-- data-backfill 2026-12-20: key auction_events seller / winning bidder to external_identities for every platform
-- whose handles we already hold, not only BaT.
--
-- Defect (rows): auction_events source='cars_and_bids' 43,246 lots, seller_name set on 43,011, seller key 0;
-- winning_bidder set on 33,266, key 0. source='pcarmarket' winning_bidder 6,880, key 0. external_identities already
-- holds 232,839 platform='cars_and_bids' and 23,168 platform='pcarmarket' handles; 42,771 C&B seller texts and 33,086
-- C&B / 6,880 PCarMarket winner texts equal one exactly (prod, 2026-12-20 14:30Z).
-- Cause: resolve_auction_event_identities hard-coded v_is_bat := p_source IN ('bat','bringatrailer') and looked up
-- platform 'bat' only; every other source got verdict 'not_bat'. The walker key_auction_event_identities and the
-- arrival trigger key_auction_events_on_identity_arrival had the same literal.
-- Fix: the source -> identity platform relation is a rule row (auction_source_identity_platforms). The resolver, walker
-- and arrival trigger read it. Adding a platform is an INSERT, not a code change. Same rules otherwise (exact handle,
-- seller-flag fallback, stop words, contradiction by bids / seller flags).
-- Revert: supabase/sql/revert_20261220143000_identity_keys_all_auction_platforms.sql (restores the BaT-only bodies;
-- keys written stay, they are derivable and each one is an exact handle match).
SET lock_timeout = '3s';
SET statement_timeout = '110s';

CREATE TABLE IF NOT EXISTS public.auction_source_identity_platforms (
  source     text PRIMARY KEY,
  platform   text NOT NULL,
  basis      text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.auction_source_identity_platforms IS
'Rule rows: which external_identities.platform holds the public handles that auction_events.source prints as seller_name / winning_bidder. Read by resolve_auction_event_identities, key_auction_event_identities and key_auction_events_on_identity_arrival. A source with no row is not keyed (verdict unmapped_source). Added 2026-12-20 (data-backfill).';
COMMENT ON COLUMN public.auction_source_identity_platforms.source IS 'auction_events.source value, exact.';
COMMENT ON COLUMN public.auction_source_identity_platforms.platform IS 'external_identities.platform whose handle equals the printed name.';
COMMENT ON COLUMN public.auction_source_identity_platforms.basis IS 'Why this mapping holds (measured match rate, date).';
COMMENT ON COLUMN public.auction_source_identity_platforms.created_at IS 'When the rule row landed.';

INSERT INTO public.auction_source_identity_platforms (source, platform, basis) VALUES
  ('bat', 'bat', 'original BaT-only rule (2026-10-06)'),
  ('bringatrailer', 'bat', 'original BaT-only rule (2026-10-06)'),
  ('cars_and_bids', 'cars_and_bids', '42,771 of 43,011 seller texts and 33,086 of 33,266 winner texts equal one cars_and_bids handle exactly (2026-12-20); the 387 platform=carsandbids rows are all duplicates of cars_and_bids handles'),
  ('pcarmarket', 'pcarmarket', '6,880 of 6,880 winner texts equal one pcarmarket handle exactly (2026-12-20)')
ON CONFLICT (source) DO NOTHING;

CREATE OR REPLACE FUNCTION public.resolve_auction_event_identities(p_lot_id uuid, p_source text, p_winning_bidder text, p_winning_bid numeric, p_seller_name text, OUT winning_bidder_identity_id uuid, OUT winning_bidder_verdict text, OUT seller_identity_id uuid, OUT seller_verdict text)
 RETURNS record
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_junk constant text[] := ARRAY['20', '21', 'agree', 'an', 'assist', 'bank', 'be', 'comparing', 'coordinate',
    'discourage', 'do', 'encourage', 'engaging', 'find', 'flip', 'greedy', 'grow', 'guess', 'have', 'help', 'interject',
    'introduce', 'match', 'meadows', 'mi', 'my', 'our', 'respond', 'say', 'silver', 'skyrocket', 'store', 'take',
    'transfer', 'understand', 'wet', 'write'];
  v_platform text := (SELECT m.platform FROM public.auction_source_identity_platforms m WHERE m.source = p_source);
  v_other_bid boolean;
  v_any_flag boolean;
  v_flag_is_seller boolean;
  v_flag_identities uuid[];
BEGIN
  IF p_winning_bidder IS NOT NULL THEN
    winning_bidder_verdict := CASE
      WHEN v_platform IS NULL THEN 'unmapped_source'
      WHEN btrim(p_winning_bidder) = '' THEN 'blank'
      WHEN lower(p_winning_bidder) = ANY (c_junk) THEN 'stop_word'
    END;
    IF winning_bidder_verdict IS NULL THEN
      SELECT e.id INTO winning_bidder_identity_id
      FROM public.external_identities e
      WHERE e.platform = v_platform AND e.handle = p_winning_bidder;
      winning_bidder_verdict := CASE WHEN winning_bidder_identity_id IS NULL THEN 'no_identity' ELSE 'keyed' END;
    END IF;
  END IF;

  IF p_seller_name IS NOT NULL THEN
    seller_verdict := CASE
      WHEN v_platform IS NULL THEN 'unmapped_source'
      WHEN btrim(p_seller_name) = '' THEN 'blank'
      WHEN lower(p_seller_name) = ANY (c_junk) THEN 'stop_word'
    END;
    IF seller_verdict IS NULL THEN
      SELECT e.id INTO seller_identity_id
      FROM public.external_identities e
      WHERE e.platform = v_platform AND e.handle = p_seller_name;
      IF seller_identity_id IS NULL THEN
        SELECT array_agg(DISTINCT e.id) INTO v_flag_identities
        FROM public.auction_comments c
        JOIN public.external_identities e ON e.id = c.external_identity_id AND e.platform = v_platform
        WHERE c.auction_event_id = p_lot_id AND c.is_seller AND lower(e.handle) = lower(p_seller_name);
        IF cardinality(v_flag_identities) = 1 THEN
          seller_identity_id := v_flag_identities[1];
        END IF;
      END IF;
      seller_verdict := CASE WHEN seller_identity_id IS NULL THEN 'no_identity' ELSE 'keyed' END;
    END IF;
  END IF;

  IF winning_bidder_identity_id IS NOT NULL OR seller_identity_id IS NOT NULL THEN
    SELECT coalesce(bool_or(c.bid_amount >= p_winning_bid AND lower(c.author_username) <> lower(p_winning_bidder)), false),
           coalesce(bool_or(c.is_seller), false),
           coalesce(bool_or(c.is_seller AND lower(c.author_username) = lower(p_seller_name)), false)
      INTO v_other_bid, v_any_flag, v_flag_is_seller
    FROM public.auction_comments c
    WHERE c.auction_event_id = p_lot_id;

    IF winning_bidder_identity_id IS NOT NULL AND v_other_bid THEN
      winning_bidder_identity_id := NULL;
      winning_bidder_verdict := 'contradicted';
    END IF;
    IF seller_identity_id IS NOT NULL AND v_any_flag AND NOT v_flag_is_seller THEN
      seller_identity_id := NULL;
      seller_verdict := 'contradicted';
    END IF;
  END IF;
END
$function$;

COMMENT ON FUNCTION public.resolve_auction_event_identities(uuid, text, text, numeric, text) IS
'The rule for auction_events.winning_bidder_external_identity_id and seller_external_identity_id. For one lot, returns the identity each text names and a verdict: keyed, unmapped_source (source has no auction_source_identity_platforms row), blank, stop_word, no_identity (no external_identities row on the mapped platform with exactly this handle, and for the seller no flagged comment naming one), or contradicted (winner: a bid by another handle at or above the winning bid; seller: seller-flagged comments exist and none is by this handle). Platform comes from auction_source_identity_platforms (2026-12-20; before that BaT only). Reads only.';

-- Arrival: a new handle keys open lots of every source mapped to its platform.
CREATE OR REPLACE FUNCTION public.key_auction_events_on_identity_arrival()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_max_lots constant integer := 100;
  v_sources text[] := ARRAY(SELECT m.source FROM public.auction_source_identity_platforms m WHERE m.platform = NEW.platform);
  r record;
BEGIN
  IF cardinality(v_sources) = 0 THEN RETURN NULL; END IF;
  IF NOT (EXISTS (SELECT 1 FROM public.auction_events a
                  WHERE a.seller_name = NEW.handle AND a.seller_external_identity_id IS NULL
                    AND a.source = ANY (v_sources))
       OR EXISTS (SELECT 1 FROM public.auction_events a
                  WHERE a.winning_bidder = NEW.handle AND a.winning_bidder_external_identity_id IS NULL
                    AND a.source = ANY (v_sources))) THEN
    RETURN NULL;
  END IF;

  BEGIN
    FOR r IN
      SELECT a.id, a.source, a.winning_bid, a.seller_name
      FROM public.auction_events a
      WHERE a.seller_name = NEW.handle AND a.seller_external_identity_id IS NULL AND a.source = ANY (v_sources)
      LIMIT c_max_lots
      FOR UPDATE OF a SKIP LOCKED
    LOOP
      UPDATE public.auction_events a
      SET seller_external_identity_id = k.seller_identity_id
      FROM public.resolve_auction_event_identities(r.id, r.source, NULL, r.winning_bid, r.seller_name) k
      WHERE a.id = r.id AND a.seller_external_identity_id IS NULL AND a.seller_name = r.seller_name
        AND k.seller_identity_id IS NOT NULL;
    END LOOP;

    FOR r IN
      SELECT a.id, a.source, a.winning_bid, a.winning_bidder
      FROM public.auction_events a
      WHERE a.winning_bidder = NEW.handle AND a.winning_bidder_external_identity_id IS NULL AND a.source = ANY (v_sources)
      LIMIT c_max_lots
      FOR UPDATE OF a SKIP LOCKED
    LOOP
      UPDATE public.auction_events a
      SET winning_bidder_external_identity_id = k.winning_bidder_identity_id
      FROM public.resolve_auction_event_identities(r.id, r.source, r.winning_bidder, r.winning_bid, NULL) k
      WHERE a.id = r.id AND a.winning_bidder_external_identity_id IS NULL AND a.winning_bidder = r.winning_bidder
        AND k.winning_bidder_identity_id IS NOT NULL;
    END LOOP;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'key_auction_events_on_identity_arrival: handle % left its lots open: % (%)', NEW.handle, SQLERRM, SQLSTATE;
  END;
  RETURN NULL;
END
$function$;

-- Walker: same body as 20261006213000, the source filter now reads the rule rows.
CREATE OR REPLACE FUNCTION public.key_auction_event_identities(p_batch integer DEFAULT 2000, p_from_block bigint DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '5s'
AS $function$
DECLARE
  c_max_block constant bigint := 4294967295;
  c_writer constant text := 'key-auction-event-identities';
  v_timeout_ms bigint := (SELECT setting::bigint FROM pg_catalog.pg_settings WHERE name = 'statement_timeout');
  v_rows_per_page numeric;
  v_table_blocks bigint := pg_catalog.pg_relation_size('public.auction_events') / current_setting('block_size')::bigint;
  v_blocks_after bigint;
  v_blocks bigint;
  v_next bigint;
  v_lo tid;
  v_hi tid;
  v_res record;
  v_sources text[] := ARRAY(SELECT m.source FROM public.auction_source_identity_platforms m);
BEGIN
  IF p_batch IS NULL OR p_batch < 1 OR p_batch > 100000 THEN
    RAISE EXCEPTION 'key_auction_event_identities: p_batch must be 1..100000, got %', p_batch;
  END IF;
  IF p_from_block IS NULL OR p_from_block < 0 THEN
    RAISE EXCEPTION 'key_auction_event_identities: p_from_block must be >= 0, got %', p_from_block;
  END IF;
  IF v_timeout_ms < 1 OR v_timeout_ms > 60000 THEN
    RAISE EXCEPTION 'key_auction_event_identities: caller must set statement_timeout between 1 ms and 60 s (now % ms)', v_timeout_ms;
  END IF;

  IF p_from_block >= v_table_blocks OR p_from_block >= c_max_block THEN
    RETURN jsonb_build_object(
      'keyed', 0, 'keyed_winning_bidder', 0, 'keyed_seller', 0,
      'winning_bidder_no_identity', 0, 'winning_bidder_stop_word', 0, 'winning_bidder_contradicted', 0, 'winning_bidder_blank', 0,
      'seller_no_identity', 0, 'seller_stop_word', 0, 'seller_contradicted', 0, 'seller_blank', 0,
      'from_block', p_from_block, 'next_block', p_from_block, 'blocks_scanned', 0,
      'table_blocks', v_table_blocks, 'remaining_blocks', 0, 'est_rows_remaining_to_scan', 0,
      'done', true);
  END IF;

  PERFORM set_config('app.writer', c_writer, true);

  SELECT CASE WHEN relpages > 0 AND reltuples > 0 THEN reltuples::numeric / relpages ELSE 8 END
    INTO v_rows_per_page FROM pg_catalog.pg_class WHERE oid = 'public.auction_events'::regclass;
  v_blocks := greatest(1, ceil(p_batch / greatest(v_rows_per_page, 1)))::bigint;
  v_next := least(p_from_block + v_blocks, c_max_block);
  v_lo := format('(%s,0)', p_from_block)::tid;
  v_hi := format('(%s,0)', v_next)::tid;

  EXECUTE $q$
    WITH cand AS MATERIALIZED (
      SELECT a.id, a.source, a.winning_bid,
             CASE WHEN a.winning_bidder_external_identity_id IS NULL THEN a.winning_bidder END AS wb,
             CASE WHEN a.seller_external_identity_id IS NULL THEN a.seller_name END AS sn
      FROM public.auction_events a
      WHERE a.ctid >= $1 AND a.ctid < $2
        AND a.source = ANY ($3)
        AND ((a.winning_bidder IS NOT NULL AND a.winning_bidder_external_identity_id IS NULL)
          OR (a.seller_name IS NOT NULL AND a.seller_external_identity_id IS NULL))
    ), res AS MATERIALIZED (
      SELECT c.id, c.wb, c.sn,
             r.winning_bidder_identity_id AS wb_id, r.winning_bidder_verdict AS wb_v,
             r.seller_identity_id AS sn_id, r.seller_verdict AS sn_v
      FROM cand c
      CROSS JOIN LATERAL public.resolve_auction_event_identities(c.id, c.source, c.wb, c.winning_bid, c.sn) r
    ), upd AS (
      UPDATE public.auction_events a
      SET winning_bidder_external_identity_id = CASE
            WHEN a.winning_bidder_external_identity_id IS NULL AND res.wb_id IS NOT NULL AND a.winning_bidder = res.wb
            THEN res.wb_id ELSE a.winning_bidder_external_identity_id END,
          seller_external_identity_id = CASE
            WHEN a.seller_external_identity_id IS NULL AND res.sn_id IS NOT NULL AND a.seller_name = res.sn
            THEN res.sn_id ELSE a.seller_external_identity_id END
      FROM res
      WHERE a.ctid >= $1 AND a.ctid < $2
        AND a.id = res.id
        AND ((a.winning_bidder_external_identity_id IS NULL AND res.wb_id IS NOT NULL AND a.winning_bidder = res.wb)
          OR (a.seller_external_identity_id IS NULL AND res.sn_id IS NOT NULL AND a.seller_name = res.sn))
      RETURNING a.id,
                a.ctid >= $2 AS ahead,
                a.winning_bidder_external_identity_id = res.wb_id AS wb_set,
                a.seller_external_identity_id = res.sn_id AS sn_set
    )
    SELECT (SELECT count(*) FROM upd)::bigint AS rows_updated,
           (SELECT count(*) FROM upd WHERE wb_set)::bigint AS keyed_wb,
           (SELECT count(*) FROM upd WHERE sn_set)::bigint AS keyed_sn,
           count(*) FILTER (WHERE res.wb_v = 'no_identity')::bigint AS wb_no_identity,
           count(*) FILTER (WHERE res.wb_v = 'stop_word')::bigint AS wb_stop_word,
           count(*) FILTER (WHERE res.wb_v = 'contradicted')::bigint AS wb_contradicted,
           count(*) FILTER (WHERE res.wb_v = 'blank')::bigint AS wb_blank,
           count(*) FILTER (WHERE res.sn_v = 'no_identity')::bigint AS sn_no_identity,
           count(*) FILTER (WHERE res.sn_v = 'stop_word')::bigint AS sn_stop_word,
           count(*) FILTER (WHERE res.sn_v = 'contradicted')::bigint AS sn_contradicted,
           count(*) FILTER (WHERE res.sn_v = 'blank')::bigint AS sn_blank
    FROM res
    WHERE NOT EXISTS (SELECT 1 FROM upd WHERE upd.id = res.id AND upd.ahead)
  $q$ INTO v_res USING v_lo, v_hi, v_sources;

  IF v_res.rows_updated > 0 THEN
    INSERT INTO public.write_receipts (tbl, op, rows, writer, db_role, app_name, txid)
    VALUES ('auction_events', 'UPDATE', v_res.rows_updated, c_writer, current_user,
            current_setting('application_name', true), txid_current());
  END IF;

  v_blocks_after := pg_catalog.pg_relation_size('public.auction_events') / current_setting('block_size')::bigint;

  RETURN jsonb_build_object(
    'keyed', v_res.rows_updated,
    'keyed_winning_bidder', v_res.keyed_wb,
    'keyed_seller', v_res.keyed_sn,
    'winning_bidder_no_identity', v_res.wb_no_identity,
    'winning_bidder_stop_word', v_res.wb_stop_word,
    'winning_bidder_contradicted', v_res.wb_contradicted,
    'winning_bidder_blank', v_res.wb_blank,
    'seller_no_identity', v_res.sn_no_identity,
    'seller_stop_word', v_res.sn_stop_word,
    'seller_contradicted', v_res.sn_contradicted,
    'seller_blank', v_res.sn_blank,
    'from_block', p_from_block,
    'next_block', v_next,
    'blocks_scanned', greatest(0, least(v_next, v_table_blocks) - p_from_block),
    'table_blocks', v_blocks_after,
    'remaining_blocks', greatest(0, v_blocks_after - v_next),
    'est_rows_remaining_to_scan', round(greatest(0, v_blocks_after - v_next) * v_rows_per_page),
    'done', v_next >= v_blocks_after OR v_next >= c_max_block
  );
END
$function$;

-- Write triggers: the BaT literal moves out of WHEN (a WHEN cannot read a table); the function's resolver answers
-- unmapped_source for an unmapped source and leaves the key NULL, as before.
DROP TRIGGER IF EXISTS trg_key_auction_event_identities_ins ON public.auction_events;
CREATE TRIGGER trg_key_auction_event_identities_ins BEFORE INSERT ON public.auction_events FOR EACH ROW
  WHEN (((new.winning_bidder IS NOT NULL) AND (new.winning_bidder_external_identity_id IS NULL))
     OR ((new.seller_name IS NOT NULL) AND (new.seller_external_identity_id IS NULL)))
  EXECUTE FUNCTION public.key_auction_event_identities_on_write();
DROP TRIGGER IF EXISTS trg_key_auction_event_identities_upd ON public.auction_events;
CREATE TRIGGER trg_key_auction_event_identities_upd BEFORE UPDATE OF winning_bidder, seller_name ON public.auction_events FOR EACH ROW
  WHEN ((new.winning_bidder IS DISTINCT FROM old.winning_bidder) OR (new.seller_name IS DISTINCT FROM old.seller_name)
     OR ((new.winning_bidder IS NOT NULL) AND (new.winning_bidder_external_identity_id IS NULL))
     OR ((new.seller_name IS NOT NULL) AND (new.seller_external_identity_id IS NULL)))
  EXECUTE FUNCTION public.key_auction_event_identities_on_write();
