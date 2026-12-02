-- vehicle_sale_price_untrusted_marks: public read of the columns the trust filter needs (20261202173000).
--
-- WHY. vehicle_sale_price_untrusted(uuid, numeric) is LANGUAGE sql, invoker rights, and reads this
-- table. The table has RLS on, no policy and no grant to anon/authenticated (since #2650,
-- 2026-10-24), so every public reader that evaluates the filter fails for a logged-out visitor:
-- popup_model_intel('Ferrari','308 GTS') as anon -> 42501 "permission denied for table
-- vehicle_sale_price_untrusted_marks" (HTTP 401, probed 2026-12-02); popup_make_intel same under
-- `set role anon`. 18 functions call the filter. Making the filter SECURITY DEFINER would stop
-- the planner inlining it into those readers, so the grant is the narrower fix.
--
-- WHAT. SELECT on (vehicle_id, sale_price, retired_at) only, for anon and authenticated, and one
-- SELECT policy limited to marks on public, non-deleted vehicles (whose sale_price is already
-- granted to anon on vehicles). reason, source_event_id, run_id stay unreadable. 2,239 rows.
-- Tables touched: vehicle_sale_price_untrusted_marks (grant + policy). No row changes.
-- REVERT: drop policy untrusted_marks_public_vehicle_read on public.vehicle_sale_price_untrusted_marks;
--         revoke select on public.vehicle_sale_price_untrusted_marks from anon, authenticated;

begin;
set local lock_timeout = '10s';
set local statement_timeout = '60s';

grant select (vehicle_id, sale_price, retired_at)
  on public.vehicle_sale_price_untrusted_marks to anon, authenticated;

drop policy if exists untrusted_marks_public_vehicle_read on public.vehicle_sale_price_untrusted_marks;
create policy untrusted_marks_public_vehicle_read
  on public.vehicle_sale_price_untrusted_marks
  for select to anon, authenticated
  using (exists (
    select 1 from public.vehicles v
    where v.id = vehicle_sale_price_untrusted_marks.vehicle_id
      and v.is_public = true and v.deleted_at is null
  ));

commit;
