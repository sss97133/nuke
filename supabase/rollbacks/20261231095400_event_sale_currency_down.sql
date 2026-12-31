-- After 20261231095500 and any other reader that calls these is rolled back.
SET lock_timeout = '3s';
SET statement_timeout = '30s';
DROP FUNCTION IF EXISTS public.event_sale_currency(text, jsonb, text, text);
DROP FUNCTION IF EXISTS public.bat_sale_currency(text);
DROP FUNCTION IF EXISTS public.house_sale_currency(text, text, text);
