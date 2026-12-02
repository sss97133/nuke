-- Rollback for 20261201220000_ui_control_registry.sql: removes the ui_registry schema and everything in it.
-- Nothing outside the schema depends on it (no existing table, function, view or grant was touched), and everything in it is
-- derived: controls are re-read from the Swift source by scripts/ui-registry/scan.mjs, rules are re-seeded from scripts/ui-registry/rules.json.
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP SCHEMA IF EXISTS ui_registry CASCADE;
COMMIT;
