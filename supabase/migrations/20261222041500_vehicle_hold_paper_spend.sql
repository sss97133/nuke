-- vehicle_hold prices a floor or an estimate by its admitted invoices, when the span holds any.
--
-- Read 2026-12-22 ~03:30Z (service role, the 22 resale statements in reported_spend_statements): vehicle_hold measured
-- 1 of 22. Nine rows read spend_not_a_total: the seller's statement is at_least or estimate, and a floor is not a
-- total (20261218232000). Since then listing_papers holds shop invoices for 15 of these cars through
-- record_listing_paper, and vehicle_paper_spend(vehicle) sums the admitted ones dated inside the ownership span
-- (bought_on < paper_date <= sold_on, held papers and a payment receipt repeating its invoice left out). Six of the
-- nine spend_not_a_total rows have such papers.
--
-- The papers are a separate witness, not a correction of the seller's words:
--   vehicle_hold(vehicle)   replaced, same 23 columns. Per statement, when statement_kind is not total and the
--                           statement's sell span has admitted papers with a positive sum, spend_usd is that sum,
--                           witness_class is invoices_itemised and method ends in +invoices_itemised; hold_cents and
--                           its range are 100 x (sold - counterfactual) / that sum. statement_kind stays the seller's.
--                           A seller total is never replaced (the papers are not read for it). Held papers never count.
--                           A floor or an estimate with no admitted papers still reads spend_not_a_total.
--                           Index reasons (no_usable_span, no_family, family_not_fitted, index_period_missing,
--                           index_thin) still come first.
--   film_preproduction(st)  its check_statement test compared spend_usd with the statement's low_usd. It now expects
--                           the same spend vehicle_hold prices by: the span's paper sum under the rule above, else
--                           low_usd. Nothing else in it changes; its result part is still drawn only for a total.
--
-- Functions only; no table is created or written. Grants unchanged (both service_role only).
-- REVERT: re-apply vehicle_hold from 20261218232000 and film_preproduction from 20261220145000.

SET lock_timeout = '4s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_hold(p_vehicle_id uuid)
RETURNS TABLE (statement_id uuid, vehicle_id uuid, sell_event_id uuid, buy_event_id uuid, bought_on date, sold_on date,
               buy_usd numeric, sell_usd numeric, spend_usd numeric, statement_kind text, witness_class text,
               brand text, family_key text, method text, index_buy_usd numeric, index_sell_usd numeric,
               n_buy integer, n_sell integer, counterfactual_usd numeric, hold_cents numeric, hold_cents_low numeric,
               hold_cents_high numeric, unmeasured_reason text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public AS $fn$
  WITH st AS (
    SELECT s.* FROM public.reported_spend_statements s
     WHERE s.vehicle_id = p_vehicle_id AND s.superseded_by IS NULL AND s.spend_scope <> 'task'
  ), sp AS (
    SELECT * FROM public.vehicle_resale_spans(p_vehicle_id)
  ), pap AS (
    SELECT p.sell_event_id, max(p.papers) AS papers, max(p.paper_usd) AS paper_usd
      FROM public.vehicle_paper_spend(p_vehicle_id) p GROUP BY p.sell_event_id
  ), fam AS (
    SELECT f.brand, f.family_key FROM public.mv_family_sales f WHERE f.vehicle_id = p_vehicle_id
     ORDER BY f.sale_date DESC NULLS LAST LIMIT 1
  ), j AS (
    SELECT st.id, st.vehicle_id, st.sell_event_id, sp.buy_event_id, sp.bought_on, sp.sold_on, sp.buy_usd, sp.sell_usd,
           st.low_usd, st.statement_kind, st.witness_class, fam.brand, fam.family_key, sp.usable,
           ib.index_usd AS ib, ie.index_usd AS ie, ib.n AS nb, ie.n AS ne, ie.lo_usd AS ie_lo, ie.hi_usd AS ie_hi, pk.period_kind AS pkind, ib.edge AS edge,
           EXISTS (SELECT 1 FROM public.family_price_index x WHERE x.brand = fam.brand AND x.family_key = fam.family_key) AS fitted,
           (st.statement_kind IS DISTINCT FROM 'total' AND pap.papers > 0 AND pap.paper_usd > 0) IS TRUE AS by_papers,
           pap.paper_usd
      FROM st
      LEFT JOIN sp ON sp.sell_event_id = st.sell_event_id AND (st.since_event_id IS NULL OR st.since_event_id = sp.buy_event_id)
      LEFT JOIN pap ON pap.sell_event_id = st.sell_event_id AND sp.sell_event_id IS NOT NULL
      LEFT JOIN fam ON true
      LEFT JOIN LATERAL (SELECT x.period_kind FROM public.family_price_index x
                          WHERE x.brand = fam.brand AND x.family_key = fam.family_key
                          ORDER BY (x.period_kind = 'month') DESC LIMIT 1) pk ON true
      LEFT JOIN LATERAL (SELECT x.*, (sp.bought_on < x.period_start) AS edge FROM public.family_price_index x
                          WHERE x.brand = fam.brand AND x.family_key = fam.family_key AND x.period_kind = pk.period_kind
                            AND x.period_start <= sp.bought_on + CASE pk.period_kind WHEN 'month' THEN 31 ELSE 92 END
                            AND sp.bought_on < (x.period_start + CASE pk.period_kind WHEN 'month' THEN interval '1 month' ELSE interval '3 months' END)::date
                          ORDER BY x.period_start LIMIT 1) ib ON true
      LEFT JOIN LATERAL (SELECT x.* FROM public.family_price_index x
                          WHERE x.brand = fam.brand AND x.family_key = fam.family_key AND x.period_kind = pk.period_kind
                            AND x.period_start <= sp.sold_on
                            AND sp.sold_on < (x.period_start + CASE pk.period_kind WHEN 'month' THEN interval '1 month' ELSE interval '3 months' END)::date
                          ORDER BY x.period_start DESC LIMIT 1) ie ON true
  ), r AS (
    SELECT j.*, CASE WHEN j.by_papers THEN j.paper_usd ELSE j.low_usd END AS spend,
           CASE
        WHEN j.usable IS NOT TRUE THEN 'no_usable_span'
        WHEN j.family_key IS NULL THEN 'no_family'
        WHEN NOT j.fitted THEN 'family_not_fitted'
        WHEN j.ib IS NULL OR j.ie IS NULL OR j.ib <= 0 THEN 'index_period_missing'
        WHEN least(j.nb, j.ne) < 12 THEN 'index_thin'
      END AS reason
      FROM j
  )
  SELECT r.id, r.vehicle_id, r.sell_event_id, r.buy_event_id, r.bought_on, r.sold_on, r.buy_usd, r.sell_usd, r.spend,
         r.statement_kind, CASE WHEN r.by_papers THEN 'invoices_itemised' ELSE r.witness_class END, r.brand, r.family_key,
         ('family_price_index_' || coalesce(r.pkind, 'none') || CASE WHEN r.edge THEN '_first_period' ELSE '' END
            || CASE WHEN r.by_papers THEN '+invoices_itemised' ELSE '' END),
         r.ib, r.ie, r.nb, r.ne,
         CASE WHEN r.reason IS NULL THEN round(r.buy_usd * r.ie / r.ib) END,
         CASE WHEN r.reason IS NULL AND (r.statement_kind = 'total' OR r.by_papers)
              THEN round(100 * (r.sell_usd - r.buy_usd * r.ie / r.ib) / NULLIF(r.spend, 0)) END,
         CASE WHEN r.reason IS NULL AND (r.statement_kind = 'total' OR r.by_papers)
              THEN round(100 * (r.sell_usd - r.buy_usd * r.ie_hi / r.ib) / NULLIF(r.spend, 0)) END,
         CASE WHEN r.reason IS NULL AND (r.statement_kind = 'total' OR r.by_papers)
              THEN round(100 * (r.sell_usd - r.buy_usd * r.ie_lo / r.ib) / NULLIF(r.spend, 0)) END,
         CASE
           WHEN r.reason IS NOT NULL THEN r.reason
           WHEN r.statement_kind IS DISTINCT FROM 'total' AND NOT r.by_papers THEN 'spend_not_a_total'
         END
    FROM r;
$fn$;
COMMENT ON FUNCTION public.vehicle_hold(uuid) IS
  'Hold per live spend statement: counterfactual is buy times the family index ratio. hold_cents is 100 x (sold - counterfactual) / spend when the index answers and the spend has a total witness: the seller''s total, else (for a floor or an estimate) the admitted invoices dated inside the ownership span (vehicle_paper_spend.paper_usd; witness_class invoices_itemised, method +invoices_itemised). A floor or an estimate with no admitted papers keeps the path and reads spend_not_a_total. Reads reported_spend_statements, vehicle_resale_spans and vehicle_paper_spend.';

CREATE OR REPLACE FUNCTION public.film_preproduction(p_statement_id uuid)
 RETURNS TABLE(statement_id uuid, vehicle_id uuid, subject text, hold_reason text, story_key text, hook text, claim_key text, part_ord smallint, part_key text, form_key text, direction text, line text, preview_ms integer, sound_cue text, figure_column text, figure_row uuid, figure_value numeric, request_key text, request_action text, request_brief text, revision text, basis jsonb)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
WITH source AS MATERIALIZED (
  SELECT s.id, s.vehicle_id, concat_ws(' ',v.year,v.make,v.model) AS subject,
         coalesce(nullif(btrim(v.make),''),'car') AS make, s.source_url, s.quote, s.read_at, s.sell_event_id, s.statement_kind,
         s.low_usd, s.high_usd, s.since_event_id, c.claim_key
  FROM public.reported_spend_statements s
  JOIN public.vehicles v ON v.id = s.vehicle_id
  JOIN public.film_claims c ON c.claim_key = 'vehicle_hold' AND c.retired_at IS NULL
  WHERE s.id = p_statement_id AND s.superseded_by IS NULL AND s.spend_scope = 'since_purchase'
    AND v.is_public AND v.deleted_at IS NULL AND v.listing_kind = 'vehicle'
), checked AS MATERIALIZED (
  SELECT s.id, s.vehicle_id, s.subject, s.make, s.claim_key, s.sell_event_id, s.statement_kind,
    h.buy_event_id, h.sell_usd, h.counterfactual_usd, h.hold_cents,
    h.hold_cents_low, h.hold_cents_high, a.story_key, a.hook, a.reveal, a.direction,
    CASE
      WHEN h.buy_event_id IS NULL THEN coalesce(h.unmeasured_reason,'no_usable_span')
      WHEN b.id IS NULL OR e.id IS NULL OR b.id = e.id OR
           (s.since_event_id IS NOT NULL AND s.since_event_id <> b.id) OR
           (h.bought_on < h.sold_on) IS NOT TRUE THEN 'check_sale_pair'
      WHEN b.currency_code IS DISTINCT FROM 'USD' OR e.currency_code IS DISTINCT FROM 'USD'
        OR b.hammer_price IS DISTINCT FROM h.buy_usd OR e.hammer_price IS DISTINCT FROM h.sell_usd
        OR (h.buy_usd > 0 AND h.sell_usd > 0) IS NOT TRUE THEN 'check_hammer_basis'
      WHEN br.rule IS NOT NULL THEN 'buy_' || br.rule
      WHEN er.rule IS NOT NULL THEN 'sell_' || er.rule
      WHEN s.statement_kind = 'total' AND s.high_usd <> s.low_usd THEN 'conflicting_total'
      WHEN nullif(btrim(s.quote),'') IS NULL OR nullif(b.source_url,'') IS NULL
        OR nullif(e.source_url,'') IS NULL OR rtrim(s.source_url,'/') IS DISTINCT FROM rtrim(e.source_url,'/')
        OR h.statement_kind IS DISTINCT FROM s.statement_kind
        OR h.spend_usd IS DISTINCT FROM CASE WHEN s.statement_kind IS DISTINCT FROM 'total' AND paper.papers > 0 AND paper.paper_usd > 0
                                             THEN paper.paper_usd ELSE s.low_usd END
        THEN 'check_statement'
      WHEN h.counterfactual_usd IS NULL THEN coalesce(h.unmeasured_reason,'no_path')
      WHEN h.counterfactual_usd <= 0 OR (h.n_buy >= 12 AND h.n_sell >= 12) IS NOT TRUE
        THEN 'check_index'
      WHEN a.story_key IS NULL THEN 'no_reversal'
      WHEN NOT EXISTS (
        SELECT 1 FROM public.film_claim_parts cp
        JOIN public.film_direction_cues dc USING (claim_key,part_key)
        JOIN (VALUES
          (1,'sell','claim_figure','always','none','auction_events.winning_bid'),
          (2,'path','claim_figure','when_measured','counterfactual','vehicle_hold.counterfactual_usd'),
          (3,'bill','claim_word','always','none',NULL),
          (4,'result','claim_figure','when_measured','hold_cents','vehicle_hold.hold_cents'),
          (5,'limit','claim_word','always','none',NULL)
        ) expected(ord,part,form,required,measure,col)
          ON cp.part_ord = expected.ord AND cp.part_key = expected.part
         AND cp.form_key = expected.form AND cp.required = expected.required
         AND cp.measure = expected.measure AND cp.column_key IS NOT DISTINCT FROM expected.col
        WHERE cp.claim_key = s.claim_key
        HAVING count(*) = 5 AND NOT EXISTS (
          SELECT FROM public.film_claim_parts extra WHERE extra.claim_key = s.claim_key AND extra.part_ord > 5
        )
      ) THEN 'check_claim_parts'
    END AS reason,
    to_jsonb(h) || jsonb_build_object('buy_url',b.source_url,'sell_url',e.source_url,
      'quote',s.quote,'high_usd',s.high_usd,'read_at',to_char(s.read_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),'subject',s.subject,
      'papers',paper.papers,'papers_held',paper.papers_held) AS evidence,
    paper.papers, paper.papers_held
  FROM source s
  LEFT JOIN LATERAL public.vehicle_hold(s.vehicle_id) h
    ON h.statement_id = s.id AND h.vehicle_id = s.vehicle_id AND h.sell_event_id = s.sell_event_id
  LEFT JOIN public.vehicle_events b ON b.id = h.buy_event_id AND b.vehicle_id = s.vehicle_id
  LEFT JOIN public.vehicle_events e ON e.id = s.sell_event_id AND e.vehicle_id = s.vehicle_id
  LEFT JOIN LATERAL public.film_lot_row_rule('vehicle_events','hammer_price',b.id::text) br ON true
  LEFT JOIN LATERAL public.film_lot_row_rule('vehicle_events','hammer_price',e.id::text) er ON true
  LEFT JOIN LATERAL (
    SELECT max(p.papers) AS papers, max(p.papers_held) AS papers_held, max(p.paper_usd) AS paper_usd
    FROM public.vehicle_paper_spend(s.vehicle_id) p WHERE p.sell_event_id = s.sell_event_id
  ) paper ON true
  LEFT JOIN public.film_story_angles a ON a.claim_key = s.claim_key
    AND a.nominal_sign = sign(h.sell_usd - h.buy_usd)
    AND a.relative_sign = sign(h.sell_usd - h.counterfactual_usd)
), parts AS (
  SELECT c.*, p.part_ord, p.part_key, p.form_key, p.column_key, d.preview_ms, d.sound_cue,
         c.hold_cents_low < 0 AND c.hold_cents_high > 0 AS spans_zero
  FROM checked c
  LEFT JOIN public.film_claim_parts p ON c.reason IS NULL AND p.claim_key = c.claim_key
    AND (p.required = 'always' OR (p.measure = 'counterfactual' AND c.counterfactual_usd IS NOT NULL)
      OR (p.measure = 'hold_cents' AND c.statement_kind = 'total' AND c.hold_cents IS NOT NULL))
  LEFT JOIN public.film_direction_cues d ON d.claim_key = p.claim_key AND d.part_key = p.part_key
), board AS (
  SELECT id AS statement_id, vehicle_id, subject, reason AS hold_reason,
    CASE WHEN reason IS NULL THEN story_key END AS story_key,
    CASE WHEN reason IS NULL THEN hook END AS hook,
    claim_key, part_ord, part_key, form_key,
    CASE part_key
      WHEN 'sell' THEN 'Match both auction views on the badge head-on or the wheel centers in profile. Cut on the gavel. Hold the second hammer before showing the comparison.'
      WHEN 'path' THEN direction
      WHEN 'bill' THEN 'Isolate the seller’s exact words. Underline the qualifier. Match one named job to a detail shot only if verified. Redact personal details.'
      WHEN 'result' THEN 'Bracket the distance between the endpoints. Divide by the stated total. Widen to the sell-period index band.'
      WHEN 'limit' THEN CASE WHEN spans_zero THEN 'Hold on the zero crossing. Fade the center mark while both ends stay visible.'
        ELSE 'Return to the same detail. Separate the cost of the work from the resale price.' END
    END AS direction,
    CASE part_key
      WHEN 'sell' THEN CASE story_key
        WHEN 'down_above' THEN format('The %s sold for less. What fell even faster?',make)
        WHEN 'up_below' THEN format('The %s sold for more. How did it fall behind?',make)
        WHEN 'flat_above' THEN format('Watch the price of this %s. Now watch the date.',make)
        WHEN 'flat_below' THEN format('The %s price stood still. How did it fall behind?',make) END
      WHEN 'path' THEN reveal
      WHEN 'bill' THEN CASE statement_kind
        WHEN 'at_least' THEN 'The seller gave us a floor. How much more is missing?'
        WHEN 'estimate' THEN 'The seller gave an estimate. How precise can we be?'
        ELSE 'What did the seller include in that total?' END
      WHEN 'result' THEN 'Here’s the gap per stated dollar. What happens when the benchmark moves?'
      WHEN 'limit' THEN CASE WHEN spans_zero THEN 'Even the sign can change. We can’t price the work from this sale.'
        ELSE 'Would this car have sold for less without the work? The auctions can’t tell us.' END
    END AS line, preview_ms, sound_cue,
    CASE WHEN part_key = 'sell' THEN 'vehicle_events.hammer_price' ELSE column_key END AS figure_column,
    CASE WHEN part_key = 'sell' THEN sell_event_id WHEN column_key IS NOT NULL THEN id END AS figure_row,
    CASE part_key WHEN 'sell' THEN sell_usd WHEN 'path' THEN counterfactual_usd WHEN 'result' THEN hold_cents END AS figure_value,
    CASE part_key WHEN 'sell' THEN concat('matched_views/',buy_event_id,'/',sell_event_id)
                  WHEN 'bill' THEN concat('paper_scope/',id) END AS request_key,
    CASE part_key WHEN 'sell' THEN 'review_archive'
      WHEN 'bill' THEN CASE WHEN papers_held > 0 THEN 'resolve_held_pages'
        WHEN papers > 0 THEN 'compare_document_scope' ELSE 'reconcile_retained_pages' END END AS request_action,
    CASE part_key
      WHEN 'sell' THEN 'Find a matched exterior pair in both original listings. Verify this chassis, event, framing, credit and permission. If absent, seek historical originals. New footage cannot prove a past condition.'
      WHEN 'bill' THEN 'Check retained invoice pages against the quoted work and dates. Require page IDs, redaction and review. A whole ownership period may include unrelated bills.'
    END AS request_brief,
    CASE WHEN reason IS NULL THEN evidence END AS basis
  FROM parts
)
SELECT b.statement_id,b.vehicle_id,b.subject,b.hold_reason,b.story_key,b.hook,b.claim_key,
       b.part_ord,b.part_key,b.form_key,b.direction,b.line,b.preview_ms,b.sound_cue,b.figure_column,b.figure_row,
       b.figure_value,b.request_key,b.request_action,b.request_brief,
       CASE WHEN b.hold_reason IS NULL THEN
         md5(jsonb_agg(to_jsonb(b)) OVER (PARTITION BY b.statement_id ORDER BY b.part_ord
              ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)::text)
       END AS revision, b.basis
FROM board b ORDER BY b.part_ord
$function$;

DO $$
DECLARE
  v_n int;
BEGIN
  -- a seller total is never priced by papers
  SELECT count(*) INTO v_n
    FROM reported_spend_statements s
    CROSS JOIN LATERAL vehicle_hold(s.vehicle_id) h
   WHERE h.statement_id = s.id AND s.superseded_by IS NULL AND s.statement_kind = 'total'
     AND (h.spend_usd IS DISTINCT FROM s.low_usd OR h.witness_class IS DISTINCT FROM s.witness_class
          OR h.method LIKE '%+invoices_itemised');
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'a seller total was replaced: %', v_n;
  END IF;

  -- no cents on a floor or an estimate unless its papers priced it
  SELECT count(*) INTO v_n
    FROM reported_spend_statements s
    CROSS JOIN LATERAL vehicle_hold(s.vehicle_id) h
   WHERE h.statement_id = s.id AND s.superseded_by IS NULL AND s.statement_kind <> 'total'
     AND h.hold_cents IS NOT NULL
     AND (h.witness_class IS DISTINCT FROM 'invoices_itemised' OR h.method NOT LIKE '%+invoices_itemised'
          OR h.spend_usd IS DISTINCT FROM (SELECT max(p.paper_usd) FROM vehicle_paper_spend(s.vehicle_id) p
                                            WHERE p.sell_event_id = s.sell_event_id AND p.papers > 0));
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'non-total cents without its papers: %', v_n;
  END IF;

  -- one row per live statement, as before
  SELECT count(*) INTO v_n
    FROM reported_spend_statements s
   WHERE s.superseded_by IS NULL AND s.spend_scope <> 'task'
     AND (SELECT count(*) FROM vehicle_hold(s.vehicle_id) h WHERE h.statement_id = s.id) <> 1;
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'statements without exactly one hold row: %', v_n;
  END IF;
END
$$;
