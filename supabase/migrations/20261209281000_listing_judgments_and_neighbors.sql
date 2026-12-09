-- Expert judgments + nearest-listing pricing, stacked on 20261209280000_listing_observation_layer.
-- Owner direction 2026-12-09: Skylar prices by eye ("I know because I've looked at thousands and thousands of
-- listings so patterns have emerged"). This captures his gut calls as labels next to the machine reads, tracks where
-- they disagree, and adds the "learn like the eye" lookup: price a listing from its nearest past listings (whole-listing
-- embeddings) that have a known sale outcome.
--   expert_judgments                 append-only human calls on a frozen snapshot (verdict, price guess, note).
--   listing_reads                    made append-only (a re-read is a new row); adds flags[] (likely_scam, no_title, ...).
--   listing_embeddings               dedupe per snapshot/model/modality + HNSW cosine index.
--   v_listing_read_vs_judgment       latest read per (snapshot, reader) vs latest judgment per (snapshot, judge).
--   v_listing_reader_scorecard       per reader: agreement rate with each judge, median |log price gap|.
--   listing_neighbor_value(...)      k nearest embedded lots with a sale -> similarity-weighted geometric mean + cites.
-- No FKs to vehicles (write-hot), no photo-key columns, no crons, RLS on, service role only. Nothing reads these yet.
-- REVERT: supabase/rollbacks/20261209281000_listing_judgments_and_neighbors_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.expert_judgments (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  snapshot_id bigint NOT NULL REFERENCES public.listing_snapshots(id),
  read_id bigint REFERENCES public.listing_reads(id),       -- the machine read shown to the judge, if any (NULL = blind call)
  vehicle_id uuid /* -> vehicles.id (FK deferred: vehicles is write-hot) */,
  source_url text NOT NULL,
  judge text NOT NULL,                                     -- 'skylar' | user id | handle
  verdict text NOT NULL CHECK (verdict IN ('underpriced','fair','overpriced','cannot_tell','not_real')),
  price_guess numeric CHECK (price_guess IS NULL OR price_guess > 0),
  confidence real CHECK (confidence IS NULL OR confidence BETWEEN 0 AND 1),
  note text,                                               -- free text, verbatim ("frame is gone", "scam")
  blind boolean NOT NULL DEFAULT true,                     -- judge did not see the machine verdict first
  channel text,                                            -- chat | app | sms ...
  authorized_by text,                                      -- message id the call came from
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_expert_judgments_snapshot ON public.expert_judgments (snapshot_id, judge, created_at DESC);
COMMENT ON TABLE public.expert_judgments IS
  'Append-only human gut calls on frozen listing snapshots; the labels machine listing_reads are scored against. Re-judging = new row.';

ALTER TABLE public.listing_reads ADD COLUMN IF NOT EXISTS flags text[] NOT NULL DEFAULT '{}';
CREATE INDEX IF NOT EXISTS idx_listing_reads_snapshot ON public.listing_reads (snapshot_id, reader, read_at DESC);

CREATE OR REPLACE FUNCTION public.listing_append_only_guard() RETURNS trigger LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp' AS $fn$
BEGIN
  IF pg_trigger_depth() > 1 THEN RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END; END IF;  -- FK cascades
  RAISE EXCEPTION '% is append-only (% refused); write a new row instead', TG_TABLE_NAME, TG_OP;
END $fn$;
REVOKE ALL ON FUNCTION public.listing_append_only_guard() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_expert_judgments_append_only ON public.expert_judgments;
CREATE TRIGGER trg_expert_judgments_append_only BEFORE UPDATE OR DELETE ON public.expert_judgments
  FOR EACH ROW EXECUTE FUNCTION public.listing_append_only_guard();
DROP TRIGGER IF EXISTS trg_listing_reads_append_only ON public.listing_reads;
CREATE TRIGGER trg_listing_reads_append_only BEFORE UPDATE OR DELETE ON public.listing_reads
  FOR EACH ROW EXECUTE FUNCTION public.listing_append_only_guard();

-- embeddings: one row per (snapshot | lot, model, modality); cosine HNSW (table is empty at create, so the build is instant)
CREATE UNIQUE INDEX IF NOT EXISTS uq_listing_embeddings_snapshot ON public.listing_embeddings (snapshot_id, model, modality)
  WHERE snapshot_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_listing_embeddings_hnsw ON public.listing_embeddings
  USING hnsw (embedding vector_cosine_ops) WITH (m = 16, ef_construction = 64);

CREATE OR REPLACE VIEW public.v_listing_read_vs_judgment AS
WITH r AS (
  SELECT DISTINCT ON (snapshot_id, reader) * FROM public.listing_reads WHERE snapshot_id IS NOT NULL
  ORDER BY snapshot_id, reader, read_at DESC, id DESC
), j AS (
  SELECT DISTINCT ON (snapshot_id, judge) * FROM public.expert_judgments ORDER BY snapshot_id, judge, created_at DESC, id DESC
)
SELECT j.snapshot_id, j.source_url, j.judge, r.reader, r.read_version,
       r.ask, r.verdict AS read_verdict, j.verdict AS judge_verdict,
       (r.verdict = j.verdict) AS verdict_agrees,
       r.price_est AS read_price, j.price_guess AS judge_price, r.v3_value,
       CASE WHEN r.price_est > 0 AND j.price_guess > 0 THEN round(ln(r.price_est / j.price_guess)::numeric, 3) END AS log_gap_read,
       CASE WHEN r.v3_value > 0 AND j.price_guess > 0 THEN round(ln(r.v3_value / j.price_guess)::numeric, 3) END AS log_gap_v3,
       r.flags AS read_flags, r.confidence AS read_confidence, j.note AS judge_note, j.blind, r.id AS read_id, j.id AS judgment_id
FROM j JOIN r ON r.snapshot_id = j.snapshot_id;

CREATE OR REPLACE VIEW public.v_listing_reader_scorecard AS
SELECT reader, judge, count(*) AS n,
       round(avg(verdict_agrees::int)::numeric, 3) AS verdict_agreement,
       round((percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(log_gap_read)))::numeric, 3) AS median_abs_log_gap_read,
       round((percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(log_gap_v3)))::numeric, 3) AS median_abs_log_gap_v3
FROM public.v_listing_read_vs_judgment GROUP BY reader, judge;

-- "Price it like the eye": k nearest past lots (same embedding model/modality) that have a sale price.
-- Weight = exp(sim / temperature); value = weighted geometric mean; interval = weighted 10th/90th of the neighbour prices.
CREATE OR REPLACE FUNCTION public.listing_neighbor_value(p_snapshot_id bigint, p_model text, p_modality text DEFAULT 'joint',
                                                        p_k int DEFAULT 25, p_temp double precision DEFAULT 0.05)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = public SET statement_timeout = '20s' AS $fn$
  WITH q AS (
    SELECT embedding FROM public.listing_embeddings
    WHERE snapshot_id = p_snapshot_id AND model = p_model AND modality = p_modality LIMIT 1
  ), nn AS (
    SELECT e.auction_event_id, 1 - (e.embedding <=> q.embedding) AS sim
    FROM q, public.listing_embeddings e
    WHERE e.model = p_model AND e.modality = p_modality AND e.auction_event_id IS NOT NULL
    ORDER BY e.embedding <=> q.embedding
    LIMIT p_k * 2
  ), s AS (
    SELECT nn.auction_event_id, nn.sim, ps.price_usd, ps.year, ps.make_l, ps.model_l, ps.platform, ps.event_at,
           exp(nn.sim / p_temp) AS w
    FROM nn JOIN public.pricing_v2_sales ps ON ps.auction_event_id = nn.auction_event_id
    WHERE ps.is_sold AND ps.price_usd > 0
    ORDER BY nn.sim DESC LIMIT p_k
  ), c AS (
    SELECT s.*, sum(w) OVER (ORDER BY ln(price_usd)) / sum(w) OVER () AS cw FROM s
  )
  SELECT CASE WHEN count(*) = 0 THEN jsonb_build_object('n', 0) ELSE jsonb_build_object(
    'n', count(*),
    'value', round(exp(sum(w * ln(price_usd)) / sum(w))),
    'p10', round(min(price_usd) FILTER (WHERE cw >= 0.10)),
    'p90', round(min(price_usd) FILTER (WHERE cw >= 0.90)),
    'mean_sim', round(avg(sim)::numeric, 3),
    'eff_n', round((power(sum(w), 2) / sum(w * w))::numeric, 1),
    'neighbors', (SELECT jsonb_agg(jsonb_build_object('auction_event_id', auction_event_id, 'sim', round(sim::numeric, 3),
                    'price', price_usd, 'what', concat_ws(' ', year, make_l, model_l), 'platform', platform,
                    'sold_at', event_at::date) ORDER BY sim DESC) FROM (SELECT * FROM c ORDER BY sim DESC LIMIT 8) t)
  ) END
  FROM c;
$fn$;

ALTER TABLE public.expert_judgments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.expert_judgments FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.v_listing_read_vs_judgment, public.v_listing_reader_scorecard FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.listing_neighbor_value(bigint, text, text, int, double precision) FROM PUBLIC, anon, authenticated;

commit;
