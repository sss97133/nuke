-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_model_alias_buckets -f supabase/sql/test_model_alias_buckets.sql
-- Proves 20261230235700_model_alias_buckets.sql on production's own rows for the models it touches (read 2026-12-30) and
-- production's normalizer and guards: each class, Series and heavy-duty truck resolves to its own row, neighbours keep
-- theirs, a retired name cannot return, a second run changes nothing, and the revert restores every alias list.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.canonical_models') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
CREATE TABLE public.canonical_models (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text NOT NULL, canonical_model text NOT NULL,
  canonical_series text, year_start int, year_end int, body_styles text[], aliases text[] NOT NULL, generation text, notes text,
  created_at timestamptz DEFAULT now(), platform text);
CREATE TABLE public.canonical_generic_words (word text PRIMARY KEY, basis text);
CREATE TABLE public.canonical_model_alias_retirements (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  model_id uuid NOT NULL REFERENCES public.canonical_models(id) ON DELETE CASCADE, alias text NOT NULL,
  word text NOT NULL CHECK (word = lower(btrim(word))), basis text NOT NULL CHECK (length(btrim(basis)) >= 12),
  retired_at timestamptz NOT NULL DEFAULT now(), retired_by text NOT NULL CHECK (retired_by ~ '^(agent|job):'),
  restored_at timestamptz, restored_by text CHECK (restored_by ~ '^(agent|job):'), restore_basis text,
  CHECK ((restored_at IS NULL) = (restored_by IS NULL) AND (restored_at IS NULL) = (restore_basis IS NULL)));
CREATE UNIQUE INDEX ON public.canonical_model_alias_retirements (model_id, lower(btrim(alias))) WHERE restored_at IS NULL;
INSERT INTO public.canonical_models (id, make, canonical_model, year_start, year_end, aliases) VALUES
  ('00000000-0000-4000-f000-000000000101', 'Mercedes-Benz', '540K', 1886, NULL, '{"24 100 140","26/180","28/95","290","290 cabriolet a","320","320b","320 cabriolet","320n","36/220","380k","38/70 hp","40/50 hp","45hp","500/540k","500 k","500k","50 hp","50 hp tourer","540 k","540k","630 k","630k","770k","ideal 7hp","model k","patent motorwagen","patent-motorwagen","simplex","typ s","typ s 26 120","w196r"}'),
  ('911a4e8f-df96-4d8e-ae46-c917ff836e48', 'BMW', '1 Series', 2004, NULL, '{"135i coupe","135is","128i convertible","1m coupe","135i convertible"}'),
  ('51092f35-b31f-4cb9-9456-ad30cc2fa4c0', 'BMW', '2002', NULL, NULL, '{"1600","1600ti","1602","1800","1802","2000tii","2002","2002 4-speed","2002 5-speed","2002 automatic","2002ti","2002 tii","2002tii","2002 turbo","315 1","ti","tii","1502","2000c","2000cs","3200 cs","klasse","02 series","1600-2"}'),
  ('7c3f8c6f-392e-4031-8b75-31330f11e2e6', 'BMW', '2002', NULL, NULL, '{"1600","1600ti","1602","1800","2000tii","2002","2002ti","2002 tii","2002tii","2002 turbo","315 1","1502","2000c","2000cs","3200 cs","klasse","02 series","1600-2"}'),
  ('f0929182-bc90-4687-b675-699561f9ee9d', 'BMW', '228i', NULL, NULL, '{"228i","2 series"}'),
  ('f0c392ce-0968-4b64-923d-bf1bb725fbe7', 'BMW', '3 Series', NULL, NULL, '{"316i","318i 5-speed","320is","320is 5-speed","323ci","325","325ci convertible","325e","325es","325i convertible","325i convertible 5-speed","325is 5-speed","328i convertible","328i xdrive sports wagon","330ci convertible","335i convertible","e90","e92","f30","m","330","door sedan","735 i","r","30 cs","3 0sa","315","3 15","318 touring","319","320 6","3 series"}'),
  ('c3855c37-664b-4a6c-9f52-7ac50fa0b981', 'BMW', '430i', NULL, NULL, '{"430i"}'),
  ('6cec831d-4ebd-4f2b-899f-5e0d971a7494', 'BMW', '435i', NULL, NULL, '{"435i","4 series"}'),
  ('9941f2ca-ab9b-463a-95a8-ab68dfa9bbb4', 'BMW', '5 Series', 1972, NULL, '{"535is","540i sedan","e28","e34","e39","e60","f10"}'),
  ('02fa1ac5-f597-4ffc-bc52-1ca2fdc03287', 'BMW', '528i', NULL, NULL, '{"528i"}'),
  ('00000000-0000-4000-f000-000000000177', 'BMW', '6 Series', NULL, NULL, '{"633csi","633csi 5-speed","635 csi","635csi 5-speed","645","650ci","l6","m635csi"}'),
  ('64cd21cc-9bc1-4a91-9e59-95aa19bb46eb', 'BMW', '7 Series', 1977, NULL, '{"e23","e32","e38","e65","f01"}'),
  ('33ed74ad-9c1b-4c35-9ed4-723af6cf05ce', 'BMW', '8 Series', NULL, NULL, '{"840ci coupe","850 csi","850i coupe","8 series","8 x","b12 5 0"}'),
  ('a1c8c750-9613-4b8d-97d0-cbef8870597c', 'BMW', 'M3', 1986, NULL, '{"m3","m3 coupe","m3 coupe 5-speed","m3 coupe 6-speed","m3 convertible","m3 convertible 6-speed","m3 sedan","m3 sedan 5-speed","m3 sedan 6-speed","m3 coupe competition package","m3 competition","m3 coupe smg","m3 gts"}'),
  ('00000000-0000-4000-f000-000000000737', 'BMW', 'R1200', NULL, NULL, '{"r1200s","r1200rt","r1200c","r1200cl","r1200r","r1200rs","r1200st","r1200gs","r1100s","r1100rt","r1100rs","r1100r","r1100gs","r1150gs","r1150rt","r1150r","r1150rs","r18","r nine t","rninet"}'),
  ('a8d5e928-a668-45d2-9289-0ac8ad0ec67c', 'Mercedes-Benz', '190', NULL, NULL, '{"190","190d","190e","190e 2.3","190e 2.3-16","190e 2.5-16","190e 2.5-16 evolution ii","190e 2.6","e190"}'),
  ('85719af9-bf0c-4b94-98e6-b6e82480f4b6', 'Mercedes-Benz', '240', NULL, NULL, '{"240"}'),
  ('994d7fdd-581c-42ad-8a00-cb613d371f39', 'Mercedes-Benz', '280', NULL, NULL, '{"250","250s","250 se","280","280s","350sdl"}'),
  ('0ae3406b-fea7-4bda-a383-5e95e7e1a775', 'Mercedes-Benz', '300', NULL, NULL, '{"300","300b","300c","300cd","300ce","300 d","300 d cabriolet","300e","300s","300sc","300sd","300td","300td turbo","300te"}'),
  ('c43bfd06-8bb3-4028-99bb-f92d125e9604', 'Mercedes-Benz', '300 SL', NULL, NULL, '{"300sl gullwing","300 sl gullwing","300sl coupe","300 sl coupe","gullwing","300 sl"}'),
  ('947b10e0-2c3c-422a-8636-d8e5ffe1a72e', 'Mercedes-Benz', '300D', 1950, NULL, '{"300d","300d turbo","300 d","300d diesel"}'),
  ('4ae2506e-291c-4c69-b6d9-e4806111fb58', 'Mercedes-Benz', '350', NULL, NULL, '{"350"}'),
  ('a2a767d0-4313-46a6-a412-b2f32f2b349f', 'Mercedes-Benz', '380', NULL, NULL, '{"380"}'),
  ('977c6dc1-ee82-412b-bfae-ccc411a557bc', 'Mercedes-Benz', '420', NULL, NULL, '{"420"}'),
  ('991fe605-55ee-447d-9ccd-458003e071de', 'Mercedes-Benz', '500', NULL, NULL, '{"500"}'),
  ('4b1b43fe-5002-4c5a-8c72-0f389e1f917a', 'Mercedes-Benz', '560', NULL, NULL, '{"560"}'),
  ('efb32c41-a792-4f4f-860b-c3cfeea52f68', 'Mercedes-Benz', '600', NULL, NULL, '{"600"}'),
  ('00000000-0000-4000-f000-000000000102', 'Mercedes-Benz', '680S', 1926, NULL, '{"680s","680 s","s-type","ss","ssk","sskl"}'),
  ('75dcacbc-8a72-4427-8e7f-808e1a79f1d2', 'Mercedes-Benz', 'A-Class', NULL, NULL, '{"a-class"}'),
  ('7b43a268-0f28-47b9-aeb1-8573b231b994', 'Mercedes-Benz', 'AMG GT', NULL, NULL, '{"amg","amg gt","amg gt53","amg gt63","amg gt black series","amg gt c","amg gt r","amg gtr","amg gt r pro","amg gt s","gt","gt53","gt63","gt63c4","gt63 pro","gt63 s","gt black series","gt c","gt r","gt roadster","gt r pro","gt s","gts edition 1","slr"}'),
  ('9235c0e2-5d14-4c3a-9ee7-06bfdba0f49e', 'Mercedes-Benz', 'B-Class', NULL, NULL, '{"b-class"}'),
  ('5332bac8-b766-4055-bf9d-77b3517f6973', 'Mercedes-Benz', 'C-Class', NULL, NULL, '{"benz c300","c200","c230","c240","c250","c280","c300","c32","c320","c32 amg","c350","c36","c36 amg","c43","c43 amg","c55","c55 amg","c63","c63 amg","c63 s","c220","c63s","cla250","a160","b250e"}'),
  ('587668de-02b7-43fd-a3a8-ec439bf33c97', 'Mercedes-Benz', 'CL', NULL, NULL, '{"cl600","cl500","cl55 amg","cl63 amg","cl65 amg","cl550","cl55"}'),
  ('9d489d74-c998-4eb4-a4fe-3bee553887dc', 'Mercedes-Benz', 'CLA-Class', NULL, NULL, '{"cla-class"}'),
  ('f078031f-7268-4cd2-a887-39a13ed7cfa8', 'Mercedes-Benz', 'CLE', NULL, NULL, '{"cle"}'),
  ('582c9554-5a5d-40c0-aca9-88cfaf0e5880', 'Mercedes-Benz', 'CLK', 1997, 2010, '{"clk350","clk350 convertible","clk500","clk500 convertible","clk55 amg","clk430","clk320","clk320 convertible","benz clk350 convertible","benz clk350","benz clk500","clk63 amg","clk63 amg black series","clk63","clk 63 amg","clk55","clk550"}'),
  ('21f865e7-3755-4cbd-80e5-0cb964f9cf02', 'Mercedes-Benz', 'CLK-Class', NULL, NULL, '{"clk-class"}'),
  ('0379fd73-8b4d-4ab5-bfa2-d747f462f571', 'Mercedes-Benz', 'CLS-Class', NULL, NULL, '{"cls400","cls450","cls500","cls53 amg","cls550","cls55 amg","cls63 amg","cls-class","cls63","cls"}'),
  ('e011d88f-3e38-4a14-a94c-34b0ad7bed06', 'Mercedes-Benz', 'E-Class', NULL, NULL, '{"170","170 s","170s","170v","230","230ce","240d","240d 4-speed","250c","250ce","280c","280ce","280e","300cd","300ce","300e","300td","300te","400e","500 e","500e","amg e63 s","amg e63 s wagon","benz e320","benz e350","e250","e300","e320","e320 cabriolet","e320 wagon","e350","e350 cabriolet","e350 wagon","e400","e420","e430","e450","e450 4matic wagon","e500","e500 limited","e55","e550","e55 amg","e55 amg wagon","e60","e60 amg","e63","e63 amg","e63 amg s","e63 amg wagon","e63 s","e63s","e63 s 4matic","e63 s 4matic wagon","e63 s amg wagon","e63 s wagon","230e","230c","230te","280te","260e","200e","200","e290","e300d","e280","e220","e","slc300","glc 43","240td","replica","benz","230a","230slk","240 d","250d","250t","280cew","300sl","309d","310 tn","319","320ce","320ml"}'),
  ('52f194aa-adeb-453c-815b-868aedc4dcfd', 'Mercedes-Benz', 'EQB-Class', NULL, NULL, '{"eqb-class"}'),
  ('54a5b2f8-e948-49e1-82e0-fb97b26d8212', 'Mercedes-Benz', 'EQC-Class', NULL, NULL, '{"eqc-class"}'),
  ('f441ce02-3dce-44d1-a185-58f51c412526', 'Mercedes-Benz', 'EQE-Class SUV', NULL, NULL, '{"eqe-class suv"}'),
  ('c41c15d4-2259-4ef4-b9d2-d28b1c4d6dcc', 'Mercedes-Benz', 'EQS-Class SUV', NULL, NULL, '{"eqs-class suv"}'),
  ('cb06a7fd-48b4-46a5-9f41-efaf9f2d974f', 'Mercedes-Benz', 'G-Class', NULL, NULL, '{"200ge","230g","230ge","240gd","250gd","280ge","290gd","300gd","300ge","350gd","463","amg g 63","amg g 63 6x6","brabus 800","g300","g320","g320 cabriolet","g350","g350d","g36 amg","g500","g500 cabriolet","g55","g550","g550 4x4²","g55 amg","g580","g63","g 63 6x6","g63 amg","g63 amg 6x6","g63 amg 6x6 brabus b63s-700","g65","g650","g650 landaulet","g65 amg","g class","gelaendewagen","gelandewagen","g wagen","g wagon","g-wagon","gwagon","maybach g650","maybach g650 landaulet","w463"}'),
  ('aefcb0d3-5582-47cf-947d-70c320ea63e3', 'Mercedes-Benz', 'GL', NULL, NULL, '{"amg glc 43","amg glc 63","amg gle43","amg gle53","amg gle63","benz gl450","benz gl550","cla45","gl350","gl450","gl550","gl63 amg","glc 63","glc63","gle350","gle 63","gle63","gls450","gls550","gls63 amg","gl320","glc300","gle43","gle300d"}'),
  ('a7344b33-dd5e-4de2-950d-653d866a0590', 'Mercedes-Benz', 'GL-Class', NULL, NULL, '{"gl-class"}'),
  ('3784b21b-732d-45fc-b71c-653aa036444e', 'Mercedes-Benz', 'GLA-Class', NULL, NULL, '{"gla-class"}'),
  ('88933246-2244-41fb-8b88-97f78e89e987', 'Mercedes-Benz', 'GLB-Class', NULL, NULL, '{"glb-class"}'),
  ('a1684207-0270-4767-8c83-a8fc451351cf', 'Mercedes-Benz', 'GLC-Class', NULL, NULL, '{"glc-class"}'),
  ('ffcdc803-448d-42fe-9d97-730e49e9d711', 'Mercedes-Benz', 'GLE-Class', NULL, NULL, '{"gle-class"}'),
  ('b7e2084b-1f60-44dd-b3d7-64aff3e96736', 'Mercedes-Benz', 'GLK-Class', NULL, NULL, '{"glk250","glk250 bluetec 4matic","glk350","glk350 4matic","glk-class","glk- class","glk class"}'),
  ('9d6787e0-bdd4-4802-83ae-b2cd101314b2', 'Mercedes-Benz', 'GLS-Class', NULL, NULL, '{"gls 450","gls450","gls 550","gls550","gls 580","gls580","gls600","gls 63","gls63","gls-class"}'),
  ('7c101a64-fc8a-4070-8c9a-7983420c9717', 'Mercedes-Benz', 'M-Class', NULL, NULL, '{"gla250","gla 45","gla45","m-class","ml320","ml350","ml350 4matic","ml350 bluetec 4matic","ml430","ml500","ml550","ml55 amg","ml63","ml63 amg","ml250","ml450","ml58","ml"}'),
  ('fcc1b970-9937-49fa-8a18-e37102e82a3f', 'Mercedes-Benz', 'ML-Class', NULL, NULL, '{"ml-class"}'),
  ('f4011f49-98c8-4de0-9e8b-a903377793c2', 'Mercedes-Benz', 'R-Class', NULL, NULL, '{"r350","r350 4matic","r500","r63","r63 amg","r-class","r320"}'),
  ('48da78ba-2925-481d-9d2c-93193f86108d', 'Mercedes-Benz', 'S-Class', NULL, NULL, '{"220 se","220se","220seb","220se cabriolet","220se coupe","250se","280se","280se 3.5","280se cabriolet","280se coupe","280sel","300sdl","300se","300sel","300sel 3.5","300sel 4.5","300sel 6.3","380se","380 sec","380sec","380sel","420 sec","420sec","420sel","450se","450 sel","450sel","450sel 6.9","500 sec","500sec","500sel","560 sec","560sec","560sel","600sec","600sel","benz s500","benz s550","cl63","cl65","maybach","maybach gls","maybach s","maybach s680","s320","s350","s400","s420","s430","s450","s500","s550","s55 amg","s560","s580","s600","s63","s63 amg","s63 cabriolet 4matic","s63 coupe","s65","s650","s650 cabriolet","s65 amg","s65 coupe","s65 sedan","s class","230s","220sb","350sd","350se","400se","400sel","500se","500s","600se","s55"}'),
  ('096b4744-499c-40d6-8c17-a7b4064f66c4', 'Mercedes-Benz', 'SL', NULL, NULL, '{"190 sl","190sl","190sl roadster","230 sl","230sl","250 sl","250sl","280sl","280slc","280sl roadster","300sl","300 sl roadster","300sl roadster","350sl","350slc","380sl","380slc","380sl convertible","450sl","450 slc","450slc","450sl convertible","500sl","500slc","500sl convertible","560sl","560sl convertible","560sl roadster","600sl","amg slc43","-benz 560sl","benz 560sl","benz 560sl convertible","-benz sl500","benz sl500","benz sl500 convertible","benz sl500 roadster","benz sl550","benz sl550 convertible","sl280","sl320","sl400","sl43","sl450","sl 500","sl500","sl500 convertible","sl500 roadster","sl55","sl 550","sl550","sl550 convertible","sl55 amg","sl 600","sl600","sl63","sl63 amg","sl65","sl65 amg","sl680","320sl","sl500r","sl560","sl72","sl73"}'),
  ('4ae724ca-2a5f-4628-9e87-5e81f7ac1296', 'Mercedes-Benz', 'SL-Class', NULL, NULL, '{"sl72","sl72 amg","sl73","sl73 amg","sl-class"}'),
  ('512cfeb0-56d8-4c92-9397-9d445bcd0daa', 'Mercedes-Benz', 'SLC-Class', NULL, NULL, '{"slc-class"}'),
  ('383a2611-d11b-4793-92b1-f89fd9bc2400', 'Mercedes-Benz', 'SLK-Class', NULL, NULL, '{"slk","slk230","slk250","slk280","slk300","slk32","slk320","slk32 amg","slk350","slk55","slk55 amg","slk-class"}'),
  ('b8be2810-aeda-4869-bfeb-e437450a4a7f', 'Mercedes-Benz', 'SLR McLaren', NULL, NULL, '{"slr mclaren"}'),
  ('00000000-0000-4000-e000-000000002010', 'Mercedes-Benz', 'SLS AMG', 2009, NULL, '{"sls amg","sls amg roadster","sls amg black series","sls amg gt","sls amg gt final edition","sls"}'),
  ('00000000-0000-4000-f000-000000000118', 'Ram', '1500', NULL, NULL, '{"1500","1500 trx","2500","3500","4500","4x4","5500","crew cab","crew cab 4x4","havoc","mega","mega cab","power wagon","promaster","trx","d250","laramie","pro master","quad cab"}');
CREATE OR REPLACE FUNCTION public.normalize_vehicle_model(p_make text, p_raw_model text, p_year integer DEFAULT NULL::integer)
 RETURNS TABLE(canonical_model text, canonical_series text, generation text, confidence integer)
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  cleaned_model TEXT;
  v_canonical_model TEXT;
  v_canonical_series TEXT;
  v_generation TEXT;
  v_confidence INT := 0;
  v_exact_make boolean := p_make IS NOT NULL
    AND position('%' IN p_make) = 0
    AND position('_' IN p_make) = 0
    AND position('\' IN p_make) = 0;
  -- Preserve the separately held GM truck lookup decisions and unqualified make requests.
  v_repaired_rules boolean := p_make IS NOT NULL
    AND lower(p_make) NOT IN ('chevrolet','gmc')
    AND position('%' IN p_make)=0 AND position('_' IN p_make)=0;
BEGIN
  IF p_raw_model IS NULL OR btrim(p_raw_model) = '' THEN
    RETURN QUERY SELECT NULL::TEXT, NULL::TEXT, NULL::TEXT, 0;
    RETURN;
  END IF;

  -- Clean the input: lowercase, trim, remove common junk
  cleaned_model := LOWER(TRIM(p_raw_model));
  -- Remove location suffixes like "in Roseville, California"
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+in\s+[a-z]+.*$', '', 'i');
  -- Remove common noise words
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+(truck|vehicle|car|for sale)$', '', 'i');
  -- Normalize spaces
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+', ' ', 'g');

  -- Try exact alias match first (sargable lower(make) when p_make has no LIKE wildcards)
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE lower(cm.make) = lower(p_make)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- Partial aliases are literal; adjacent digits cannot turn130 into1300 or911 into9110.
  -- Rank what actually matched, rather than an unrelated display-name length.
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length FROM unnest(cm.aliases) alias
      WHERE (NOT v_repaired_rules AND cleaned_model LIKE '%' || alias || '%')
         OR (v_repaired_rules AND alias <> '' AND position(alias IN cleaned_model) > 0
           AND (left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]'))
    ) matched
    WHERE lower(cm.make) = lower(p_make)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY CASE WHEN v_repaired_rules THEN matched.alias_length ELSE length(cm.canonical_model) END DESC,
             length(cm.canonical_model) DESC
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length FROM unnest(cm.aliases) alias
      WHERE (NOT v_repaired_rules AND cleaned_model LIKE '%' || alias || '%')
         OR (v_repaired_rules AND alias <> '' AND position(alias IN cleaned_model) > 0
           AND (left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]'))
    ) matched
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY CASE WHEN v_repaired_rules THEN matched.alias_length ELSE length(cm.canonical_model) END DESC,
             length(cm.canonical_model) DESC
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- No match found
  RETURN QUERY SELECT NULL::TEXT, NULL::TEXT, NULL::TEXT, 0;
END;
$function$;
CREATE OR REPLACE FUNCTION public.canonical_models_alias_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE a text;
BEGIN
  IF NEW.aliases IS NULL THEN RETURN NEW; END IF;
  FOREACH a IN ARRAY NEW.aliases LOOP
    IF lower(btrim(a)) <> lower(btrim(coalesce(NEW.canonical_model, ''))) AND EXISTS (
         SELECT 1 FROM public.canonical_generic_words g WHERE g.word = lower(btrim(a))) THEN
      RAISE EXCEPTION 'canonical_models: alias % is a generic word (canonical_generic_words), not a name of model %', a, NEW.id;
    END IF;
    IF TG_OP = 'UPDATE' AND EXISTS (
         SELECT 1 FROM public.canonical_model_alias_retirements r
          WHERE r.model_id = NEW.id AND lower(btrim(r.alias)) = lower(btrim(a)) AND r.restored_at IS NULL) THEN
      RAISE EXCEPTION 'canonical_models: alias % of model % is retired (canonical_model_alias_retirements); restore it with canonical_model_alias_restore', a, NEW.id;
    END IF;
  END LOOP;
  RETURN NEW;
END
$function$;
CREATE OR REPLACE FUNCTION public.canonical_models_name_collision_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE hit text;
BEGIN
  SELECT x INTO hit FROM unnest(coalesce(NEW.aliases, '{}'::text[])) x
   WHERE lower(btrim(x)) <> lower(btrim(NEW.canonical_model))
     AND EXISTS (SELECT 1 FROM public.canonical_models b
                  WHERE b.id <> NEW.id AND lower(btrim(b.make)) = lower(btrim(NEW.make))
                    AND lower(btrim(b.canonical_model)) = lower(btrim(x)))
     AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                      WHERE r.model_id = NEW.id AND r.restored_at IS NOT NULL AND r.word = lower(btrim(x)))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: alias % of % % names another % model row; that model is matched by its own row',
      hit, NEW.make, NEW.canonical_model, NEW.make;
  END IF;
  SELECT a.canonical_model INTO hit FROM public.canonical_models a, unnest(a.aliases) x
   WHERE a.id <> NEW.id AND lower(btrim(a.make)) = lower(btrim(NEW.make))
     AND lower(btrim(x)) = lower(btrim(NEW.canonical_model))
     AND lower(btrim(a.canonical_model)) <> lower(btrim(NEW.canonical_model))
     AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                      WHERE r.model_id = a.id AND r.restored_at IS NOT NULL AND r.word = lower(btrim(x)))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: % % is an alias of % %; retire it there first (canonical_model_alias_retirements)',
      NEW.make, NEW.canonical_model, NEW.make, hit;
  END IF;
  RETURN NEW;
END
$function$;
CREATE TRIGGER canonical_models_alias_guard BEFORE INSERT OR UPDATE OF aliases, canonical_model ON public.canonical_models
  FOR EACH ROW EXECUTE FUNCTION public.canonical_models_alias_guard();
CREATE TRIGGER canonical_models_name_collision_guard BEFORE INSERT OR UPDATE OF aliases, canonical_model, make ON public.canonical_models
  FOR EACH ROW EXECUTE FUNCTION public.canonical_models_name_collision_guard();
CREATE TABLE prior AS SELECT id, aliases FROM public.canonical_models;

CREATE TABLE cases (make text, txt text, y int, before text, after text);
INSERT INTO cases VALUES
  ('Ram','2500 crew cab',2018,'1500','2500'), ('Ram','3500 laramie 4x4',2018,'1500','3500'), ('Ram','promaster 2500',2018,'1500','ProMaster'),
  ('Ram','1500 crew cab',2018,'1500','1500'), ('Ram','1500 trx',2021,'1500','1500'),
  ('Mercedes-Benz','c-class',2015,'680S','C-Class'), ('Mercedes-Benz','e-class',2003,'680S','E-Class'), ('Mercedes-Benz','g-class',2018,'680S','G-Class'),
  ('Mercedes-Benz','glb250 glb 250',2021,'280','GLB-Class'), ('Mercedes-Benz','gle350 gle 350',2018,'GL','GLE-Class'),
  ('Mercedes-Benz','gle63 amg s',2021,'E-Class','GLE-Class'), ('Mercedes-Benz','glc43 amg',2018,'C-Class','GLC-Class'),
  ('Mercedes-Benz','gla250 gla 250',2018,'M-Class','GLA-Class'), ('Mercedes-Benz','250s',1966,'280','250'),
  ('Mercedes-Benz','280se',1969,'S-Class','S-Class'), ('Mercedes-Benz','280sl',1969,'SL','SL'), ('Mercedes-Benz','280',1974,'280','280'),
  ('Mercedes-Benz','540k special roadster',1937,'540K','540K'), ('Mercedes-Benz','e63 amg s',2018,'E-Class','E-Class'),
  ('Mercedes-Benz','300 sl gullwing',1955,'300 SL','300 SL'),
  ('BMW','5 series',2008,'3 Series','5 Series'), ('BMW','7-series',2008,'3 Series','7 Series'), ('BMW','3 series',2008,'3 Series','3 Series'),
  ('BMW','4 series',2018,'435i','4 Series'), ('BMW','2 series',2018,'228i','2 Series'), ('BMW','r1200',2008,'3 Series','R1200'),
  ('BMW','isetta 300 cabriolet',1958,'3 Series',NULL);
CREATE FUNCTION check_cases(is_after boolean) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; got text; want text; BEGIN
  FOR r IN SELECT * FROM cases LOOP
    got := (SELECT canonical_model FROM public.normalize_vehicle_model(r.make, r.txt, r.y));
    want := CASE WHEN is_after THEN r.after ELSE r.before END;
    IF got IS DISTINCT FROM want THEN
      RAISE EXCEPTION '% "%" (after=%): got %, want %', r.make, r.txt, is_after, got, want; END IF;
  END LOOP; END $$;

SELECT check_cases(false);
\ir ../migrations/20261230235700_model_alias_buckets.sql
SELECT check_cases(true);
CREATE TABLE once AS SELECT id, aliases FROM public.canonical_models;
\ir ../migrations/20261230235700_model_alias_buckets.sql
SELECT check_cases(true);
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.canonical_models c FULL JOIN once o USING (id) WHERE c.aliases IS DISTINCT FROM o.aliases) THEN
    RAISE EXCEPTION 'a second run changed the catalogue'; END IF;
  BEGIN
    UPDATE public.canonical_models SET aliases = aliases || '{ss}' WHERE canonical_model = '680S';
    RAISE EXCEPTION 'a retired alias came back';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'a retired alias came back' THEN RAISE; END IF; END;
END $$;
\ir revert_20261230235700_model_alias_buckets.sql
SELECT check_cases(false);
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.canonical_models c FULL JOIN prior p USING (id) WHERE c.aliases IS DISTINCT FROM p.aliases) THEN
    RAISE EXCEPTION 'the revert left a different catalogue'; END IF;
END $$;
\echo PASS model_alias_buckets
