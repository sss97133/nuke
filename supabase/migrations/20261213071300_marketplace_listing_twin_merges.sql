-- Eleven twin pairs around the marketplace resolver's creates of 2026-12-13 are merged: ten resolver-created
-- vehicles into the vehicle that already held the listing key, one pair written 5 s apart for one facebook listing. Through merge_into_primary_batch (the dedup job's merge: the duplicate is kept, marked
-- merged and pointed at the primary). Nothing is deleted.
--
-- WHY. Of 939 vehicles resolve_marketplace_listing_vehicle created 04:59Z-07:30Z, twelve have a twin by listing key
-- (prod, read-only, 2026-12-13): 7 where an older vehicle's discovery_url is the listing's url, 3 where an older
-- vehicle's listing_url is the listing's raw url, 2 where a second vehicle was created for the same facebook
-- listing within a second (a listing event on the other vehicle). 20261213071100 adds the lookups that would have
-- found the first ten. Checked and clean: 0 twins by facebook_id, 0 by marketplace_listings.url.
-- A twelfth pair (2217866b -> 9da3b159) was already merged by dedup-vehicles-batch and is not listed.
-- WHAT. primary = the older vehicle, as run_vehicle_dedup_batch orders a group with no sale price and no VIN
-- (created_at, id); it merges into a rejected or archived holder too (pairs 4, 8, 10), which keeps that verdict. A pair is merged only if both rows
-- are still live and unmerged, so a re-run or an earlier merge by the dedup job is a no-op. The duplicates'
-- listings are queued for the resolver, which follows the merge (action followed_merge) and re-points them.
-- Reversal: unmerge_vehicle(<duplicate id>, 'twin merge 20261213071300') per pair.

BEGIN;
SET LOCAL statement_timeout = '110s';
SET LOCAL lock_timeout = '5s';

DO $merge$
DECLARE v_p uuid[]; v_d uuid[]; v_res jsonb;
BEGIN
  SELECT array_agg(x.p ORDER BY x.d), array_agg(x.d ORDER BY x.d) INTO v_p, v_d
  FROM (VALUES
    ('63219c21-711f-4a3a-932c-b7465d43dd07'::uuid, '0cf1fa6d-851f-471b-8fdc-e937feaffbd1'::uuid),
    ('e745c1b7-038f-4f3a-8bbb-b8cc7b7abb5d', '16d777b8-2cdd-4c55-893b-d160f303bab9'),
    ('99329c4f-335b-4b7e-8f75-e577d001fa88', '23eb6df2-09d9-4ab5-b091-28440152c318'),
    ('5a5bb711-d156-4fd9-9b73-79f8ee4f595c', '48ddb1a1-fbb5-43a6-9223-c848e8c29914'),
    ('0be9ac6f-20a5-4d59-a022-2b537133e8d6', '9b5d79ee-2254-4f07-ad18-af2efeca9443'),
    ('4f8c01ba-e612-43f6-a206-58a4cb30da8e', 'a1f799a7-ae1a-4a94-a952-01a580dc9db0'),
    ('5bfdc65a-6927-4e84-93ac-8f847d990744', 'd77359bc-1987-4e56-b6d6-86c4315b0f4f'),
    ('07b2f38d-b343-49e5-88d4-02b5a01a2650', '0aa58c76-a2ad-4817-a87e-8a6a099eb12a'),
    ('11829882-4fa5-490d-aa3b-7803eff953c0', 'f367ef34-ce7b-4551-965d-0e77d4b6d886'),
    ('dcd86dd5-7d52-4286-aec2-ce101ef3e908', 'f9d66155-81a6-4ffb-aae0-20dbe478ba63'),
    -- same facebook listing, written 5 s apart by the resolver and the facebook ingest; the older row is primary
    ('251bd661-4cc2-4786-8d3b-ef5764f9a4ae', '5f4d525a-9b97-4978-b56a-2b117f0c2432')
  ) x(p, d)
  JOIN public.vehicles vp ON vp.id = x.p AND vp.deleted_at IS NULL AND vp.merged_into_vehicle_id IS NULL
                         AND vp.status IS DISTINCT FROM 'merged'
  JOIN public.vehicles vd ON vd.id = x.d AND vd.deleted_at IS NULL AND vd.merged_into_vehicle_id IS NULL
                         AND vd.status IS DISTINCT FROM 'merged';
  IF v_d IS NULL THEN
    RAISE NOTICE 'twin merges: nothing left to merge';
    RETURN;
  END IF;
  v_res := public.merge_into_primary_batch(v_p, v_d);
  RAISE NOTICE 'twin merges: % pairs offered, result %', cardinality(v_d), v_res;

  INSERT INTO public.marketplace_listing_vehicle_queue (listing_id)
  SELECT m.id FROM public.marketplace_listings m
   WHERE m.vehicle_id = ANY (v_d)
     AND EXISTS (SELECT FROM public.vehicles v WHERE v.id = m.vehicle_id AND v.merged_into_vehicle_id IS NOT NULL)
  ON CONFLICT (listing_id) DO NOTHING;
END
$merge$;

COMMIT;
