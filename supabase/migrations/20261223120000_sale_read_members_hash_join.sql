-- vehicle_sale_read timed out for sold cars in large model families. sale_read_fold_members is a SQL function, so it is
-- planned without its arguments' values. Live, 2026-12-22, that plan expects one family member and one public car of the
-- make, and joins them with a nested loop; for the Porsche 911 family the real sizes are 17,287 members and 63,693 cars.
--
-- What changes: the function's setting enable_nestloop = off, so that join hashes. Its body, results and grants stay.
-- The two joins that cannot hash (the one-row parameters, the per-row primary-key read) stay nested loops.
-- Measured live, signed out, 25 public sold cars: 7 (Porsche 911s, a Corvette ZR-1, an SL500) hit the 15 s limit in two
-- runs. With the setting on for a read-only session, those 7 answered in 1.8 to 3.1 s including the round trip, and the
-- other 18 returned the same answer (timestamps aside) in 1.4 to 2.1 s, against 1.4 to 2.7 s without it.
-- Tables touched: none.
-- Contract: supabase/sql/test_vehicle_sale_read.sql (its last block)
SET lock_timeout = '3s';
SET statement_timeout = '30s';
ALTER FUNCTION public.sale_read_fold_members(uuid, text, text, date, date, integer, integer, boolean)
  SET enable_nestloop = off;
RESET statement_timeout;
RESET lock_timeout;
