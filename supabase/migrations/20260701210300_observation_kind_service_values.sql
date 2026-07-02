-- P1 · observation_kind — service-economy values (L'Officiel Concierge).
--
-- Standalone migration: ALTER TYPE ... ADD VALUE cannot be used in the same
-- transaction that references the new values, so nothing else rides along.
-- Verified 2026-07-01: public.observation_kind exists with 16 values
-- (listing, sale_result, …); these three are absent.

alter type public.observation_kind add value if not exists 'service_price';
alter type public.observation_kind add value if not exists 'availability';
alter type public.observation_kind add value if not exists 'capacity';
