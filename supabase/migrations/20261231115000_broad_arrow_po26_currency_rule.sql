-- event_currency_rules: Broad Arrow's Porsche Air|Water sale of April 2026 (sale code po26) is in dollars.
-- The quote is the lot page of po26_r0003 as stored on 2026-10-19 (listing_page_snapshots ec976269-727a-4ff7-bf15-82442b14a678).
-- event_sale_currency() reads the rule; no vehicle_events row changes.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

INSERT INTO public.event_currency_rules (source_platform, match_on, venue_pattern, currency_code, scope_note, source_url, source_quote, cited_on)
VALUES ('broad_arrow', 'source_url', 'broadarrowauctions\.com/vehicles/po26_', 'USD', 'Broad Arrow sale po26 (The Porsche Air|Water Auction 2026)',
        'https://www.broadarrowauctions.com/vehicles/po26_r0003/1980-porsche-924-scca-d-production', 'Sold Price: $42,000 USD', '2026-12-31')
ON CONFLICT DO NOTHING;
