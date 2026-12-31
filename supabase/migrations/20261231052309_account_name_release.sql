-- An auction name that is linked to an account can be given back by that account.
--
--   withdraw_external_identity_claim(uuid)   closed only an open claim ("A name already proven is not undone here"), and
--                                            nothing else undid a link: external_identities.claimed_by_user_id has a writer
--                                            that sets it (approve_external_identity_claim) and none that clears it. It now
--                                            closes the caller's claim whatever was decided, and takes the caller off the name.
--
-- What it undoes, for the caller and this one name:
--   account_link_claims    the claim closes: expired, with the day, kept on file as before. A name linked without a claim
--                          has no row to close.
--   external_identities    claimed_by_user_id, claimed_at and claim_confidence are empty again.
--   ownership_transfers    to_user_id and from_user_id are empty again where this name stands on that side: what trigger
--                          upgrade_transfers_on_identity_claim fills when a name is linked. The columns do not say who
--                          filled them, so the account leaves that side even if another path had put it there too. The
--                          transfer, its dates, price, status and names stay.
-- Every reader of a person's names (v_user_connections, find_auction_name, my_account_paths, person_car_events, the lots they
-- represent) reads those columns and follows at once. Not undone: an ownership apply_sale_evidence_relationships had already
-- ended because its car sold under this name; relationship_automation_log names that sale.
--
-- This comes before any way for an account to prove a name by itself: a wrong link has to be reversible first
-- (docs/design/CONNECTION_COCKPIT.md: "revocable for real").
-- Contract: supabase/sql/test_account_name_release.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE v text := (SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure('public.withdraw_external_identity_claim(uuid)'));
BEGIN
  IF v IS NULL OR (md5(v) <> '9988eb5c427b139d9b1420977df81d76' AND position('claimed_by_user_id' IN v) = 0) THEN
    RAISE EXCEPTION 'withdraw_external_identity_claim changed since this file was written (md5 %)', md5(v);
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.withdraw_external_identity_claim(p_external_identity_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_me uuid := auth.uid();
  v_claim boolean;
  v_held boolean;
BEGIN
  IF v_me IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  UPDATE public.account_link_claims c
     SET status = 'expired', notes = concat_ws(E'\n', c.notes, 'taken back by the account on ' || to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD')), updated_at = now()
   WHERE c.user_id = v_me AND c.actor_id IS NULL AND c.external_identity_id = p_external_identity_id
     AND c.status IN ('pending', 'pending_review', 'verified', 'approved');
  v_claim := FOUND;

  UPDATE public.external_identities e
     SET claimed_by_user_id = NULL, claimed_at = NULL, claim_confidence = 0, updated_at = now()
   WHERE e.id = p_external_identity_id AND e.claimed_by_user_id = v_me;
  v_held := FOUND;
  IF v_held THEN
    -- by the person first: to_user_id is indexed, from_user_id is filled on a handful of rows
    UPDATE public.ownership_transfers t SET to_user_id = NULL WHERE t.to_user_id = v_me AND t.to_identity_id = p_external_identity_id;
    UPDATE public.ownership_transfers t SET from_user_id = NULL WHERE t.from_user_id = v_me AND t.from_identity_id = p_external_identity_id;
  END IF;
  RETURN v_claim OR v_held;
END;
$function$;
COMMENT ON FUNCTION public.withdraw_external_identity_claim(uuid) IS
  'The signed-in account gives a name back, claimed or already linked to it: its claim is marked expired and stays on file, the name has no holder again, and the transfers the link had put the account on lose it. False when the account has neither a claim nor the link. Nobody else''s claim or link changes.';
REVOKE ALL ON FUNCTION public.withdraw_external_identity_claim(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.withdraw_external_identity_claim(uuid) TO authenticated, service_role;

COMMIT;
