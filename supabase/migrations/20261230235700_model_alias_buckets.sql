-- canonical_models: RAM heavy-duty trucks, Mercedes-Benz classes and BMW Series leave the rows that swallowed them.
--
-- WHY. normalize_vehicle_model takes an exact alias first, then the longest alias found anywhere inside the model text.
-- Read on production 2026-12-30:
--   Ram 1500 held 2500, 3500, 4500, 5500 and ProMaster (no rows of their own), plus cab and trim words such as "crew
--     cab" that beat the model number: 860 of these trucks are on sale now, 837 shown against sold 1500s.
--   Mercedes-Benz 680S (1926-) holds "ss", found inside "claSS": C-Class, E-Class, S-Class and G-Class resolved to 680S.
--     GL held GLC, GLE and CLA names; 280 held 250; "gle 350" matched the bare number row 350; AMG GT held "amg".
--   BMW 3 Series held "r", "m" and "3": 5 Series, 6 Series, 7 Series and R1200 resolved to 3 Series.
-- Same repair as Kia Stinger (20261203232500): a wrong alias leaves through canonical_model_alias_retirements, so the
-- guard refuses its return; a missing model gets its own row; a class gets its own written names. The normalizer is
-- unchanged. EQE and EQS get a row for text that states no body, so a sedan is not guessed.
-- No vehicle is rewritten here. The refold is supabase/sql/refold_20261230235700_model_alias_buckets.sql, through
-- correct_vehicle_identity's normalized_model_only scope, which keeps each prior value in superseded_rows.
-- Revert: supabase/sql/revert_20261230235700_model_alias_buckets.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- The longest match wins, and "e 250" sits inside "gle 250", so a three-letter class carries every number of the
-- one-letter class its name ends in. Bare "cla", "gla" and "cle" are not aliases: they sit inside class, glass, vehicle.
CREATE TEMP TABLE _class (model text, p text, nums int[]) ON COMMIT DROP;
INSERT INTO _class VALUES
    ('A-Class','a',ARRAY[140,150,160,170,180,190,200,210,220,250,35,45]), ('B-Class','b',ARRAY[150,160,170,180,200,220,250]),
    ('C-Class','c',ARRAY[180,200,220,230,240,250,270,280,300,320,350,400,450,32,36,43,55,63]),
    ('E-Class','e',ARRAY[200,220,230,240,250,270,280,290,300,320,350,400,420,430,450,500,550,36,43,50,53,55,60,63]),
    ('S-Class','s',ARRAY[280,300,320,350,380,400,420,430,450,500,550,560,580,600,650,680,55,63,65]),
    ('G-Class','g',ARRAY[230,240,250,280,300,320,350,400,500,550,580,36,55,63,65]), ('R-Class','r',ARRAY[320,350,500,63]),
    ('CL','cl',ARRAY[420,500,550,600,55,63,65]), ('CLA-Class','cla',ARRAY[180,200,220,250,35,45]),
    ('CLE','cle',ARRAY[200,300,450,53]), ('CLS-Class','cls',ARRAY[300,320,350,400,450,500,550,53,55,63]),
    ('CLK','clk',ARRAY[200,230,240,280,320,350,430,500,550,55,63]),
    ('GL','gl',ARRAY[320,350,420,450,500,550,55,63]), ('GLA-Class','gla',ARRAY[180,200,220,250,35,45]),
    ('GLB-Class','glb',ARRAY[200,250,35]), ('GLC-Class','glc',ARRAY[250,300,350,43,63]),
    ('GLE-Class','gle',ARRAY[300,350,400,450,500,550,580,43,53,63]), ('GLK-Class','glk',ARRAY[250,280,300,350]),
    ('GLS-Class','gls',ARRAY[350,400,450,500,550,580,600,63]),
    ('M-Class','ml',ARRAY[230,250,270,280,300,320,350,400,420,430,450,500,550,55,63]),
    ('SL','sl',ARRAY[190,230,280,300,320,350,380,400,450,500,550,560,600,43,55,60,63,65,70]), ('SLC-Class','slc',ARRAY[180,200,300,43]),
    ('SLK-Class','slk',ARRAY[200,230,250,280,300,320,350,32,55]), ('EQB-Class','eqb',ARRAY[250,300,350]),
    ('EQC-Class','eqc',ARRAY[400]), ('EQE-Class','eqe',ARRAY[300,350,500,43,53]), ('EQS-Class','eqs',ARRAY[450,500,580,680,53]);
UPDATE _class c SET nums = ARRAY(SELECT DISTINCT unnest(c.nums || o.nums) ORDER BY 1)
  FROM _class o WHERE length(c.p) = 3 AND o.p = right(c.p, 1);

CREATE TEMP TABLE _retire (make text, model text, alias text, basis text) ON COMMIT DROP;
INSERT INTO _retire
SELECT 'Ram', '1500', a, 'its own Ram model, not a name of the 1500'
  FROM unnest(ARRAY['2500','3500','4500','5500','promaster','pro master']) a
UNION ALL SELECT 'Ram', '1500', a, 'a cab, drive or trim word shared with the 2500 and 3500; it outranked the model number'
  FROM unnest(ARRAY['4x4','crew cab','crew cab 4x4','mega','mega cab','quad cab','laramie','power wagon']) a
UNION ALL SELECT 'Ram', '1500', 'd250', 'a Dodge three-quarter-ton truck, not a Ram 1500'
UNION ALL SELECT 'Mercedes-Benz', '680S', 'ss', 'found inside the word class; the 680S row keeps its other names'
UNION ALL SELECT 'Mercedes-Benz', '280', a, 'a 250 or a 350 SDL, not a 280' FROM unnest(ARRAY['250','250s','250 se','350sdl']) a
UNION ALL SELECT 'Mercedes-Benz', 'AMG GT', a, 'names a division or another car, not the AMG GT' FROM unnest(ARRAY['amg','slr']) a
UNION ALL SELECT 'Mercedes-Benz', 'E-Class', a, 'one letter, the make''s own name, or another class' 
  FROM unnest(ARRAY['e','benz','replica','230slk','300sl','320ml','280slc']) a
UNION ALL SELECT 'Mercedes-Benz', 'S-Class', 'maybach gls', 'a Maybach GLS, not an S-Class'
UNION ALL SELECT 'BMW', '3 Series', a, 'one letter or digit, or another BMW; found inside most model text'
  FROM unnest(ARRAY['r','m','3','door sedan','735 i','30 cs','3 0sa']) a
UNION ALL SELECT 'BMW', '228i', '2 series', 'the whole Series, not the 228i; it gets its own row'
UNION ALL SELECT 'BMW', '435i', '4 series', 'the whole Series, not the 435i; it gets its own row';

-- A Mercedes-Benz alias that opens with a class and a number belongs to that class ("gle63" on E-Class, "cl63" on S-Class).
INSERT INTO _retire
SELECT DISTINCT 'Mercedes-Benz', cm.canonical_model, lower(btrim(x)), 'opens with the ' || upper(c.p) || ' class and a number, so it is not this model'
  FROM public.canonical_models cm
  CROSS JOIN LATERAL unnest(cm.aliases) x
  JOIN _class c ON c.p = (regexp_match(lower(btrim(x)), '^(?:amg )?([a-z]{1,3}) ?[0-9]{2,3}(?![0-9])'))[1]
                AND (regexp_match(lower(btrim(x)), '^(?:amg )?[a-z]{1,3} ?([0-9]{2,3})(?![0-9])'))[1]::int = ANY (c.nums)
 WHERE lower(cm.make) = 'mercedes-benz'
   AND lower(btrim(x)) <> lower(btrim(cm.canonical_model))
   AND cm.canonical_model <> c.model
   AND cm.canonical_model !~* ('^' || CASE c.p WHEN 'ml' THEN 'm(l)?' ELSE c.p END || '($|-class| |[0-9])')
   AND NOT EXISTS (SELECT 1 FROM _retire r WHERE lower(r.make) = 'mercedes-benz' AND r.model = cm.canonical_model AND r.alias = lower(btrim(x)));

INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT cm.id, x, lower(btrim(x)), r.basis, 'agent:app-walk'
  FROM _retire r
  JOIN public.canonical_models cm ON lower(cm.make) = lower(r.make) AND cm.canonical_model = r.model
  CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE lower(btrim(x)) = r.alias
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND lower(btrim(p.alias)) = r.alias AND p.restored_at IS NULL);

UPDATE public.canonical_models cm
   SET aliases = coalesce((SELECT array_agg(x ORDER BY o) FROM unnest(cm.aliases) WITH ORDINALITY u(x, o)
                            WHERE NOT EXISTS (SELECT 1 FROM _retire r WHERE lower(r.make) = lower(cm.make)
                                                AND r.model = cm.canonical_model AND r.alias = lower(btrim(x)))), '{}'::text[])
 WHERE EXISTS (SELECT 1 FROM _retire r, unnest(cm.aliases) x
                WHERE lower(r.make) = lower(cm.make) AND r.model = cm.canonical_model AND r.alias = lower(btrim(x)));

INSERT INTO public.canonical_models (make, canonical_model, aliases, notes)
SELECT n.make, n.model, ARRAY[lower(n.model)], '[20261230235700] Its own row; the name was missing or an alias of another model.'
  FROM (VALUES ('Ram','2500'), ('Ram','3500'), ('Ram','4500'), ('Ram','5500'), ('Ram','ProMaster'), ('Ram','ProMaster City'),
               ('Mercedes-Benz','250'), ('Mercedes-Benz','EQE-Class'), ('Mercedes-Benz','EQS-Class'),
               ('BMW','2 Series'), ('BMW','4 Series')) n(make, model)
 WHERE NOT EXISTS (SELECT 1 FROM public.canonical_models c
                    WHERE lower(c.make) = lower(n.make) AND lower(c.canonical_model) = lower(n.model));

CREATE TEMP TABLE _add (make text, model text, alias text) ON COMMIT DROP;
INSERT INTO _add
SELECT 'Mercedes-Benz', c.model, t.a
  FROM _class c
  CROSS JOIN LATERAL (
    SELECT c.p || n::text AS a FROM unnest(c.nums) n
    -- "g 63" sits inside "amg 63".
    UNION ALL SELECT c.p || ' ' || n::text FROM unnest(c.nums) n WHERE NOT (c.p = 'g' AND n < 100)
    UNION ALL SELECT c.p || ' class'
    UNION ALL SELECT c.p || '-class' WHERE lower(c.model) = c.p || '-class'
    UNION ALL SELECT c.p WHERE length(c.p) = 3 AND c.p NOT IN ('cla','gla','cle')) t
UNION ALL SELECT 'Mercedes-Benz', m || '-Class SUV', lower(m) || ' ' || n || ' ' || s
  FROM (VALUES ('EQE','350'), ('EQE','350+'), ('EQE','500'), ('EQS','450'), ('EQS','450+'), ('EQS','580'), ('EQS','680')) v(m, n),
       unnest(ARRAY['suv','4matic suv']) s
UNION ALL SELECT 'Mercedes-Benz', '250', a FROM unnest(ARRAY['250s']) a
UNION ALL SELECT 'Mercedes-Benz', 'S-Class', a FROM unnest(ARRAY['350sdl','350 sdl']) a
UNION ALL SELECT 'Mercedes-Benz', 'SLR McLaren', 'slr'
UNION ALL SELECT 'Mercedes-Benz', 'SL', 'sl amg'
UNION ALL SELECT 'Mercedes-Benz', 'CL', 'cl amg'
UNION ALL SELECT 'Mercedes-Benz', 'SLS AMG', 'sls 63 amg'
UNION ALL SELECT 'Mercedes-Benz', 'GLS-Class', 'maybach gls'
UNION ALL SELECT 'Mercedes-Benz', 'G-Class', a FROM unnest(ARRAY['g500 europa','g 500 europa']) a
UNION ALL SELECT 'Mercedes-Benz', 'CLK', a FROM unnest(ARRAY['clk320 cabriolet','clk 320 cabriolet']) a
-- "g wagon" sits inside "amg wagon"; "300 d" and "300 diesel" inside the diesel E-Class.
UNION ALL SELECT 'Mercedes-Benz', 'C-Class', a FROM unnest(ARRAY['c63 amg wagon','c43 amg wagon']) a
UNION ALL SELECT 'Mercedes-Benz', 'E-Class', a
  FROM unnest(ARRAY['e63s amg wagon','e63-s amg wagon','e420 amg wagon','e36 amg wagon','e 55 amg wagon','e 320 cabriolet','e300 d','e300 diesel','e 300 diesel']) a
UNION ALL SELECT 'Ram', 'ProMaster', 'pro master'
UNION ALL SELECT 'BMW', s || ' Series', s || x FROM unnest(ARRAY['1','2','3','4','5','6','7','8']) s, unnest(ARRAY[' series','-series','series']) x
UNION ALL SELECT 'BMW', 'R1200', 'r1200';

-- "e63 amg s" sits inside "gle63 amg s", so each longer E, C, S, A, B and G name has its three-letter twin.
INSERT INTO _add
SELECT DISTINCT 'Mercedes-Benz', c.model, left(c.p, 2) || n.x
  FROM _class c
  JOIN _class o ON o.p = right(c.p, 1)
  JOIN (SELECT cm.canonical_model AS model, lower(btrim(x)) AS x
          FROM public.canonical_models cm CROSS JOIN LATERAL unnest(cm.aliases) x WHERE lower(cm.make) = 'mercedes-benz'
        UNION SELECT model, alias FROM _add WHERE make = 'Mercedes-Benz') n ON n.model = o.model
 WHERE length(c.p) = 3 AND n.x ~ ('^' || o.p || ' ?[0-9]{2,3}[^0-9]');

-- A name another row already holds, or that is another row's own name, is left where it is.
UPDATE public.canonical_models cm
   SET aliases = cm.aliases || n.add
  FROM (SELECT c.id, array_agg(DISTINCT a.alias ORDER BY a.alias) AS add
          FROM _add a JOIN public.canonical_models c ON lower(c.make) = lower(a.make) AND c.canonical_model = a.model
         WHERE NOT (a.alias = ANY (c.aliases))
           AND NOT EXISTS (SELECT 1 FROM public.canonical_models o
                            WHERE o.id <> c.id AND lower(o.make) = lower(c.make)
                              AND lower(o.canonical_model) <> lower(c.canonical_model)
                              AND (a.alias = ANY (o.aliases) OR lower(o.canonical_model) = a.alias))
         GROUP BY c.id) n
 WHERE cm.id = n.id;

-- Every repaired name must now resolve to its own row.
DO $check$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT t.make, t.txt, t.want, x.canonical_model AS got
      FROM (VALUES ('Ram','1500','1500'), ('Ram','2500','2500'), ('Ram','2500 crew cab','2500'), ('Ram','3500 laramie 4x4','3500'),
                   ('Ram','4500','4500'), ('Ram','5500','5500'), ('Ram','promaster 2500','ProMaster'), ('Ram','1500 crew cab','1500'),
                   ('Mercedes-Benz','c-class','C-Class'), ('Mercedes-Benz','e-class','E-Class'), ('Mercedes-Benz','s-class','S-Class'),
                   ('Mercedes-Benz','g-class','G-Class'), ('Mercedes-Benz','gle 350 4matic','GLE-Class'), ('Mercedes-Benz','glb250 glb 250','GLB-Class'),
                   ('Mercedes-Benz','glc300 4matic','GLC-Class'), ('Mercedes-Benz','gle63 amg s','GLE-Class'), ('Mercedes-Benz','glc43 amg','GLC-Class'), ('Mercedes-Benz','eqe 350 suv','EQE-Class SUV'), ('Mercedes-Benz','eqe 350+','EQE-Class'),
                   ('Mercedes-Benz','280','280'), ('Mercedes-Benz','250','250'),
                   ('BMW','5 series','5 Series'), ('BMW','4 series','4 Series'), ('BMW','3 series','3 Series'), ('BMW','7-series','7 Series'), ('BMW','r1200','R1200')
           ) t(make, txt, want)
      LEFT JOIN LATERAL public.normalize_vehicle_model(t.make, t.txt, NULL) x ON true
     WHERE x.canonical_model IS DISTINCT FROM t.want
  LOOP
    RAISE EXCEPTION 'model_alias_buckets: % "%" resolves to %, expected %', r.make, r.txt, r.got, r.want;
  END LOOP;
END
$check$;
COMMIT;
