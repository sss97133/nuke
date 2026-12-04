-- The card's state zone prints its mark from card_state_marks; its rule row says so.
--
-- 20261204093000 added card_state_marks (the word, the SF Symbol and the rule for each state). The '*' state row in
-- card_frame_zones still described the older text state ("Trim and body, then the price state …") and named
-- vehicles.trim and vehicles.canonical_body_style as its reader, so the tap panel opened that text and a body-style
-- provenance line under a state mark. Trim and body print in the type line; the state zone is the mark.
-- REVERT: restore conversion/reader/run_id from 20261202233000 for ('*','state').

SET lock_timeout = '5s';
SET statement_timeout = '30s';

UPDATE public.card_frame_zones
   SET conversion = 'The state mark: the SF Symbol and word of the first card_state_marks row (in ord) whose rule holds for the row: status unknown, no reserve, live, ended or for sale. A tap opens the mark''s rule, its reader and why it changes how the card reads.',
       reader = 'card_state_marks (label, symbol, rule, reader, reasoning); the feed row''s live status, no_reserve and ends_at',
       reasoning = 'Whether bidding is open, closed or an ask changes what every figure on the face means; the mark says it before the number is read.',
       run_id = 'card-state-zone-reads-marks-20261204'
 WHERE frame_key = '*' AND zone_key = 'state';
