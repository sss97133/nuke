BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

-- The set zone explains the card's catalogue number, cabinet and vehicle
-- production. The separate publisher imprint owns documented physical editions.
UPDATE public.card_frame_zones
SET conversion = 'The catalogue number locates this vehicle among recorded examples of its make and model. The cabinet number comes from the card cohort. The production mark shows a cited vehicle count whose scope matches this car.',
    reader = 'vehicle_card_numbers; vehicle_card_cohort; vehicle_card_production_evidence; card_production_rarity_scale',
    reasoning = 'Open the source to see the model year, trim, body or region it counted. Other figures remain available with their scope. A numbered physical print has its own issuer receipt.',
    run_id = 'card-set-zone-meaning-20261205'
WHERE zone_key='set' AND frame_key IN ('*','creature') AND retired_at IS NULL;

UPDATE public.card_zone_doctrine
SET rule = 'The cohort supplies its cabinet and observed group. The catalogue number comes from the recorded make/model family. Only the selected scoped production source earns a production symbol. Tapping opens the underlying count, other sources and the reason each applies or is withheld.',
    run_id = 'card-set-zone-meaning-20261205'
WHERE zone_key='set' AND retired_at IS NULL;

COMMIT;
