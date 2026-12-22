# Canceled auctions with prices from other listings

Two saved Cars & Bids pages displayed a cancellation in both the main bid bar and the closing panel. An older fallback took an amount from a recommended car elsewhere on each page. The profile then displayed the amount as a high bid. A real bid history on one of the listings made the error harder to spot.

The extractor now scopes closing prices to the auction. The repair in `20261222084910_cab_cancelled_price_repair.sql` uses each reviewed snapshot, the recommendation and the exact pre-correction records. It rejects the erroneous pending claim and supersedes the event. Original testimony, individual bids and comments stay available. A changed source, a new ownership record or a reference that blocks supersession stops the affected correction.

To verify a similar repair, compare the live profile and activity day with the subject's closing panel, the same auction's bids and the source of the suspect price. Recheck the public amount after deployment. A canceled auction can have bids even when it has no closing result. The contract in `supabase/sql/test_calendar_prior_source_clock.sql` exercises both replay and rollback.
