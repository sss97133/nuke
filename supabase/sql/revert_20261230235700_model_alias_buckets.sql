-- Reverts 20261230235700_model_alias_buckets.sql: removes the rows it added, stamps its retirements restored, and puts each
-- touched model's alias list back as read on 2026-12-30. The delete fails, on purpose, if anything now references a new row.
-- Vehicles already refolded keep their prior value in superseded_rows.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DELETE FROM public.canonical_models WHERE notes LIKE '[20261230235700]%';
UPDATE public.canonical_model_alias_retirements
   SET restored_at = now(), restored_by = 'agent:app-walk', restore_basis = 'revert of 20261230235700_model_alias_buckets'
 WHERE retired_by = 'agent:app-walk' AND restored_at IS NULL;
UPDATE public.canonical_models cm SET aliases = v.aliases::text[]
  FROM (VALUES
  ('911a4e8f-df96-4d8e-ae46-c917ff836e48', '{"135i coupe","135is","128i convertible","1m coupe","135i convertible"}'),
  ('f0929182-bc90-4687-b675-699561f9ee9d', '{"228i","2 series"}'),
  ('f0c392ce-0968-4b64-923d-bf1bb725fbe7', '{"316i","318i 5-speed","320is","320is 5-speed","323ci","325","325ci convertible","325e","325es","325i convertible","325i convertible 5-speed","325is 5-speed","328i convertible","328i xdrive sports wagon","330ci convertible","335i convertible","e90","e92","f30","m","330","door sedan","735 i","r","30 cs","3 0sa","315","3 15","318 touring","319","320 6","3 series"}'),
  ('6cec831d-4ebd-4f2b-899f-5e0d971a7494', '{"435i","4 series"}'),
  ('9941f2ca-ab9b-463a-95a8-ab68dfa9bbb4', '{"535is","540i sedan","e28","e34","e39","e60","f10"}'),
  ('00000000-0000-4000-f000-000000000177', '{"633csi","633csi 5-speed","635 csi","635csi 5-speed","645","650ci","l6","m635csi"}'),
  ('64cd21cc-9bc1-4a91-9e59-95aa19bb46eb', '{"e23","e32","e38","e65","f01"}'),
  ('33ed74ad-9c1b-4c35-9ed4-723af6cf05ce', '{"840ci coupe","850 csi","850i coupe","8 series","8 x","b12 5 0"}'),
  ('00000000-0000-4000-f000-000000000737', '{"r1200s","r1200rt","r1200c","r1200cl","r1200r","r1200rs","r1200st","r1200gs","r1100s","r1100rt","r1100rs","r1100r","r1100gs","r1150gs","r1150rt","r1150r","r1150rs","r18","r nine t","rninet"}'),
  ('994d7fdd-581c-42ad-8a00-cb613d371f39', '{"250","250s","250 se","280","280s","350sdl"}'),
  ('00000000-0000-4000-f000-000000000102', '{"680s","680 s","s-type","ss","ssk","sskl"}'),
  ('75dcacbc-8a72-4427-8e7f-808e1a79f1d2', '{"a-class"}'),
  ('7b43a268-0f28-47b9-aeb1-8573b231b994', '{"amg","amg gt","amg gt53","amg gt63","amg gt black series","amg gt c","amg gt r","amg gtr","amg gt r pro","amg gt s","gt","gt53","gt63","gt63c4","gt63 pro","gt63 s","gt black series","gt c","gt r","gt roadster","gt r pro","gt s","gts edition 1","slr"}'),
  ('9235c0e2-5d14-4c3a-9ee7-06bfdba0f49e', '{"b-class"}'),
  ('5332bac8-b766-4055-bf9d-77b3517f6973', '{"benz c300","c200","c230","c240","c250","c280","c300","c32","c320","c32 amg","c350","c36","c36 amg","c43","c43 amg","c55","c55 amg","c63","c63 amg","c63 s","c220","c63s","cla250","a160","b250e"}'),
  ('587668de-02b7-43fd-a3a8-ec439bf33c97', '{"cl600","cl500","cl55 amg","cl63 amg","cl65 amg","cl550","cl55"}'),
  ('9d489d74-c998-4eb4-a4fe-3bee553887dc', '{"cla-class"}'),
  ('f078031f-7268-4cd2-a887-39a13ed7cfa8', '{"cle"}'),
  ('582c9554-5a5d-40c0-aca9-88cfaf0e5880', '{"clk350","clk350 convertible","clk500","clk500 convertible","clk55 amg","clk430","clk320","clk320 convertible","benz clk350 convertible","benz clk350","benz clk500","clk63 amg","clk63 amg black series","clk63","clk 63 amg","clk55","clk550"}'),
  ('0379fd73-8b4d-4ab5-bfa2-d747f462f571', '{"cls400","cls450","cls500","cls53 amg","cls550","cls55 amg","cls63 amg","cls-class","cls63","cls"}'),
  ('e011d88f-3e38-4a14-a94c-34b0ad7bed06', '{"170","170 s","170s","170v","230","230ce","240d","240d 4-speed","250c","250ce","280c","280ce","280e","300cd","300ce","300e","300td","300te","400e","500 e","500e","amg e63 s","amg e63 s wagon","benz e320","benz e350","e250","e300","e320","e320 cabriolet","e320 wagon","e350","e350 cabriolet","e350 wagon","e400","e420","e430","e450","e450 4matic wagon","e500","e500 limited","e55","e550","e55 amg","e55 amg wagon","e60","e60 amg","e63","e63 amg","e63 amg s","e63 amg wagon","e63 s","e63s","e63 s 4matic","e63 s 4matic wagon","e63 s amg wagon","e63 s wagon","230e","230c","230te","280te","260e","200e","200","e290","e300d","e280","e220","e","slc300","glc 43","240td","replica","benz","230a","230slk","240 d","250d","250t","280cew","300sl","309d","310 tn","319","320ce","320ml"}'),
  ('52f194aa-adeb-453c-815b-868aedc4dcfd', '{"eqb-class"}'),
  ('54a5b2f8-e948-49e1-82e0-fb97b26d8212', '{"eqc-class"}'),
  ('f441ce02-3dce-44d1-a185-58f51c412526', '{"eqe-class suv"}'),
  ('c41c15d4-2259-4ef4-b9d2-d28b1c4d6dcc', '{"eqs-class suv"}'),
  ('cb06a7fd-48b4-46a5-9f41-efaf9f2d974f', '{"200ge","230g","230ge","240gd","250gd","280ge","290gd","300gd","300ge","350gd","463","amg g 63","amg g 63 6x6","brabus 800","g300","g320","g320 cabriolet","g350","g350d","g36 amg","g500","g500 cabriolet","g55","g550","g550 4x4²","g55 amg","g580","g63","g 63 6x6","g63 amg","g63 amg 6x6","g63 amg 6x6 brabus b63s-700","g65","g650","g650 landaulet","g65 amg","g class","gelaendewagen","gelandewagen","g wagen","g wagon","g-wagon","gwagon","maybach g650","maybach g650 landaulet","w463"}'),
  ('aefcb0d3-5582-47cf-947d-70c320ea63e3', '{"amg glc 43","amg glc 63","amg gle43","amg gle53","amg gle63","benz gl450","benz gl550","cla45","gl350","gl450","gl550","gl63 amg","glc 63","glc63","gle350","gle 63","gle63","gls450","gls550","gls63 amg","gl320","glc300","gle43","gle300d"}'),
  ('3784b21b-732d-45fc-b71c-653aa036444e', '{"gla-class"}'),
  ('88933246-2244-41fb-8b88-97f78e89e987', '{"glb-class"}'),
  ('a1684207-0270-4767-8c83-a8fc451351cf', '{"glc-class"}'),
  ('ffcdc803-448d-42fe-9d97-730e49e9d711', '{"gle-class"}'),
  ('b7e2084b-1f60-44dd-b3d7-64aff3e96736', '{"glk250","glk250 bluetec 4matic","glk350","glk350 4matic","glk-class","glk- class","glk class"}'),
  ('9d6787e0-bdd4-4802-83ae-b2cd101314b2', '{"gls 450","gls450","gls 550","gls550","gls 580","gls580","gls600","gls 63","gls63","gls-class"}'),
  ('7c101a64-fc8a-4070-8c9a-7983420c9717', '{"gla250","gla 45","gla45","m-class","ml320","ml350","ml350 4matic","ml350 bluetec 4matic","ml430","ml500","ml550","ml55 amg","ml63","ml63 amg","ml250","ml450","ml58","ml"}'),
  ('f4011f49-98c8-4de0-9e8b-a903377793c2', '{"r350","r350 4matic","r500","r63","r63 amg","r-class","r320"}'),
  ('48da78ba-2925-481d-9d2c-93193f86108d', '{"220 se","220se","220seb","220se cabriolet","220se coupe","250se","280se","280se 3.5","280se cabriolet","280se coupe","280sel","300sdl","300se","300sel","300sel 3.5","300sel 4.5","300sel 6.3","380se","380 sec","380sec","380sel","420 sec","420sec","420sel","450se","450 sel","450sel","450sel 6.9","500 sec","500sec","500sel","560 sec","560sec","560sel","600sec","600sel","benz s500","benz s550","cl63","cl65","maybach","maybach gls","maybach s","maybach s680","s320","s350","s400","s420","s430","s450","s500","s550","s55 amg","s560","s580","s600","s63","s63 amg","s63 cabriolet 4matic","s63 coupe","s65","s650","s650 cabriolet","s65 amg","s65 coupe","s65 sedan","s class","230s","220sb","350sd","350se","400se","400sel","500se","500s","600se","s55"}'),
  ('096b4744-499c-40d6-8c17-a7b4064f66c4', '{"190 sl","190sl","190sl roadster","230 sl","230sl","250 sl","250sl","280sl","280slc","280sl roadster","300sl","300 sl roadster","300sl roadster","350sl","350slc","380sl","380slc","380sl convertible","450sl","450 slc","450slc","450sl convertible","500sl","500slc","500sl convertible","560sl","560sl convertible","560sl roadster","600sl","amg slc43","-benz 560sl","benz 560sl","benz 560sl convertible","-benz sl500","benz sl500","benz sl500 convertible","benz sl500 roadster","benz sl550","benz sl550 convertible","sl280","sl320","sl400","sl43","sl450","sl 500","sl500","sl500 convertible","sl500 roadster","sl55","sl 550","sl550","sl550 convertible","sl55 amg","sl 600","sl600","sl63","sl63 amg","sl65","sl65 amg","sl680","320sl","sl500r","sl560","sl72","sl73"}'),
  ('512cfeb0-56d8-4c92-9397-9d445bcd0daa', '{"slc-class"}'),
  ('383a2611-d11b-4793-92b1-f89fd9bc2400', '{"slk","slk230","slk250","slk280","slk300","slk32","slk320","slk32 amg","slk350","slk55","slk55 amg","slk-class"}'),
  ('b8be2810-aeda-4869-bfeb-e437450a4a7f', '{"slr mclaren"}'),
  ('00000000-0000-4000-e000-000000002010', '{"sls amg","sls amg roadster","sls amg black series","sls amg gt","sls amg gt final edition","sls"}'),
  ('00000000-0000-4000-f000-000000000118', '{"1500","1500 trx","2500","3500","4500","4x4","5500","crew cab","crew cab 4x4","havoc","mega","mega cab","power wagon","promaster","trx","d250","laramie","pro master","quad cab"}')
  ) v(id, aliases)
 WHERE cm.id = v.id::uuid;
COMMIT;
