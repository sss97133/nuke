-- US dollars per UAE dirham for nine auction days, one row per day, read from the central bank's own dated tables
-- ("Exchange Rates against UAE Dirham for VAT related obligations", monthly PDF, row "US Dollar").
-- The ECB publishes no dirham rate, so a dirham sale could not be converted and correct_vehicle_sale_provenance_batch
-- stopped on it. Each row states the day it was read for; no rate is filled in for a day that was not read.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '3s';

INSERT INTO public.fx_rates (rate_date, base_currency, quote_currency, rate, method, source, source_url, fetched_at, run_id, provider)
SELECT d.day, 'AED', 'USD', round(1 / d.aed_per_usd, 10), 'cbuae_inverse_aed_per_usd',
       format('Central Bank of the UAE exchange rates against the dirham %s: 1 USD = %s AED (page %s); USD per AED = 1/%s',
              d.day, d.aed_per_usd, d.page, d.aed_per_usd),
       'https://centralbank.ae/media/' || d.file, timestamptz '2026-12-31 05:04:00+00', 'fx_aed_cbuae_v1_20261231', 'cbuae'
  FROM (VALUES
    (date '2025-01-02', 3.6725,  3, '5q0nh4zg/fx_jan25_en.pdf'),
    (date '2025-02-19', 3.6725, 25, 'tsyl0yuz/fx_feb25_en.pdf'),
    (date '2025-02-21', 3.6725, 29, 'tsyl0yuz/fx_feb25_en.pdf'),
    (date '2025-05-16', 3.6725, 23, 'twqllzgz/fx_may25_en.pdf'),
    (date '2025-05-19', 3.6725, 25, 'twqllzgz/fx_may25_en.pdf'),
    (date '2025-06-19', 3.6725, 27, 'lsznqal2/fx_jun25_en.pdf'),
    (date '2025-09-22', 3.6725, 31, 'vj5boxwl/fx_sep25_en.pdf'),
    (date '2025-10-09', 3.6725, 13, 'rl0jdxte/fx_oct25_en.pdf'),
    (date '2026-02-09', 3.6725, 11, 'nwrhf3bd/fx_feb26_en.pdf')
  ) d(day, aed_per_usd, page, file)
ON CONFLICT (base_currency, quote_currency, rate_date, provider) DO NOTHING;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.fx_rates WHERE base_currency = 'AED' AND quote_currency = 'USD' AND provider = 'cbuae'
        AND run_id = 'fx_aed_cbuae_v1_20261231' AND rate = 0.2722940776) <> 9 THEN
    RAISE EXCEPTION 'fx_rates: expected nine dirham rates of 0.2722940776';
  END IF;
END $$;
COMMIT;
