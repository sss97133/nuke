BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '8s';
DROP FUNCTION IF EXISTS public.market_pace_members(text,text,date,integer,timestamptz,date,text,boolean,jsonb,integer);
DROP INDEX IF EXISTS public.mv_family_sales_pace_date;
COMMIT;
