-- A producer can ask what changes the viewer's reading of a sale *before*
-- commissioning a piece. A comparison is a lead, never a release.
-- Revert: drop function public.film_preproduction(uuid), then tables public.film_direction_cues and public.film_story_angles.
SET lock_timeout = '3s';
SET statement_timeout = '10s';

CREATE TABLE public.film_story_angles (
  claim_key text NOT NULL REFERENCES public.film_claims(claim_key),
  story_key text NOT NULL,
  nominal_sign smallint NOT NULL CHECK (nominal_sign BETWEEN -1 AND 1),
  relative_sign smallint NOT NULL CHECK (relative_sign IN (-1,1)),
  hook text NOT NULL,
  reveal text NOT NULL,
  direction text NOT NULL,
  PRIMARY KEY (claim_key, story_key),
  UNIQUE (claim_key, nominal_sign, relative_sign),
  CHECK (nominal_sign <> relative_sign)
);
COMMENT ON TABLE public.film_story_angles IS
  'One editorial lead per claim and pair of directions (resale minus purchase, resale minus central family path). Internal commissioning rules, never evidence.';
ALTER TABLE public.film_story_angles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.film_story_angles FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.film_story_angles TO service_role;
CREATE POLICY film_story_angles_producer ON public.film_story_angles FOR SELECT TO service_role USING (true);

INSERT INTO public.film_story_angles
  (claim_key, story_key, nominal_sign, relative_sign, hook, reveal, direction)
VALUES
  ('vehicle_hold','down_above',-1,1,
   'The hammer fell. How did the car still finish ahead of its market line?',
   'Follow the family index from the first sale. Its line falls even farther.',
   'Drop the hammer marker, freeze it, then draw the dashed path underneath. Leave daylight between the endpoints.'),
  ('vehicle_hold','up_below',1,-1,
   'The second hammer was higher. What rose faster?',
   'The family index puts the same starting price higher still.',
   'Lift the hammer marker. Hold the applause. Let the dashed line overtake it on the same axis.'),
  ('vehicle_hold','flat_above',0,1,
   'Same car. Same hammer. What moved underneath it?',
   'The hammer stood still while the family index fell.',
   'Lock the two prices in register. Pull the dashed path down beneath them. Keep both sale dates visible.'),
  ('vehicle_hold','flat_below',0,-1,
   'The hammer landed at exactly the same price twice. What did the second price miss?',
   'The hammer stood still while the family index climbed.',
   'Match the price cards exactly. Keep them still while the dashed path rises into the empty space above.');

-- These durations are for an editorial read-through. They do not override the
-- separate maximum spoken words, timing or zone rules on individual cut plans.
CREATE TABLE public.film_direction_cues (
  claim_key text NOT NULL,
  part_key text NOT NULL,
  preview_ms integer NOT NULL CHECK (preview_ms BETWEEN 1000 AND 30000),
  sound_cue text NOT NULL CHECK (btrim(sound_cue) <> ''),
  PRIMARY KEY (claim_key, part_key),
  FOREIGN KEY (claim_key, part_key) REFERENCES public.film_claim_parts(claim_key, part_key)
);
COMMENT ON TABLE public.film_direction_cues IS
  'One rehearsal duration in milliseconds and proposed sound treatment per registered claim part. Neither recorded audio nor approval.';
ALTER TABLE public.film_direction_cues ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.film_direction_cues FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.film_direction_cues TO service_role;
CREATE POLICY film_direction_cues_producer ON public.film_direction_cues FOR SELECT TO service_role USING (true);

INSERT INTO public.film_direction_cues (claim_key, part_key, preview_ms, sound_cue)
VALUES
  ('vehicle_hold','sell',6200,'Sound a key click for each date. Keep the second image in silence for one breath.'),
  ('vehicle_hold','path',7500,'Hold a tone at the resale marker. Move a second tone with the dashed line.'),
  ('vehicle_hold','bill',9900,'Cut the music on the word that qualifies the amount. Leave room to read it.'),
  ('vehicle_hold','result',8400,'Pulse once for the central estimate. Spread the tone across the range.'),
  ('vehicle_hold','limit',6900,'Return to the first key click. Let the last note decay without resolving.');

-- One indexed subject per call, independent of the number of viewers or cuts.
-- No render, rights, assignment or publishing authority. No side effects on read.
CREATE FUNCTION public.film_preproduction(p_statement_id uuid)
RETURNS TABLE (
  statement_id uuid, vehicle_id uuid, subject text, hold_reason text, story_key text,
  hook text, claim_key text, part_ord smallint, part_key text, form_key text,
  direction text, line text, preview_ms integer, sound_cue text, figure_column text, figure_row uuid, figure_value numeric,
  request_key text, request_action text, request_brief text, revision text, basis jsonb
)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public AS $brief$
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
        OR h.statement_kind IS DISTINCT FROM s.statement_kind OR h.spend_usd IS DISTINCT FROM s.low_usd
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
    SELECT max(p.papers) AS papers, max(p.papers_held) AS papers_held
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
$brief$;

COMMENT ON FUNCTION public.film_preproduction(uuid) IS
  'Internal director board for one current public resale statement. One row per drawable claim part or one hold with no figures. Revision covers the brief, not asset clearance or paper identities. Re-read before reuse and reject changed or missing revisions. Request keys group research, never authorize dispatch or publication.';
REVOKE ALL ON FUNCTION public.film_preproduction(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.film_preproduction(uuid) TO service_role;
