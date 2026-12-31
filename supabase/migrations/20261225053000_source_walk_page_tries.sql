-- source_walk_page_tries: the pages a paged source walk has started and not landed, with how often it tried.
--
-- WHY: the Bonhams car walk (cron 527, extract-bonhams-typesense mode=land) moved its place when any of its lander calls had
--   landed a lot. On 2026-12-24 19:05Z the second call of a run was stopped for CPU (HTTP 546), the place moved past both
--   pages, and the second page's lots waited for the next lap. The walk now moves only past a page whose own calls all
--   succeeded. A page that can never land would then stop it, so tries are counted here and the walk leaves the page behind
--   after three, with its lot ids kept.
-- GRAIN: one page of one pass of one walk. Written before the page is landed (so a run that is killed counts as a try),
--   deleted when the page lands. What remains is unlanded: skipped_at null = still being tried, set = left behind.
--   Land a skipped page's lots with extract-bonhams-typesense {"mode":"reland","ids":[...lot_ids]}.
-- WRITER: the walk's edge function with the service key. No anon or authenticated access.
-- UNDO: supabase/sql/revert_20261225053000_source_walk_page_tries.sql, after the function is reverted.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.source_walk_page_tries (
  source_slug text NOT NULL,
  walk        text NOT NULL,
  pass        integer NOT NULL CHECK (pass >= 0),
  page        integer NOT NULL CHECK (page >= 1),
  tries       integer NOT NULL CHECK (tries >= 1),
  lot_ids     text[] NOT NULL DEFAULT '{}',
  last_error  text,
  tried_at    timestamptz NOT NULL DEFAULT now(),
  skipped_at  timestamptz,
  PRIMARY KEY (source_slug, walk, pass, page)
);

COMMENT ON TABLE public.source_walk_page_tries IS
  'Pages a source walk started and has not landed: one row per (source_slug, walk, pass, page), deleted when the page lands. '
  'skipped_at set = the walk gave the page up after its try limit; lot_ids are the lots on it, to land again with '
  'extract-bonhams-typesense mode reland. Written by that function (walk typesense_land). Created by 20261225053000.';

ALTER TABLE public.source_walk_page_tries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.source_walk_page_tries FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.source_walk_page_tries TO service_role;
