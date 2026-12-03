-- The card's zone map and print layers, decided in Postgres.
--
--   card_frame_layers  one row per (frame, layer): where the layer sits on the 63 x 88 mm card (x, y, w, h in mm from
--                      the top left), its material (board, ink, field, metal, plate, window, type, mark, foil, varnish),
--                      the zone of card_frame_zones it prints (NULL for structure and for the name/price/clock/source
--                      doors), the fact or rule row that sets it, and why. frame_key '*' = every frame. ord is the
--                      stacking order, bottom (board, 0) to top (varnish, 99).
--
-- The iOS card (TradingCard.swift, CardPrintKit.swift, CardPrint.metal) draws these layers; the gallery lays the rows
-- over the drawn card as its zone map (CardZoneMap.swift), so a box that misses its printed element shows the rule
-- row and the drawing disagree. The field layer's pattern is card_foil_sets.pattern (by era), the metal's colour is
-- the foil's rarity, the ink is the make's: every material is set by a row the foil reader already returns.
--
-- New table only; touches no existing table. Public read, like card_frame_zones.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.card_frame_layers (
  frame_key text NOT NULL,            -- '*' (every frame) or a card_frames.key
  layer_key text NOT NULL CHECK (layer_key ~ '^[a-z0-9_]+$'),
  ord smallint NOT NULL CHECK (ord BETWEEN 0 AND 99),
  zone_key text CHECK (zone_key ~ '^[a-z0-9_]+$'),   -- a card_frame_zones zone; NULL = structure or a door
  material text NOT NULL CHECK (material IN ('board','ink','field','metal','plate','window','type','mark','foil','varnish')),
  x_mm numeric(5,2) NOT NULL CHECK (x_mm >= 0 AND x_mm <= 63),
  y_mm numeric(5,2) NOT NULL CHECK (y_mm >= 0 AND y_mm <= 88),
  w_mm numeric(5,2) NOT NULL CHECK (w_mm > 0 AND x_mm + w_mm <= 63),
  h_mm numeric(5,2) NOT NULL CHECK (h_mm > 0 AND y_mm + h_mm <= 88),
  driven_by text NOT NULL,            -- the reader, column or rule row that sets it; 'fixed' when nothing does
  reasoning text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  PRIMARY KEY (frame_key, layer_key)
);
COMMENT ON TABLE public.card_frame_layers IS
  'The trading card''s zone map and print layers: per frame, each layer''s box on the 63x88 mm card, material, zone (card_frame_zones), the fact that sets it and why. frame_key * = every frame.';

-- A layer's zone must be a live zone of its frame or of every frame.
CREATE OR REPLACE FUNCTION public.card_frame_layers_zone_check() RETURNS trigger
LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.zone_key IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.card_frame_zones z
    WHERE z.zone_key = NEW.zone_key AND z.frame_key IN (NEW.frame_key, '*') AND z.retired_at IS NULL) THEN
    RAISE EXCEPTION 'card_frame_layers %.%: zone % is not a zone of that frame (card_frame_zones)',
      NEW.frame_key, NEW.layer_key, NEW.zone_key;
  END IF;
  IF NEW.frame_key <> '*' AND NOT EXISTS (SELECT 1 FROM public.card_frames f WHERE f.key = NEW.frame_key) THEN
    RAISE EXCEPTION 'card_frame_layers: frame % is not in card_frames', NEW.frame_key;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_card_frame_layers_zone_check ON public.card_frame_layers;
CREATE TRIGGER trg_card_frame_layers_zone_check BEFORE INSERT OR UPDATE ON public.card_frame_layers
  FOR EACH ROW EXECUTE FUNCTION public.card_frame_layers_zone_check();

ALTER TABLE public.card_frame_layers ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY card_frame_layers_read ON public.card_frame_layers FOR SELECT USING (true);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT ON public.card_frame_layers TO anon, authenticated;
GRANT ALL ON public.card_frame_layers TO service_role;

-- The info strip is a Creature zone (card_frame_zones has it); the cost circles print the move's evidence.
INSERT INTO public.card_frame_layers (frame_key, layer_key, ord, zone_key, material, x_mm, y_mm, w_mm, h_mm, driven_by, reasoning, run_id) VALUES
 ('*','board',0,NULL,'board',0,0,63,88,'fixed','White-core card stock cut at the die (63 x 88 mm, 3.2 mm corners); the core shows as a hairline at the edge.','card-layers-20261203'),
 ('*','varnish',99,NULL,'varnish',0,0,63,88,'fixed','A static gloss from the top-left light over every layer. It never follows tilt, so feed grids never redraw; only the foil moves.','card-layers-20261203'),
 ('creature','border',1,NULL,'metal',0,0,63,88,'vehicle_card_foil.tier, gold (metal: gold on gold-and-higher parallels, else silver)','A metal ink border, never a publisher colour; its metal is the car''s rarity.','card-layers-20261203'),
 ('creature','field',2,NULL,'field',2.6,2.6,57.8,82.8,'vehicle_card_foil.ink; card_foil_sets.pattern (vehicle_card_foil.set_key, by era)','The make''s ink, light to deep, screened with the era''s pattern at 7.5%: the frame and the foil speak the same era.','card-layers-20261203'),
 ('creature','stage_tab',3,'state','plate',4.4,3.3,30,2.5,'vehicles.trim, vehicles.canonical_body_style; else the set name','The stage tab above the name says what kind of car before its name.','card-layers-20261203'),
 ('creature','name',4,'name','type',5,5.6,33.5,4.6,'NukeDisplay.modelTitle(vehicles title, year, make)','Rich-black type pressed into the field (letterpress highlight below each stroke).','card-layers-20261203'),
 ('creature','figure',5,'figure','type',37.8,5.0,15.4,5.2,'vehicle_card_face.headline_value, headline_label','HP in red, top right: horsepower, else litres, the listing''s engine, cylinders, the year.','card-layers-20261203'),
 ('creature','type_badge',6,NULL,'mark',54,5.1,5,5,'vehicles.make (initial); vehicle_card_foil.ink','The type symbol is the make, in its own ink, raised.','card-layers-20261203'),
 ('creature','window_frame',7,NULL,'metal',5.35,10.35,52.3,31.9,'vehicle_card_foil.tier, gold (metal: gold on gold-and-higher parallels, else silver)','A metal frame stands above the art by the board''s thickness; its inner edge casts shade onto the photo.','card-layers-20261203'),
 ('creature','art',8,'art','window',6.2,11.2,50.6,30.2,'vehicle_card_images; the gallery reader','The photos, sunk under the frame with shaded top and left edges and a black keyline.','card-layers-20261203'),
 ('creature','art_foil',9,'art','foil',6.2,11.2,50.6,30.2,'vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal','The foil is printed on each photo, keyed to its luminance; it never covers type.','card-layers-20261203'),
 ('creature','info_strip',10,'info','metal',10,42.5,43,3.1,'year, make, vehicle_card_face.stats Body, Weight or Engine','The info strip under the art is a slanted metal plate, as the school prints length and weight.','card-layers-20261203'),
 ('creature','cost',11,'move','mark',5.6,48.5,3.2,3.2,'ExplorePriceRail.basis (C similar sales, E estimate)','Energy circles are the evidence the price rests on; no evidence, no circle and no gap.','card-layers-20261203'),
 ('creature','move',12,'move','type',5.6,46.6,51.8,8.6,'feed price + ExplorePriceRail.phrase','Attack one is the price; its damage number is the amount.','card-layers-20261203'),
 ('creature','move_rule',13,NULL,'ink',6.4,55.6,50.2,0.2,'fixed','A hairline separates the two moves.','card-layers-20261203'),
 ('creature','move2',14,'move2','type',5.6,56.0,51.8,7.6,'the feed clock; else the venue and location','Attack two is what is still in play: the clock, or where the car is.','card-layers-20261203'),
 ('creature','stat_band',15,'bar','plate',5.6,64.2,51.8,5.6,'vehicle_card_face.stats; else counts','Weakness / resistance / retreat becomes three spec cells on a metal-tinted plate.','card-layers-20261203'),
 ('creature','flavor_box',16,'flavor','plate',6,70.6,51,9.4,'the listing''s facts and seen line','Flavour text on sunk parchment stock, in a serif italic.','card-layers-20261203'),
 ('creature','credit',17,'credit','type',6,81.2,28,3.2,'the photo row''s source','The illustrator line credits the photo''s source.','card-layers-20261203'),
 ('creature','set_line',18,'set','type',34,81.2,19.6,3.2,'vehicle_card_numbers (n/N); vehicle_card_scarcity built line; else the set line','The set number and production, bottom right, opening the citation.','card-layers-20261203'),
 ('creature','set_mark',19,'set','mark',54.3,81.4,2.7,2.7,'card_foil_sets.name (initial); vehicle_card_foil.tier (colour)','The set symbol names the set; its colour is the rarity.','card-layers-20261203'),
 ('battle','ground',1,NULL,'field',0,0,63,88,'card_foil_sets.pattern (vehicle_card_foil.set_key, by era)','Night ink with the era''s pattern reversed out at 7%.','card-layers-20261203'),
 ('battle','burst',2,NULL,'ink',0,0,63,88,'vehicle_card_foil.ink','Speed lines in the make''s ink, printed on the frame, never on the photo.','card-layers-20261203'),
 ('battle','band',3,NULL,'metal',0.8,0.8,61.4,86.4,'vehicle_card_foil.ink (tinted metal)','A metal band in the make''s ink, cut corners, bevelled both edges.','card-layers-20261203'),
 ('battle','band_foil',4,NULL,'foil',0.8,0.8,61.4,86.4,'vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal','The band is foiled; the type never is.','card-layers-20261203'),
 ('battle','art',5,'art','window',3.4,11,56.2,45,'vehicle_card_images','The art''s foot is cut on a rising slant, edged in the band''s light metal.','card-layers-20261203'),
 ('battle','art_foil',6,'art','foil',3.4,11,56.2,45,'vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal','The photo''s own foil.','card-layers-20261203'),
 ('battle','cost_gem',7,'cost','mark',2.6,2.4,10,10,'vehicles.year (short); the make''s initial when the year is the headline','A domed gem in the make''s ink with a metal rim and a facet glint.','card-layers-20261203'),
 ('battle','figure',8,'figure','type',32,2.2,28,9,'vehicle_card_face.headline_*','Power, outlined, labelled with what it measures.','card-layers-20261203'),
 ('battle','combo',9,'combo','plate',38,11.2,21.4,3,'vehicles.torque, only beside horsepower','Combo power is torque on a metal slant.','card-layers-20261203'),
 ('battle','phase_tab',10,'state','metal',0.6,30,3.4,16,'the feed state (Live, For sale)','The phase tab on the left edge.','card-layers-20261203'),
 ('battle','name_banner',11,'name','plate',3,55.5,57,8.4,'model line; year; make','A slanted ink plate with a metal edge.','card-layers-20261203'),
 ('battle','skill_panel',12,'move','plate',4,64.6,55,17.6,'feed price, clock; ExplorePriceRail.phrase','The skill panel is sunk: price, clock and the specs.','card-layers-20261203'),
 ('battle','specs',13,'bar','type',6.2,73.6,50.6,7.4,'vehicle_card_face.stats (first four)','Specs as a 2 x 2 grid at one type size, each its own zone.','card-layers-20261203'),
 ('battle','set_mark',14,'set','mark',5,82.8,2.6,2.6,'card_foil_sets.name; vehicle_card_foil.tier','The set symbol, bottom left.','card-layers-20261203'),
 ('battle','set_line',15,'set','type',8.4,82.8,26,3.2,'vehicle_card_numbers; vehicle_card_scarcity','Number or production.','card-layers-20261203'),
 ('battle','credit',16,'credit','type',35,82.8,23,3.2,'the photo row''s source','The venue, bottom right.','card-layers-20261203'),
 ('stages','border',1,NULL,'field',0,0,63,88,'vehicle_card_foil.ink; card_foil_sets.pattern (vehicle_card_foil.set_key, by era)','The style border in the make''s ink, screened with the era''s pattern.','card-layers-20261203'),
 ('stages','keyline',2,NULL,'metal',2.4,2.4,58.2,83.2,'vehicle_card_foil.tier, gold (metal: gold on gold-and-higher parallels, else silver)','A metal keyline between the border and the night field.','card-layers-20261203'),
 ('stages','night',3,NULL,'ink',3.2,3.2,56.6,81.6,'fixed','The night field everything sits on.','card-layers-20261203'),
 ('stages','name_bar',4,'name','plate',3.2,3.6,56.6,6.4,'model line; make wordmark','The name bar, the make''s ink fading to black.','card-layers-20261203'),
 ('stages','level',5,'level','metal',1.6,1.8,10,10,'vehicle_card_face.headline_*','The level badge is a metal hex breaking the frame.','card-layers-20261203'),
 ('stages','art',6,'art','window',4.2,11,43.8,47,'vehicle_card_images','The art, sunk.','card-layers-20261203'),
 ('stages','art_foil',7,'art','foil',4.2,11,43.8,47,'vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal','The photo''s own foil.','card-layers-20261203'),
 ('stages','ladder',8,'move','plate',48.6,11,10.6,47,'ExplorePriceRail.high/low + feed price; else the first four specs','The stage ladder: the ranges real rungs with the price marked between them, or the first specs.','card-layers-20261203'),
 ('stages','text_panel',9,NULL,'plate',4.2,59.4,55,21.8,'fixed','Parchment stock, sunk, with a double rule under the price.','card-layers-20261203'),
 ('stages','price',10,NULL,'type',6,60.7,51.4,6.2,'feed price + clock','The price and the clock (doors, not zones).','card-layers-20261203'),
 ('stages','specs',11,'bar','type',6,68.2,51.4,5.2,'vehicle_card_face.stats after the ladders','Only the specs the ladder did not print: nothing twice.','card-layers-20261203'),
 ('stages','flavor',12,'flavor','type',6,73.6,51.4,6.2,'the listing''s facts and seen line','What the listing says.','card-layers-20261203'),
 ('stages','set_line',13,'set','type',4.4,81.6,30,3,'vehicle_card_numbers; vehicle_card_scarcity','Number or production, bottom left.','card-layers-20261203'),
 ('stages','set_mark',14,'set','mark',56.4,81.8,2.5,2.5,'card_foil_sets.name; vehicle_card_foil.tier','The set symbol, bottom right.','card-layers-20261203'),
 ('tech','ground',1,NULL,'field',0,0,63,88,'card_foil_sets.pattern (vehicle_card_foil.set_key, by era)','Night stock with the era''s pattern reversed out.','card-layers-20261203'),
 ('tech','art',2,'art','window',0,0,63,60,'vehicle_card_images','Full-bleed art behind the frame.','card-layers-20261203'),
 ('tech','art_foil',3,'art','foil',0,0,63,60,'vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal','The photo''s own foil.','card-layers-20261203'),
 ('tech','fade',4,NULL,'ink',0,46,63,14,'fixed','The art''s lower third screened back into the stock.','card-layers-20261203'),
 ('tech','frame',5,NULL,'metal',1,1,61,86,'silver','A bevelled silver frame with cut corners.','card-layers-20261203'),
 ('tech','frame_foil',6,NULL,'foil',1,1,61,86,'vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal','The frame is foiled.','card-layers-20261203'),
 ('tech','ink_keyline',7,NULL,'ink',2.55,2.55,57.9,82.9,'vehicle_card_foil.ink','The make''s ink run along the frame''s inner edge.','card-layers-20261203'),
 ('tech','level',8,'figure','mark',2.6,2.6,10,8.6,'vehicle_card_face.headline_*','The hex level, domed, metal-rimmed.','card-layers-20261203'),
 ('tech','phase_tab',9,'state','plate',13.5,4.2,12,4,'the feed state','The type tab.','card-layers-20261203'),
 ('tech','name_plate',10,'name','plate',3.4,51.5,56.2,8.6,'model line; year; make wordmark','The name on a chamfered plate.','card-layers-20261203'),
 ('tech','price_cell',11,NULL,'plate',3.4,61.2,35.2,10,'feed price + ExplorePriceRail.phrase','The price cell (a door, not a zone).','card-layers-20261203'),
 ('tech','clock_cell',12,'move2','plate',39.6,61.2,20,10,'the feed clock; else venue and location','The second cell.','card-layers-20261203'),
 ('tech','hex_cells',13,'bar','plate',3.4,72.4,56.2,7.6,'vehicle_card_face.stats (first four)','The stats as hex cells.','card-layers-20261203'),
 ('tech','set_mark',14,'set','mark',5,81.4,2.5,2.5,'card_foil_sets.name; vehicle_card_foil.tier','The set symbol.','card-layers-20261203'),
 ('tech','set_line',15,'set','type',8.2,81.2,26,3.2,'vehicle_card_numbers; vehicle_card_scarcity','Number or production.','card-layers-20261203'),
 ('tech','ink_name',16,NULL,'type',40,81.2,18,3.2,'vehicle_card_foil.ink_name','The ink''s name, bottom right.','card-layers-20261203'),
 ('house','border',1,NULL,'field',0,0,63,88,'vehicle_card_foil.ink; card_foil_sets.pattern (vehicle_card_foil.set_key, by era)','A 2 mm border in the make''s ink, screened with the era''s pattern.','card-layers-20261203'),
 ('house','paper',2,NULL,'plate',2,2,59,84,'fixed','Coated paper, sunk a hair inside the border.','card-layers-20261203'),
 ('house','keyline',3,NULL,'ink',2.8,2.8,57.4,82.4,'vehicle_card_foil.ink','An inked keyline a hair inside the paper.','card-layers-20261203'),
 ('house','name',4,'name','type',3.6,3.2,43.8,6.4,'vehicles.year; model line','Year and name, pressed.','card-layers-20261203'),
 ('house','wordmark',5,'name','type',47.4,4.6,12,3.4,'vehicles.make (MakeIdentityView)','The make''s wordmark.','card-layers-20261203'),
 ('house','header_rule',6,NULL,'ink',3.6,9.5,55.8,0.6,'vehicle_card_foil.ink','A double rule under the header.','card-layers-20261203'),
 ('house','art',7,'art','window',3.6,10.6,55.8,47.4,'vehicle_card_images','The photo window, sunk.','card-layers-20261203'),
 ('house','art_foil',8,'art','foil',3.6,10.6,55.8,47.4,'vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal','The photo''s own foil.','card-layers-20261203'),
 ('house','price',9,NULL,'type',3.6,59,40,9.4,'feed price + ExplorePriceRail.phrase','The one move: the price (a door, not a zone).','card-layers-20261203'),
 ('house','clock',10,'move2','type',40,59,19.4,9.4,'the feed clock','The clock.','card-layers-20261203'),
 ('house','counts_rule',11,NULL,'ink',3.6,68.8,55.8,0.6,'fixed','A double rule over the counts.','card-layers-20261203'),
 ('house','counts',12,'counts','plate',3.6,70,55.8,9,'vehicle_card_face.photos, seen, vin_confidence; else the specs','Three counts in sunk cells.','card-layers-20261203'),
 ('house','credit',13,'credit','type',3.6,80.4,30,4.2,'the photo row''s source; set line','The photo credit and the set.','card-layers-20261203'),
 ('house','set_line',14,'set','type',33.6,80.4,22.6,4.2,'vehicle_card_numbers; vehicle_card_scarcity; else the ink name','Number, production or ink.','card-layers-20261203'),
 ('house','set_mark',15,'set','mark',56.8,81.2,2.6,2.6,'card_foil_sets.name; vehicle_card_foil.tier','The set symbol.','card-layers-20261203'),
 ('arcane','border',1,NULL,'ink',0,0,63,88,'fixed','A rich-black border.','card-layers-20261203'),
 ('arcane','frame',2,NULL,'field',3,3,57,82,'vehicle_card_foil.ink; card_foil_sets.pattern (vehicle_card_foil.set_key, by era)','The frame in the make''s ink, heavily textured (16% era screen, 9% mottle), lit from the top.','card-layers-20261203'),
 ('arcane','title_bar',3,'name','plate',4.2,4.2,54.6,5.6,'model line','A bevelled title bar.','card-layers-20261203'),
 ('arcane','year_pip',4,'mana','mark',52.6,4.8,4.4,4.4,'vehicles.year (short)','The mana pip is the model year.','card-layers-20261203'),
 ('arcane','window_frame',5,NULL,'metal',4.9,10.4,53.2,39.8,'vehicle_card_foil.tier, gold (metal: gold on gold-and-higher parallels, else silver)','A thin metal frame around the art.','card-layers-20261203'),
 ('arcane','art',6,'art','window',5.4,10.9,52.2,38.8,'vehicle_card_images','The art, sunk.','card-layers-20261203'),
 ('arcane','art_foil',7,'art','foil',5.4,10.9,52.2,38.8,'vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal','The photo''s own foil.','card-layers-20261203'),
 ('arcane','type_line',8,'type','plate',4.2,50.5,54.6,5,'"Vehicle — " make, year','The type line.','card-layers-20261203'),
 ('arcane','set_mark',9,'set','mark',54.6,51.4,3.2,3.2,'card_foil_sets.name; vehicle_card_foil.tier','The set symbol on the type line, coloured by rarity.','card-layers-20261203'),
 ('arcane','rules_box',10,'move','plate',5.4,56.2,52.2,23.4,'feed price, clock; ExplorePriceRail.phrase','The rules box on sunk parchment.','card-layers-20261203'),
 ('arcane','specs',11,'bar','type',7.2,63.8,48.6,8.2,'vehicle_card_face.stats (up to six)','One spec a line as rules text, two columns past three.','card-layers-20261203'),
 ('arcane','flavor',12,'flavor','type',7.2,72.4,48.6,5.6,'the listing''s facts; else the venue line','Flavour under a short rule.','card-layers-20261203'),
 ('arcane','pt',13,'pt','plate',45.6,77.6,12.4,4.8,'vehicles.horsepower, vehicles.torque','Power / toughness, only when both are on the row.','card-layers-20261203'),
 ('arcane','set_line',14,'set','type',5.6,80.6,39,3.4,'vehicle_card_numbers; vehicle_card_scarcity; the photo source','The set line, inside the frame.','card-layers-20261203')
ON CONFLICT (frame_key, layer_key) DO UPDATE SET
  ord = EXCLUDED.ord, zone_key = EXCLUDED.zone_key, material = EXCLUDED.material,
  x_mm = EXCLUDED.x_mm, y_mm = EXCLUDED.y_mm, w_mm = EXCLUDED.w_mm, h_mm = EXCLUDED.h_mm,
  driven_by = EXCLUDED.driven_by, reasoning = EXCLUDED.reasoning, run_id = EXCLUDED.run_id, retired_at = NULL;
