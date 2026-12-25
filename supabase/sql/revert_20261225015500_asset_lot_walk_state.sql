-- Undo of 20261225015500_asset_lot_walk_state.sql. Pause asset-lots-bonhams-walk and redeploy the previous
-- extract-bonhams-typesense first: the new one calls these functions. The walk's places are lost; it falls back to the
-- place derived from landed lots, and stalls again on a page of unchanged lots.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';
DROP FUNCTION IF EXISTS public.asset_lot_walk_take(text, text[], text);
DROP FUNCTION IF EXISTS public.asset_lot_walk_mark(text, text, text, integer, integer, integer, integer);
DROP FUNCTION IF EXISTS public.asset_lot_walk_place(text, text, text);
DROP TABLE IF EXISTS public.asset_lot_walk_state;
COMMIT;
