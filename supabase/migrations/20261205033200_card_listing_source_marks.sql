-- The listing venue remains visible at every card size. The photo source follows
-- the selected photograph. The issuer and production tier have their own zones.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';

UPDATE public.card_zone_doctrine
SET density_rank = 1,
    purpose = 'The venue that published this listing. The source sheet identifies the vehicle and opens the recorded listing.',
    rule = 'Print the venue mark at every size. With no known artwork, print the source name.',
    run_id = 'card-listing-source-marks-20261205'
WHERE zone_key = 'source' AND retired_at IS NULL;

-- Colors sampled from fully opaque pixels of the exact bundled artwork using
-- the existing saturated-pixel, 5-bit-bucket rule. The monochrome BaT icon
-- supplies no ink. Source artworks have their own attribution:
-- BaT: Bring a Trailer Media LLC app artwork, Apple listing 6447379882.
-- Cars & Bids: merch.carsandbids.com/cdn/shop/files/cblogo.png?v=1730818445
-- GR: images.classic.com/uploads/dealer/gr-auto-gallery.png on the dealer's
-- CLASSIC.COM profile /s/gr-auto-gallery-anO3En9/. Only transparent padding
-- was removed. Its dealership listing pages independently identify the venue.
INSERT INTO public.card_venue_inks (mark_file, ink_hex, share, basis, run_id)
VALUES
    ('cars-and-bids', '#4AD291', 0.21,
     'apps/nuke-capture-ios/Resources/cars-and-bids-listing-mark.png',
     'card-listing-source-marks-20261205'),
    ('gr-auto-gallery', '#D24446', 0.67,
     'source-logos/gr-auto-gallery.png',
     'card-listing-source-marks-20261205')
ON CONFLICT (mark_file) DO NOTHING;

COMMIT;
