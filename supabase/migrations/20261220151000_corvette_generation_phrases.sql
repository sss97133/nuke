-- data-backfill 2026-12-20: "C6 Corvette" is a Corvette, not the Chevrolet C6 medium-duty truck.
-- Defect (rows): mv_model_family_names put 'c4 corvette' (154 vehicles), 'c5 corvette' (205), 'c6 corvette' (217),
-- 'c7 corvette' (203) and kin in the families C4/C5/C6/C7. Those families are NHTSA medium-duty truck rows
-- (canonical_models notes nhtsa_model_id 14033-14036; their other names read 'c6 6000 medium duty ...').
-- Cause: the matcher keeps the longest matching phrase and, on a tie, the earliest; 'c6' (token 1) beat 'corvette'
-- (token 2). Cars & Bids writes its model field as '<generation> Corvette', so every C&B Corvette split out.
-- Fix: the two-word phrases are names of the Corvette row, so the 2-gram beats either 1-gram. Dimension rows only.
-- Revert: array_remove each phrase from canonical_models 0916df62-aa86-48a8-a672-8923f58aa730 aliases.
SET lock_timeout = '3s';
SET statement_timeout = '110s';
UPDATE public.canonical_models
   SET aliases = aliases || ARRAY(SELECT p FROM unnest(ARRAY['c1 corvette','c2 corvette','c3 corvette','c4 corvette',
                                                            'c5 corvette','c6 corvette','c7 corvette','c8 corvette']) p
                                   WHERE NOT p = ANY (aliases))
 WHERE id = '0916df62-aa86-48a8-a672-8923f58aa730';
