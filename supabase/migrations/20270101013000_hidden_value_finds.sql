-- A seller marks a truck down for a cheap fault (carburetor, a tick, sitting) and never mentions the thing that
-- decides its price: whether the shell is rusted. model_killers holds, per model, what an unrestored one brings with
-- the killer named and without it. hidden_value_finds reads every ad against that row: runs, cheap fault named, no big
-- fault, no rust named, a clean shell claimed or a dry state, and an ask below what a rusty one brings.
-- Absence of the word rust is a lead, not proof of a clean shell: shell_basis says which one the row rests on.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.model_killers (
  model_key text NOT NULL,
  killer text NOT NULL,
  title_re text NOT NULL,
  year_from int NOT NULL,
  year_to int NOT NULL,
  killer_mid int NOT NULL CHECK (killer_mid > 0),
  killer_n int NOT NULL CHECK (killer_n > 0),
  clean_mid int NOT NULL CHECK (clean_mid > killer_mid),
  clean_n int NOT NULL CHECK (clean_n > 0),
  basis text NOT NULL,
  measured_at timestamptz NOT NULL,
  retired_at timestamptz,
  PRIMARY KEY (model_key, killer, measured_at),
  CHECK (year_from <= year_to)
);
COMMENT ON TABLE public.model_killers IS 'Per model: the fault that decides its price, and the middle sale of unrestored examples with it and without it. A new measurement is a new row; the old one gets retired_at.';
COMMENT ON COLUMN public.model_killers.killer_mid IS 'Middle sale price, US dollars, of unrestored examples whose sale text names the killer.';
COMMENT ON COLUMN public.model_killers.clean_mid IS 'Middle sale price, US dollars, of unrestored examples whose sale text never names it.';
COMMENT ON COLUMN public.model_killers.basis IS 'Where the two middles come from: venue, dates, how examples were sorted.';
COMMENT ON COLUMN public.model_killers.model_key IS 'The model family this row prices, in plain words, such as Scout II. Written by a migration; never blank.';
COMMENT ON COLUMN public.model_killers.killer IS 'The fault that decides this model''s price, in one word, such as rust. Never blank.';
COMMENT ON COLUMN public.model_killers.title_re IS 'Case-insensitive pattern an ad title must match to be read against this row. Written by hand with the row; never blank.';
COMMENT ON COLUMN public.model_killers.year_from IS 'First model year the row covers, inclusive.';
COMMENT ON COLUMN public.model_killers.year_to IS 'Last model year the row covers, inclusive.';
COMMENT ON COLUMN public.model_killers.killer_n IS 'How many sales killer_mid rests on. A small number means a weak row.';
COMMENT ON COLUMN public.model_killers.clean_n IS 'How many sales clean_mid rests on. A small number means a weak row.';
COMMENT ON COLUMN public.model_killers.measured_at IS 'When the two middles were computed. A new measurement is a new row with its own time.';
COMMENT ON COLUMN public.model_killers.retired_at IS 'When a newer measurement replaced this row. Blank means the row is in use.';
ALTER TABLE public.model_killers ENABLE ROW LEVEL SECURITY;
CREATE POLICY model_killers_read ON public.model_killers FOR SELECT TO anon, authenticated USING (true);
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.model_killers FROM anon, authenticated;
GRANT SELECT ON public.model_killers TO anon, authenticated;

INSERT INTO public.model_killers (model_key, killer, title_re, year_from, year_to, killer_mid, killer_n, clean_mid, clean_n, basis, measured_at)
SELECT k, 'rust', re, y0, y1, km, kn, cm, cn,
  'Bring a Trailer sales 2020-01-01 to 2026-12-31 with full sale text, refurbished and swapped examples left out; rust named as present against rust never named',
  '2026-12-31T22:20:00Z'::timestamptz
FROM (VALUES
  ('Scout II', '\mscout\M', 1971, 1980, 14650, 4, 26514, 12),
  ('Bronco 1966-77', '\mbronco\M', 1966, 1977, 38750, 8, 66000, 25),
  ('Bronco 1978-91', '\mbronco\M', 1978, 1991, 15902, 4, 26000, 19),
  ('K5 Blazer', '\mblazer\M', 1969, 1991, 8000, 3, 23000, 17),
  ('FJ40', '\mfj-?\s?4[05]\M|land ?cruiser', 1960, 1980, 23125, 10, 33000, 16),
  ('FJ60', '\mfj-?\s?6[02]\M|land ?cruiser', 1981, 1990, 20000, 5, 31000, 37),
  ('Wagoneer', 'wagoneer', 1963, 1991, 22217, 8, 34500, 16)
) v(k, re, y0, y1, km, kn, cm, cn)
ON CONFLICT DO NOTHING;

CREATE OR REPLACE VIEW public.hidden_value_finds WITH (security_invoker = true) AS
WITH ad AS (
  SELECT m.id AS listing_id, m.vehicle_id, m.facebook_id, m.title, coalesce(m.current_price, m.price)::int AS ask,
    coalesce(m.parsed_year, m.extracted_year) AS model_year, m.location, lower(m.status) AS status,
    m.first_seen_at, m.last_seen_at, m.description AS d
  FROM public.marketplace_listings m
  WHERE m.title ~* '\mscout\M|\mbronco\M|\mblazer\M|\mfj|land ?cruiser|wagoneer'
    AND m.title !~* 'bronco (ii|2)\M|s-?10|trailblazer'
    AND length(m.description) > 40
    AND m.description !~* 'bronco ii\M|s-?10 blazer|4\.3 ?l|trailblazer'
), read AS (
  SELECT ad.*, k.model_key, k.killer, k.killer_mid, k.killer_n, k.clean_mid, k.clean_n,
    d ~* '\mruns?\M|\mrunning\M|\mdrives?\M|\mdriven\M|daily|drive it' AS runs,
    d ~* 'carb|tune.?up|lifter|\mtick|\msitting\M|sat for|fuel pump|starter|alternator|water pump|\mleak|gas tank|ignition|\mbrakes? need|needs? (new )?brakes|\mtlc\M|little work|some work|needs work|minor' AS cheap_fault,
    d ~* '\mrolled\M|rolled it|\mto run\M|non.?op|won.?t (run|start)|blown|knock|seized|parts only|part(ing)? ?out|rolling (chassis|donor)|(does ?n.?t|not|non).{0,3}run|no (engine|motor|title|transmission|windshield|top)|needs? (a )?(new )?(engine|motor|transmission|floors?|rockers|quarters)|rust(ed)? (out|through|holes?|repair needed)|lots? of rust|swiss' AS big_fault,
    d ~* 'no rust|rust.?free|zero rust|(little|minimal|only surface) (to no )?rust|solid (body|floor|frame|truck|tub)|(body|floors?|frame|tub) (is|are) (very |super |rock )?solid' AS says_clean,
    d ~* '\mrust' AND d !~* 'no rust|rust.?free|zero rust|(little|minimal|only surface) (to no )?rust' AS says_rust,
    d ~* 'restor(ed|omod)|frame.?off|\mls\M|5\.3l|swap|refurbish|repainted' AS already_done,
    location ~* ',\s*(AZ|NV|NM|CA|UT|Arizona|Nevada|New Mexico|California|Utah)\M' AS dry_state
  FROM ad JOIN public.model_killers k ON k.retired_at IS NULL AND ad.title ~* k.title_re AND ad.model_year BETWEEN k.year_from AND k.year_to
  WHERE ad.ask BETWEEN 1500 AND 60000
)
SELECT listing_id, vehicle_id, facebook_id, title, model_key, model_year, ask, killer, killer_mid, killer_n, clean_mid, clean_n,
  round(clean_mid::numeric / ask, 1) AS clean_multiple,
  CASE WHEN says_clean THEN 'ad says clean' ELSE 'dry state, rust not mentioned' END AS shell_basis,
  location, status, first_seen_at, last_seen_at,
  (SELECT count(*) FROM read) AS ads_read
FROM read
WHERE runs AND cheap_fault AND NOT big_fault AND NOT says_rust AND NOT already_done AND (says_clean OR dry_state) AND ask < killer_mid;
COMMENT ON VIEW public.hidden_value_finds IS 'Ads priced below what a rusted example brings, where the seller names only a cheap fault and nothing points to rust. ads_read is the number of ads the same rule read, so ads_read over the row count is how rare a find is.';
GRANT SELECT ON public.hidden_value_finds TO authenticated, service_role;
REVOKE ALL ON public.hidden_value_finds FROM anon;
COMMIT;
