-- Nearest-listing value + read flags, stacked on 20261209280000_listing_observation_layer (#4667).
-- Owner direction 2026-12-09: no human labels ("U can't capture my calls"); outcomes teach. This keeps only:
--   listing_reads.flags[]            (likely_scam, no_title, ...) + (snapshot_id, reader, read_at) index.
--   listing_embeddings               dedupe per snapshot/model/modality + HNSW cosine index (empty table: instant build).
--   listing_neighbor_value(...)      k nearest embedded lots with a sale -> similarity-weighted geometric mean + cites.
-- Expert-judgment tables/views were dropped from this PR. No FKs to vehicles, no photo-key columns, no crons.
-- REVERT: supabase/rollbacks/20261209281000_listing_judgments_and_neighbors_down.sql


begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

ALTER TABLE public.listing_reads ADD COLUMN IF NOT EXISTS flags text[] NOT NULL DEFAULT '{}';
CREATE INDEX IF NOT EXISTS idx_listing_reads_snapshot ON public.listing_reads (snapshot_id, reader, read_at DESC);

-- embeddings: one row per (snapshot | lot, model, modality); cosine HNSW (table is empty at create, so the build is instant)
CREATE UNIQUE INDEX IF NOT EXISTS uq_listing_embeddings_snapshot ON public.listing_embeddings (snapshot_id, model, modality)
  WHERE snapshot_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_listing_embeddings_hnsw ON public.listing_embeddings
  USING hnsw (embedding vector_cosine_ops) WITH (m = 16, ef_construction = 64);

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

REVOKE ALL ON FUNCTION public.listing_neighbor_value(bigint, text, text, int, double precision) FROM PUBLIC, anon, authenticated;

commit;
