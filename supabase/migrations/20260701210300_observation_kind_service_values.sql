-- P1 · user_observation_kind — service-economy values (L'Officiel Concierge).
--
-- Standalone migration: ALTER TYPE ... ADD VALUE cannot be referenced in the
-- same transaction that adds it, so nothing else rides along.
--
-- TARGET CORRECTION (verified live 2026-07-01): the handoff spec said
-- "observation_kind", but that enum belongs to the VEHICLE platform
-- (vehicle_observations / vehicle_canonical / pending_claims). The concierge
-- FACT substrate is user_observations, whose kind column is
-- user_observation_kind — the values land there. Zero concierge consumers of
-- the vehicle enum exist; polluting a sister app's vocabulary buys nothing.

alter type public.user_observation_kind add value if not exists 'service_price';
alter type public.user_observation_kind add value if not exists 'availability';
alter type public.user_observation_kind add value if not exists 'capacity';
