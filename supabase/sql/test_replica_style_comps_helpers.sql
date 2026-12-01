-- Disposable contract for replica / Trans Am-style comps helpers in
-- 20261201225100_replica_style_comps.sql. Synthetic arguments only; does not
-- install get_comps_scored or touch vehicles.
\\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_replica_style_comps%' THEN
    RAISE EXCEPTION 'Requires empty disposable dm_refinement_replica_style_comps* database';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.comp_is_factory_sd455(
  p_title text, p_model text, p_trim text, p_is_replica boolean
)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT
    (COALESCE(p_title, '') || ' ' || COALESCE(p_model, '') || ' ' || COALESCE(p_trim, ''))
      ~* 'sd[-\s]?455|super\s*duty'
    AND COALESCE(p_is_replica, false) IS NOT TRUE
    AND (COALESCE(p_title, '') || ' ' || COALESCE(p_model, ''))
      !~* 'replica|clone|tribute|trans am-style|trans am style|recreation';
$$;

CREATE OR REPLACE FUNCTION public.replica_style_comp_boost(
  p_base numeric,
  p_platform text,
  p_title text,
  p_model text,
  p_trim text,
  p_transmission text,
  p_sold_date timestamptz,
  p_sale_price numeric,
  p_band_lo numeric,
  p_band_hi numeric
)
RETURNS numeric
LANGUAGE sql
STABLE
AS $$
  SELECT COALESCE(p_base, 0)
    + CASE WHEN lower(COALESCE(p_platform, '')) IN ('bat', 'bringatrailer', 'bring a trailer') THEN 8 ELSE 0 END
    + CASE WHEN (COALESCE(p_title, '') || ' ' || COALESCE(p_model, '') || ' ' || COALESCE(p_trim, '')) ~* 'trans am' THEN 12 ELSE 0 END
    + CASE WHEN (COALESCE(p_title, '') || ' ' || COALESCE(p_model, '') || ' ' || COALESCE(p_trim, '')) ~* '455' THEN 8 ELSE 0 END
    + CASE WHEN (COALESCE(p_transmission, '') || ' ' || COALESCE(p_title, '') || ' ' || COALESCE(p_model, ''))
           ~* '4-speed|4 speed|5-speed|5 speed|manual' THEN 6 ELSE 0 END
    + CASE WHEN p_sold_date IS NOT NULL AND p_sold_date >= (now() AT TIME ZONE 'utc') - interval '24 months' THEN 10 ELSE 0 END
    + CASE WHEN p_sale_price IS NOT NULL AND p_band_lo IS NOT NULL AND p_band_hi IS NOT NULL
            AND p_sale_price BETWEEN p_band_lo AND p_band_hi THEN 8 ELSE 0 END;
$$;

DO $$
BEGIN
  IF NOT public.comp_is_factory_sd455('1973 Pontiac Firebird Trans Am SD-455'::text, 'Firebird Trans Am'::text, NULL::text, false) THEN
    RAISE EXCEPTION 'factory SD-455 should be flagged';
  END IF;
  IF NOT public.comp_is_factory_sd455('1973 Pontiac Firebird Trans Am Super Duty 455'::text, 'Firebird Trans Am'::text, 'SD-455'::text, false) THEN
    RAISE EXCEPTION 'Super Duty should be flagged';
  END IF;
  IF public.comp_is_factory_sd455('1973 Pontiac Firebird Trans Am SD-455'::text, 'Firebird Trans Am'::text, NULL::text, true) THEN
    RAISE EXCEPTION 'replica SD-455 should not be flagged as factory';
  END IF;
  IF public.comp_is_factory_sd455('Trans Am-Style, 455-Powered 1973 Pontiac Firebird Coupe 4-Speed'::text, 'Firebird'::text, 'TRANS AM'::text, false) THEN
    RAISE EXCEPTION 'style title should not be factory SD-455';
  END IF;
  IF public.comp_is_factory_sd455('1973 Pontiac Firebird Trans Am 455'::text, 'Firebird Trans Am'::text, NULL::text, false) THEN
    RAISE EXCEPTION 'plain Trans Am 455 is not factory SD-455';
  END IF;

  IF public.replica_style_comp_boost(1, 'bat'::text, '1973 Pontiac Firebird Trans Am 4-Speed 455'::text, 'Firebird Trans Am'::text, NULL::text, '4-speed manual'::text, '2026-10-28'::timestamptz, 49500, 20000, 70000)
     <= public.replica_style_comp_boost(1, 'bat'::text, '400-Powered 1973 Pontiac Firebird Esprit 4-Speed'::text, 'Firebird Esprit'::text, NULL::text, '4-speed'::text, '2025-04-01'::timestamptz, 35000, 20000, 70000) THEN
    RAISE EXCEPTION 'recent in-band TA 455 4-speed should outrank Esprit';
  END IF;
END $$;
