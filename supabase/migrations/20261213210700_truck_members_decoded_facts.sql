-- truck_members_decoded_facts (20261213210700): the Truck member reader serves the decoded truck facts.
--
-- treemap_family_models(brand, family, p_members := true) (20261019011500) returns each priced truck sale with
-- vehicles.series / trim / body_style / cab_config, and the browser (truckFacets.ts) re-derives series, nominal
-- class, trim, cab and bed length from the model text with its own patterns. Those facts are now decoded once, from
-- rule rows, into vehicle_nomenclature by gm_truck_decode_v1 (20261213171300). This adds one key to the reader's
-- answer so the browser can read them instead of deriving them:
--   "decoded": { "<vehicle id>": { series, driven_wheels, weight_class, bed_length, bed_style, cab_style, trim,
--                                  body, special_edition } }   (null facts omitted; only vehicles in "rows")
-- "rows" keeps its 14 positions, so a browser built before this change reads the answer unchanged.
--
-- Changed: public.treemap_family_models(text, text, boolean, uuid, integer) (one key added). Reads
-- vehicle_nomenclature by its unique vehicle_id for the page's members (at most 1,000 lookups). No table is written.
-- Privacy: the key is built from the same member page as "rows" (public, live vehicles only).
-- Revert: re-run 20261019011500_truck_membership_bound_plan.sql.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $patch$
DECLARE
  def text := pg_get_functiondef('public.treemap_family_models(text,text,boolean,uuid,integer)'::regprocedure);
  anchor text := $a$'rows',coalesce((SELECT jsonb_agg(jsonb_build_array($a$;
  added text := $n$'decoded',coalesce((SELECT jsonb_object_agg(n.vehicle_id,jsonb_strip_nulls(jsonb_build_object(
 'series',n.series,'driven_wheels',n.driven_wheels,'weight_class',n.weight_class,'bed_length',n.bed_length,
 'bed_style',n.bed_style,'cab_style',n.cab_style,'trim',n.trim,'body',n.body_designation,
 'special_edition',n.special_edition_name)))
 FROM public.vehicle_nomenclature n JOIN configured c ON c.id=n.vehicle_id
 WHERE n.source='gm_truck_decode_v1' AND n.decode_scope='in'),'{}'::jsonb),
 $n$;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public'
                  AND table_name = 'vehicle_nomenclature' AND column_name = 'decode_scope') THEN
    RAISE EXCEPTION 'truck_members_decoded_facts: vehicle_nomenclature.decode_scope is missing (20261213171300 first)';
  END IF;
  IF position($k$'decoded',coalesce($k$ IN def) > 0 THEN RETURN; END IF;   -- already applied
  IF (length(def) - length(replace(def, anchor, ''))) / length(anchor) <> 1 THEN
    RAISE EXCEPTION 'truck_members_decoded_facts: the member reader no longer has the one "rows" build this change extends';
  END IF;
  EXECUTE replace(def, anchor, added || anchor);
END
$patch$;

COMMENT ON FUNCTION public.treemap_family_models(text, text, boolean, uuid, integer) IS
  'Truck member reader: every public priced Chevrolet / GMC truck sale in the Truck family set, keyset-paged 1,000 at a time ("rows": id, model, year, usd, source, sale_date, family, drive, body_style, cab_config, series, trim, drive_observed_at, drive_observation_id), plus "decoded": per vehicle id the facts gm_truck_decode_v1 folded into vehicle_nomenclature from rule rows (series, driven_wheels, weight_class, bed_length, bed_style, cab_style, trim, body, special_edition; nulls omitted). Configuration is the current record, not the sale-time one.';

COMMIT;
