-- A lot figure is not a fee-excluded USD number just because the column is registered.
-- winning_bid is the stored result. It may be cited only when that row's price_basis
-- is hammer. hammer_price may be cited when the row carries a hammer, including one
-- derived from a gross result. The lot has to be a sale: auction_events.outcome sold,
-- or vehicle_events.event_status sold. A vehicle row whose sale_outcome is set and
-- not sold, including unknown, is not a sale. An auction row fails when
-- auction_event_typed_not_sold says the same listing is bid_to, no_sale, or
-- withdrawn; unknown on that listing does not veto it. price_kind is null on the
-- hammer rows already marked sold (244452 auction rows, read 2026-12-18), so a
-- null kind still passes; a set kind other than sale does not. The conflict flag
-- is off, and the currency is USD or an fx_to_usd rate is stored. A missing lot
-- fails closed.
--
-- REVERT: restore fees = 'excluded' on the three lot columns, restore the fees check,
-- and restore film_form_violations from 20261218015300.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

ALTER TABLE public.film_figure_columns DROP CONSTRAINT film_figure_columns_fees_check;
ALTER TABLE public.film_figure_columns
  ADD CONSTRAINT film_figure_columns_fees_check
  CHECK (fees = ANY (ARRAY['excluded'::text, 'not_money'::text, 'row'::text]));

UPDATE public.film_figure_columns
   SET fees = 'row',
       purpose = 'The stored result on one lot. Cited only when the lot is a sale, price_basis is hammer, the conflict flag is off, and the currency is USD or an fx_to_usd rate is stored. A null price_kind still passes; any other kind does not.'
 WHERE column_key = 'auction_events.winning_bid';

UPDATE public.film_figure_columns
   SET fees = 'row',
       purpose = 'The hammer on one auction lot, including a hammer derived from a gross result. Cited only when the lot is a sale, the hammer is present, the basis is hammer or gross_incl_premium, the conflict flag is off, and the currency is USD or an fx_to_usd rate is stored. A null price_kind still passes; any other kind does not.'
 WHERE column_key = 'auction_events.hammer_price';

UPDATE public.film_figure_columns
   SET fees = 'row',
       purpose = 'The hammer on one vehicle event. Cited only when the event is a sale, the hammer is present, the basis is hammer or gross_incl_premium, the conflict flag is off, and the currency is USD or an fx_to_usd rate is stored. A null price_kind still passes; any other kind does not.'
 WHERE column_key = 'vehicle_events.hammer_price';

CREATE OR REPLACE FUNCTION public.film_lot_figure_rule(
  p_column text,
  p_basis public.price_basis_t,
  p_conflict boolean,
  p_currency text,
  p_fx numeric,
  p_has_winning boolean,
  p_has_hammer boolean,
  p_sold boolean,
  p_kind text
) RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN p_sold IS NOT TRUE THEN 'figure_not_sale'
    WHEN p_kind IS NOT NULL AND p_kind IS DISTINCT FROM 'sale' THEN 'figure_not_sale'
    WHEN p_conflict IS TRUE THEN 'figure_basis_conflict'
    WHEN p_column = 'winning_bid' AND p_basis IS DISTINCT FROM 'hammer' THEN 'figure_not_hammer'
    WHEN p_column = 'winning_bid' AND p_has_winning IS NOT TRUE THEN 'figure_value_missing'
    WHEN p_column = 'hammer_price'
         AND (p_basis IS NULL OR p_basis NOT IN ('hammer', 'gross_incl_premium')
              OR p_has_hammer IS NOT TRUE) THEN 'figure_no_hammer'
    WHEN p_currency IS DISTINCT FROM 'USD'
         AND (p_currency IS NULL OR p_fx IS NULL) THEN 'figure_not_usd'
    ELSE NULL
  END;
$$;

CREATE OR REPLACE FUNCTION public.film_lot_row_rule(
  p_relation text,
  p_column text,
  p_row text
) RETURNS TABLE (rule text, detail text)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_basis public.price_basis_t;
  v_conflict boolean;
  v_currency text;
  v_fx numeric;
  v_has_winning boolean;
  v_has_hammer boolean;
  v_sold boolean;
  v_kind text;
  v_rule text;
BEGIN
  IF p_relation NOT IN ('auction_events', 'vehicle_events') THEN
    rule := 'figure_row_unresolved';
    detail := left(coalesce(p_relation, ''), 40);
    RETURN NEXT;
    RETURN;
  END IF;
  BEGIN
    v_id := p_row::uuid;
  EXCEPTION WHEN invalid_text_representation THEN
    rule := 'figure_row_unresolved';
    detail := 'not a lot id';
    RETURN NEXT;
    RETURN;
  END;
  IF p_relation = 'auction_events' THEN
    SELECT e.price_basis, e.price_basis_conflict IS TRUE, e.currency_code, e.fx_to_usd,
           e.winning_bid IS NOT NULL, e.hammer_price IS NOT NULL,
           e.outcome = 'sold'
             AND NOT public.auction_event_typed_not_sold(e.vehicle_id, e.source_url),
           e.price_kind
      INTO v_basis, v_conflict, v_currency, v_fx, v_has_winning, v_has_hammer,
           v_sold, v_kind
      FROM auction_events e
     WHERE e.id = v_id;
  ELSE
    SELECT e.price_basis, e.price_basis_conflict IS TRUE, e.currency_code, e.fx_to_usd,
           false, e.hammer_price IS NOT NULL,
           e.event_status = 'sold'
             AND (e.sale_outcome IS NULL OR e.sale_outcome = 'sold'),
           e.price_kind
      INTO v_basis, v_conflict, v_currency, v_fx, v_has_winning, v_has_hammer,
           v_sold, v_kind
      FROM vehicle_events e
     WHERE e.id = v_id;
  END IF;
  IF NOT FOUND THEN
    rule := 'figure_row_unresolved';
    detail := 'no such lot';
    RETURN NEXT;
    RETURN;
  END IF;
  v_rule := public.film_lot_figure_rule(
    p_column, v_basis, v_conflict, v_currency, v_fx, v_has_winning, v_has_hammer,
    v_sold, v_kind);
  IF v_rule IS NOT NULL THEN
    rule := v_rule;
    detail := coalesce(v_basis::text, 'unset');
    RETURN NEXT;
  END IF;
END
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
   WHERE s.figure_grain <> 'none' AND c.grain IS DISTINCT FROM s.figure_grain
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
  ORDER BY 1, 3;
$$;

COMMENT ON FUNCTION public.film_lot_figure_rule(text, public.price_basis_t, boolean, text, numeric, boolean, boolean, boolean, text) IS
  'Whether one lot figure is a sold, fee-excluded number in USD. The lot must be a sale. A vehicle sale_outcome other than sold fails, and an auction row fails when auction_event_typed_not_sold matches the listing. A null price_kind still passes; any other kind fails. winning_bid requires basis hammer. hammer_price requires a hammer on a hammer or gross row. Conflict fails. Currency must be USD, or a non-USD row must carry fx_to_usd.';
COMMENT ON FUNCTION public.film_lot_row_rule(text, text, text) IS
  'Resolves a lot figure_row to auction_events or vehicle_events and returns film_lot_figure_rule. A missing or non-uuid row is figure_row_unresolved. Does not return the amount.';
COMMENT ON FUNCTION public.film_form_violations(jsonb) IS
  'A fireship plan fails closed. Checks beat order, one clause, a spoken number only on a beat that names its column, and that a lot figure is a sale and a hammer in USD on a real row. Also returns film_plan_violations. An empty result is the only pass.';

REVOKE ALL ON FUNCTION public.film_lot_figure_rule(text, public.price_basis_t, boolean, text, numeric, boolean, boolean, boolean, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.film_lot_row_rule(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.film_lot_figure_rule(text, public.price_basis_t, boolean, text, numeric, boolean, boolean, boolean, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.film_lot_row_rule(text, text, text) TO anon, authenticated, service_role;

DO $chk$
DECLARE
  v_plan jsonb := $g${
    "form": "fireship",
    "beats": [
      {"beat": "hook", "seconds": 4, "spoken": "Same car, sold twice.",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "stage": ["subject_photo"], "credit": ["credit"]}},
      {"beat": "subject", "seconds": 3, "spoken": "The car itself.",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "stage": ["subject_photo"], "credit": ["credit"]}},
      {"beat": "evidence", "seconds": 4, "spoken": "What the seller wrote.",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "stage": ["subject_quote"], "credit": ["credit"]}},
      {"beat": "measure", "seconds": 3, "spoken": "The first sale.",
       "figure_column": "auction_events.winning_bid",
       "figure_row": "00000000-0000-0000-0000-000000000000",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "figure": ["figure"]}},
      {"beat": "measure", "seconds": 3, "spoken": "The later sale.",
       "figure_column": "auction_events.hammer_price",
       "figure_row": "lot-b",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "figure": ["figure"]}},
      {"beat": "relative", "seconds": 5, "spoken": "What the family did.",
       "figure_column": "family_price_index.index_usd", "figure_row": "family-a",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "stage": ["chart"], "figure": ["figure"]}},
      {"beat": "turn", "seconds": 4, "spoken": "What that does not settle.",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"]}},
      {"beat": "end", "seconds": 2, "spoken": "The mark.",
       "zones": {"mark": ["nuke_mark"]}}
    ]
  }$g$;
  v_n int;
BEGIN
  IF public.film_lot_figure_rule('winning_bid', 'hammer', false, 'USD', NULL, true, false, true, NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'a sold hammer USD winning bid must pass';
  END IF;
  IF public.film_lot_figure_rule('winning_bid', 'hammer', false, 'USD', NULL, true, false, true, 'sale') IS NOT NULL THEN
    RAISE EXCEPTION 'a sale-kind hammer must pass';
  END IF;
  IF public.film_lot_figure_rule('winning_bid', 'hammer', false, 'USD', NULL, true, false, false, NULL)
       IS DISTINCT FROM 'figure_not_sale' THEN
    RAISE EXCEPTION 'an unsold lot must fail';
  END IF;
  IF public.film_lot_figure_rule('winning_bid', 'hammer', false, 'USD', NULL, true, false, true, 'high_bid_unsold')
       IS DISTINCT FROM 'figure_not_sale' THEN
    RAISE EXCEPTION 'a high bid must fail';
  END IF;
  IF public.film_lot_figure_rule('winning_bid', 'gross_incl_premium', false, 'USD', NULL, true, true, true, 'sale')
       IS DISTINCT FROM 'figure_not_hammer' THEN
    RAISE EXCEPTION 'a gross winning bid must fail';
  END IF;
  IF public.film_lot_figure_rule('winning_bid', 'hammer', true, 'USD', NULL, true, true, true, NULL)
       IS DISTINCT FROM 'figure_basis_conflict' THEN
    RAISE EXCEPTION 'a conflicted row must fail';
  END IF;
  IF public.film_lot_figure_rule('winning_bid', 'hammer', false, 'EUR', NULL, true, true, true, NULL)
       IS DISTINCT FROM 'figure_not_usd' THEN
    RAISE EXCEPTION 'a non-USD row without a rate must fail';
  END IF;
  IF public.film_lot_figure_rule('winning_bid', 'hammer', false, 'EUR', 1, true, true, true, NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'a non-USD row with a rate must pass';
  END IF;
  IF public.film_lot_figure_rule('hammer_price', 'gross_incl_premium', false, 'USD', NULL, false, true, true, NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'a derived hammer must pass';
  END IF;
  IF public.film_lot_figure_rule('hammer_price', 'unknown', false, 'USD', NULL, false, true, true, NULL)
       IS DISTINCT FROM 'figure_no_hammer' THEN
    RAISE EXCEPTION 'an unknown basis must not supply a hammer';
  END IF;
  IF public.film_lot_figure_rule('winning_bid', 'hammer', false, 'USD', NULL, false, true, true, NULL)
       IS DISTINCT FROM 'figure_value_missing' THEN
    RAISE EXCEPTION 'a hammer row with no stored result must fail';
  END IF;

  IF public.auction_event_typed_not_sold(NULL, NULL) IS TRUE THEN
    RAISE EXCEPTION 'a listing without a url is not a typed non-sale';
  END IF;
  SELECT count(*) INTO v_n FROM public.film_lot_row_rule(
    'auction_events', 'winning_bid', '00000000-0000-0000-0000-000000000000')
   WHERE rule = 'figure_row_unresolved';
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'a missing lot must fail closed';
  END IF;
  SELECT count(*) INTO v_n FROM public.film_lot_row_rule(
    'vehicle_events', 'hammer_price', '00000000-0000-0000-0000-000000000000')
   WHERE rule = 'figure_row_unresolved';
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'a missing vehicle event must fail closed';
  END IF;
  SELECT count(*) INTO v_n FROM public.film_lot_row_rule(
    'auction_events', 'winning_bid', 'lot-a')
   WHERE rule = 'figure_row_unresolved';
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'a non-id figure row must fail closed';
  END IF;

  SELECT count(*) INTO v_n
    FROM public.film_form_violations(v_plan)
   WHERE rule = 'figure_row_unresolved';
  IF v_n <> 2 THEN
    RAISE EXCEPTION 'both lot figures in the probe must be unresolved';
  END IF;
  IF (SELECT fees FROM film_figure_columns WHERE column_key = 'auction_events.winning_bid')
       IS DISTINCT FROM 'row'
     OR (SELECT fees FROM film_figure_columns WHERE column_key = 'family_price_index.index_usd')
       IS DISTINCT FROM 'excluded' THEN
    RAISE EXCEPTION 'lot columns are row evidence; the index stays excluded';
  END IF;
  IF NOT has_function_privilege('anon', 'public.film_lot_row_rule(text,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon must be able to check a lot figure';
  END IF;
END
$chk$;
