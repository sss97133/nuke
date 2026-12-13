-- Contract for 20261213030300_model_text_vocab_batch1 in a fresh dm_refinement_* database: the fold-key contract first (its stubs, rows and
-- migrations), then these rule rows, then real names from each family against model_text_decode_v1.
\set ON_ERROR_STOP on
\ir test_model_name_fold_key.sql
\ir ../migrations/20261213030300_model_text_vocab_batch1.sql

DO $vocab$
DECLARE r record; got text; n int := 0; v_dupe int;
BEGIN
  IF (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key = 'model_text_token' AND superseded_at IS NULL
        AND cited_on = DATE '2026-12-12' AND model IS NOT NULL) < 155 THEN
    RAISE EXCEPTION 'vocabulary rows missing';
  END IF;
  FOR r IN SELECT * FROM (VALUES
    ('Ferrari','250 GT','250 GT SWB California Spider','250 GT SWB California Spider'),
    ('Ferrari','250 GT','250 gt swb california spider by scaglietti','250 GT SWB California Spider'),
    ('Ferrari','250 GT','250 GT/L','250 GT Lusso'),
    ('Ferrari','250 GT','250 gto berlinetta','250 GTO'),
    ('Ferrari','250 GT','250 GTE 2+2 Series III','250 GTE'),
    ('Ferrari','250 GT','250gt cabriolet series ii','250 GT Cabriolet Series II'),
    ('Ferrari','250 GT','250 GT Coupe','250 GT'),
    ('Ferrari','250 GT','412p berlinetta','412 P'),
    ('Mercedes-Benz','SL','280sl roadster','280SL'),
    ('Mercedes-Benz','SL','190 SL','190 SL'),
    ('Mercedes-Benz','SL','SL55 AMG P30 Performance Package','SL55 AMG'),
    ('Mercedes-Benz','SL','SL65 AMG Black Series','SL65 AMG Black Series'),
    ('Mercedes-Benz','SL','SL500 Silver Arrow','SL500'),
    ('Mercedes-Benz','SL','300SL Roadster','300 SL Roadster'),
    ('Mercedes-Benz','SL','R129 SL','R129 SL'),
    ('Mercedes-Benz','SL','450slc coupe','450SLC'),
    ('Ford','GT','GT Heritage Edition','GT Heritage Edition'),
    ('Ford','GT','GT ’68 Heritage Edition','GT Heritage Edition'),
    ('Ford','GT','GT Carbon Series','GT Carbon Series'),
    ('Ford','GT','GT Coupe','GT'),
    ('Ford','GT','RS 200 Evo','RS200 Evolution'),
    ('Ford','GT','Cortina GT 6-Speed','Cortina GT'),
    ('Shelby','Cobra','427 Cobra','Cobra 427'),
    ('Shelby','Cobra','Cobra 289 Mark II','Cobra 289'),
    ('Shelby','Cobra','427 S/C Cobra','Cobra 427 S/C'),
    ('Shelby','Cobra','Mustang GT500KR Convertible 4-Speed','GT500KR'),
    ('Shelby','Cobra','Mustang GT350H 4-Speed','GT350H'),
    ('Shelby','Cobra','Cobra Csx 4000 Roadster','Cobra CSX4000'),
    ('Shelby','Cobra','Cobra Daytona Coupe','Cobra Daytona Coupe'),
    ('Shelby','Cobra','Cobra Roadster','Cobra'),
    ('Ford','Bronco','Bronco Wildtrak V6 4-Door','Bronco Wildtrak'),
    ('Ford','Bronco','Bronco Ranger XLT 4×4','Bronco Ranger XLT'),
    ('Ford','Bronco','Bronco 302 3-Speed','Bronco'),
    ('Ford','Bronco','Bronco Eddie Bauer 4×4','Bronco Eddie Bauer'),
    ('Ford','Bronco','Bronco by Heritage Bronco','Bronco'),
    ('Ford','Bronco','Bronco Half-Cab Pickup 3-Speed','Bronco Half-Cab'),
    ('Porsche','356','356B Super 90 Roadster','356B'),
    ('Porsche','356','356A 1600S Speedster','356 Speedster'),
    ('Porsche','356','356 SC Cabriolet','356SC'),
    ('Porsche','356','356C Carrera 2 Coupe','356 Carrera'),
    ('Porsche','356','356 Speedster Replica by Vintage Speedsters','356 Replica'),
    ('Porsche','356','Junior 108 Tractor','Porsche-Diesel Tractor'),
    ('Porsche','356','356 Pre-A Coupe','356 Pre-A'),
    ('Chevrolet','Chevelle','CHEVELLE SS 396 CONVERTIBLE','Chevelle SS'),
    ('Chevrolet','Chevelle','Chevelle Malibu Sport Coupe','Chevelle Malibu'),
    ('Chevrolet','Chevelle','Chevelle LS6','Chevelle SS'),
    ('Chevrolet','Chevelle','Chevelle 300 Deluxe Sedan','Chevelle 300'),
    ('Chevrolet','Chevelle','Chevelle Malibu COPO L72 427/425 4-Speed','Chevelle COPO'),
    ('Chevrolet','Chevelle','Chevelle Custom Coupe','Chevelle'),
    ('Dodge','Challenger','Challenger SRT Demon 170','Challenger SRT Demon 170'),
    ('Dodge','Challenger','Challenger SRT Hellcat Redeye Widebody','Challenger SRT Hellcat Redeye'),
    ('Dodge','Challenger','Challenger R T Scat Pack','Challenger R/T Scat Pack'),
    ('Dodge','Challenger','Hemi Challenger R/T','Challenger R/T'),
    ('Dodge','Challenger','Challenger SRT8 392','Challenger SRT8'),
    ('Dodge','Challenger','Challenger T/A','Challenger T/A'),
    ('Dodge','Challenger','Challenger Convertible','Challenger'),
    ('Ferrari','275','275 GTB/4 Alloy','275 GTB/4'),
    ('Ferrari','275','275gtb berlinetta','275 GTB'),
    ('Ferrari','275','275 GTB Alloy Long-Nose','275 GTB'),
    ('Ferrari','275','275 gts by pininfarina','275 GTS'),
    ('Ferrari','275','275 gts/4 alloy nart spyder','275 GTS/4 NART Spider'),
    ('Ferrari','275','250gt lusso berlinetta','250 GT Lusso'),
    ('Toyota','Land Cruiser','FJ-40 Land Cruiser','Land Cruiser FJ-40'),
    ('Toyota','Land Cruiser','Land Cruiser FJ45 Troopy','Land Cruiser FJ45'),
    ('Toyota','Land Cruiser','Land Cruiser HDJ81 VX Limited Turbodiesel','Land Cruiser HDJ81'),
    ('Toyota','Land Cruiser','Land Cruiser Prado TX KZJ95 Turbodiesel','Land Cruiser KZJ95'),
    ('Toyota','Land Cruiser','Land Cruiser','Land Cruiser'),
    ('Toyota','Land Cruiser','Mega Cruiser','Mega Cruiser')
  ) AS v(brand, family, model, sub_model) LOOP
    SELECT x.sub_model INTO got FROM public.model_text_decode_v1(ARRAY[r.brand], ARRAY[r.family], ARRAY[r.model]) x;
    IF got IS DISTINCT FROM r.sub_model THEN
      RAISE EXCEPTION 'model_text_decode_v1: % / % / "%" gave "%", expected "%"', r.brand, r.family, r.model, got, r.sub_model;
    END IF;
    n := n + 1;
  END LOOP;
  RAISE NOTICE 'model_text_vocab_batch1: % cases pass', n;
END $vocab$;

DO $tick$
DECLARE v jsonb;
BEGIN
  -- the chunked tick folds every name, including more than one pass worth
  INSERT INTO public.mv_family_market
  SELECT 'Acme', 'other', NULL, 'model ' || g, 'Model ' || g || CASE WHEN g % 2 = 0 THEN ' 4x4' ELSE '' END, 1, 100 FROM generate_series(1, 2300) g;
  v := public.model_name_decode_tick_v1(10000);
  IF EXISTS (SELECT 1 FROM public.mv_family_market m LEFT JOIN public.model_name_decodes d
               ON d.brand = m.brand AND d.family_key = m.family_key AND d.model_key = m.model_key
              WHERE d.brand IS NULL OR d.model_text <> m.model OR d.rules_version <> public.model_text_rules_version_v1()) THEN
    RAISE EXCEPTION 'chunked tick left names unfolded: %', v;
  END IF;
  IF (SELECT count(*) FROM public.model_name_decodes WHERE brand = 'Acme' AND sub_model ~ '4x4') <> 0 THEN
    RAISE EXCEPTION 'chunked tick mis-aligned names and decodes';
  END IF;
  IF (SELECT sub_model FROM public.model_name_decodes WHERE brand = 'Acme' AND model_key = 'model 2222') <> 'Model 2222' THEN
    RAISE EXCEPTION 'chunked tick wrote the wrong decode to a name';
  END IF;
  IF (public.model_name_decode_tick_v1(10000)->>'decoded')::int <> 0 THEN RAISE EXCEPTION 'second chunked tick re-decoded'; END IF;
  RAISE NOTICE 'chunked tick: ok %', v;
END $tick$;
