-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixtures in an empty disposable PG17 database only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Failed %',label; END IF;
  RAISE NOTICE 'PASS %',label;
END $$;

CREATE TABLE vehicles(id uuid PRIMARY KEY, year int, make text, model text, is_public boolean, deleted_at timestamptz, listing_kind text);
CREATE TABLE reported_spend_statements(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_url text, quote text, read_at timestamptz,
  sell_event_id uuid, statement_kind text, low_usd numeric, since_event_id uuid, superseded_by uuid, spend_scope text, high_usd numeric);
CREATE TABLE vehicle_events(id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), currency_code text, hammer_price numeric, source_url text, rule text);
CREATE TABLE film_claims(claim_key text PRIMARY KEY, retired_at timestamptz);
CREATE TABLE film_claim_parts(claim_key text, part_ord smallint, part_key text, form_key text, column_key text, required text, measure text, PRIMARY KEY(claim_key,part_key));
CREATE TABLE hold_fixture(statement_id uuid, vehicle_id uuid REFERENCES public.vehicles(id), buy_event_id uuid, sell_event_id uuid,
  bought_on date, sold_on date, buy_usd numeric, sell_usd numeric, counterfactual_usd numeric, n_buy int, n_sell int,
  statement_kind text, spend_usd numeric, hold_cents numeric, hold_cents_low numeric, hold_cents_high numeric, unmeasured_reason text);
CREATE FUNCTION vehicle_hold(uuid) RETURNS SETOF hold_fixture LANGUAGE sql AS 'SELECT * FROM hold_fixture WHERE vehicle_id=$1';
CREATE FUNCTION film_lot_row_rule(text,text,text) RETURNS TABLE(rule text) LANGUAGE sql AS
  'SELECT rule FROM vehicle_events WHERE id::text=$3 AND rule IS NOT NULL';
CREATE FUNCTION vehicle_paper_spend(uuid) RETURNS TABLE(sell_event_id uuid,papers integer,papers_held integer)
  LANGUAGE sql AS 'SELECT sell_event_id,0,0 FROM hold_fixture WHERE vehicle_id=$1';

SELECT gen_random_uuid() AS car, gen_random_uuid() AS stmt, gen_random_uuid() AS buy, gen_random_uuid() AS other_car, gen_random_uuid() AS sell \gset
INSERT INTO film_claims VALUES ('vehicle_hold',NULL);
INSERT INTO film_claim_parts VALUES
 ('vehicle_hold',1,'sell','claim_figure','auction_events.winning_bid','always','none'),
 ('vehicle_hold',2,'path','claim_figure','vehicle_hold.counterfactual_usd','when_measured','counterfactual'),
 ('vehicle_hold',3,'bill','claim_word',NULL,'always','none'),
 ('vehicle_hold',4,'result','claim_figure','vehicle_hold.hold_cents','when_measured','hold_cents'),
 ('vehicle_hold',5,'limit','claim_word',NULL,'always','none');
INSERT INTO vehicles VALUES (:'car',1980,'Example','One',true,NULL,'vehicle'),
  (:'other_car',1981,'Example','Two',true,NULL,'vehicle');
INSERT INTO vehicle_events VALUES (:'buy',:'car','USD',100,'buy',NULL),(:'sell',:'car','USD',90,'sell',NULL);
INSERT INTO reported_spend_statements VALUES (:'stmt',:'car','sell','quoted work',now(),:'sell','total',50,:'buy',NULL,'since_purchase');
INSERT INTO hold_fixture VALUES (:'stmt',:'car',:'buy',:'sell','2022-01-01','2023-02-01',100,90,85,12,15,'total',50,10,-1,22,NULL);
GRANT SELECT ON ALL TABLES IN SCHEMA public TO service_role;
\ir ../migrations/20261220145000_film_preproduction.sql
SELECT pg_temp.ok('internal only', NOT has_function_privilege('anon','film_preproduction(uuid)','EXECUTE')
    AND NOT has_function_privilege('authenticated','film_preproduction(uuid)','EXECUTE')
    AND NOT has_table_privilege('anon','film_story_angles','SELECT'));
SET ROLE service_role;
SELECT revision AS original FROM film_preproduction(:'stmt') LIMIT 1 \gset
RESET ROLE;
CREATE TEMP VIEW board AS SELECT * FROM film_preproduction(:'stmt');
SELECT pg_temp.ok('reversal, complete, same revision, two work keys', count(*)=5 AND bool_and(story_key='down_above')
  AND count(DISTINCT revision)=1 AND count(DISTINCT request_key)=2 AND bool_and(revision=:'original')) FROM board;
SELECT pg_temp.ok('sell binds exact lot',figure_row=:'sell' AND figure_column='vehicle_events.hammer_price' AND figure_value=90)
  FROM board WHERE part_key='sell';
SELECT pg_temp.ok('uncertainty visible', line LIKE '%sign%') FROM board WHERE part_key='limit';
SELECT pg_temp.ok('short read-through',sum(preview_ms)=38900 AND bool_and(sound_cue <> '')) FROM board;
UPDATE film_direction_cues SET preview_ms=6201 WHERE part_key='sell';
SELECT pg_temp.ok('cue change invalidates every part',bool_and(revision<>:'original')) FROM board;
UPDATE film_direction_cues SET preview_ms=6200 WHERE part_key='sell';
UPDATE reported_spend_statements SET high_usd=80;
SELECT pg_temp.ok('conflicting total',hold_reason='conflicting_total' AND figure_value IS NULL) FROM board;
UPDATE reported_spend_statements SET high_usd=NULL;
UPDATE hold_fixture SET hold_cents_low=0;
SELECT pg_temp.ok('touching zero is not a reversal',line NOT LIKE '%sign%') FROM board WHERE part_key='limit';
UPDATE hold_fixture SET hold_cents_low=-1, n_sell=16;
SELECT pg_temp.ok('same central estimate but sample changed',bool_and(revision<>:'original')) FROM board;
UPDATE vehicle_events SET rule='figure_not_sale' WHERE id=:'buy';
SELECT pg_temp.ok('refused lot cannot leak a figure',count(*)=1 AND bool_and(hold_reason='buy_figure_not_sale' AND basis IS NULL AND figure_value IS NULL AND hook IS NULL)) FROM board;
UPDATE vehicle_events SET rule=NULL, hammer_price=90 WHERE id=:'buy';
UPDATE hold_fixture SET buy_usd=90, statement_kind='at_least',hold_cents=NULL,hold_cents_low=NULL,hold_cents_high=NULL;
UPDATE reported_spend_statements SET statement_kind='at_least';
SELECT pg_temp.ok('flat above, no cents for floor',bool_and(story_key='flat_above') AND
  array_agg(part_key ORDER BY part_ord)=ARRAY['sell','path','bill','limit']) FROM board;
UPDATE hold_fixture SET counterfactual_usd=95, statement_kind='estimate';
UPDATE reported_spend_statements SET statement_kind='estimate';
SELECT pg_temp.ok('flat below, no cents for estimate',count(*)=4 AND bool_and(story_key='flat_below' AND part_key<>'result')) FROM board;
UPDATE hold_fixture SET buy_usd=80;
UPDATE vehicle_events SET hammer_price=80 WHERE id=:'buy';
SELECT pg_temp.ok('up below',bool_and(story_key='up_below')) FROM board;
UPDATE hold_fixture SET counterfactual_usd=85;
SELECT pg_temp.ok('no forced story',count(*)=1 AND bool_and(hold_reason='no_reversal' AND revision IS NULL)) FROM board;
UPDATE hold_fixture SET counterfactual_usd=NULL,unmeasured_reason='index_thin';
SELECT pg_temp.ok('no benchmark',hold_reason='index_thin' AND basis IS NULL) FROM board;
UPDATE hold_fixture SET counterfactual_usd=95,unmeasured_reason=NULL;
UPDATE vehicle_events SET vehicle_id=:'other_car' WHERE id=:'sell';
SELECT pg_temp.ok('wrong vehicle',hold_reason='check_sale_pair') FROM board;
UPDATE vehicle_events SET vehicle_id=:'car';
UPDATE film_claim_parts SET column_key='vehicle_hold.hold_cents' WHERE part_key='path';
SELECT pg_temp.ok('incorrect unit mapping',hold_reason='check_claim_parts') FROM board;
UPDATE film_claim_parts SET column_key='vehicle_hold.counterfactual_usd' WHERE part_key='path';
DELETE FROM film_direction_cues WHERE part_key='limit';
SELECT pg_temp.ok('missing cue',hold_reason='check_claim_parts') FROM board;
DELETE FROM film_claim_parts WHERE part_key='limit';
SELECT pg_temp.ok('lost limit',hold_reason='check_claim_parts') FROM board;
UPDATE vehicles SET is_public=false;
SELECT pg_temp.ok('private disappears',NOT EXISTS(SELECT FROM board));
UPDATE vehicles SET is_public=true;
UPDATE reported_spend_statements SET superseded_by=gen_random_uuid();
SELECT pg_temp.ok('superseded disappears',NOT EXISTS(SELECT FROM board));
