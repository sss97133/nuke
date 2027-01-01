-- Undo of 20270101051500_marble_query_allowed_functions: closes the function. The earlier body is not put back, because it let a select call anything.
SET lock_timeout = '3s';
REVOKE ALL ON FUNCTION public.marble_query(text) FROM PUBLIC, anon, authenticated;
