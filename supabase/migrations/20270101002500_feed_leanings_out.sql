-- Take the two leaning readers of 20270101001500 back out: what they were built on does not hold.
--
-- WHY. That migration says the decade of a car predicts how long the person will stop at the cars they see later. The test
-- behind it learned and measured over live auctions and asks together, on four splits that share most of their cars. The two
-- kinds of card are looked at very differently (middle look 1.3 s and 3.0 s), and the decades are not spread evenly over
-- them. Asked properly, within live auctions and within asks, on four stretches of time that do not overlap (174 cars each),
-- the rank correlation of the leaning with the later look is 0.00, +0.09, -0.04, +0.02. A quarter of the looks (217 of 869)
-- are shorter than 0.3 s: swipes past, not looks. Nothing here should order a feed.
--
-- SHAPE. Both functions go. Nothing called them: no edge function, no job, no app. feed_signals keeps every row, and what
-- happened can be read from it any time. A next attempt starts from something the person does on purpose (keep, share, more
-- like this) and is tested within one kind of card, on stretches of time that do not overlap.
--
-- Contract: supabase/sql/test_feed_leanings.sql. Undo: apply 20270101001500_feed_leanings.sql again.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DROP FUNCTION IF EXISTS public.my_feed_leanings();
DROP FUNCTION IF EXISTS public.feed_leanings(uuid, timestamptz);

COMMIT;
