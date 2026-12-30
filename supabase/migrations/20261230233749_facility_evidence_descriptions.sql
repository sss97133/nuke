-- Distinguish a request for space, a confirmed hold, a cancellation and the time actually worked.
-- Compare each prior description under the same lock COMMENT takes. Keep concurrent edits.
-- Revert with supabase/rollbacks/20261230233749_facility_evidence_descriptions_down.sql.
BEGIN;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog;

DO $descriptions$
DECLARE
  item record;
  relation_name text;
  locked_name text;
  target oid;
  existing text;
  actual_type text;
BEGIN
  FOR item IN
    SELECT * FROM (VALUES
      ('public', 'facility_asset_occupancy', 'reservation_id', 'uuid', NULL, 'Request that acquired this slot at confirmation. It is the occupancy key, so another hold for the same request cannot be added.'),
      ('public', 'facility_asset_occupancy', 'asset_id', 'uuid', NULL, 'Declared equipment asset whose capacity the confirmation consumes. Later edits cannot move this occupancy to a replacement asset.'),
      ('public', 'facility_asset_occupancy', 'slot', 'integer', NULL, 'One-based capacity number assigned under a lock. The trigger takes the lowest number free for the full interval. This number can be reused for a different window.'),
      ('public', 'facility_asset_occupancy', 'occupied', 'tstzrange', NULL, 'Reserved time range, including the start and excluding the end. It keeps its original bounds after cancellation. Check released_at before counting overlapping holds.'),
      ('public', 'facility_asset_occupancy', 'released_at', 'timestamp with time zone', NULL, 'Cancellation event time that released the hold. A missing value leaves the interval relevant for overlap checks, even though its end can already have passed.'),
      ('public', 'facility_reservation_cancellations', 'id', 'uuid', NULL, 'Identifier of the signed cancellation work_record. The cancellation writer points the superseded request observation to this ID.'),
      ('public', 'facility_reservation_cancellations', 'reservation_id', 'uuid', NULL, 'Original request being cancelled. Only one cancellation is recorded per request, including a request that never obtained a slot.'),
      ('public', 'facility_reservation_cancellations', 'signer_user_id', 'uuid', NULL, 'Account that signed the cancellation. It can be the original requester or an active facility owner or member. A replacement provider does not inherit the original requester''s authority.'),
      ('public', 'facility_reservation_cancellations', 'signer_role', 'text', NULL, 'The writer reuses the requester''s recorded role when that account cancels. Otherwise it checks the signer''s active role at the facility organization.'),
      ('public', 'facility_reservation_cancellations', 'cancelled_at', 'timestamp with time zone', NULL, 'Time of the cancellation observation. The projector also uses this time to release any unreleased occupancy for the request.'),
      ('public', 'facility_reservation_cancellations', 'recorded_at', 'timestamp with time zone', NULL, 'Database clock when the cancellation row was inserted. Use cancelled_at for the event time and the occupancy record to verify a release.'),
      ('public', 'facility_reservation_confirmations', 'id', 'uuid', NULL, 'Key shared with the facility representative''s signed confirmation observation. This record survives cancellation of the request.'),
      ('public', 'facility_reservation_confirmations', 'reservation_id', 'uuid', NULL, 'Request accepted by the shop. Only one confirmation can reference the request. A later cancellation leaves that confirmation in history.'),
      ('public', 'facility_reservation_confirmations', 'reservation_hash', 'text', NULL, 'Fingerprint supplied with the request ID by the facility signer. The pair must match the saved request, including the time window and any normalized fee.'),
      ('public', 'facility_reservation_confirmations', 'signer_user_id', 'uuid', NULL, 'Authenticated account that confirmed for the facility organization. Check signer_role for the authority used at that time.'),
      ('public', 'facility_reservation_confirmations', 'signer_role', 'text', NULL, 'Active facility owner or member at confirmation. Both can confirm capacity. Only an owner confirmation attempts an offer against a linked facility requirement.'),
      ('public', 'facility_reservation_confirmations', 'offer_id', 'uuid', NULL, 'Optional reference to the separate facility offer. It can be empty for a member, an absent requirement or an unsuccessful offer attempt even when confirmation holds a slot.'),
      ('public', 'facility_reservation_confirmations', 'confirmed_at', 'timestamp with time zone', NULL, 'Time of the signed confirmation observation. The detailed job reader can still show this timestamp after cancellation or the end of the window.'),
      ('public', 'facility_reservation_confirmations', 'recorded_at', 'timestamp with time zone', NULL, 'Database clock when the confirmation row was inserted. The signing time and the reserved interval are recorded separately.'),
      ('public', 'facility_reservations', NULL, NULL, 'Facility reservation requests (reserve_facility), one per owner-input work_record; immutable. State is derived: confirmed, cancelled, expired or requested.', 'One signed request for a facility asset and time window. Confirmation holds capacity. facility_reservation_state distinguishes requested, confirmed, completed_window, expired and cancelled. A past window alone cannot show work took place.'),
      ('public', 'facility_reservations', 'id', 'uuid', NULL, 'Request key shared with the signed owner-input work_record in vehicle_observations. Confirmation and cancellation each have a separate observation ID.'),
      ('public', 'facility_reservations', 'work_order_id', 'uuid', NULL, 'Job for which the space was requested. The booking follows this key through a permitted vehicle correction. Consult the source observation for the vehicle at signing.'),
      ('public', 'facility_reservations', 'asset_id', 'uuid', NULL, 'Equipment record selected for the requested window. The writer requires an in-service facility asset declared by a shop member or owner. A photo alone cannot supply this booking.'),
      ('public', 'facility_reservations', 'organization_id', 'uuid', NULL, 'Facility organization copied from the selected asset at request time. Its active owners and members may confirm. The shop performing the job may differ.'),
      ('public', 'facility_reservations', 'requirement_id', 'uuid', NULL, 'First current facility requirement on the job at request time, ordered by observation time then ID. A request can proceed without one. Check a later offer separately.'),
      ('public', 'facility_reservations', 'requested_by_user_id', 'uuid', NULL, 'Account that signed the request. The cancellation writer recognizes this original requester even if the accepted provider later changes.'),
      ('public', 'facility_reservations', 'requester_role', 'text', NULL, 'Role at signing. The writer checks for customer first, then current accepted provider. Recheck the job before relying on present authority.'),
      ('public', 'facility_reservations', 'window_from', 'timestamp with time zone', NULL, 'Inclusive start of the proposed occupancy. The writer requires a finite start earlier than the end. The window can already be in progress when requested.'),
      ('public', 'facility_reservations', 'window_until', 'timestamp with time zone', NULL, 'Exclusive end of a window lasting at most 31 days. It must still be ahead at request time. An uncancelled request past this point reads as completed_window if confirmed, otherwise expired.'),
      ('public', 'facility_reservations', 'terms', 'jsonb', NULL, 'Optional proposed fee with hourly, day_rate or flat basis, numeric amount and three-letter currency. The request binds these terms without authorizing payment. Missing terms leave the price unspecified.'),
      ('public', 'facility_reservations', 'reservation_hash', 'text', NULL, 'Fingerprint of the request ID, job, asset, organization, exact window, normalized terms, submitting account and observation time. Confirmation must match this fingerprint and ID.'),
      ('public', 'facility_reservations', 'requested_at', 'timestamp with time zone', NULL, 'Time of the signed request observation. A matching pending retry reuses this time. The requested booking window has separate start and end times.'),
      ('public', 'facility_reservations', 'recorded_at', 'timestamp with time zone', NULL, 'Database clock when the request row was inserted. Use requested_at for the source event and the window fields for the proposed booking.')
    ) AS edits(ns, rel, field, expected_type, prior, replacement)
    ORDER BY ns, rel, field NULLS FIRST
  LOOP
    relation_name := format('%I.%I', item.ns, item.rel);
    IF locked_name IS DISTINCT FROM relation_name THEN
      EXECUTE format('LOCK TABLE ONLY %s IN SHARE UPDATE EXCLUSIVE MODE', relation_name);
      target := relation_name::regclass;
      locked_name := relation_name;
    END IF;
    IF item.field IS NULL THEN
      existing := obj_description(target, 'pg_class');
    ELSE
      SELECT col_description(target, attnum), format_type(atttypid, atttypmod)
        INTO STRICT existing, actual_type
        FROM pg_attribute
       WHERE attrelid = target AND attname = item.field AND attnum > 0 AND NOT attisdropped;
      IF actual_type IS DISTINCT FROM item.expected_type THEN
        RAISE EXCEPTION 'Review changed type of %.%', relation_name, item.field;
      END IF;
    END IF;
    IF existing IS DISTINCT FROM item.prior THEN
      CONTINUE;
    END IF;
    IF item.field IS NULL THEN
      EXECUTE format('COMMENT ON TABLE %s IS %L', relation_name, item.replacement);
    ELSE
      EXECUTE format('COMMENT ON COLUMN %s.%I IS %L', relation_name, item.field, item.replacement);
    END IF;
  END LOOP;
END;
$descriptions$;

COMMIT;
