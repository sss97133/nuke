-- Model-text vocabularies, first ten families by dollars sold without one (20261213030300).
-- Rule rows: vehicle_decode_rules, rule_key model_text_token, 156 rows for 10 families
-- (20261210093100 holds the decoder, 20261213010100 the fold key and label_whole). Families:
--   Ferrari 250 GT, Mercedes-Benz SL, Ford GT, Shelby Cobra, Ford Bronco, Chevrolet Chevelle, Dodge Challenger,
--   Ferrari 275, Toyota Land Cruiser, Porsche 356
-- A family with a trim row is curated: its sub-model is family + badge, or the badge's own label when the row says
-- label_whole (the designation is the car: "250 GTO", "280SL", "R-Type Continental"), and a name no row reads folds
-- to the bare family. Families that hold cars of another model (the family assignment upstream is wrong) give those
-- cars label_whole rows, so they do not sit in the bare family. Families with no trim row here get strip tokens only.
-- model_name_decode_tick_v1 re-folds every name (the rules version changes); vehicle_model_text_decode_tick_v1 picks
-- up the newly curated families. vehicles.model is not edited.
-- Also: model_name_decode_tick_v1 decodes in passes of 1,000 names (see the end of this file).
-- Revert: supabase/sql/revert_20261213030300_model_text_vocab_batch1.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

INSERT INTO public.vehicle_decode_rules (rule_key, make, model, code, qualifiers, value, citation_class, citation_url,
                                         citation_title, citation_locator, cited_on)
SELECT 'model_text_token', r.make, r.model, r.code,
       jsonb_build_object('slot', r.slot, 'pattern', r.pattern, 'priority', r.priority) || r.flags::jsonb,
       jsonb_build_object('label', r.label),
       'web_reference', r.citation_url,
       'Wikipedia: ' || replace(substring(r.citation_url from '/wiki/(.*)$'), '_', ' '),
       'model-text token vocabulary (' || r.slot || ')', DATE '2026-12-12'
FROM (VALUES
-- make, family, slot, code, label, pattern (POSIX ARE over the lower-cased, space-collapsed model text), priority, flags, citation
-- ── Ferrari 250 GT ──
('Ferrari','250 GT','trim','GTO','250 GTO','\m250 ?gto\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_250_GTO'),
('Ferrari','250 GT','trim','LM','250 LM','\m250 ?lm\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_250_LM'),
('Ferrari','250 GT','trim','TESTA_ROSSA','250 Testa Rossa','\m250 test[ae] ?rossa\M|\m250 ?tr[c0-9]*\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_250_Testa_Rossa'),
('Ferrari','250 GT','trim','MM','250 MM','\m250 ?mm\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_250_MM'),
('Ferrari','250 GT','trim','P','250 P','\m250 ?p\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_P'),
('Ferrari','250 GT','trim','P412','412 P','\m412 ?p\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_P'),
('Ferrari','250 GT','trim','MM340','340 MM','\m340 ?mm\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_340'),
('Ferrari','250 GT','trim','SPORT225','225 Sport','\m225 ?s(?:port)?\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_225_S'),
('Ferrari','250 GT','trim','EUROPA','250 Europa','\m(?:250 )?europa(?: gt)?\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_250'),
('Ferrari','250 GT','trim','GTE','250 GTE','\m250 ?gt ?/?e\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_250_GT/E'),
('Ferrari','250 GT','trim','CALIFORNIA_SWB','SWB California Spider','\mswb cal(?:ifornia)?(?: sp[iy]der)?\M',66,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_California_Spyder'),
('Ferrari','250 GT','trim','CALIFORNIA_LWB','LWB California Spider','\mlwb cal(?:ifornia)?(?: sp[iy]der)?\M',66,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_California_Spyder'),
('Ferrari','250 GT','trim','CALIFORNIA','California Spider','\mcalifornia(?: sp[iy]der)?\M',58,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_California_Spyder'),
('Ferrari','250 GT','trim','SWB','SWB Berlinetta','\m(?:berlinetta )?swb(?: berlinetta)?\M|\mpasso corto\M',50,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_SWB'),
('Ferrari','250 GT','trim','TDF','Tour de France','\mtour de france\M|\mtdf\M|\m14-louver\M',50,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_Berlinetta'),
('Ferrari','250 GT','trim','LUSSO','Lusso','\mlusso\M|\m(?:250 ?)?gt ?/ ?l\M',52,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_Lusso'),
('Ferrari','250 GT','trim','BOANO','Boano','\mboano\M|\mlow[- ]?roof\M',45,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_Coup%C3%A9'),
('Ferrari','250 GT','trim','ELLENA','Ellena','\mellena\M',45,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_Coup%C3%A9'),
('Ferrari','250 GT','trim','CABRIOLET_S1','Cabriolet Series I','\mcabriolet series (?:i|1)\M|\mseries (?:i|1) cabriolet\M',55,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_Cabriolet'),
('Ferrari','250 GT','trim','CABRIOLET_S2','Cabriolet Series II','\mcabriolet series (?:ii|2)\M|\mseries (?:ii|2) cabriolet\M',55,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_Cabriolet'),
('Ferrari','250 GT','trim','CABRIOLET','Cabriolet','\mcabriolet\M',40,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_Cabriolet'),
('Ferrari','250 GT','trim','PF_COUPE','Pinin Farina Coupe','\mpinin ?farina(?: coup[eé])?\M|\mpf coup[eé]\M',35,'{}','https://en.wikipedia.org/wiki/Ferrari_250_GT_Coup%C3%A9'),
-- ── Mercedes-Benz SL ──
('Mercedes-Benz','SL','trim','SL65_BLACK','SL65 AMG Black Series','\msl ?65(?: ?amg)? black series\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class_(R230)'),
('Mercedes-Benz','SL','trim','SL65','SL65 AMG','\msl ?65(?: ?amg)?\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class_(R230)'),
('Mercedes-Benz','SL','trim','SL63','SL63 AMG','\msl ?63(?: ?amg)?\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class'),
('Mercedes-Benz','SL','trim','SL55','SL55 AMG','\msl ?55(?: ?amg)?\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class'),
('Mercedes-Benz','SL','trim','SL43','SL43 AMG','\msl ?43(?: ?amg)?\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-AMG_SL_(R232)'),
('Mercedes-Benz','SL','trim','SL60','SL60 AMG','\msl ?60(?: ?amg)?\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class_(R129)'),
('Mercedes-Benz','SL','trim','SL73','SL73 AMG','\msl ?7[23](?: ?amg)?\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class_(R129)'),
('Mercedes-Benz','SL','trim','MECHATRONIK','M-SL by Mechatronik','\mmechatronik\M',75,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_W113'),
('Mercedes-Benz','SL','trim','GULLWING_300','300 SL Gullwing','\m300 ?sl (?:alloy )?(?:gullwing|coup[eé])\M|\mgullwing\M',62,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_300_SL'),
('Mercedes-Benz','SL','trim','ROADSTER_300','300 SL Roadster','\m300 ?sl roadster\M',62,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_300_SL'),
('Mercedes-Benz','SL','trim','NUMBER_SL','Number SL','\m(?:190|220|230|250|280|300|320|350|380|420|450|500|560|600) ?slc?\M',45,'{"label_whole":true,"label_case":"upper"}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class'),
('Mercedes-Benz','SL','trim','SL_NUMBER','SL number','\msl ?(?:280|300|320|350|380|400|420|450|500|550|560|580|600|680)\M',45,'{"label_whole":true,"label_case":"upper"}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class'),
('Mercedes-Benz','SL','trim','SL500R','SL500','\msl ?500r\M',46,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class_(R230)'),
('Mercedes-Benz','SL','trim','W113','W113 SL','\mw113\M',20,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_W113'),
('Mercedes-Benz','SL','trim','R107','R107 SL','\mr107\M',20,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_R107_and_C107'),
('Mercedes-Benz','SL','trim','R129','R129 SL','\mr129\M',20,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class_(R129)'),
('Mercedes-Benz','SL','trim','R230','R230 SL','\mr230\M',20,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class_(R230)'),
('Mercedes-Benz','SL','trim','R231','R231 SL','\mr231\M',20,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-Benz_SL-Class_(R231)'),
('Mercedes-Benz','SL','trim','R232','R232 SL','\mr232\M',20,'{"label_whole":true}','https://en.wikipedia.org/wiki/Mercedes-AMG_SL_(R232)'),
-- ── Ford GT ──
('Ford','GT','trim','RS200_EVO','RS200 Evolution','\mrs ?200 evo(?:lution)?\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_RS200'),
('Ford','GT','trim','RS200','RS200','\mrs ?200\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_RS200'),
('Ford','GT','trim','GT40','GT40','\mgt ?40\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_GT40'),
('Ford','GT','trim','MK_II','Mk II','\mmk ?(?:ii|2)\M',55,'{}','https://en.wikipedia.org/wiki/Ford_GT'),
('Ford','GT','trim','GTX1','GTX1','\mgtx-?1\M',55,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_GT'),
('Ford','GT','trim','CARBON_SERIES','Carbon Series','\m(?:liquid )?carbon(?: series)?\M',50,'{}','https://en.wikipedia.org/wiki/Ford_GT'),
('Ford','GT','trim','COMPETITION_SERIES','Competition Series','\mcompetition series\M',50,'{}','https://en.wikipedia.org/wiki/Ford_GT'),
('Ford','GT','trim','STUDIO_COLLECTION','Studio Collection','\mstudio collection(?: series)?\M',50,'{}','https://en.wikipedia.org/wiki/Ford_GT'),
('Ford','GT','trim','HERITAGE','Heritage Edition','\m(?:[0-9]{2} |alan mann )?heritage(?: edition| series)?\M',45,'{}','https://en.wikipedia.org/wiki/Ford_GT'),
('Ford','GT','trim','GT40_MK_IV','GT40','\mgt (?:mk|mark) ?iv\M',60,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_GT40'),
('Ford','GT','trim','CORTINA_GT','Cortina GT','\mcortina\M',90,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_Cortina'),
('Ford','GT','trim','CAPRI_GT','Capri GT','\mcapri\M',90,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_Capri'),
('Ford','GT','trim','TORINO_GT','Torino GT','\mtorino\M',90,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_Torino'),
('Ford','GT','trim','T5_GT','T5 GT','\mt-?5\M',90,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_T5'),
('Ford','GT','trim','CORCEL_GT','Corcel GT','\mcorcel\M',90,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_Corcel'),
('Ford','GT','trim','MUSTANG_GT','Mustang GT','\mmustang\M',90,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_Mustang'),
-- ── Shelby Cobra ──
('Shelby','Cobra','trim','KING_COBRA','King Cobra','\mking cobra\M',80,'{"label_whole":true}','https://en.wikipedia.org/wiki/Cooper_Monaco'),
('Shelby','Cobra','trim','GT40','GT40','\mgt ?40\M',75,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ford_GT40'),
('Shelby','Cobra','trim','GT500KR','GT500KR','\mgt ?-?500 ?kr\M',72,'{"label_whole":true}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Shelby','Cobra','trim','GT500','GT500','\mgt ?-?500(?:cr)?\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Shelby','Cobra','trim','GT350R','GT350R','\mgt ?-?350 ?r\M',72,'{"label_whole":true}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Shelby','Cobra','trim','GT350H','GT350H','\mgt ?-?350 ?h\M|\mgt ?-?350 hertz\M',72,'{"label_whole":true}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Shelby','Cobra','trim','GT350','GT350','\mgt ?-?350\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Shelby','Cobra','trim','CSX9000','Daytona Coupe CSX9000','\mcsx ?9[0-9]{3}\M',68,'{}','https://en.wikipedia.org/wiki/Shelby_Daytona'),
('Shelby','Cobra','trim','DAYTONA','Daytona Coupe','\mdaytona(?: coupe)?\M',65,'{}','https://en.wikipedia.org/wiki/Shelby_Daytona'),
('Shelby','Cobra','trim','CSX8000','CSX8000','\mcsx ?8[0-9]{3}\M',62,'{}','https://en.wikipedia.org/wiki/AC_Cobra'),
('Shelby','Cobra','trim','CSX7000','CSX7000','\mcsx ?7[0-9]{3}\M',62,'{}','https://en.wikipedia.org/wiki/AC_Cobra'),
('Shelby','Cobra','trim','CSX6000','CSX6000','\mcsx ?6[0-9]{3}\M',62,'{}','https://en.wikipedia.org/wiki/AC_Cobra'),
('Shelby','Cobra','trim','CSX4000','CSX4000','\mcsx ?4[0-9]{3}\M|\mcobra 4000\M',62,'{}','https://en.wikipedia.org/wiki/AC_Cobra'),
('Shelby','Cobra','trim','CSX1000','CSX1000','\mcsx ?1[0-9]{3}\M',62,'{}','https://en.wikipedia.org/wiki/AC_Cobra'),
('Shelby','Cobra','trim','C427_SC','427 S/C','\m427 ?s ?/ ?c\M|\m427 [''‘]?semi[- ]competition\M',58,'{}','https://en.wikipedia.org/wiki/AC_Cobra'),
('Shelby','Cobra','trim','C427','427','\m427\M|\mcsx ?3[0-9]{3}\M',50,'{}','https://en.wikipedia.org/wiki/AC_Cobra'),
('Shelby','Cobra','trim','C289','289','\m289(?:ci|fia)?\M|\mcsx ?2[0-9]{3}\M|\mdragon snake\M',50,'{}','https://en.wikipedia.org/wiki/AC_Cobra'),
('Shelby','Cobra','trim','C260','260','\m260\M',50,'{}','https://en.wikipedia.org/wiki/AC_Cobra'),
('Shelby','Cobra','trim','GT_H','GT-H','\mgt-h\M',72,'{"label_whole":true}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
('Shelby','Cobra','trim','MUSTANG','Mustang','\mmustang\M',10,'{"label_whole":true}','https://en.wikipedia.org/wiki/Shelby_Mustang'),
-- ── Ford Bronco ──
('Ford','Bronco','trim','RAPTOR','Raptor','\mraptor\M',70,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','FIRST_EDITION','First Edition','\mfirst edition\M',65,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','HERITAGE','Heritage Edition','\mheritage(?! bronco)(?: limited)?(?: edition)?\M',64,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','WILDTRAK','Wildtrak','\mwildtrak\M',60,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','BADLANDS','Badlands','\mbadlands\M',60,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','EVERGLADES','Everglades','\meverglades\M',60,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','OUTER_BANKS','Outer Banks','\mouter banks\M',60,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','BLACK_DIAMOND','Black Diamond','\mblack diamond\M',60,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','BIG_BEND','Big Bend','\mbig bend\M',60,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','STROPPE_BAJA','Stroppe Baja','\m(?:bill )?stroppe(?: baja)?\M|\mbaja\M',62,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','EDDIE_BAUER','Eddie Bauer','\meddie bauer\M',55,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','FREE_WHEELING','Free Wheeling','\mfree[- ]?wheelin[g'']?\M',54,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','RANGER_XLT','Ranger XLT','\mranger xlt\M',52,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','XLT','XLT','\mxlt(?: lariat)?\M',50,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','RANGER','Ranger','\mranger\M',48,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','EXPLORER','Explorer','\mexplorer\M',46,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','XL','XL','\mxl\M',40,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','HALF_CAB','Half-Cab','\mhalf[- ]?cab\M|\mu14\M',35,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','ROADSTER_U13','Roadster','\mu13\M',35,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','engine','CID','Engine','\m(?:170|200|289|302|351|400)\M',20,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Ford_Bronco'),
('Ford','Bronco','trim','DR','DR','\mbronco dr\M',62,'{}','https://en.wikipedia.org/wiki/Ford_Bronco'),
-- ── Chevrolet Chevelle ──
('Chevrolet','Chevelle','trim','YENKO','Yenko','\myenko(?:/sc)?\M',60,'{}','https://en.wikipedia.org/wiki/Yenko_Chevrolet'),
('Chevrolet','Chevelle','trim','COPO','COPO','\mcopo\M',60,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
('Chevrolet','Chevelle','trim','BALDWIN_MOTION','Baldwin-Motion','\mbaldwin[- ]motion\M',60,'{}','https://en.wikipedia.org/wiki/Baldwin-Motion'),
('Chevrolet','Chevelle','trim','Z16','Z16','\mz-?16\M',58,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
('Chevrolet','Chevelle','trim','SS','SS','\mss ?-?(?:396|454|427)?\M|\msuper sport\M|\mls-?6\M',50,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
('Chevrolet','Chevelle','trim','LAGUNA','Laguna','\mlaguna(?: type)?(?: s-?3)?\M',45,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle_Laguna'),
('Chevrolet','Chevelle','trim','HEAVY_CHEVY','Heavy Chevy','\mheavy chevy\M',45,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
('Chevrolet','Chevelle','trim','MALIBU','Malibu','\mmalibu\M',40,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
('Chevrolet','Chevelle','trim','CONCOURS','Concours','\mconcours\M',40,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
('Chevrolet','Chevelle','trim','C300','300','\m300(?: deluxe)?\M',35,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
('Chevrolet','Chevelle','trim','NOMAD','Nomad','\mnomad\M',35,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
('Chevrolet','Chevelle','trim','GREENBRIER','Greenbrier','\mgreenbrier\M',35,'{}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
('Chevrolet','Chevelle','engine','CID','Engine','\m(?:283|307|327|350|396|402|427|454)\M',20,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Chevrolet_Chevelle'),
-- ── Dodge Challenger ──
('Dodge','Challenger','trim','DEMON_170','SRT Demon 170','\m(?:srt )?demon 170\M',80,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
('Dodge','Challenger','trim','DEMON','SRT Demon','\m(?:srt )?demon\M',75,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
('Dodge','Challenger','trim','SUPER_STOCK','SRT Super Stock','\m(?:srt )?super stock\M',72,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
('Dodge','Challenger','trim','HELLCAT_REDEYE','SRT Hellcat Redeye','\m(?:srt )?hellcat redeye\M|\mredeye\M',70,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
('Dodge','Challenger','trim','HELLCAT','SRT Hellcat','\m(?:srt )?hellcat\M|\m(?:srt )?jailbreak\M',65,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
('Dodge','Challenger','trim','DRAG_PAK','Drag Pak','\mdrag pa(?:c)?k\M',64,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
('Dodge','Challenger','trim','SCAT_PACK','R/T Scat Pack','\m(?:r ?/? ?t )?scat pa(?:c)?k\M',60,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
('Dodge','Challenger','trim','SRT8','SRT8','\msrt ?[-/]? ?8\M|\msrt 392\M|\m392\M|\msrt\M',55,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
('Dodge','Challenger','trim','TA','T/A','\mt ?/? ?a\M|\mtrans am\M',52,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(1970)'),
('Dodge','Challenger','trim','RT','R/T','\mr ?/? ?t\M',50,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger'),
('Dodge','Challenger','trim','RALLYE','Rallye','\mrallye\M',45,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(1970)'),
('Dodge','Challenger','trim','SXT','SXT','\msxt\M',40,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
('Dodge','Challenger','trim','SE','SE','\mse\M',38,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger'),
('Dodge','Challenger','engine','CID','Engine','\m(?:318|340|383|426|440)(?: (?:hemi|six[- ]pack|magnum))?\M|\mhemi\M|\msix[- ]pack\M',20,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Dodge_Challenger_(1970)'),
('Dodge','Challenger','trim','BLACK_GHOST','Black Ghost','\mblack ghost\M',74,'{}','https://en.wikipedia.org/wiki/Dodge_Challenger_(2008)'),
-- ── Ferrari 275 ──
('Ferrari','275','trim','NART','GTS/4 NART Spider','\mnart\M|\m(?:275 ?)?gts ?/ ?4\M',70,'{}','https://en.wikipedia.org/wiki/Ferrari_275'),
('Ferrari','275','trim','GTB_C','GTB/C','\m(?:275 ?)?gtb ?/ ?c\M|\m(?:275 ?)?gtb ?/ ?lm\M|\m(?:275 ?)?gtb competizione\M',65,'{}','https://en.wikipedia.org/wiki/Ferrari_275'),
('Ferrari','275','trim','GTB4','GTB/4','\m(?:275 ?)?gtb ?/ ?4\M',60,'{}','https://en.wikipedia.org/wiki/Ferrari_275'),
('Ferrari','275','trim','GTB','GTB','\m(?:275 ?)?gtb(?: ?/ ?(?:2|6c))?\M',50,'{}','https://en.wikipedia.org/wiki/Ferrari_275'),
('Ferrari','275','trim','GTS','GTS','\m(?:275 ?)?gts\M',50,'{}','https://en.wikipedia.org/wiki/Ferrari_275'),
('Ferrari','275','trim','LUSSO_250','250 GT Lusso','\m250 ?gt(?: ?/ ?l)?(?: berlinetta)? lusso\M|\m250 ?gt ?/ ?l\M|\mlusso\M',80,'{"label_whole":true}','https://en.wikipedia.org/wiki/Ferrari_250_GT_Lusso'),
-- ── Toyota Land Cruiser ──
('Toyota','Land Cruiser','trim','SERIES_CODE','Series code','\m(?:fj|bj|hj|fzj|hzj|hdj|uzj|urj|kzj|kdj|lj|pzj|rzj|vzj|vdj|grj|oj) ?-?[0-9]{2,3}(?![0-9])',60,'{"label_case":"upper"}','https://en.wikipedia.org/wiki/Toyota_Land_Cruiser'),
('Toyota','Land Cruiser','trim','J250','J250','\mj250\M',60,'{}','https://en.wikipedia.org/wiki/Toyota_Land_Cruiser_(J250)'),
('Toyota','Land Cruiser','trim','SERIES_NUMBER','Series','\m(?:[2-9]0|100|200|300)[- ]series\M|\mseries (?:[2-9]0|100|200|300)\M',40,'{"label_case":"initcap"}','https://en.wikipedia.org/wiki/Toyota_Land_Cruiser'),
('Toyota','Land Cruiser','trim','PRADO','Prado','\mprado\M',30,'{}','https://en.wikipedia.org/wiki/Toyota_Land_Cruiser_Prado'),
('Toyota','Land Cruiser','trim','MEGA_CRUISER','Mega Cruiser','\mmega cruiser\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Toyota_Mega_Cruiser'),
-- ── Porsche 356 ──
('Porsche','356','trim','TRACTOR','Porsche-Diesel Tractor','\mtractors?\M|\mporsche-diesel\M|\mallgaier\M|\mjunior\M|\mdiesel (?:super|standard|master)\M|\m(?:standard|super|master) ?[a-z]? ?[0-9]{3}\M|\m[0-9]{3} standard\M|\m21[789]\M',90,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche-Diesel'),
('Porsche','356','trim','REPLICA','Replica','\mreplica\M|\mre-?creation\M|\mvintage speedsters?\M|\mvintage motorcars\M|\mjps(?: motorsports)?\M|\mintermeccanica\M|\mbeck\M|\mcmc\M|\mfiberfab\M|\mclassic motor carriages\M',96,'{}','https://en.wikipedia.org/wiki/Porsche_356'),
('Porsche','356','trim','P911_AMERICA','911 America Roadster','\m(?:911|964) america roadster\M',88,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_964'),
('Porsche','356','trim','P911','911','\m911 ?(?:t|targa)?\M',85,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_911'),
('Porsche','356','trim','P597','597 Jagdwagen','\m597\M|\mjagdwagen\M',85,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_597'),
('Porsche','356','trim','BOXSTER','Boxster','\mboxs?ter\M',85,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_Boxster'),
('Porsche','356','trim','P928','928','\m928(?:gts?|s4?)?\M',85,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_928'),
('Porsche','356','trim','CARRERA','Carrera','\mcarrera(?: 2| gs ?/ ?gt| gs| gt)?\M',70,'{}','https://en.wikipedia.org/wiki/Porsche_356'),
('Porsche','356','trim','SPEEDSTER','Speedster','\mspeedster\M',65,'{}','https://en.wikipedia.org/wiki/Porsche_356'),
('Porsche','356','trim','AMERICA_ROADSTER','America Roadster','\mamerica roadster\M',60,'{}','https://en.wikipedia.org/wiki/Porsche_356'),
('Porsche','356','trim','PRE_A','356 Pre-A','\m(?:356 )?[''"‘«]? ?pr[eé]-? ?a\M',56,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_356'),
('Porsche','356','trim','SC','356SC','\m356 ?sc\M|\m1600 ?sc\M|\msc\M',55,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_356'),
('Porsche','356','trim','C','356C','\m356 ?c\M',50,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_356'),
('Porsche','356','trim','B','356B','\m356 ?b\M|\m356 ?t-?[56] ?b\M|\mb?t-?[56]\M|\msuper 90\M',50,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_356'),
('Porsche','356','trim','A','356A','\m356 ?a\M|\mt-?[12]\M|\mconvertible d\M',50,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_356'),
('Porsche','356','trim','SPYDER_550','550 Spyder','\mspyder\M',40,'{"label_whole":true}','https://en.wikipedia.org/wiki/Porsche_550'),
('Toyota','Land Cruiser','trim','BANDEIRANTE','Bandeirante','\mbandeirante\M',30,'{}','https://en.wikipedia.org/wiki/Toyota_Bandeirante'),
('Toyota','Land Cruiser','trim','BLIZZARD','Blizzard','\mblizzard\M',70,'{"label_whole":true}','https://en.wikipedia.org/wiki/Daihatsu_Taft_(F10)'),
-- ── every make: "re creation" written apart is the tribute word too ──
(NULL,NULL,'presentation','TRIBUTE_SPACED','Tribute','\mre creation\M',12,'{"holds_badge":true}','https://en.wikipedia.org/wiki/Replica_vehicle')
) AS r(make, model, slot, code, label, pattern, priority, flags, citation_url)
ON CONFLICT DO NOTHING;

COMMIT;

-- The tick decodes in passes of 1,000 names. 20261213010100 raised the batch to 4,000 in one decoder call and the
-- first such tick ran into its 50 s statement timeout (cron.job_run_details 2026-12-13 03:39 UTC); nothing was lost
-- (the tick is one transaction), but no name re-folded until this lands.
SET lock_timeout = '5s';
SET statement_timeout = '60s';
CREATE OR REPLACE FUNCTION public.model_name_decode_tick_v1(p_limit integer DEFAULT 2000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE v_ver text; v_n int := 0; v_l int := 0; v_c int; v_lo int := 1; v_total int; v_t0 timestamptz := clock_timestamp();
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
     WHERE nullif(btrim(m.model), '') IS NOT NULL   -- names with no family (family_key 'other') fold too, by their own text
       AND (d.brand IS NULL OR d.rules_version <> v_ver OR d.model_text IS DISTINCT FROM m.model)
     ORDER BY (EXISTS (SELECT 1 FROM cur WHERE cur.mk = lower(m.brand) AND cur.fm = lower(m.family))) DESC,
              m.usd DESC NULLS LAST, m.brand, m.family_key, m.model_key
     LIMIT p_limit)
  SELECT array_agg(t.brand ORDER BY t.brand, t.family_key, t.model_key), array_agg(t.family_key ORDER BY t.brand, t.family_key, t.model_key),
         array_agg(t.model_key ORDER BY t.brand, t.family_key, t.model_key), array_agg(t.family ORDER BY t.brand, t.family_key, t.model_key),
         array_agg(t.model ORDER BY t.brand, t.family_key, t.model_key)
    INTO b, fk, mk, fam, mdl FROM todo t;
  IF b IS NOT NULL THEN
  -- 1,000 names a pass: the decoder's overlap step is superlinear in batch size (measured live 2026-12-13: 1,000 names
  -- 1.2 s, 4,000 names 14.8 s), and a tick that has spent 40 s keeps the rest for the next one
  v_total := array_length(b, 1);
  WHILE v_lo <= v_total LOOP

  INSERT INTO public.model_name_decodes AS t (brand, family_key, model_key, family, model_text, sub_model, sub_model_key, sub_model_decoded, curated,
    trim_code, trim_label, trim_match, trim_rule_id, badge_held_by,
    body_code, body_label, body_match, body_rule_id,
    transmission_code, transmission_label, transmission_match, transmission_rule_id,
    engine_code, engine_label, engine_match, engine_rule_id,
    edition_code, edition_label, edition_match, edition_rule_id,
    option_code, option_label, option_match, option_rule_id,
    generation_code, generation_label, generation_match, generation_rule_id,
    presentation_code, presentation_label, presentation_match, presentation_rule_id,
    residual, rules_version, decoded_at)
  SELECT b[v_lo + x.ord - 1], fk[v_lo + x.ord - 1], mk[v_lo + x.ord - 1], fam[v_lo + x.ord - 1], mdl[v_lo + x.ord - 1], x.sub_model, x.sub_model_key, x.sub_model, x.curated,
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
    FROM public.model_text_decode_v1(b[v_lo : v_lo + 999], fam[v_lo : v_lo + 999], mdl[v_lo : v_lo + 999]) x
  ON CONFLICT (brand, family_key, model_key) DO UPDATE SET
    family = EXCLUDED.family, model_text = EXCLUDED.model_text, sub_model = EXCLUDED.sub_model,
    sub_model_key = EXCLUDED.sub_model_key, sub_model_decoded = EXCLUDED.sub_model_decoded, curated = EXCLUDED.curated,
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
  GET DIAGNOSTICS v_c = ROW_COUNT;
  v_n := v_n + v_c;
  v_lo := v_lo + 1000;
  EXIT WHEN clock_timestamp() - v_t0 > interval '40 seconds';
  END LOOP;
  END IF;

  -- fold key and one label per key, for every family this tick touched and every row that has no key yet
  WITH fam AS (
    SELECT DISTINCT u.brand, u.family_key FROM unnest(b, fk) AS u(brand, family_key)
    UNION
    SELECT DISTINCT d.brand, d.family_key FROM public.model_name_decodes d WHERE d.fold_key IS NULL),
  famrx AS (  -- the family's own name as a pattern, any separator between its parts; only names of 4+ characters
    SELECT f.brand, f.family_key,
           CASE WHEN length(regexp_replace(lower(coalesce(max(d.family), '')), '[^[:alnum:]]+', '', 'g')) >= 4
                THEN '\m' || regexp_replace(btrim(regexp_replace(lower(max(d.family)), '[^[:alnum:]]+', ' ', 'g')), ' ', '[^[:alnum:]]*', 'g') || '\M' END AS rx
      FROM fam f JOIN public.model_name_decodes d ON d.brand = f.brand AND d.family_key = f.family_key
     GROUP BY f.brand, f.family_key),
  rws AS (
    SELECT d.brand, d.family_key, d.model_key, d.curated, coalesce(d.sub_model_decoded, d.sub_model) AS spelling,
           regexp_replace(replace(replace(replace(translate(CASE WHEN x.rx IS NULL THEN lower(coalesce(d.sub_model_decoded, d.sub_model))
                                         ELSE regexp_replace(lower(coalesce(d.sub_model_decoded, d.sub_model)), x.rx, ' ', 'g') END,
                                    '×', 'x'), '½', ' 1/2'), '¼', ' 1/4'), '¾', ' 3/4'), '[^[:alnum:]]+', '', 'g') AS k
      FROM public.model_name_decodes d JOIN famrx x ON x.brand = d.brand AND x.family_key = d.family_key),
  grp AS (
    SELECT r.brand, r.family_key, r.k, r.spelling, bool_or(r.curated) AS curated,
           coalesce(sum(m.sold), 0) AS sold, coalesce(sum(m.usd), 0) AS usd, count(*) AS n
      FROM rws r
      LEFT JOIN public.mv_family_market m ON m.brand = r.brand AND m.family_key = r.family_key AND m.model_key = r.model_key
     GROUP BY r.brand, r.family_key, r.k, r.spelling),
  canon AS (  -- canonical_models spellings of the make, keyed the same way inside each family
    SELECT x.brand, x.family_key,
           regexp_replace(replace(replace(replace(translate(CASE WHEN x.rx IS NULL THEN lower(cs.s) ELSE regexp_replace(lower(cs.s), x.rx, ' ', 'g') END,
                                    '×', 'x'), '½', ' 1/2'), '¼', ' 1/4'), '¾', ' 3/4'), '[^[:alnum:]]+', '', 'g') AS k,
           (array_agg(cs.s ORDER BY cs.pri, cs.s COLLATE "C"))[1] AS spelling
      FROM famrx x
      JOIN public.canonical_models cm ON lower(cm.make) = lower(x.brand)
      CROSS JOIN LATERAL (VALUES (1, btrim(cm.canonical_model)), (2, btrim(cm.canonical_series))) AS cs(pri, s)
     WHERE nullif(cs.s, '') IS NOT NULL
     GROUP BY 1, 2, 3),
  lab AS (
    SELECT DISTINCT ON (g.brand, g.family_key, g.k) g.brand, g.family_key, g.k,
           CASE WHEN g.curated THEN g.spelling ELSE coalesce(c.spelling, g.spelling) END AS label
      FROM grp g
      LEFT JOIN canon c ON c.brand = g.brand AND c.family_key = g.family_key AND c.k = g.k
     ORDER BY g.brand, g.family_key, g.k, g.sold DESC, g.usd DESC, g.n DESC, g.spelling COLLATE "C")
  UPDATE public.model_name_decodes d
     SET fold_key = r.k, sub_model = l.label,
         sub_model_key = btrim(regexp_replace(lower(l.label), '[^[:alnum:]]+', ' ', 'g'))
    FROM rws r JOIN lab l ON l.brand = r.brand AND l.family_key = r.family_key AND l.k = r.k
   WHERE d.brand = r.brand AND d.family_key = r.family_key AND d.model_key = r.model_key
     AND (d.fold_key IS DISTINCT FROM r.k OR d.sub_model IS DISTINCT FROM l.label
          OR d.sub_model_key IS DISTINCT FROM btrim(regexp_replace(lower(l.label), '[^[:alnum:]]+', ' ', 'g')));
  GET DIAGNOSTICS v_l = ROW_COUNT;
  RETURN jsonb_build_object('decoded', v_n, 'relabeled', v_l, 'rules_version', v_ver,
                            'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
END $function$;
REVOKE ALL ON FUNCTION public.model_name_decode_tick_v1(integer) FROM PUBLIC, anon, authenticated;

SELECT cron.schedule('model-name-decode', '*/3 * * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '120s'; SET lock_timeout = '2s'; SELECT public.model_name_decode_tick_v1(4000);$c$);
