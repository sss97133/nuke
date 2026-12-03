-- card_frame_layers: the Creature stat band is 7.2 mm tall (was 5.6) so a spec value can take its second line
-- ("4.2-Liter 2F Inline-Six"); the flavour box under it starts at 72.2 mm and is 7.8 mm tall (was 70.6 / 9.4), so
-- both still end at 79.8 / 80.0 mm. TradingCard.swift CreatureFrame draws the same boxes. Rule rows only; no
-- testimony table is touched.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

UPDATE public.card_frame_layers
   SET h_mm = 7.2,
       reasoning = 'Weakness / resistance / retreat becomes three spec cells on a metal-tinted plate, each value on up to two lines.',
       run_id = 'card-layers-20261203b'
 WHERE frame_key = 'creature' AND layer_key = 'stat_band';

UPDATE public.card_frame_layers
   SET y_mm = 72.2, h_mm = 7.8, run_id = 'card-layers-20261203b'
 WHERE frame_key = 'creature' AND layer_key = 'flavor_box';
