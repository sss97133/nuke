-- Contract for model_text_decode_v1 (20261210093100). Read-only: run inside BEGIN READ ONLY ... ROLLBACK.
-- Each case: brand, family, model text -> expected sub_model, trim code, body code, transmission label, badge held.
DO $t$
DECLARE r record; got record; n int := 0;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('Ford','Mustang','Mustang GT Coupe 5-Speed','Mustang GT','GT','COUPE','5-Speed',false),
    ('Ford','Mustang','Mustang Shelby GT500 Carbon Fiber Track Pack','Mustang Shelby GT500','SHELBY_GT500',NULL,NULL,false),
    ('Ford','Mustang','Shelby GT500','Mustang Shelby GT500','SHELBY_GT500',NULL,NULL,false),
    ('Ford','Mustang','Mustang Fastback 5-Speed','Mustang',NULL,'FASTBACK','5-Speed',false),
    ('Ford','Mustang','Mustang Boss 302 Laguna Seca','Mustang Boss 302','BOSS_302',NULL,NULL,false),
    ('Ford','Mustang','Mustang Fastback Shelby Tribute 4-Speed','Mustang · Tribute / clone',NULL,'FASTBACK','4-Speed',true),
    ('Ford','Mustang','Mustang Mach 1 Fastback','Mustang Mach 1','MACH_1','FASTBACK',NULL,false),
    ('Ford','Mustang','Mustang SVT Cobra R','Mustang SVT Cobra R','SVT_COBRA_R',NULL,NULL,false),
    ('Ford','Mustang','Mustang 428 Cobra Jet','Mustang',NULL,NULL,NULL,false),
    ('Porsche','911','911 Carrera 4S Cabriolet 6-Speed','911 Carrera 4S','CARRERA_4S','CONVERTIBLE','6-Speed',false),
    ('Porsche','911','911 Turbo S Coupe','911 Turbo S','TURBO_S','COUPE',NULL,false),
    ('Porsche','911','911SC Targa','911 SC','SC','TARGA',NULL,false),
    ('Porsche','911','911 Carrera 3.2 Coupe','911 Carrera','CARRERA','COUPE',NULL,false),
    ('Porsche','911','911 GT3 RS Weissach','911 GT3 RS','GT3_RS',NULL,NULL,false),
    ('Porsche','911','911 2.4 S','911 S','S',NULL,NULL,false),
    ('Chevrolet','Corvette','Corvette Z06 Coupe 3LZ Z07 7-Speed','Corvette Z06','Z06','COUPE','7-Speed',false),
    ('Chevrolet','Corvette','Corvette Convertible L79 327/350 4-Speed','Corvette',NULL,'CONVERTIBLE','4-Speed',false),
    ('Chevrolet','Camaro','CAMARO Z/28 2 DOOR COUPE','Camaro Z/28','Z28','COUPE',NULL,false),
    ('Chevrolet','Camaro','Camaro RS/SS Convertible','Camaro RS/SS','RS_SS','CONVERTIBLE',NULL,false),
    ('Chevrolet','Camaro','Camaro Z28 IROC-Z','Camaro IROC-Z','IROC_Z',NULL,NULL,false),
    ('Chevrolet','Bel Air','Bel Air 2-Door Hardtop','Bel Air',NULL,'HARDTOP',NULL,false),
    ('Ford','Custom','Custom','Custom',NULL,NULL,NULL,false)
  ) AS v(brand, family, model, sub_model, trim_code, body_code, trans_label, held) LOOP
    SELECT x.sub_model, x.slots #>> '{trim,code}' AS trim_code, x.slots #>> '{body,code}' AS body_code,
           x.slots #>> '{transmission,label}' AS trans_label, x.badge_held_by IS NOT NULL AS held
      INTO got FROM public.model_text_decode_v1(ARRAY[r.brand], ARRAY[r.family], ARRAY[r.model]) x;
    IF got.sub_model IS DISTINCT FROM r.sub_model
       OR (CASE WHEN got.held THEN NULL ELSE got.trim_code END) IS DISTINCT FROM r.trim_code
       OR got.body_code IS DISTINCT FROM r.body_code
       OR (r.trans_label IS NOT NULL AND got.trans_label IS DISTINCT FROM r.trans_label)
       OR got.held IS DISTINCT FROM r.held THEN
      RAISE EXCEPTION 'model_text_decode_v1: % / % / "%" gave sub_model=% trim=% body=% trans=% held=%; expected % % % % %',
        r.brand, r.family, r.model, got.sub_model, got.trim_code, got.body_code, got.trans_label, got.held,
        r.sub_model, r.trim_code, r.body_code, r.trans_label, r.held;
    END IF;
    n := n + 1;
  END LOOP;
  RAISE NOTICE 'model_text_decode_v1: % cases pass', n;
END $t$;
