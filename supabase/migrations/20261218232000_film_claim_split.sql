-- A hold cents figure is a quotient, so it is a series of parts, and a floor is not a total.
--
-- Read 2026-12-18: vehicle_hold emitted hold_cents for 6 at_least statements and 3 estimates,
-- and for 1 total. The fold divided by reported_spend_statements.low_usd whatever the kind.
-- An at_least bill is a floor. Dividing the gap by a floor is not a cents figure.
-- The ten-car chart was that collapse drawn across families.
--
-- vehicle_hold keeps the counterfactual when the family index answers, and emits hold_cents
-- only when the index answers and statement_kind is total. Otherwise unmeasured_reason is
-- spend_not_a_total and the cents columns are null.
--
-- film_claims / film_claim_parts is the shot list. vehicle_hold is five parts, in order:
-- the sell, the counterfactual, the bill as words, the cents, the limit.
-- The path and the cents are skipped when the reader refuses them. The limit is always last.
-- A plan that names two subjects fails chart_ranks_subjects. A part cannot be approved
-- before the drawable parts ahead of it, and none can be slotted until the limit is approved
-- and each earlier part is already on an earlier day.
--
-- REVERT: re-apply vehicle_hold from 20261218091500, film_plan_violations from 20261217233000,
-- film_form_violations and film_assign_slot from 20261218034500 and 20261218015300;
-- drop film_hold_figure_rule, film_claim_violations; drop the piece columns; drop the tables.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

ALTER TABLE public.film_figure_columns DROP CONSTRAINT film_figure_columns_grain_check;
ALTER TABLE public.film_figure_columns
  ADD CONSTRAINT film_figure_columns_grain_check
  CHECK (grain = ANY (ARRAY['one_lot'::text, 'series'::text, 'one_statement'::text]));

ALTER TABLE public.film_figure_columns DROP CONSTRAINT film_figure_columns_unit_check;
ALTER TABLE public.film_figure_columns
  ADD CONSTRAINT film_figure_columns_unit_check
  CHECK (unit = ANY (ARRAY['usd'::text, 'count'::text, 'cents'::text]));

ALTER TABLE public.film_form_beats DROP CONSTRAINT film_form_beats_figure_grain_check;
ALTER TABLE public.film_form_beats
  ADD CONSTRAINT film_form_beats_figure_grain_check
  CHECK (figure_grain = ANY (ARRAY['none'::text, 'one_lot'::text, 'series'::text, 'part'::text]));

INSERT INTO public.film_figure_columns
  (column_key, relation_name, column_name, grain, unit, fees, purpose, run_id)
VALUES
  ('vehicle_hold.counterfactual_usd', 'vehicle_hold', 'counterfactual_usd', 'one_statement', 'usd', 'not_money',
   'Where this car would have sold if it had only followed its family index. buy times index at the sale over index at the purchase. Null when the index cannot answer.',
   'film-claim-split-20261218'),
  ('vehicle_hold.hold_cents', 'vehicle_hold', 'hold_cents', 'one_statement', 'cents', 'not_money',
   '100 times (sold minus the counterfactual) over a total stated spend. Null unless statement_kind is total and the index answers. A floor or an estimate is not this figure.',
   'film-claim-split-20261218'),
  ('vehicle_hold.hold_cents_low', 'vehicle_hold', 'hold_cents_low', 'one_statement', 'cents', 'not_money',
   'The low end of that quotient from the sell period index band. Same gate as hold_cents.',
   'film-claim-split-20261218'),
  ('vehicle_hold.hold_cents_high', 'vehicle_hold', 'hold_cents_high', 'one_statement', 'cents', 'not_money',
   'The high end of that quotient from the sell period index band. Same gate as hold_cents.',
   'film-claim-split-20261218')
ON CONFLICT (column_key) DO NOTHING;

INSERT INTO public.film_forms (form_key, purpose, run_id) VALUES
  ('claim_figure',
   'One part of a claim that carries one figure. Not a whole film: the relative comparison is another part.',
   'film-claim-split-20261218'),
  ('claim_word',
   'One part of a claim with no figure. The bill is a quote. The limit says what the quotient is not.',
   'film-claim-split-20261218')
ON CONFLICT (form_key) DO NOTHING;

INSERT INTO public.film_form_beats
  (form_key, ord, beat_key, max_figures, max_spoken_words, figure_grain, run_id)
VALUES
  ('claim_figure', 1, 'hook',     0, 12, 'none', 'film-claim-split-20261218'),
  ('claim_figure', 2, 'subject',  0, 12, 'none', 'film-claim-split-20261218'),
  ('claim_figure', 3, 'evidence', 0, 16, 'none', 'film-claim-split-20261218'),
  ('claim_figure', 4, 'measure',  1, 12, 'part', 'film-claim-split-20261218'),
  ('claim_figure', 5, 'turn',     0, 12, 'none', 'film-claim-split-20261218'),
  ('claim_figure', 6, 'end',      0,  8, 'none', 'film-claim-split-20261218'),
  ('claim_word', 1, 'hook',     0, 12, 'none', 'film-claim-split-20261218'),
  ('claim_word', 2, 'subject',  0, 12, 'none', 'film-claim-split-20261218'),
  ('claim_word', 3, 'evidence', 0, 16, 'none', 'film-claim-split-20261218'),
  ('claim_word', 4, 'turn',     0, 16, 'none', 'film-claim-split-20261218'),
  ('claim_word', 5, 'end',      0,  8, 'none', 'film-claim-split-20261218')
ON CONFLICT (form_key, ord) DO NOTHING;

CREATE TABLE public.film_claims (
  claim_key text PRIMARY KEY CHECK (claim_key ~ '^[a-z0-9_]+$'),
  reader text NOT NULL,
  subject_key text NOT NULL,
  purpose text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz
);

CREATE TABLE public.film_claim_parts (
  claim_key text NOT NULL REFERENCES public.film_claims (claim_key),
  part_ord smallint NOT NULL CHECK (part_ord BETWEEN 1 AND 8),
  part_key text NOT NULL CHECK (part_key ~ '^[a-z0-9_]+$'),
  form_key text NOT NULL REFERENCES public.film_forms (form_key),
  column_key text REFERENCES public.film_figure_columns (column_key),
  required text NOT NULL CHECK (required IN ('always', 'when_measured')),
  measure text NOT NULL CHECK (measure IN ('none', 'counterfactual', 'hold_cents')),
  purpose text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (claim_key, part_ord),
  UNIQUE (claim_key, part_key),
  CHECK (
    (required = 'always' AND measure = 'none')
    OR (required = 'when_measured' AND measure <> 'none' AND column_key IS NOT NULL)
  )
);

COMMENT ON TABLE public.film_claims IS
  'A derived figure an agent may explain. The parts are the only cut. vehicle_hold is the first claim.';
COMMENT ON TABLE public.film_claim_parts IS
  'The ordered parts of a claim. A result part cannot precede its operands. when_measured parts are omitted when the reader returns a reason. The limit part is always last.';

INSERT INTO public.film_claims (claim_key, reader, subject_key, purpose, run_id) VALUES
  ('vehicle_hold', 'vehicle_hold(uuid)', 'reported_spend_statements.id',
   'Cents of a total stated spend kept against the family index. A floor or an estimate has no cents part. The path is the counterfactual, not a ranking of other cars.',
   'film-claim-split-20261218');

INSERT INTO public.film_claim_parts
  (claim_key, part_ord, part_key, form_key, column_key, required, measure, purpose, run_id)
VALUES
  ('vehicle_hold', 1, 'sell', 'claim_figure', 'auction_events.winning_bid', 'always', 'none',
   'The second sale. The row is that statement''s sell event.', 'film-claim-split-20261218'),
  ('vehicle_hold', 2, 'path', 'claim_figure', 'vehicle_hold.counterfactual_usd', 'when_measured', 'counterfactual',
   'Where the family index says this car would have sold. One car, not a list of cars.', 'film-claim-split-20261218'),
  ('vehicle_hold', 3, 'bill', 'claim_word', NULL, 'always', 'none',
   'The seller''s words. No figure. A floor is not spoken as a total.', 'film-claim-split-20261218'),
  ('vehicle_hold', 4, 'result', 'claim_figure', 'vehicle_hold.hold_cents', 'when_measured', 'hold_cents',
   'The quotient. Only when the bill is a total and the index answers.', 'film-claim-split-20261218'),
  ('vehicle_hold', 5, 'limit', 'claim_word', NULL, 'always', 'none',
   'What the number is not. It is not a cause, and it is not a comparison across families.', 'film-claim-split-20261218');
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
  ), fam AS (
    SELECT f.brand, f.family_key FROM public.mv_family_sales f WHERE f.vehicle_id = p_vehicle_id
     ORDER BY f.sale_date DESC NULLS LAST LIMIT 1
  ), j AS (
    SELECT st.id, st.vehicle_id, st.sell_event_id, sp.buy_event_id, sp.bought_on, sp.sold_on, sp.buy_usd, sp.sell_usd,
           st.low_usd, st.statement_kind, st.witness_class, fam.brand, fam.family_key, sp.usable,
           ib.index_usd AS ib, ie.index_usd AS ie, ib.n AS nb, ie.n AS ne, ie.lo_usd AS ie_lo, ie.hi_usd AS ie_hi, pk.period_kind AS pkind, ib.edge AS edge,
           EXISTS (SELECT 1 FROM public.family_price_index x WHERE x.brand = fam.brand AND x.family_key = fam.family_key) AS fitted
      FROM st
      LEFT JOIN sp ON sp.sell_event_id = st.sell_event_id AND (st.since_event_id IS NULL OR st.since_event_id = sp.buy_event_id)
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
    SELECT j.*, CASE
        WHEN j.usable IS NOT TRUE THEN 'no_usable_span'
        WHEN j.family_key IS NULL THEN 'no_family'
        WHEN NOT j.fitted THEN 'family_not_fitted'
        WHEN j.ib IS NULL OR j.ie IS NULL OR j.ib <= 0 THEN 'index_period_missing'
        WHEN least(j.nb, j.ne) < 12 THEN 'index_thin'
      END AS reason
      FROM j
  )
  SELECT r.id, r.vehicle_id, r.sell_event_id, r.buy_event_id, r.bought_on, r.sold_on, r.buy_usd, r.sell_usd, r.low_usd,
         r.statement_kind, r.witness_class, r.brand, r.family_key, ('family_price_index_' || coalesce(r.pkind, 'none') || CASE WHEN r.edge THEN '_first_period' ELSE '' END), r.ib, r.ie, r.nb, r.ne,
         CASE WHEN r.reason IS NULL THEN round(r.buy_usd * r.ie / r.ib) END,
         CASE WHEN r.reason IS NULL AND r.statement_kind = 'total'
              THEN round(100 * (r.sell_usd - r.buy_usd * r.ie / r.ib) / NULLIF(r.low_usd, 0)) END,
         CASE WHEN r.reason IS NULL AND r.statement_kind = 'total'
              THEN round(100 * (r.sell_usd - r.buy_usd * r.ie_hi / r.ib) / NULLIF(r.low_usd, 0)) END,
         CASE WHEN r.reason IS NULL AND r.statement_kind = 'total'
              THEN round(100 * (r.sell_usd - r.buy_usd * r.ie_lo / r.ib) / NULLIF(r.low_usd, 0)) END,
         CASE
           WHEN r.reason IS NOT NULL THEN r.reason
           WHEN r.statement_kind IS DISTINCT FROM 'total' THEN 'spend_not_a_total'
         END
    FROM r;
$fn$;
ALTER TABLE public.film_pieces
  ADD COLUMN claim_key text REFERENCES public.film_claims (claim_key),
  ADD COLUMN statement_id uuid,
  ADD COLUMN part_ord smallint;

ALTER TABLE public.film_pieces
  ADD CONSTRAINT film_pieces_claim_shape_check
  CHECK (
    (claim_key IS NULL AND statement_id IS NULL AND part_ord IS NULL)
    OR (
      claim_key IS NOT NULL
      AND statement_id IS NOT NULL
      AND part_ord IS NOT NULL
      AND claim_key = plan->>'claim'
      AND statement_id::text = plan->>'statement'
      AND part_ord::text = plan->>'part'
    )
  );

CREATE UNIQUE INDEX film_pieces_one_part
  ON public.film_pieces (claim_key, statement_id, part_ord)
  WHERE status <> 'pulled';

CREATE OR REPLACE FUNCTION public.film_hold_figure_rule(
  p_statement uuid,
  p_column text,
  p_row text
) RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_vehicle uuid;
  h record;
  v_rule text;
BEGIN
  SELECT s.vehicle_id INTO v_vehicle
    FROM reported_spend_statements s
   WHERE s.id = p_statement AND s.superseded_by IS NULL;
  IF v_vehicle IS NULL THEN
    RETURN 'hold_row_missing';
  END IF;
  SELECT * INTO h
    FROM vehicle_hold(v_vehicle) v
   WHERE v.statement_id = p_statement;
  IF NOT FOUND THEN
    RETURN 'hold_row_missing';
  END IF;
  IF p_column = 'winning_bid' THEN
    IF p_row IS DISTINCT FROM h.sell_event_id::text THEN
      RETURN 'hold_not_sell_event';
    END IF;
    SELECT r.rule INTO v_rule
      FROM film_lot_row_rule('auction_events', 'winning_bid', p_row) r
     LIMIT 1;
    RETURN v_rule;
  ELSIF p_column = 'counterfactual_usd' THEN
    IF p_row IS DISTINCT FROM p_statement::text THEN
      RETURN 'hold_row_mismatch';
    END IF;
    IF h.counterfactual_usd IS NULL THEN
      RETURN COALESCE(h.unmeasured_reason, 'hold_unmeasured');
    END IF;
    RETURN NULL;
  ELSIF p_column IN ('hold_cents', 'hold_cents_low', 'hold_cents_high') THEN
    IF p_row IS DISTINCT FROM p_statement::text THEN
      RETURN 'hold_row_mismatch';
    END IF;
    IF h.hold_cents IS NULL THEN
      RETURN COALESCE(h.unmeasured_reason, 'hold_unmeasured');
    END IF;
    RETURN NULL;
  ELSE
    RETURN 'hold_column_unknown';
  END IF;
END
$$;

COMMENT ON FUNCTION public.film_hold_figure_rule(uuid, text, text) IS
  'Whether a hold part may cite this column on this statement. Returns a rule name, never an amount. hold_cents is refused unless the bill is a total and the index answers. The counterfactual is refused only when the index does not answer.';

REVOKE ALL ON FUNCTION public.film_hold_figure_rule(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.film_hold_figure_rule(uuid, text, text) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.film_claim_violations(p_plan jsonb)
RETURNS TABLE (beat_no integer, beat text, rule text, detail text)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_claim text;
  v_statement uuid;
  v_ord smallint;
  v_part record;
  v_earlier record;
  v_rule text;
  v_fig text;
  v_row text;
  v_drawable boolean;
  v_ready boolean;
BEGIN
  v_claim := NULLIF(p_plan->>'claim', '');
  IF v_claim IS NULL THEN
    RETURN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM film_claims c WHERE c.claim_key = v_claim AND c.retired_at IS NULL) THEN
    beat_no := 0; beat := NULL; rule := 'unknown_claim'; detail := left(v_claim, 40);
    RETURN NEXT;
    RETURN;
  END IF;
  IF jsonb_typeof(p_plan->'subjects') = 'array' AND jsonb_array_length(p_plan->'subjects') > 1 THEN
    beat_no := 0; beat := NULL; rule := 'chart_ranks_subjects'; detail := 'a claim is one statement';
    RETURN NEXT;
  END IF;
  BEGIN
    v_statement := (p_plan->>'statement')::uuid;
    v_ord := (p_plan->>'part')::smallint;
  EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN
    beat_no := 0; beat := NULL; rule := 'claim_statement'; detail := 'statement and part must be set';
    RETURN NEXT;
    RETURN;
  END;
  SELECT * INTO v_part
    FROM film_claim_parts p
   WHERE p.claim_key = v_claim AND p.part_ord = v_ord;
  IF NOT FOUND THEN
    beat_no := 0; beat := NULL; rule := 'unknown_part'; detail := COALESCE(v_ord::text, 'missing');
    RETURN NEXT;
    RETURN;
  END IF;
  IF p_plan->>'form' IS DISTINCT FROM v_part.form_key THEN
    beat_no := 0; beat := NULL; rule := 'wrong_form'; detail := v_part.form_key;
    RETURN NEXT;
  END IF;
  SELECT NULLIF(b.e->>'figure_column', ''), NULLIF(b.e->>'figure_row', '')
    INTO v_fig, v_row
    FROM jsonb_array_elements(COALESCE(p_plan->'beats', '[]'::jsonb)) WITH ORDINALITY AS b(e, ord)
   WHERE NULLIF(b.e->>'figure_column', '') IS NOT NULL
   ORDER BY b.ord
   LIMIT 1;
  IF v_part.column_key IS NULL AND v_fig IS NOT NULL THEN
    beat_no := 0; beat := NULL; rule := 'figure_not_allowed'; detail := v_part.part_key;
    RETURN NEXT;
  ELSIF v_part.column_key IS NOT NULL AND v_fig IS DISTINCT FROM v_part.column_key THEN
    beat_no := 0; beat := NULL; rule := 'wrong_column'; detail := v_part.column_key;
    RETURN NEXT;
  ELSIF v_part.column_key IS NOT NULL THEN
    v_rule := film_hold_figure_rule(v_statement, split_part(v_part.column_key, '.', 2), v_row);
    IF v_rule IS NOT NULL THEN
      beat_no := 0; beat := NULL; rule := v_rule; detail := v_part.part_key;
      RETURN NEXT;
    END IF;
  END IF;
  FOR v_earlier IN
    SELECT * FROM film_claim_parts p
     WHERE p.claim_key = v_claim AND p.part_ord < v_ord
     ORDER BY p.part_ord
  LOOP
    v_drawable := v_earlier.required = 'always'
      OR film_hold_figure_rule(v_statement, split_part(v_earlier.column_key, '.', 2), v_statement::text) IS NULL;
    SELECT EXISTS (
      SELECT 1 FROM film_pieces prev
       WHERE prev.claim_key = v_claim
         AND prev.statement_id = v_statement
         AND prev.part_ord = v_earlier.part_ord
         AND prev.status IN ('approved', 'scheduled', 'posted')
    ) INTO v_ready;
    IF v_drawable AND NOT v_ready THEN
      beat_no := 0; beat := NULL; rule := 'prior_missing'; detail := v_earlier.part_key;
      RETURN NEXT;
    ELSIF NOT v_drawable AND v_ready THEN
      beat_no := 0; beat := NULL; rule := 'part_not_drawable'; detail := v_earlier.part_key;
      RETURN NEXT;
    END IF;
  END LOOP;
END
$$;

COMMENT ON FUNCTION public.film_claim_violations(jsonb) IS
  'A claim plan fails closed. One statement, the part''s own column, no second subject, and every drawable earlier part already approved. An empty result is the only pass. A plan with no claim key returns nothing.';

REVOKE ALL ON FUNCTION public.film_claim_violations(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.film_claim_violations(jsonb) TO anon, authenticated, service_role;

ALTER TABLE public.film_claims ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_claim_parts ENABLE ROW LEVEL SECURITY;

CREATE POLICY film_claims_read ON public.film_claims
  FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY film_claim_parts_read ON public.film_claim_parts
  FOR SELECT TO anon, authenticated USING (true);

REVOKE ALL ON public.film_claims, public.film_claim_parts FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.film_claims, public.film_claim_parts TO anon, authenticated, service_role;
GRANT ALL ON public.film_claims, public.film_claim_parts TO service_role;
CREATE OR REPLACE FUNCTION public.film_plan_violations(p_plan jsonb)
RETURNS TABLE (beat_no integer, beat text, rule text, detail text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public, pg_temp AS $$
  WITH b AS (
    SELECT (o.ord)::int AS n, o.e->>'beat' AS beat, NULLIF(o.e->>'seconds','')::numeric AS secs,
           COALESCE(o.e->'zones','{}'::jsonb) AS zones
    FROM jsonb_array_elements(COALESCE(p_plan->'beats','[]'::jsonb)) WITH ORDINALITY AS o(e, ord)
  ), za AS (
    SELECT b.n, b.beat, z.key AS zone_key, c.value AS class_key
    FROM b CROSS JOIN LATERAL jsonb_each(b.zones) AS z(key, val)
           CROSS JOIN LATERAL jsonb_array_elements_text(CASE WHEN jsonb_typeof(z.val) = 'array' THEN z.val ELSE '[]'::jsonb END) AS c(value)
  )
  SELECT 0, NULL::text, 'plan_empty', 'the plan has no beats' WHERE NOT EXISTS (SELECT 1 FROM b)
  UNION ALL
  SELECT b.n, b.beat, 'unknown_beat', 'no film_beat_types row' FROM b
   WHERE NOT EXISTS (SELECT 1 FROM film_beat_types t WHERE t.beat_key = b.beat AND t.retired_at IS NULL)
  UNION ALL
  SELECT b.n, b.beat, 'beat_too_long', b.secs::text || ' s over ' || t.max_seconds::text FROM b
    JOIN film_beat_types t ON t.beat_key = b.beat AND t.retired_at IS NULL WHERE b.secs > t.max_seconds
  UNION ALL
  SELECT za.n, za.beat, 'unknown_zone', za.zone_key FROM za
   WHERE NOT EXISTS (SELECT 1 FROM film_zone_doctrine z WHERE z.zone_key = za.zone_key AND z.retired_at IS NULL)
  UNION ALL
  SELECT za.n, za.beat, 'unknown_class', za.class_key FROM za
   WHERE NOT EXISTS (SELECT 1 FROM film_asset_classes c WHERE c.class_key = za.class_key AND c.retired_at IS NULL)
  UNION ALL
  SELECT za.n, za.beat, 'class_not_allowed_in_zone', za.class_key || ' in ' || za.zone_key FROM za
   WHERE EXISTS (SELECT 1 FROM film_zone_doctrine z WHERE z.zone_key = za.zone_key)
     AND EXISTS (SELECT 1 FROM film_asset_classes c WHERE c.class_key = za.class_key)
     AND NOT EXISTS (SELECT 1 FROM film_zone_assets a WHERE a.zone_key = za.zone_key AND a.class_key = za.class_key)
  UNION ALL
  SELECT DISTINCT za.n, za.beat, 'credit_missing', za.class_key || ' shown with an empty credit zone' FROM za
    JOIN film_asset_classes c ON c.class_key = za.class_key AND c.credit_required
   WHERE NOT EXISTS (SELECT 1 FROM za c2 WHERE c2.n = za.n AND c2.zone_key = 'credit' AND c2.class_key = 'credit')
  UNION ALL
  SELECT b.n, b.beat, 'required_zone_empty', z.zone_key FROM b
    JOIN film_zone_doctrine z ON z.absence = 'required' AND z.retired_at IS NULL
   WHERE NOT (b.beat = 'end' AND z.zone_key IN ('mark','source','caption'))
     AND NOT EXISTS (SELECT 1 FROM za WHERE za.n = b.n AND za.zone_key = z.zone_key)
  UNION ALL
  SELECT b.n, b.beat, 'subject_missing', 'the beat type requires an asset of the car' FROM b
    JOIN film_beat_types t ON t.beat_key = b.beat AND t.requires_subject
   WHERE NOT EXISTS (SELECT 1 FROM za JOIN film_asset_classes c ON c.class_key = za.class_key AND c.is_subject WHERE za.n = b.n)
  UNION ALL
  SELECT (SELECT max(n) FROM b), (SELECT beat FROM b ORDER BY n DESC LIMIT 1), 'last_beat_not_end', 'a film closes on the end beat'
   WHERE EXISTS (SELECT 1 FROM b) AND (SELECT beat FROM b ORDER BY n DESC LIMIT 1) IS DISTINCT FROM 'end'
  UNION ALL
  SELECT 0, NULL::text, 'no_relative_beat', 'a figure is never shown alone: one beat must place it against something'
   WHERE EXISTS (SELECT 1 FROM b) AND NOT EXISTS (SELECT 1 FROM b WHERE beat = 'relative')
     AND COALESCE(p_plan->>'form', '') NOT IN ('claim_figure', 'claim_word')
  ORDER BY 1, 3;
$$;

CREATE OR REPLACE FUNCTION public.film_form_violations(p_plan jsonb)
RETURNS TABLE (beat_no integer, beat text, rule text, detail text)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
  WITH form AS (
    SELECT f.form_key
    FROM film_forms f
    WHERE f.form_key = p_plan->>'form' AND f.retired_at IS NULL
  ),
  spec AS (
    SELECT b.ord, b.beat_key, b.max_figures, b.max_spoken_words, b.figure_grain
    FROM film_form_beats b
    JOIN form ON form.form_key = b.form_key
  ),
  got AS (
    SELECT o.ord::int AS n,
           o.e->>'beat' AS beat,
           NULLIF(o.e->>'spoken', '') AS spoken,
           NULLIF(o.e->>'figure_column', '') AS figure_column,
           NULLIF(o.e->>'figure_row', '') AS figure_row,
           COALESCE(o.e->'zones', '{}'::jsonb) AS zones
    FROM jsonb_array_elements(COALESCE(p_plan->'beats', '[]'::jsonb)) WITH ORDINALITY AS o(e, ord)
  ),
  figs AS (
    SELECT g.n,
           count(*) FILTER (WHERE c.value = 'figure') AS n_figures
    FROM got g
    LEFT JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(g.zones->'figure') = 'array' THEN g.zones->'figure' ELSE '[]'::jsonb END
    ) AS c(value) ON true
    GROUP BY g.n
  )
  SELECT 0, NULL::text, 'unknown_form', COALESCE(p_plan->>'form', 'missing')
   WHERE NOT EXISTS (SELECT 1 FROM form)
  UNION ALL
  SELECT 0, NULL::text, 'form_unset', form.form_key
    FROM form
   WHERE NOT EXISTS (SELECT 1 FROM spec)
  UNION ALL
  SELECT s.ord, s.beat_key, 'beat_missing', 'form ord ' || s.ord::text
    FROM spec s
   WHERE NOT EXISTS (SELECT 1 FROM got g WHERE g.n = s.ord)
  UNION ALL
  SELECT g.n, g.beat, 'extra_beat', 'past the form'
    FROM got g
   WHERE EXISTS (SELECT 1 FROM form)
     AND NOT EXISTS (SELECT 1 FROM spec s WHERE s.ord = g.n)
  UNION ALL
  SELECT g.n, g.beat, 'wrong_beat', s.beat_key || ' required'
    FROM got g
    JOIN spec s ON s.ord = g.n
   WHERE g.beat IS DISTINCT FROM s.beat_key
  UNION ALL
  SELECT g.n, g.beat, 'spoken_missing', 'a beat has one clause'
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE g.spoken IS NULL
  UNION ALL
  SELECT g.n, g.beat, 'spoken_too_long',
         cardinality(regexp_split_to_array(trim(g.spoken), '\s+'))::text || ' words over ' || s.max_spoken_words::text
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE g.spoken IS NOT NULL
     AND cardinality(regexp_split_to_array(trim(g.spoken), '\s+')) > s.max_spoken_words
  UNION ALL
  SELECT g.n, g.beat, 'number_without_column', 'a spoken number has to name its column'
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE g.spoken ~ '[0-9$%]' AND g.figure_column IS NULL
  UNION ALL
  SELECT g.n, g.beat, 'figure_not_allowed', g.figure_column
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE s.figure_grain = 'none' AND g.figure_column IS NOT NULL
  UNION ALL
  SELECT g.n, g.beat, 'figure_uncited', 'name the column and the row'
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE s.max_figures = 1 AND (g.figure_column IS NULL OR g.figure_row IS NULL)
  UNION ALL
  SELECT g.n, g.beat, 'figure_column_unknown', g.figure_column
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE g.figure_column IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM film_figure_columns c
        WHERE c.column_key = g.figure_column AND c.retired_at IS NULL)
  UNION ALL
  SELECT g.n, g.beat, 'figure_grain', c.grain || ' column on a ' || s.figure_grain || ' beat'
    FROM got g
    JOIN spec s ON s.ord = g.n
    JOIN film_figure_columns c ON c.column_key = g.figure_column AND c.retired_at IS NULL
   WHERE s.figure_grain NOT IN ('none', 'part') AND c.grain IS DISTINCT FROM s.figure_grain
  UNION ALL
  SELECT g.n, g.beat, 'relative_not_index', g.figure_column
    FROM got g
    JOIN spec s ON s.ord = g.n
   WHERE s.beat_key = 'relative'
     AND g.figure_column IS DISTINCT FROM 'family_price_index.index_usd'
  UNION ALL
  SELECT g.n, g.beat, r.rule, r.detail
    FROM got g
    JOIN film_figure_columns c
      ON c.column_key = g.figure_column AND c.retired_at IS NULL AND c.fees = 'row'
    CROSS JOIN LATERAL public.film_lot_row_rule(c.relation_name, c.column_name, g.figure_row) r
   WHERE g.figure_row IS NOT NULL
  UNION ALL
  SELECT g.n, g.beat, 'figure_not_on_card', 'the figure zone is empty'
    FROM got g
    JOIN spec s ON s.ord = g.n
    JOIN figs f ON f.n = g.n
   WHERE s.max_figures = 1 AND f.n_figures < 1
  UNION ALL
  SELECT g.n, g.beat, 'too_many_figures', f.n_figures::text
    FROM got g
    JOIN spec s ON s.ord = g.n
    JOIN figs f ON f.n = g.n
   WHERE f.n_figures > s.max_figures
  UNION ALL
  SELECT g2.n, g2.beat, 'figure_repeated', g1.figure_column || ' row ' || g1.figure_row
    FROM got g1
    JOIN got g2 ON g2.n > g1.n
     AND g2.figure_column = g1.figure_column
     AND g2.figure_row = g1.figure_row
   WHERE g1.figure_column IS NOT NULL
  UNION ALL
  SELECT v.beat_no, v.beat, v.rule, v.detail
    FROM film_plan_violations(p_plan) v
  UNION ALL
  SELECT v.beat_no, v.beat, v.rule, v.detail
    FROM film_claim_violations(p_plan) v
  ORDER BY 1, 3;
$$;

CREATE OR REPLACE FUNCTION public.film_assign_slot(p_piece text, p_slot text, p_due date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_status text;
  v_form text;
  v_slot_form text;
  v_tz text;
  v_n int;
BEGIN
  IF coalesce(auth.role(), 'postgres') NOT IN ('service_role', 'postgres') THEN
    RAISE EXCEPTION 'film_assign_slot: service admission required' USING ERRCODE = '42501';
  END IF;
  SELECT status, form_key INTO v_status, v_form FROM film_pieces WHERE piece_key = p_piece;
  IF v_status IS NULL THEN
    RAISE EXCEPTION 'film_assign_slot: no piece %', p_piece;
  END IF;
  IF v_status NOT IN ('approved', 'scheduled') THEN
    RAISE EXCEPTION 'film_assign_slot: % is %', p_piece, v_status;
  END IF;
  SELECT form_key, tz INTO v_slot_form, v_tz
    FROM film_publish_slots WHERE slot_key = p_slot AND active;
  IF v_slot_form IS NULL THEN
    RAISE EXCEPTION 'film_assign_slot: no active slot %', p_slot;
  END IF;
  IF v_slot_form IS DISTINCT FROM v_form THEN
    RAISE EXCEPTION 'film_assign_slot: piece form % does not match slot form %', v_form, v_slot_form;
  END IF;

  IF EXISTS (SELECT 1 FROM film_pieces p WHERE p.piece_key = p_piece AND p.claim_key IS NOT NULL) THEN
    IF NOT EXISTS (
      SELECT 1
        FROM film_pieces me
        JOIN film_pieces lim
          ON lim.claim_key = me.claim_key
         AND lim.statement_id = me.statement_id
         AND lim.status IN ('approved', 'scheduled', 'posted')
        JOIN film_claim_parts cp
          ON cp.claim_key = lim.claim_key
         AND cp.part_ord = lim.part_ord
         AND cp.part_key = 'limit'
       WHERE me.piece_key = p_piece
    ) THEN
      RAISE EXCEPTION 'film_assign_slot: the limit part is not approved';
    END IF;
    IF EXISTS (
      SELECT 1
        FROM film_pieces me
        JOIN film_claim_parts earlier
          ON earlier.claim_key = me.claim_key
         AND earlier.part_ord < me.part_ord
        LEFT JOIN film_pieces prev
          ON prev.claim_key = me.claim_key
         AND prev.statement_id = me.statement_id
         AND prev.part_ord = earlier.part_ord
         AND prev.status IN ('approved', 'scheduled', 'posted')
        LEFT JOIN film_publish_due due
          ON due.piece_key = prev.piece_key
         AND due.due_on < p_due
         AND due.status IN ('assigned', 'posted')
       WHERE me.piece_key = p_piece
         AND (
           earlier.required = 'always'
           OR (
             earlier.required = 'when_measured'
             AND public.film_hold_figure_rule(
               me.statement_id,
               split_part(earlier.column_key, '.', 2),
               me.statement_id::text
             ) IS NULL
           )
         )
         AND due.piece_key IS NULL
    ) THEN
      RAISE EXCEPTION 'film_assign_slot: an earlier part is not on an earlier day';
    END IF;
  END IF;
  IF p_due < (timezone(v_tz, now()))::date THEN
    RAISE EXCEPTION 'film_assign_slot: % is past', p_due;
  END IF;
  IF EXISTS (
    SELECT 1
      FROM film_publish_due d
      JOIN film_publish_slots s ON s.slot_key = d.slot_key
     WHERE d.due_on = p_due
       AND s.form_key = v_form
       AND s.active
       AND d.status IN ('assigned', 'posted', 'missed')
       AND d.piece_key IS DISTINCT FROM p_piece
  ) THEN
    RAISE EXCEPTION 'film_assign_slot: % already has another piece', p_due;
  END IF;

  INSERT INTO film_publish_due (slot_key, due_on, status, piece_key, assigned_at)
  VALUES (p_slot, p_due, 'assigned', p_piece, now())
  ON CONFLICT (slot_key, due_on) DO UPDATE
    SET status = 'assigned',
        piece_key = EXCLUDED.piece_key,
        assigned_at = now(),
        missed_at = NULL,
        posted_at = NULL
  WHERE film_publish_due.status IN ('open', 'missed');
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n = 0 THEN
    RAISE EXCEPTION 'film_assign_slot: % on % is not open', p_slot, p_due;
  END IF;

  UPDATE film_pieces
     SET status = 'scheduled'
   WHERE piece_key = p_piece AND status = 'approved';
END
$$;

COMMENT ON FUNCTION public.vehicle_hold(uuid) IS
  'Hold per live spend statement: counterfactual is buy times the family index ratio. hold_cents is that gap over stated spend only when statement_kind is total and the index answers. A floor or an estimate keeps the path and sets unmeasured_reason spend_not_a_total. Reads reported_spend_statements and vehicle_resale_spans.';

DO $$
DECLARE
  v_n int;
  v_id uuid;
  v_rules text[];
BEGIN
  SELECT count(*) INTO v_n
    FROM reported_spend_statements s
    CROSS JOIN LATERAL vehicle_hold(s.vehicle_id) h
   WHERE h.statement_id = s.id
     AND s.superseded_by IS NULL
     AND s.statement_kind <> 'total'
     AND h.hold_cents IS NOT NULL;
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'non-total hold_cents still set: %', v_n;
  END IF;

  SELECT count(*) INTO v_n
    FROM reported_spend_statements s
    CROSS JOIN LATERAL vehicle_hold(s.vehicle_id) h
   WHERE h.statement_id = s.id
     AND s.superseded_by IS NULL
     AND s.statement_kind <> 'total'
     AND h.counterfactual_usd IS NOT NULL
     AND h.unmeasured_reason = 'spend_not_a_total';
  IF v_n < 1 THEN
    RAISE EXCEPTION 'no floor kept its counterfactual';
  END IF;

  SELECT count(*) INTO v_n
    FROM reported_spend_statements s
    CROSS JOIN LATERAL vehicle_hold(s.vehicle_id) h
   WHERE h.statement_id = s.id
     AND s.superseded_by IS NULL
     AND s.statement_kind = 'total'
     AND h.unmeasured_reason IS NULL
     AND h.hold_cents IS NULL;
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'a measured total lost its cents';
  END IF;

  SELECT count(*) INTO v_n FROM film_claim_parts WHERE claim_key = 'vehicle_hold';
  IF v_n <> 5 THEN
    RAISE EXCEPTION 'vehicle_hold parts %', v_n;
  END IF;

  SELECT s.id INTO v_id
    FROM reported_spend_statements s
   WHERE s.superseded_by IS NULL AND s.statement_kind = 'at_least'
   LIMIT 1;
  SELECT array_agg(v.rule ORDER BY v.rule) INTO v_rules
    FROM film_claim_violations(jsonb_build_object(
      'claim', 'vehicle_hold',
      'statement', v_id,
      'part', 5,
      'form', 'claim_word',
      'subjects', jsonb_build_array('a', 'b'),
      'beats', '[]'::jsonb
    )) v;
  IF NOT ('chart_ranks_subjects' = ANY (v_rules) AND 'prior_missing' = ANY (v_rules)) THEN
    RAISE EXCEPTION 'claim checker rules %', v_rules;
  END IF;

  SELECT count(*) INTO v_n
    FROM reported_spend_statements s
   WHERE s.superseded_by IS NULL
     AND s.statement_kind <> 'total'
     AND film_hold_figure_rule(s.id, 'hold_cents', s.id::text) IS NULL;
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'a non-total may cite hold_cents';
  END IF;

  IF NOT has_function_privilege('anon', 'public.film_claim_violations(jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon cannot execute film_claim_violations';
  END IF;
  IF NOT has_function_privilege('anon', 'public.film_hold_figure_rule(uuid,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon cannot execute film_hold_figure_rule';
  END IF;
END
$$;
