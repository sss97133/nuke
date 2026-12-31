-- Reverse 20261230002500_stack_need_readers. Both views are computed; no data goes with them.
BEGIN;
SET LOCAL lock_timeout = '3s';
DROP VIEW IF EXISTS public.v_stack_needs_open;
DROP VIEW IF EXISTS public.v_stack_need_changes;
COMMIT;
