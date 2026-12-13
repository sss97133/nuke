-- Model-text decode (20261210093100): keyed sub-model, trim badge, body, transmission, engine and edition tokens read
-- from the model string by cited rule rows, folded at name grain for the family market map.
--
-- WHY. The family map groups vehicles by the raw model string. Measured 2026-12-10 (mv_family_market, names with a sale):
-- Ford Mustang 1,377 names, Chevrolet Corvette 1,371, Chevrolet Camaro 776, Porsche 911 1,809, because body, transmission,
-- engine and package words ride in the model text ("Mustang GT Coupe 5-Speed", "911 Carrera Cabriolet 6-Speed"). The
-- Mustang trim axis read 97.9% "Base / Unbadged" because badges sit in the text and nothing keys them.
--
-- ROWS.
--  1. vehicle_decode_rules, rule_key 'model_text_token' (the existing cited decode-rule table; web_reference like every
--     live row). One row per token; make + model (family) narrow it (both NULL = every make). qualifiers: slot (trim,
--     body, transmission, engine, edition, option, generation, presentation), pattern (POSIX ARE over the lower-cased,
--     space-collapsed model text), priority, holds_badge (a tribute / clone / replica word: the badge beside it is not
--     keyed), label_case (label taken from the matched text). value: label. Mustang, Corvette, Camaro and 911 carry
--     curated trim vocabularies; body, transmission, engine, presentation and edition tokens are generic (every make).
--  2. model_text_decode_v1(brands, families, models): the decoder. Rule-major regex pass (each compiled pattern runs over
--     the whole batch), overlapping matches resolved longest first, then family rule over make rule over generic, then
--     priority; one token per slot. The matched text is the witness; rule_id keys the rule row.
--  3. model_name_decodes: the fold, one row per mv_family_market name (brand, family_key, model_key), typed slot columns
--     with rule FK and matched text, sub_model (the keyed name the map groups on) and rules_version. A curated family's
--     sub_model is family + badge ("Mustang Shelby GT500"); any other family's is the name with its body / transmission /
--     engine / presentation / edition / option tokens removed ("Bel Air 2-Door Hardtop" -> "Bel Air"), never removing a
--     word that is part of the family name.
--  4. model_name_decode_tick_v1(limit): the scheduled writer (cron model-name-decode, every 3 minutes). Decodes names with
--     no fold row, a changed model string or an older rules_version; curated families first. It writes only
--     model_name_decodes. vehicles.model is never edited (it is the witness).
--  5. model_fold_logic_key leaves model_text_token rows out of its rule hash: the model fold does not read them, so adding
--     them does not re-queue its Pontiac scope.
-- Identity guards (rows in the existing rule tables, applied by their existing writers):
--  6. canonical_models windows: the four null-year Chevrolet Corvette rows take year_start 1953 and series Corvette (the
--     family's CHEVROLET row already says 1953); Porsche 911 takes year_start 1964. mv_family_market keeps a model year
--     outside the window out of the family (after its daily refresh).
--  7. canonical_make_model_rules: Ford-texted "Mustang Pony / Colt / Bronco / Stallion / Thoroughbred / Trail Machine /
--     scooter" dated up to 1963 is the Gladden Mustang motorcycle (canonical make MUSTANG GLADDEN); applied now to the rows
--     it names through resync_vehicle_canonical_make (each change kept in superseded_rows).
--  8. listing_kind_rules: a specification sheet or dealer sales album is a non-vehicle item; the rows it names now are set
--     through correct_vehicle_sale_provenance_batch with the rule as source.
-- Not done here: vehicles.trim / body_style / transmission are not written (no sanctioned writer takes those fields).
-- Revert: supabase/sql/revert_20261210093100_model_text_decode.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- ── 1. rule rows ─────────────────────────────────────────────────────────────────────────────────────────────────────
INSERT INTO public.vehicle_decode_rules (rule_key, make, model, code, qualifiers, value, citation_class, citation_url,
                                         citation_title, citation_locator, cited_on)
SELECT 'model_text_token', r.make, r.model, r.code,
       jsonb_build_object('slot', r.slot, 'pattern', r.pattern, 'priority', r.priority) || r.flags::jsonb,
       jsonb_build_object('label', r.label),
       'web_reference', r.citation_url,
       'Wikipedia: ' || replace(substring(r.citation_url from '/wiki/(.*)$'), '_', ' '),
       'model-text token vocabulary (' || r.slot || ')', DATE '2026-12-10'
FROM (VALUES
-- make, family, slot, code, label, pattern (POSIX ARE over the lower-cased, space-collapsed model text), priority, flags, citation
-- ── generic: body style ──
(NULL,NULL,'body','COUPE','Coupe','\m(?:2[- ]?door |sport |business |club )?coup[eé]\M',10,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
(NULL,NULL,'body','FASTBACK','Fastback','\mfastback\M|\msports ?roof\M|\m2\+2\M',10,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
(NULL,NULL,'body','CONVERTIBLE','Convertible','\m(?:2[- ]?door )?(?:convertible|cabriolet|cabrio|drop ?top|rag ?top|volante|drophead(?: coup[eé])?)\M',10,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
(NULL,NULL,'body','HARDTOP','Hardtop','\m(?:[24][- ]?door )?hard ?top\M|\mnotchback\M',10,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
(NULL,NULL,'body','ROADSTER','Roadster','\mroadster\M',10,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
(NULL,NULL,'body','TARGA','Targa','\mtarga\M|\mt-?tops?\M',10,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
(NULL,NULL,'body','SEDAN','Sedan','\m(?:4[- ]?door )?sedan\M|\m4[- ]?door\M',10,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
(NULL,NULL,'body','WAGON','Wagon','\m(?:station )?wagon\M|\mshooting brake\M',10,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
(NULL,NULL,'body','HATCHBACK','Hatchback','\mhatchback\M|\mliftback\M',10,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
(NULL,NULL,'body','TWO_DOOR','2-Door','\m2[- ]?door\M',5,'{}','https://en.wikipedia.org/wiki/Car_body_style'),
-- ── generic: transmission ──
(NULL,NULL,'transmission','SPEEDS','N-Speed','\m[3-9][- ]?(?:speed|spd)(?: (?:manual|automatic|auto|dct|pdk))?\M',10,'{"label_case":"initcap"}','https://en.wikipedia.org/wiki/Manual_transmission'),
(NULL,NULL,'transmission','MANUAL','Manual','\mmanual\M',8,'{}','https://en.wikipedia.org/wiki/Manual_transmission'),
(NULL,NULL,'transmission','AUTOMATIC','Automatic','\mautomatic\M|\mauto\M',8,'{}','https://en.wikipedia.org/wiki/Automatic_transmission'),
(NULL,NULL,'transmission','NAMED_GEARBOX','Gearbox','\mpowerglide\M|\mturbo[- ]?hydra-?matic(?: [0-9]{3})?\M|\mth[- ]?[34]00\M|\mcruise-?o-?matic\M|\mmuncie(?: m-?2[012])?\M|\mtremec(?: t-?56| tko(?:[- ]?[0-9]{3})?)?\M|\mt-?56\M|\mtop ?loader\M|\mtiptronic(?: s)?\M|\mpdk\M|\msportomatic\M|\mg50\M',10,'{"label_case":"initcap"}','https://en.wikipedia.org/wiki/Manual_transmission'),
-- ── generic: engine as stated ──
(NULL,NULL,'engine','LITERS','Displacement','\m[1-9]\.[0-9](?: ?l(?:iter|itre)?)?(?![.0-9])',10,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Engine_displacement'),
(NULL,NULL,'engine','CID','Displacement','\m[1-5][0-9]{2} ?(?:ci|cid|c\.i\.d?\.?|cu\.? ?in\.?|cubic[- ]inch(?:es)?)(?![a-z])',10,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Engine_displacement'),
(NULL,NULL,'engine','CID_HP','Displacement / hp','\m[2-5][0-9]{2}/[1-6][0-9]{2}(?: ?hp)?\M',10,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Engine_displacement'),
(NULL,NULL,'engine','CID_V8','V8','\m[2-5][0-9]{2} ?v-?8\M',10,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Engine_displacement'),
(NULL,NULL,'engine','CYLINDERS','Cylinders','\mv-?(?:6|8|10|12)\M',5,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Engine_displacement'),
(NULL,NULL,'engine','LETTER_CODE','Engine code','\m[a-z][- ]code\M',10,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Engine_displacement'),
-- ── generic: presentation (a badge beside tribute / clone / replica is not keyed) ──
(NULL,NULL,'presentation','CUSTOM','Custom','\mcustom(?:ized)?\M',8,'{}','https://en.wikipedia.org/wiki/Restomod'),
(NULL,NULL,'presentation','RESTOMOD','Restomod','\mresto-?mod\M',10,'{}','https://en.wikipedia.org/wiki/Restomod'),
(NULL,NULL,'presentation','PRO_TOURING','Pro Touring','\mpro[- ]?touring\M',10,'{}','https://en.wikipedia.org/wiki/Restomod'),
(NULL,NULL,'presentation','MODIFIED','Modified','\mmodified\M|\m(?:slant[- ]?nose |wide[- ]?body |backdate |targa |cabriolet |speedster )?conversion\M',8,'{}','https://en.wikipedia.org/wiki/Restomod'),
(NULL,NULL,'presentation','PROJECT','Project','\mproject\M',8,'{}','https://en.wikipedia.org/wiki/Restomod'),
(NULL,NULL,'presentation','RACE_CAR','Race car','\m(?:vintage |historic )?race ?car\M|\mracer\M',10,'{}','https://en.wikipedia.org/wiki/Restomod'),
(NULL,NULL,'presentation','TRIBUTE','Tribute / clone','\mtribute\M|\mclone\M|\mreplica\M|\mre-?creation\M|\m(?:style|look[- ]?alike)\M',12,'{"holds_badge":true}','https://en.wikipedia.org/wiki/Restomod'),
-- ── generic: editions and packages ──
(NULL,NULL,'edition','ANNIVERSARY','Anniversary edition','\m(?:[0-9]{2,3}(?:th|st|nd|rd) |silver |diamond |golden )?anniversary(?: edition)?\M',10,'{"label_case":"initcap"}','https://en.wikipedia.org/wiki/Special_edition'),
(NULL,NULL,'edition','PACE_CAR','Pace Car','\m(?:indy(?: 500)? )?pace car(?: edition| replica)?\M',10,'{}','https://en.wikipedia.org/wiki/Special_edition'),
(NULL,NULL,'edition','NAMED_EDITION','Edition','\m(?:collector(?:''?s)?|limited|special|commemorative|launch|heritage|final|signature|anniversary) edition\M|\mcommemorative\M',10,'{"label_case":"initcap"}','https://en.wikipedia.org/wiki/Special_edition'),
(NULL,NULL,'edition','PACKAGE','Package','\m(?:carbon fiber )?track pack(?:age)?\M|\mperformance pack(?:age)?(?: [0-9])?\M|\mhandling pack(?:age)?\M|\mappearance pack(?:age)?\M',10,'{"label_case":"initcap"}','https://en.wikipedia.org/wiki/Special_edition'),
(NULL,NULL,'edition','PREMIUM','Premium','\mpremium\M',4,'{}','https://en.wikipedia.org/wiki/Special_edition'),
-- ── Ford Mustang ──
('Ford','Mustang','trim','SHELBY_GT500KR','Shelby GT500KR','\m(?:shelby )?gt ?-?500 ?kr\M',50,'{}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Ford','Mustang','trim','SHELBY_GT500','Shelby GT500','\m(?:shelby )?gt ?-?500\M',50,'{}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Ford','Mustang','trim','SHELBY_GT350R','Shelby GT350R','\m(?:shelby )?gt ?-?350 ?r\M',50,'{}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Ford','Mustang','trim','SHELBY_GT350H','Shelby GT350H','\m(?:shelby )?gt ?-?350 ?h\M',50,'{}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Ford','Mustang','trim','SHELBY_GT350','Shelby GT350','\m(?:shelby )?gt ?-?350\M',50,'{}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Ford','Mustang','trim','SHELBY_SUPER_SNAKE','Shelby Super Snake','\m(?:shelby )?super ?snake\M',50,'{}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Ford','Mustang','trim','SHELBY_GT_H','Shelby GT-H','\mshelby gt-h\M',50,'{}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Ford','Mustang','trim','SHELBY_GT','Shelby GT','\mshelby gt\M',46,'{}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Ford','Mustang','trim','SHELBY','Shelby','\mshelby\M',44,'{}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Ford','Mustang','trim','BOSS_302','Boss 302','\mboss ?302(?:s|r1?)?\M',50,'{}','https://en.wikipedia.org/wiki/Boss_302_Mustang'),
('Ford','Mustang','trim','BOSS_351','Boss 351','\mboss ?351\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','BOSS_429','Boss 429','\mboss ?429\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','MACH_1','Mach 1','\mmach ?-?(?:1|i|one)\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang_Mach_1'),
('Ford','Mustang','trim','SVT_COBRA_R','SVT Cobra R','\m(?:svt )?cobra ?r\M',50,'{}','https://en.wikipedia.org/wiki/SVT_Cobra'),
('Ford','Mustang','trim','COBRA_II','Cobra II','\mcobra ii\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang_(second_generation)'),
('Ford','Mustang','trim','KING_COBRA','King Cobra','\mking cobra\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang_(second_generation)'),
('Ford','Mustang','trim','SVT_COBRA','SVT Cobra','\m(?:svt )?cobra(?: svt)?\M',45,'{}','https://en.wikipedia.org/wiki/SVT_Cobra'),
('Ford','Mustang','trim','BULLITT','Bullitt','\mbullitt\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','SVO','SVO','\msvo\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang_SVO'),
('Ford','Mustang','trim','CALIFORNIA_SPECIAL','California Special','\mgt/cs\M|\mcalifornia special\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','HIGH_COUNTRY_SPECIAL','High Country Special','\mhigh country special\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','GRANDE','Grande','\mgrand[eé]\M',45,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','GHIA','Ghia','\mghia\M',45,'{}','https://en.wikipedia.org/wiki/Ford_Mustang_(second_generation)'),
('Ford','Mustang','trim','DARK_HORSE','Dark Horse','\mdark horse\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','SALEEN','Saleen','\msaleen(?: s[0-9]{3}(?:[- ]?[a-z]+)?)?\M',45,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','ROUSH','Roush','\mroush(?: stage ?[0-9])?\M',45,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','LX','LX','\mlx\M',40,'{}','https://en.wikipedia.org/wiki/Ford_Mustang_(third_generation)'),
('Ford','Mustang','trim','ECOBOOST','EcoBoost','\mecoboost\M',35,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','trim','GT','GT','\mgt\M',40,'{}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','engine','COBRA_JET','Cobra Jet','\m(?:42[89] )?(?:super )?cobra ?jet\M',55,'{}','https://en.wikipedia.org/wiki/Ford_FE_engine'),
('Ford','Mustang','engine','CID','Displacement','\m(?:260|289|302|351|390|427|428|429)(?: ?hi-?po| v-?8)?\M',20,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Ford_Mustang'),
('Ford','Mustang','generation','MUSTANG_II','Mustang II','\mmustang ii\M',30,'{}','https://en.wikipedia.org/wiki/Ford_Mustang_(second_generation)'),
('Ford','Mustang','edition','TERMINATOR','Terminator','\mterminator\M',30,'{}','https://en.wikipedia.org/wiki/SVT_Cobra'),
-- ── Chevrolet Corvette ──
('Chevrolet','Corvette','trim','ZR1','ZR1','\mzr-?1\M',50,'{}','https://en.wikipedia.org/wiki/Chevrolet_Corvette'),
('Chevrolet','Corvette','trim','Z06','Z06','\mz-?06\M',50,'{}','https://en.wikipedia.org/wiki/Corvette_Z06'),
('Chevrolet','Corvette','trim','GRAND_SPORT','Grand Sport','\mgrand sport\M',50,'{}','https://en.wikipedia.org/wiki/Chevrolet_Corvette'),
('Chevrolet','Corvette','trim','E_RAY','E-Ray','\me-?ray\M',50,'{}','https://en.wikipedia.org/wiki/Chevrolet_Corvette'),
('Chevrolet','Corvette','trim','STINGRAY','Stingray','\msting ?ray\M',40,'{}','https://en.wikipedia.org/wiki/Chevrolet_Corvette'),
('Chevrolet','Corvette','trim','CALLAWAY','Callaway','\mcallaway(?: twin turbo| sledgehammer| c[0-9]+)?\M',45,'{}','https://en.wikipedia.org/wiki/Chevrolet_Corvette'),
('Chevrolet','Corvette','generation','GENERATION','Generation','\mc[1-8]\M',30,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Chevrolet_Corvette'),
('Chevrolet','Corvette','edition','SPLIT_WINDOW','Split-Window','\msplit[- ]?window\M',40,'{}','https://en.wikipedia.org/wiki/Chevrolet_Corvette_(C2)'),
('Chevrolet','Corvette','engine','FUEL_INJECTION','Fuel injection','\mfuel[- ]injected\M|\mfuel[- ]injection\M|\mfuelie\M|\mfi\M',30,'{}','https://en.wikipedia.org/wiki/Chevrolet_Corvette'),
('Chevrolet',NULL,'engine','RPO_ENGINE','Engine RPO','\ml[0-9]{2}\M|\mlt[1-6]\M|\mls[0-9]\M|\mlt5\M|\mlz[0-9]\M',25,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Chevrolet_small-block_engine'),
('Chevrolet','Corvette','option','PACKAGE_RPO','Option','\m[1-3]l[tz]\M|\mz51\M|\mz07\M|\mztk\M|\m3zr\M|\m[1-3]zr\M',30,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Chevrolet_Corvette'),
('Chevrolet','Corvette','engine','CID','Displacement','\m(?:283|327|350|396|427|454)\M',20,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Chevrolet_Corvette'),
-- ── Chevrolet Camaro ──
('Chevrolet','Camaro','trim','IROC_Z','IROC-Z','\miroc(?:[- ]?z)?(?: ?28)?\M',55,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro_(third_generation)'),
('Chevrolet','Camaro','trim','ZL1','ZL1','\mzl-?1\M',55,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
('Chevrolet','Camaro','trim','COPO','COPO','\mcopo\M',55,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
('Chevrolet','Camaro','trim','YENKO','Yenko','\myenko(?:/sc)?\M',55,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
('Chevrolet','Camaro','trim','Z28','Z/28','\mz ?/? ?-?28\M',50,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro_Z28'),
('Chevrolet','Camaro','trim','RS_SS','RS/SS','\mrs ?/ ?ss\M|\mss ?/ ?rs\M',52,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
('Chevrolet','Camaro','trim','SS','SS','\mss\M',50,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
('Chevrolet','Camaro','trim','LT1','LT1','\mlt1\M',45,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
('Chevrolet','Camaro','trim','BERLINETTA','Berlinetta','\mberlinetta\M',45,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro_(second_generation)'),
('Chevrolet','Camaro','trim','TYPE_LT','Type LT','\mtype lt\M',45,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro_(second_generation)'),
('Chevrolet','Camaro','trim','RS','RS','\mrs\M|\mrally sport\M',40,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
('Chevrolet','Camaro','trim','LT','LT','\m[123]?lt\M',30,'{}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
('Chevrolet','Camaro','option','PACKAGE_RPO','Option','\m1le\M',30,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
('Chevrolet','Camaro','engine','CID','Displacement','\m(?:302|307|327|350|396|427)\M',20,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Chevrolet_Camaro'),
-- ── Porsche 911 ──
('Porsche','911','trim','TURBO_S','Turbo S','\mturbo s\M',50,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','TURBO','Turbo','\mturbo\M',45,'{}','https://en.wikipedia.org/wiki/Porsche_930'),
('Porsche','911','edition','TURBO_LOOK','Turbo Look','\mturbo look\M|\mm491\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','GT3_RS','GT3 RS','\mgt3 ?rs(?: 4\.0)?\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911_GT3'),
('Porsche','911','trim','GT3_TOURING','GT3 Touring','\mgt3 touring\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911_GT3'),
('Porsche','911','trim','GT3_CUP','GT3 Cup','\mgt3 cup\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911_GT3'),
('Porsche','911','trim','GT3','GT3','\mgt3\M',50,'{}','https://en.wikipedia.org/wiki/Porsche_911_GT3'),
('Porsche','911','trim','GT2_RS','GT2 RS','\mgt2 ?rs\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','GT2','GT2','\mgt2\M',50,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','CARRERA_4_GTS','Carrera 4 GTS','\mcarrera 4 ?gts\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','CARRERA_GTS','Carrera GTS','\mcarrera gts\M|\mgts\M',52,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','CARRERA_4S','Carrera 4S','\mcarrera 4 ?s\M|\mc4s\M',52,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','CARRERA_S','Carrera S','\mcarrera s\M|\mc2s\M',52,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','CARRERA_4','Carrera 4','\mcarrera 4(?![.0-9])|\mc4\M',50,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','CARRERA_2','Carrera 2','\mcarrera 2(?![.0-9])|\mc2\M',50,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','CARRERA_T','Carrera T','\mcarrera t\M',52,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','CARRERA_RS','Carrera RS','\mcarrera rs\M|\mrs 2\.7\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','CARRERA','Carrera','\mcarrera\M',40,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','TARGA_4_GTS','Targa 4 GTS','\mtarga 4 ?gts\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','TARGA_4S','Targa 4S','\mtarga 4 ?s\M',52,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','TARGA_4','Targa 4','\mtarga 4(?![.0-9])',50,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','SC','SC','\m(?:911 ?)?sc\M',45,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','S','S','\m911 ?(?:[0-9]\.[0-9] )?s\M',45,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','T','T','\m911 ?(?:[0-9]\.[0-9] )?t\M',45,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','E','E','\m911 ?(?:[0-9]\.[0-9] )?e\M',45,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','L','L','\m911 ?(?:[0-9]\.[0-9] )?l\M',45,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','R','R','\m911 ?(?:[0-9]\.[0-9] )?r\M',45,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','RS_AMERICA','RS America','\mrs america\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','edition','TRIBUTE_TO_CARRERA_RS','Tribute to Carrera RS package','\mtribute to (?:the )?carrera rs(?: package)?\M',60,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','SPEEDSTER','Speedster','\mspeedster\M',50,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','SPORT_CLASSIC','Sport Classic','\msport classic\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','DAKAR','Dakar','\mdakar\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','trim','S_T','S/T','\ms/t\M',55,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','edition','CLUB_SPORT','Club Sport','\mclub ?sport\M',40,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','edition','WEISSACH','Weissach','\mweissach(?: package)?\M',40,'{}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','911','generation','GENERATION','Generation','\m(?:901|930|964|993|996|997|991|992)(?:\.[12])?\M|\mg[- ]?(?:model|series)\M|\mlong[- ]?hood\M|\mimpact bumper\M',30,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Porsche_911')
) AS r(make, model, slot, code, label, pattern, priority, flags, citation_url)

WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules d
                   WHERE d.rule_key = 'model_text_token' AND d.superseded_at IS NULL
                     AND d.make IS NOT DISTINCT FROM r.make AND d.model IS NOT DISTINCT FROM r.model AND d.code = r.code);

-- ── 5. the model fold does not read model-text tokens ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.model_fold_logic_key()
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select md5(coalesce((select string_agg(p.oid::regprocedure::text || ':' || md5(p.prosrc), ',' order by p.oid::regprocedure::text)
                         from pg_proc p
                        where p.pronamespace = 'public'::regnamespace
                          and (p.proname ~ '^(text_code_decode_v|text_code_matches_v|text_spec_matches_v|text_rpo_known_v)[0-9]+$'
                               or p.proname in ('data_set_candidates_v1','data_set_code_candidates_v1','data_set_basis_live',
                                                'data_set_membership_plan_v1','observation_is_public','model_fold_invalidate_readings'))), '')
          || '|' || coalesce(public.model_fold_config() ->> 'decoder', '')
          -- model_text_decode_v1 (20261210093100): model-text token rows are read by the name decoder, not by the fold
          || '|' || coalesce((select md5(string_agg(r.id::text || ':' || coalesce(r.superseded_at::text, ''), ',' order by r.id))
                                from public.vehicle_decode_rules r where r.rule_key <> 'model_text_token'), '')
          -- data_set_claim_role_witnesses_v1: the claim-role and item-kind rule rows
          || '|' || coalesce((select md5(string_agg(row(c.*)::text, ',' order by c.role, c.field, c.item_key)) from public.vehicle_facet_claim_roles c), '')
          || '|' || coalesce((select md5(string_agg(row(k.*)::text, ',' order by k.item_key)) from public.data_set_item_kinds k), '')
          -- polarity_rules_in_logic_key_v1
          || '|' || coalesce((select md5(string_agg(row(p.*)::text, ',' order by p.rule_key)) from public.code_reading_polarity_rules p), ''))
$function$;

-- ── 2. decoder ───────────────────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.model_text_rules_version_v1()
 RETURNS text LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
  SELECT md5(coalesce(string_agg(d.id::text || ':' || d.qualifiers::text || ':' || d.value::text || ':'
                                 || coalesce(d.make, '') || ':' || coalesce(d.model, ''), ',' ORDER BY d.id), ''))
    FROM public.vehicle_decode_rules d WHERE d.rule_key = 'model_text_token' AND d.superseded_at IS NULL
$function$;

-- Blank the given spans (1-based positions and lengths) of a string, then tidy what is left.
CREATE OR REPLACE FUNCTION public.model_text_strip_spans_v1(p_text text, p_pos integer[], p_len integer[])
 RETURNS text LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path TO 'pg_temp' AS $function$
DECLARE t text := coalesce(p_text, ''); i int;
BEGIN
  FOR i IN 1 .. coalesce(array_length(p_pos, 1), 0) LOOP
    IF p_pos[i] >= 1 AND p_len[i] >= 1 THEN
      t := overlay(t PLACING repeat(' ', p_len[i]) FROM p_pos[i] FOR p_len[i]);
    END IF;
  END LOOP;
  t := regexp_replace(t, '\s+', ' ', 'g');
  t := regexp_replace(t, '(^|\s)(w/|with|and|&|-|/|,|\+)(?=\s|$)', ' ', 'gi');
  t := regexp_replace(t, '\s+', ' ', 'g');
  t := regexp_replace(t, '^[\s\-/,&+.]+|[\s\-/,&+]+$', '', 'g');
  RETURN nullif(btrim(t), '');
END $function$;

CREATE OR REPLACE FUNCTION public.model_text_decode_v1(p_brand text[], p_family text[], p_model text[])
 RETURNS TABLE(ord integer, sub_model text, sub_model_key text, curated boolean, badge_held_by text, residual text, slots jsonb)
 LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
  WITH n AS MATERIALIZED (
    SELECT i AS ord, p_brand[i] AS brand, p_family[i] AS family,
           regexp_replace(btrim(coalesce(p_model[i], '')), '\s+', ' ', 'g') AS o
      FROM generate_subscripts(p_model, 1) i),
  n2 AS MATERIALIZED (SELECT n.*, lower(n.o) AS l, lower(coalesce(n.family, '')) AS fam_l FROM n),
  r AS MATERIALIZED (
    SELECT d.id, d.make, d.model AS fam, d.code, d.qualifiers ->> 'slot' AS slot, d.qualifiers ->> 'pattern' AS pattern,
           coalesce((d.qualifiers ->> 'priority')::int, 0) AS priority,
           coalesce((d.qualifiers ->> 'holds_badge')::boolean, false) AS holds_badge,
           d.qualifiers ->> 'label_case' AS label_case, d.value ->> 'label' AS label,
           CASE WHEN d.model IS NOT NULL THEN 2 WHEN d.make IS NOT NULL THEN 1 ELSE 0 END AS spec
      FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'model_text_token' AND d.superseded_at IS NULL),
  cur AS MATERIALIZED (
    SELECT DISTINCT lower(r.make) AS mk, lower(r.fam) AS fm FROM r WHERE r.slot = 'trim' AND r.fam IS NOT NULL AND r.make IS NOT NULL),
  -- rule-major: one compiled pattern runs over the whole batch before the next
  c AS MATERIALIZED (
    SELECT x.ord, r.id AS rule_id, r.slot, r.code, r.priority, r.spec, r.holds_badge,
           CASE r.label_case WHEN 'upper' THEN upper(x.m) WHEN 'initcap' THEN initcap(x.m) ELSE r.label END AS label,
           x.m, x.pos, length(x.m) AS len
      FROM r CROSS JOIN LATERAL (
        SELECT n2.ord, regexp_substr(n2.l, r.pattern) AS m, regexp_instr(n2.l, r.pattern) AS pos
          FROM n2
         WHERE (r.make IS NULL OR lower(r.make) = lower(n2.brand)) AND (r.fam IS NULL OR lower(r.fam) = n2.fam_l)
           AND n2.l ~ r.pattern) x
     WHERE coalesce(x.m, '') <> ''),
  -- a match survives unless an overlapping match is longer, or as long and more specific, or of higher priority
  s AS MATERIALIZED (
    SELECT c.* FROM c
     WHERE NOT EXISTS (SELECT 1 FROM c c2 WHERE c2.ord = c.ord AND c2.rule_id <> c.rule_id
                         AND c2.pos < c.pos + c.len AND c.pos < c2.pos + c2.len
                         AND (c2.len, c2.spec, c2.priority, c2.rule_id::text) > (c.len, c.spec, c.priority, c.rule_id::text))),
  best AS MATERIALIZED (
    SELECT DISTINCT ON (s.ord, s.slot) s.* FROM s ORDER BY s.ord, s.slot, s.spec DESC, s.priority DESC, s.len DESC, s.rule_id),
  bagg AS (
    SELECT b.ord,
           max(b.label) FILTER (WHERE b.slot = 'trim') AS trim_label,
           max(b.m) FILTER (WHERE b.slot = 'presentation' AND b.holds_badge) AS held,
           jsonb_object_agg(b.slot, jsonb_build_object('code', b.code, 'label', b.label, 'match', b.m, 'pos', b.pos,
                                                       'rule_id', b.rule_id)) AS slots
      FROM best b GROUP BY b.ord),
  sagg AS (
    SELECT s.ord,
           array_agg(s.pos ORDER BY s.pos DESC) FILTER (WHERE s.slot IN ('body','transmission','engine','presentation','edition','option')
                                                          AND position(s.m IN n2.fam_l) = 0) AS strip_pos,
           array_agg(s.len ORDER BY s.pos DESC) FILTER (WHERE s.slot IN ('body','transmission','engine','presentation','edition','option')
                                                          AND position(s.m IN n2.fam_l) = 0) AS strip_len,
           array_agg(s.pos ORDER BY s.pos DESC) AS all_pos,
           array_agg(s.len ORDER BY s.pos DESC) AS all_len
      FROM s JOIN n2 ON n2.ord = s.ord GROUP BY s.ord),
  per AS (
    SELECT n2.ord, n2.o, n2.l, n2.family, n2.fam_l,
           EXISTS (SELECT 1 FROM cur WHERE cur.mk = lower(n2.brand) AND cur.fm = n2.fam_l) AS curated,
           bagg.trim_label, bagg.held, bagg.slots, sagg.strip_pos, sagg.strip_len, sagg.all_pos, sagg.all_len
      FROM n2 LEFT JOIN bagg ON bagg.ord = n2.ord LEFT JOIN sagg ON sagg.ord = n2.ord),
  shaped AS (
    SELECT per.*,
           CASE WHEN per.curated THEN
                  CASE WHEN per.held IS NOT NULL AND per.trim_label IS NOT NULL THEN per.family || ' · Tribute / clone'
                       ELSE per.family || coalesce(' ' || per.trim_label, '') END
                ELSE coalesce(public.model_text_strip_spans_v1(per.o, per.strip_pos, per.strip_len), per.family, per.o) END AS sub_model,
           -- what no rule read: the text minus every accepted token and the family's own name
           public.model_text_strip_spans_v1(
             CASE WHEN per.fam_l <> '' AND position(per.fam_l IN per.l) > 0
                  THEN overlay(per.l PLACING repeat(' ', length(per.fam_l)) FROM position(per.fam_l IN per.l) FOR length(per.fam_l))
                  ELSE per.l END,
             per.all_pos, per.all_len) AS residual
      FROM per)
  SELECT shaped.ord, shaped.sub_model,
         btrim(regexp_replace(lower(shaped.sub_model), '[^[:alnum:]]+', ' ', 'g')) AS sub_model_key,
         shaped.curated,
         CASE WHEN shaped.trim_label IS NOT NULL THEN shaped.held END AS badge_held_by,
         shaped.residual, coalesce(shaped.slots, '{}'::jsonb)
    FROM shaped
$function$;

COMMENT ON FUNCTION public.model_text_decode_v1(text[], text[], text[]) IS
  'model_text_decode_v1 (20261210093100): decodes model strings into keyed tokens by the vehicle_decode_rules rows with '
  'rule_key model_text_token. One row per input position: sub_model (the keyed name), curated (the family has a trim '
  'vocabulary), badge_held_by (the tribute / clone word that kept a badge from being keyed), residual (text no rule read) '
  'and slots {slot: {code, label, match, pos, rule_id}}.';

-- ── 3. the name-grain fold ───────────────────────────────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.model_name_decodes (
  brand text NOT NULL,
  family_key text NOT NULL,
  model_key text NOT NULL,
  family text,
  model_text text NOT NULL,
  sub_model text NOT NULL,
  sub_model_key text NOT NULL,
  curated boolean NOT NULL,
  trim_code text, trim_label text, trim_match text,
  trim_rule_id uuid REFERENCES public.vehicle_decode_rules(id),
  badge_held_by text,
  body_code text, body_label text, body_match text,
  body_rule_id uuid REFERENCES public.vehicle_decode_rules(id),
  transmission_code text, transmission_label text, transmission_match text,
  transmission_rule_id uuid REFERENCES public.vehicle_decode_rules(id),
  engine_code text, engine_label text, engine_match text,
  engine_rule_id uuid REFERENCES public.vehicle_decode_rules(id),
  edition_code text, edition_label text, edition_match text,
  edition_rule_id uuid REFERENCES public.vehicle_decode_rules(id),
  option_code text, option_label text, option_match text,
  option_rule_id uuid REFERENCES public.vehicle_decode_rules(id),
  generation_code text, generation_label text, generation_match text,
  generation_rule_id uuid REFERENCES public.vehicle_decode_rules(id),
  presentation_code text, presentation_label text, presentation_match text,
  presentation_rule_id uuid REFERENCES public.vehicle_decode_rules(id),
  residual text,
  rules_version text NOT NULL,
  decoded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (brand, family_key, model_key));
CREATE INDEX IF NOT EXISTS model_name_decodes_sub_model ON public.model_name_decodes (lower(brand), sub_model_key);
ALTER TABLE public.model_name_decodes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS model_name_decodes_public_read ON public.model_name_decodes;
CREATE POLICY model_name_decodes_public_read ON public.model_name_decodes FOR SELECT TO anon, authenticated USING (true);
REVOKE ALL ON public.model_name_decodes FROM anon, authenticated;
GRANT SELECT ON public.model_name_decodes TO anon, authenticated;
COMMENT ON TABLE public.model_name_decodes IS
  'model_name_decodes_v1 (20261210093100): one row per family-market name (brand x family_key x model_key, the '
  'mv_family_market key; model_key = lower(btrim(model))): the model string decoded by model_text_decode_v1 into a keyed '
  'sub_model and typed slot tokens (code, label, matched text, rule FK into vehicle_decode_rules). Derived and replaceable: '
  'written only by model_name_decode_tick_v1 (cron model-name-decode).';

-- ── 4. scheduled writer ──────────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.model_name_decode_tick_v1(p_limit integer DEFAULT 2000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE v_ver text; v_n int := 0; v_t0 timestamptz := clock_timestamp();
        b text[]; fk text[]; mk text[]; fam text[]; mdl text[];
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 10000 THEN RAISE EXCEPTION 'model_name_decode_tick_v1: limit 1..10000'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext('model_name_decode_tick_v1')) THEN
    RETURN jsonb_build_object('skipped', 'another tick holds the lock');
  END IF;
  v_ver := public.model_text_rules_version_v1();
  WITH cur AS (
    SELECT DISTINCT lower(d.make) AS mk, lower(d.model) AS fm FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'model_text_token' AND d.superseded_at IS NULL AND d.qualifiers ->> 'slot' = 'trim'
       AND d.make IS NOT NULL AND d.model IS NOT NULL),
  todo AS (
    SELECT m.brand, m.family_key, m.model_key, m.family, m.model
      FROM public.mv_family_market m
      LEFT JOIN public.model_name_decodes d ON d.brand = m.brand AND d.family_key = m.family_key AND d.model_key = m.model_key
     WHERE m.family_key <> 'other' AND m.family IS NOT NULL AND nullif(btrim(m.model), '') IS NOT NULL
       AND (d.brand IS NULL OR d.rules_version <> v_ver OR d.model_text IS DISTINCT FROM m.model)
     ORDER BY (EXISTS (SELECT 1 FROM cur WHERE cur.mk = lower(m.brand) AND cur.fm = lower(m.family))) DESC,
              m.usd DESC NULLS LAST, m.brand, m.family_key, m.model_key
     LIMIT p_limit)
  SELECT array_agg(t.brand ORDER BY t.brand, t.family_key, t.model_key), array_agg(t.family_key ORDER BY t.brand, t.family_key, t.model_key),
         array_agg(t.model_key ORDER BY t.brand, t.family_key, t.model_key), array_agg(t.family ORDER BY t.brand, t.family_key, t.model_key),
         array_agg(t.model ORDER BY t.brand, t.family_key, t.model_key)
    INTO b, fk, mk, fam, mdl FROM todo t;
  IF b IS NULL THEN
    RETURN jsonb_build_object('decoded', 0, 'rules_version', v_ver, 'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
  END IF;

  INSERT INTO public.model_name_decodes AS t (brand, family_key, model_key, family, model_text, sub_model, sub_model_key, curated,
    trim_code, trim_label, trim_match, trim_rule_id, badge_held_by,
    body_code, body_label, body_match, body_rule_id,
    transmission_code, transmission_label, transmission_match, transmission_rule_id,
    engine_code, engine_label, engine_match, engine_rule_id,
    edition_code, edition_label, edition_match, edition_rule_id,
    option_code, option_label, option_match, option_rule_id,
    generation_code, generation_label, generation_match, generation_rule_id,
    presentation_code, presentation_label, presentation_match, presentation_rule_id,
    residual, rules_version, decoded_at)
  SELECT b[x.ord], fk[x.ord], mk[x.ord], fam[x.ord], mdl[x.ord], x.sub_model, x.sub_model_key, x.curated,
         CASE WHEN x.badge_held_by IS NULL THEN x.slots #>> '{trim,code}' END,
         CASE WHEN x.badge_held_by IS NULL THEN x.slots #>> '{trim,label}' END,
         x.slots #>> '{trim,match}',
         CASE WHEN x.badge_held_by IS NULL THEN (x.slots #>> '{trim,rule_id}')::uuid END,
         x.badge_held_by,
         x.slots #>> '{body,code}', x.slots #>> '{body,label}', x.slots #>> '{body,match}', (x.slots #>> '{body,rule_id}')::uuid,
         x.slots #>> '{transmission,code}', x.slots #>> '{transmission,label}', x.slots #>> '{transmission,match}',
         (x.slots #>> '{transmission,rule_id}')::uuid,
         x.slots #>> '{engine,code}', x.slots #>> '{engine,label}', x.slots #>> '{engine,match}', (x.slots #>> '{engine,rule_id}')::uuid,
         x.slots #>> '{edition,code}', x.slots #>> '{edition,label}', x.slots #>> '{edition,match}', (x.slots #>> '{edition,rule_id}')::uuid,
         x.slots #>> '{option,code}', x.slots #>> '{option,label}', x.slots #>> '{option,match}', (x.slots #>> '{option,rule_id}')::uuid,
         x.slots #>> '{generation,code}', x.slots #>> '{generation,label}', x.slots #>> '{generation,match}',
         (x.slots #>> '{generation,rule_id}')::uuid,
         x.slots #>> '{presentation,code}', x.slots #>> '{presentation,label}', x.slots #>> '{presentation,match}',
         (x.slots #>> '{presentation,rule_id}')::uuid,
         x.residual, v_ver, now()
    FROM public.model_text_decode_v1(b, fam, mdl) x
  ON CONFLICT (brand, family_key, model_key) DO UPDATE SET
    family = EXCLUDED.family, model_text = EXCLUDED.model_text, sub_model = EXCLUDED.sub_model,
    sub_model_key = EXCLUDED.sub_model_key, curated = EXCLUDED.curated,
    trim_code = EXCLUDED.trim_code, trim_label = EXCLUDED.trim_label, trim_match = EXCLUDED.trim_match,
    trim_rule_id = EXCLUDED.trim_rule_id, badge_held_by = EXCLUDED.badge_held_by,
    body_code = EXCLUDED.body_code, body_label = EXCLUDED.body_label, body_match = EXCLUDED.body_match,
    body_rule_id = EXCLUDED.body_rule_id,
    transmission_code = EXCLUDED.transmission_code, transmission_label = EXCLUDED.transmission_label,
    transmission_match = EXCLUDED.transmission_match, transmission_rule_id = EXCLUDED.transmission_rule_id,
    engine_code = EXCLUDED.engine_code, engine_label = EXCLUDED.engine_label, engine_match = EXCLUDED.engine_match,
    engine_rule_id = EXCLUDED.engine_rule_id,
    edition_code = EXCLUDED.edition_code, edition_label = EXCLUDED.edition_label, edition_match = EXCLUDED.edition_match,
    edition_rule_id = EXCLUDED.edition_rule_id,
    option_code = EXCLUDED.option_code, option_label = EXCLUDED.option_label, option_match = EXCLUDED.option_match,
    option_rule_id = EXCLUDED.option_rule_id,
    generation_code = EXCLUDED.generation_code, generation_label = EXCLUDED.generation_label,
    generation_match = EXCLUDED.generation_match, generation_rule_id = EXCLUDED.generation_rule_id,
    presentation_code = EXCLUDED.presentation_code, presentation_label = EXCLUDED.presentation_label,
    presentation_match = EXCLUDED.presentation_match, presentation_rule_id = EXCLUDED.presentation_rule_id,
    residual = EXCLUDED.residual, rules_version = EXCLUDED.rules_version, decoded_at = EXCLUDED.decoded_at;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('decoded', v_n, 'rules_version', v_ver, 'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
END $function$;
REVOKE ALL ON FUNCTION public.model_name_decode_tick_v1(integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.model_text_decode_v1(text[], text[], text[]) FROM PUBLIC, anon, authenticated;

-- ── 6. family windows ────────────────────────────────────────────────────────────────────────────────────────────────
UPDATE public.canonical_models SET year_start = 1953, canonical_series = coalesce(canonical_series, 'Corvette')
 WHERE make = 'Chevrolet' AND canonical_model = 'Corvette' AND year_start IS NULL;
UPDATE public.canonical_models SET year_start = 1964
 WHERE id = '9abe1c46-8f29-45cd-af4c-303a0dd774f6' AND make = 'Porsche' AND canonical_model = '911' AND year_start IS NULL;

-- ── 7. Gladden Mustang motorcycles texted as Ford ───────────────────────────────────────────────────────────────────
INSERT INTO public.canonical_make_model_rules (make_text, model_pattern, canonical_make_id, year_min, year_max, rule, source_url, run_id)
SELECT 'Ford', '^mustang\s+(colt|pony|bronco|stallion|thoroughbred|trail ?machine|delivercycle|.*scooter|.*mini-?bike|.*motorcycle)\M',
       cm.id, NULL, 1963,
       'make text Ford with a Mustang motorcycle line (Colt, Pony, Bronco, Stallion, Thoroughbred, Trail Machine, scooter) '
       || 'dated before the Ford Mustang (1964) is the Gladden Products Mustang motorcycle (1946-1965), not a Ford',
       'https://en.wikipedia.org/wiki/Mustang_(motorcycle)', 'model_text_decode_v1_20261210093100'
  FROM public.canonical_makes cm
 WHERE cm.id = '19005c04-1102-42a2-ae10-d8c37d456b91'
   AND NOT EXISTS (SELECT 1 FROM public.canonical_make_model_rules r WHERE r.run_id = 'model_text_decode_v1_20261210093100');

-- ── 8. specification sheets are not vehicles ─────────────────────────────────────────────────────────────────────────
INSERT INTO public.listing_kind_rules (match_pattern, exclude_pattern, target_kind, require_no_full_vin, rationale, evidence, created_by)
SELECT '\m(spec(ification)?s? sheets?|dealer (album|facts book)|sales album)\M', '(w/|\mwith\M|\mand\M|&)', 'non_vehicle_item', true,
       'Model text names a printed specification sheet or a dealer sales album, not a vehicle.',
       jsonb_build_object('run_id', 'model_text_decode_v1_20261210093100', 'dry_run_rows', 2),
       'model_text_decode_v1_20261210093100'
 WHERE NOT EXISTS (SELECT 1 FROM public.listing_kind_rules WHERE created_by = 'model_text_decode_v1_20261210093100');

COMMIT;

-- 7 and 8 applied to the rows they name now, through the existing writers (bounded; the insert triggers cover new rows)
DO $apply_make$
DECLARE v_ids uuid[];
BEGIN
  PERFORM set_config('statement_timeout', '10s', true);
  SELECT array_agg(x.id) INTO v_ids FROM (
    SELECT v.id FROM public.vehicles v
     WHERE lower(btrim(v.make)) = 'ford' AND v.year <= 1963 AND v.model ~* '^mustang\s' AND v.deleted_at IS NULL
       AND EXISTS (SELECT 1 FROM public.canonical_make_model_rule_match(v.make, v.model, v.year))
     LIMIT 1000) x;
  IF v_ids IS NOT NULL THEN
    PERFORM public.resync_vehicle_canonical_make(v_ids, true);
  END IF;
END $apply_make$;

DO $apply_kind$
DECLARE v_rows jsonb;
BEGIN
  SELECT jsonb_agg(jsonb_build_object(
           'vehicle_id', v.id,
           'source', jsonb_build_object('type', 'rule', 'ref', 'listing_kind_rules/' || r.id,
                                        'run_id', 'model_text_decode_v1_20261210093100'),
           'corrections', jsonb_build_object('listing_kind', jsonb_build_object('value', 'non_vehicle_item', 'expected', v.listing_kind))))
    INTO v_rows
    FROM public.mv_treemap_outcomes o
    JOIN public.vehicles v ON v.id = o.id
    JOIN public.listing_kind_rules r ON r.created_by = 'model_text_decode_v1_20261210093100' AND r.active
   WHERE o.model ~* '\m(spec(ification)?s? sheets?|dealer (album|facts book)|sales album)\M'
     AND public.classify_listing_kind(v.model, v.vin) = r.id
     AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item';
  IF v_rows IS NOT NULL THEN
    PERFORM public.correct_vehicle_sale_provenance_batch(v_rows, 'model_text_decode_v1',
      'listing_kind_rules: a specification sheet or dealer album is not a vehicle');
  END IF;
END $apply_kind$;

-- seed: the curated families decode first (the tick orders them first); the cron takes the rest
SET statement_timeout = '110s';
SELECT public.model_name_decode_tick_v1(9000);

SELECT cron.schedule('model-name-decode', '*/3 * * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '2s'; SELECT public.model_name_decode_tick_v1(2000);$c$);
