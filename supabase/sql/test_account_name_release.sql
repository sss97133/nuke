-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_account_name_release.sql
-- Contract for 20261231052309_account_name_release.sql.
-- A name linked to an account can be given back by that account and by nobody else. Everything the link had filled is empty
-- again, everything another path or another person had filled stays, and the name can be claimed and linked anew.
-- It runs on the accounts, names, claims and readers of test_account_paths.sql, after that contract has passed.
\set ON_ERROR_STOP on
\ir test_account_paths.sql

-- What a link touches beside the claim, with production's types (information_schema, 2026-12-30).
RESET ROLE; SET ROLE dm_contract_deployer;
ALTER TABLE public.external_identities ADD claim_confidence integer DEFAULT 0, ADD updated_at timestamptz DEFAULT now();
CREATE TABLE public.ownership_transfers (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles, from_user_id uuid, to_user_id uuid, from_identity_id uuid, to_identity_id uuid,
  agreed_price numeric, sale_date timestamptz, updated_at timestamptz DEFAULT now());
-- As production runs it (pg_get_functiondef and pg_get_triggerdef, 2026-12-30).
CREATE FUNCTION public.upgrade_transfers_on_identity_claim() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER AS $function$
BEGIN
  IF NEW.claimed_by_user_id IS NULL THEN
    RETURN NEW;
  END IF;
  IF OLD.claimed_by_user_id IS NOT NULL THEN
    RETURN NEW;
  END IF;

  -- Upgrade as buyer
  UPDATE public.ownership_transfers
  SET to_user_id = NEW.claimed_by_user_id,
      updated_at = NOW()
  WHERE to_identity_id = NEW.id
    AND to_user_id IS NULL;

  -- Upgrade as seller
  UPDATE public.ownership_transfers
  SET from_user_id = NEW.claimed_by_user_id,
      updated_at = NOW()
  WHERE from_identity_id = NEW.id
    AND from_user_id IS NULL;

  RETURN NEW;
END;
$function$;
CREATE TRIGGER trg_upgrade_transfers_on_identity_claim AFTER UPDATE OF claimed_by_user_id ON public.external_identities FOR EACH ROW EXECUTE FUNCTION public.upgrade_transfers_on_identity_claim();

-- Account 3 is RoadsterRon (601). 1: it bought. 2: it sold. 3: the buyer was set to account 2 by another path. 4: account 3 as the
-- buyer without a name. 5: account 3 as the seller under another name. 6: the name sold to itself under account 2's name.
INSERT INTO public.ownership_transfers (id, from_identity_id, to_identity_id, from_user_id, to_user_id, agreed_price, sale_date) VALUES
  (pg_temp.u(1001), NULL, pg_temp.u(601), NULL, NULL, 100, '2026-01-01'), (pg_temp.u(1002), pg_temp.u(601), NULL, NULL, NULL, 200, '2026-02-01'),
  (pg_temp.u(1003), NULL, pg_temp.u(601), NULL, pg_temp.u(2), 300, '2026-03-01'), (pg_temp.u(1004), NULL, NULL, NULL, pg_temp.u(3), 400, '2026-04-01'),
  (pg_temp.u(1005), pg_temp.u(602), NULL, pg_temp.u(3), NULL, 500, '2026-05-01'), (pg_temp.u(1006), pg_temp.u(601), pg_temp.u(603), NULL, pg_temp.u(2), 600, '2026-06-01');
CREATE TEMP TABLE bare AS SELECT id, to_jsonb(t) - 'updated_at' AS j FROM public.ownership_transfers t;
CREATE TEMP TABLE names_bare AS SELECT id, to_jsonb(e) - 'updated_at' AS j FROM public.external_identities e;
CREATE FUNCTION pg_temp.link(p_user uuid, p_name uuid) RETURNS void LANGUAGE sql AS $$
  UPDATE public.external_identities SET claimed_by_user_id = p_user, claimed_at = now(), claim_confidence = 80 WHERE id = p_name $$;
-- which transfers carry a person they did not carry before the link
CREATE FUNCTION pg_temp.filled() RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(right(split_part(t.id::text, '-', 1), 4) || CASE WHEN b.j ->> 'to_user_id' IS NULL AND t.to_user_id IS NOT NULL THEN ' buyer' ELSE ' seller' END, ', ' ORDER BY t.id), 'none')
    FROM public.ownership_transfers t JOIN bare b USING (id) WHERE to_jsonb(t) - 'updated_at' <> b.j $$;
CREATE FUNCTION pg_temp.back(p uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT public.withdraw_external_identity_claim(p) $$;

-- 1. Before: the link holds for good.
RESET ROLE; SET ROLE service_role; SELECT pg_temp.link(pg_temp.u(3), pg_temp.u(601));
SET ROLE authenticated; SELECT set_config('test.auth_uid', pg_temp.u(3)::text, false);
SELECT pg_temp.ok('before, a linked name stays: ' || pg_temp.list(), NOT pg_temp.back(pg_temp.u(601)) AND pg_temp.way('auction_name') @> '{"state": "on", "count": 3}');
RESET ROLE; SELECT set_config('t.filled', pg_temp.filled(), false);
SELECT pg_temp.ok('and what the link filled is known: ' || current_setting('t.filled'), (SELECT count(*) = 3 FROM public.ownership_transfers t JOIN bare b USING (id) WHERE to_jsonb(t) - 'updated_at' <> b.j));

SET ROLE dm_contract_deployer;
\ir ../migrations/20261231052309_account_name_release.sql
\ir ../migrations/20261231052309_account_name_release.sql

-- 2. Nobody else gives it back.
RESET ROLE; SET ROLE anon; SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('signed out nobody gives a name back', pg_temp.fails('SELECT public.withdraw_external_identity_claim(pg_temp.u(601))', '42501'));
RESET ROLE; SET ROLE authenticated; SELECT set_config('test.auth_uid', pg_temp.u(2)::text, false);
SELECT pg_temp.ok('nor does another account', NOT pg_temp.back(pg_temp.u(601)));
SELECT set_config('test.auth_uid', pg_temp.u(3)::text, false);
SELECT pg_temp.ok('nothing moved', pg_temp.way('auction_name') @> '{"state": "on", "count": 3}');

-- 3. Its holder does, with no claim behind the link (the last one was refused). The name is a question again.
SELECT pg_temp.ok('given back, once', pg_temp.back(pg_temp.u(601)) AND NOT pg_temp.back(pg_temp.u(601)));
SELECT pg_temp.ok('no connection is left: ' || pg_temp.list(), pg_temp.way('auction_name') @> '{"state": "off", "count": null}'
  AND NOT EXISTS (SELECT 1 FROM public.v_user_connections WHERE kind = 'external_account' AND status = 'verified'));
SELECT pg_temp.ok('and the lookup offers it to anyone', (public.find_auction_name('roadsterron') -> 'names' -> 0) @> '{"taken": false}');
RESET ROLE;
SELECT pg_temp.ok('every transfer is as it was before the link: ' || pg_temp.filled(), pg_temp.filled() = 'none');
SELECT pg_temp.ok('and every name', NOT EXISTS (SELECT 1 FROM public.external_identities e LEFT JOIN names_bare b USING (id) WHERE to_jsonb(e) - 'updated_at' IS DISTINCT FROM b.j));

-- 4. Claimed and approved as production does it, then given back: the claim closes with its day and stays on file.
SET ROLE authenticated; SELECT set_config('test.auth_uid', pg_temp.u(3)::text, false);
SELECT public.request_external_identity_claim('bat', 'RoadsterRon');
RESET ROLE; SET ROLE service_role; SELECT pg_temp.link(pg_temp.u(3), pg_temp.u(601));
UPDATE public.account_link_claims SET status = 'approved' WHERE user_id = pg_temp.u(3) AND external_identity_id = pg_temp.u(601);
RESET ROLE; SELECT pg_temp.ok('linked again, the same transfers: ' || pg_temp.filled(), pg_temp.filled() = current_setting('t.filled'));
SET ROLE authenticated; SELECT pg_temp.ok('it is on', pg_temp.way('auction_name') @> '{"state": "on", "count": 3}');
SELECT pg_temp.ok('given back', pg_temp.back(pg_temp.u(601)));
RESET ROLE;
SELECT pg_temp.ok('the claim says so', (SELECT count(*) = 1 AND bool_and(status = 'expired' AND notes ~ 'taken back by the account on 20\d\d-\d\d-\d\d$') FROM public.account_link_claims WHERE user_id = pg_temp.u(3) AND external_identity_id = pg_temp.u(601)));
SELECT pg_temp.ok('nothing is left of the link', pg_temp.filled() = 'none' AND (SELECT claimed_by_user_id IS NULL AND claimed_at IS NULL AND claim_confidence = 0 FROM public.external_identities WHERE id = pg_temp.u(601)));

-- 5. Another account may hold it next, and the first one cannot take it from them, whatever it once claimed.
SET ROLE service_role; SELECT pg_temp.link(pg_temp.u(2), pg_temp.u(601));
RESET ROLE; SET ROLE authenticated; SELECT set_config('test.auth_uid', pg_temp.u(3)::text, false);
SELECT public.request_external_identity_claim('bat', 'RoadsterRon');
SELECT pg_temp.ok('its own claim closes', pg_temp.back(pg_temp.u(601)));
RESET ROLE;
SELECT pg_temp.ok('the holder stays', (SELECT claimed_by_user_id = pg_temp.u(2) AND claim_confidence = 80 FROM public.external_identities WHERE id = pg_temp.u(601)));
SELECT pg_temp.ok('with their transfers', (SELECT to_user_id = pg_temp.u(2) FROM public.ownership_transfers WHERE id = pg_temp.u(1001)) AND (SELECT from_user_id = pg_temp.u(2) FROM public.ownership_transfers WHERE id = pg_temp.u(1002)));
SELECT 'account name release contract: PASS' AS result;
