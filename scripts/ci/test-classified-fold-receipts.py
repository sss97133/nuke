"""Run from repo root with python3 scripts/ci/test-classified-fold-receipts.py.

Use libpq Simple Query (-c) like pg_cron, never split the job text in a script.
Disposable PG17 with the existing synthetic contract and a cron catalog stub.
"""
import argparse
import os
from pathlib import Path
import subprocess as sp
import tempfile
import time

PG = Path(os.environ.get("PG_BINDIR", "/opt/homebrew/opt/postgresql@17/bin"))
MIGRATION = "supabase/migrations/20261213065524_classified_fold_receipts.sql"
LIFETIME = "supabase/migrations/20261213065701_vehicle_events_listing_lifetime.sql"
ROLLBACK = "supabase/rollbacks/20261213065524_classified_fold_receipts_down.sql"
JOB = "select command from cron.job where jobname='classified-asks-live-fold'"
STATE = " from platform_config where config_key='classified_asks_live_fold_state'"
RUNS = "select (config_value->>'runs')::int" + STATE
SAVED = "select md5(jsonb_agg(p order by window_hours)::text) from classified_ask_board_population p"
SETUP = r"""
\set ON_ERROR_STOP 1
ALTER TABLE cron.job ADD COLUMN username text DEFAULT 'postgres', ADD COLUMN active boolean DEFAULT true;
CREATE FUNCTION cron.alter_job(job_id bigint,command text) RETURNS void LANGUAGE sql AS 'UPDATE cron.job SET command=$2 WHERE jobid=$1';
UPDATE cron.job SET schedule='7-59/10 * * * *' WHERE jobname='classified-asks-live-fold';
GRANT SELECT ON public.platform_config TO anon,authenticated;
CREATE TABLE public.vehicle_card_cohort(vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), cabinet smallint, as_of timestamptz);
GRANT SELECT ON public.vehicle_card_cohort TO anon,authenticated;
\set board `sed -n '/^CREATE OR REPLACE FUNCTION public.classified_ask_board(/,/^\$function\$$/p' supabase/migrations/20261204203500_card_cabinets_and_county.sql`
:board
;
\i supabase/migrations/20261213055200_classified_board_stale_population_once.sql
DROP FUNCTION public.classified_ask_board(integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz);
UPDATE platform_config SET config_value=config_value||'{"enabled":true,"pause_minutes_before_close":0,"reverify_vehicles":2}'::jsonb WHERE config_key='classified_asks_live_fold';
UPDATE classified_ask_sources SET measured_at=now(),swept_at=now();
SELECT classified_ask_board_population_refresh();
"""
BOARD = """set role anon;
select (b->'population'=public.classified_ask_board_population_of(72)->'population')
   and (b->>'matching')::int=jsonb_array_length(b->'rows')
   and (b->>'population_as_of')::timestamptz=now()
from (select public.classified_ask_board(p_hours=>72,p_limit=>60,p_sort=>'newest') b) q"""
AGREEMENT = """select count(*)=6 and bool_and(
  p.population=x->'population' and p.newest_at is not distinct from (x->>'newest_at')::timestamptz
  and p.newest_seen_at is not distinct from (x->>'newest_seen_at')::timestamptz
  and p.as_of=s.updated_at)
from classified_ask_board_population p cross join platform_config s
cross join lateral (select classified_ask_board_population_of(p.window_hours) x) q
where s.config_key='classified_asks_live_fold_state'"""


def check(label, result):
    if not result:
        raise AssertionError(label)
    print("PASS", label)


def fair_turns(run, sql, command):
    up = "supabase/migrations/20261213071715_classified_fold_fair_turns.sql"
    down = "supabase/rollbacks/20261213071715_classified_fold_fair_turns_down.sql"
    stage = "'public.classified_asks_live_refold_stage(boolean)'::regprocedure"
    definition = "select pg_get_functiondef(" + stage + ")"
    metadata = "select oid,proacl,prosecdef,provolatile,proconfig from pg_proc where oid=" + stage
    old, attrs = sql(definition), sql(metadata)
    # Five ordered, overdue sources. Reset only clocks in this disposable database.
    backlog = """update classified_ask_sources set measured_at=now();
        with due as (select source_platform, row_number() over(order by source_platform) i
          from classified_ask_sources where admitted order by source_platform limit 5)
        update classified_ask_sources s set measured_at=now()-interval '2 days'+i*interval '1 minute'
          from due where due.source_platform=s.source_platform;
        update platform_config set config_value=config_value||jsonb_build_object(
          'cursor_at',now()-interval '90 days') where config_key='classified_asks_live_fold_state'"""
    due = """select source_platform from classified_ask_sources
        where admitted and (measured_at is null or measured_at<now()-interval '1 day')
        order by measured_at nulls first,source_platform"""
    cursor = "select config_value->>'cursor_at'" + STATE
    sql(backlog)
    runs, start = int(sql(RUNS)), sql(cursor)
    for _ in range(5):
        sql(command)
    check("original five measurements starve replay despite publication", sql(due) == ""
          and int(sql(RUNS)) == runs and sql(cursor) == start and sql(AGREEMENT) == "t")

    sql("update cron.job set schedule='3-59/10 * * * *' where jobname='classified-asks-live-fold'")
    run("-f", up, error="Check classified phase")
    sql("update cron.job set schedule='7-59/10 * * * *' where jobname='classified-asks-live-fold'")
    run("-f", up, "-f", up)
    real = sql(definition)
    check("same private stage, job and privileges", sql(metadata) == attrs and sql(JOB) == command)
    sql(command)
    check("actual clock, nothing due always folds", int(sql(RUNS)) == runs+1 and sql(AGREEMENT) == "t")

    # Substitute only the slot instant in this disposable copy. The real job,
    # transaction timestamps, evidence cutoffs and shared budget stay intact.
    def at(hhmm):
        stamp = "timestamptz '2026-12-13 " + hhmm + ":01+00'"
        sql(real.replace("statement_timestamp()", stamp))

    sql(backlog)
    order = sql(due).splitlines()
    runs, start, saved = int(sql(RUNS)), sql(cursor), sql(SAVED)
    at("07:07")
    sql("""create trigger slow_measure after update of measured_at on classified_ask_sources
        for each statement execute function pause_test('1')""")
    scaled = command.replace("'50s'", "'300ms'").replace("'50 seconds'", "'300 milliseconds'")
    sql(scaled, "canceling statement due to statement timeout")
    check("failed measurement keeps all five due and both clocks", len(order) == 5
          and sql(due).splitlines() == order and sql(cursor) == start and sql(SAVED) == saved)
    # Keep the failing trigger in place on the next reserved turn.
    at("07:17")
    sql(scaled)
    sql("drop trigger slow_measure on classified_ask_sources")
    check("next slot replays past failed measurement", int(sql(RUNS)) == runs+1
          and sql(cursor) != start and sql(due).splitlines() == order and sql(AGREEMENT) == "t")

    # A late population failure must not undo the measurement or force a retry.
    sql("""create trigger fault after update on classified_ask_board_population
        for each row execute function fault()""")
    at("07:27")
    saved, start = sql(SAVED), sql(cursor)
    sql(command, "population fault")
    check("measurement survives publication failure without claiming replay",
          sql(due).splitlines() == order[1:] and sql(cursor) == start and sql(SAVED) == saved
          and int(sql(RUNS)) == runs+1 and sql(BOARD) == "t")
    sql("drop trigger fault on classified_ask_board_population")
    for i, hhmm in enumerate(("07:37", "07:47", "07:57", "08:07", "08:17", "08:27", "08:37", "08:47")):
        at(hhmm)
        sql(command)
        check(hhmm + " UTC fair replay, oldest first, six windows",
              int(sql(RUNS)) == runs+2+i//2 and sql(due).splitlines() == order[1+(i+1)//2:]
              and sql(AGREEMENT) == "t")
    # Conversely a lost replay cannot prevent the next daily input.
    at("08:57")
    sql("""update classified_ask_sources set measured_at=null where source_platform='craigslist';
        create trigger slow_expiry after delete on classified_asks_live
          for each statement execute function pause_test('1')""")
    runs, start, saved = sql(RUNS), sql(cursor), sql(SAVED)
    sql(scaled, "canceling statement due to statement timeout")
    check("replay timeout preserves clocks and outstanding lifetime", sql(RUNS) == runs
          and sql(cursor) == start and sql(SAVED) == saved and sql(due) == "craigslist")
    at("09:07")
    sql(scaled)
    sql("drop trigger slow_expiry on classified_asks_live")
    check("measurement still gets its turn after failed replay", sql(due) == ""
          and sql(RUNS) == runs and sql(cursor) == start and sql(AGREEMENT) == "t")
    at("09:17")
    sql("update classified_ask_sources set measured_at=null where source_platform='craigslist'")
    check("direct caller still measures on a reserved slot", sql(
        "select classified_asks_live_refold()->'measured'->>'platform'") == "craigslist"
        and sql(AGREEMENT) == "t")
    run("-f", down, error="Classified stage drifted")
    page_up = "supabase/migrations/20261213103618_classified_place_pages.sql"
    page_down = "supabase/rollbacks/20261213103618_classified_place_pages_down.sql"
    run("-f", page_up, error="Classified stage drifted")
    sql(real)
    run("-f", page_up, "-f", page_up)
    # Tied timestamps. A private point, a different listing, then a late
    # matching point. All three are behind the normal place cursor.
    pages = sql("""begin;
        update classified_ask_sources set measured_at=now(),swept_at=now();
        update platform_config set config_value=config_value||jsonb_build_object(
            'cursor_at',now(),'place_cursor_at',now()) where config_key='classified_asks_live_fold_state';
        update platform_config set config_value=config_value||jsonb_build_object(
            'place_drain_vehicles',2,'reverify_vehicles',0) where config_key='classified_asks_live_fold';
        update classified_asks_live set folded_at=now()+interval '1 minute';
        update classified_asks_live f set folded_at=now()-interval '1 day', latitude=null
            from vehicle_place_search p where p.vehicle_id=f.vehicle_id;
        update vehicle_place_search set is_public=false where vehicle_id='00000000-0000-4000-8000-000000000004';
        update vehicle_place_search set listing_url='https://wrong.example' where vehicle_id='00000000-0000-4000-8000-000000000006';
        select r->>'last_place_examined',r->>'last_drained',right(r->>'drain_after_id',1)
            from classified_asks_live_refold() r;
        update platform_config set config_value=config_value||jsonb_build_object(
            'place_drain_vehicles',0) where config_key='classified_asks_live_fold';
        select r->>'last_place_examined',r->>'last_drained',right(r->>'drain_after_id',1)
            from classified_asks_live_refold() r;
        update platform_config set config_value=config_value||jsonb_build_object(
            'place_drain_vehicles',2) where config_key='classified_asks_live_fold';
        savepoint retry;
        select r->>'last_place_examined',r->>'last_drained',r?'drain_stop_at'
            from classified_asks_live_refold() r;
        rollback to retry;
        select r->>'last_place_examined',r->>'last_drained',r?'drain_after_id'
            from classified_asks_live_refold() r;
        select latitude=36.02 from classified_asks_live where vehicle_id='00000000-0000-4000-8000-000000000014';
        update vehicle_place_search set is_public=true where vehicle_id='00000000-0000-4000-8000-000000000004';
        select r->>'last_place_examined',r->>'last_drained',right(r->>'drain_after_id',1)
            from classified_asks_live_refold() r;
        rollback""")
    check("place pages skip wrong and private points, pause, replay on abort and wrap: " + pages,
          pages.splitlines() == ["2|0|6", "0|0|6", "1|1|f", "1|1|f", "t", "2|1|6"])
    check("new stage keeps private privileges and cron", sql(metadata) == attrs and sql(JOB) == command)
    run("-f", page_down, "-f", page_down)
    check("place rollback restores exact stage", sql(definition) == real)
    snapshot = sql("select config_value::text"+STATE), sql(SAVED)
    run("-f", down, "-f", down)
    check("fair rollback preserves state and restores exact stage", sql(definition) == old
          and sql(metadata) == attrs and sql(JOB) == command
          and snapshot == (sql("select config_value::text"+STATE), sql(SAVED)))


def find_checks(run, sql):
    """Use the live board contract including its page sizes under anonymous RLS."""
    up = "supabase/migrations/20261213132631_classified_ask_finds.sql"
    down = "supabase/rollbacks/20261213132631_classified_ask_finds_down.sql"
    sql("""create table vehicle_card_claims (
            vehicle_id uuid primary key references vehicles(id), observation_id uuid, source_url text,
            seller_type text, title_status text);
        grant select on vehicle_card_claims to anon;
        alter table vehicle_card_claims enable row level security;
        create policy readable_fixture on vehicle_card_claims for select using (true)""")
    old = sql("select pg_get_functiondef(oid) from pg_proc where proname='classified_ask_board_scoped'")
    run("-f", up, "-f", up)
    call = "classified_ask_finds"
    def board(args):
        return "set role anon; select b->>'matching',jsonb_array_length(b->'rows'),b#>>'{rows,0,seller_type}' from (select " + call + "(" + args + ",p_hours=>168) b) s"
    check("legacy response unchanged", sql("""set role anon; select
        classified_ask_finds(false,false,p_hours=>168)=classified_ask_board(p_hours=>168)""") == "t")
    sql(board("null,true"), error="Choose true or false")
    sample = """with specimen as (select vehicle_id from classified_asks_live order by vehicle_id limit 1)
      update classified_asks_live f set year=1970,source_platform='ebay_motors',current_price=10000,
        position_share=0.1,sold_positioned=true,asked_positioned=true,
        family_id='cd575ad8-25aa-4167-8cb1-c5c756cb434e',observation_id=gen_random_uuid(),
        witnessed_at=now(),seen_at=now()-interval '2 hours',listed_at=now()-interval '2 hours',
        live_until=now()+interval '1 day' from specimen t where t.vehicle_id=f.vehicle_id;
      with bands as (select jsonb_build_object('year_from',1970,'year_to',1970,'as_of',now(),
          'n',10,'at_or_below',1,'p25',13000,'p50',17000,'p75',22000,'thin',false) p)
      update classified_asks_live f set card=jsonb_build_object(
        'year',year,'event_id',event_id,'vehicle_id',vehicle_id,'source',source_platform,'observation_id',observation_id,
        'make','Dodge','model','Charger','asking_price',current_price,'price_kind','buy_it_now',
        'url','https://www.ebay.com/itm/123456789012','image','https://images.invalid/test',
        'witnessed_at',witnessed_at,'live_until',live_until,
        'position',jsonb_build_object('basis','asked','family','Charger','family_id',family_id,
           'asked',p,'sold',p)) from bands where family_id='cd575ad8-25aa-4167-8cb1-c5c756cb434e';
      insert into vehicle_card_claims
      select vehicle_id,observation_id,card->>'url','private seller','clean' from classified_asks_live
        where family_id='cd575ad8-25aa-4167-8cb1-c5c756cb434e';"""
    sql(sample)
    both = board("true,true")
    check("exact capture on both filters", sql(both) == "1|1|private seller")
    proof = """set role anon; select
        (b#>>'{rows,0,low_ask_until}')::timestamptz=(b#>>'{rows,0,live_until}')::timestamptz,
        b#>'{rows,0,low_ask_until}'=classified_ask_board_scoped('Dodge',p_hours=>168)#>'{rows,0,low_ask_until}'
        from (select classified_ask_finds(true,true,p_hours=>168) b)s"""
    check("every reader expires the same offer", sql(proof) == "t|t")
    check("sales evidence can expire before an offer", sql("""begin;
        update classified_asks_live set card=jsonb_set(card,'{position,sold,as_of}',to_jsonb(now()-interval '167 hours'))
         where vehicle_id in (select vehicle_id from vehicle_card_claims);
        set role anon; select (classified_ask_board_scoped('Dodge',p_hours=>168)#>>'{rows,0,low_ask_until}')::timestamptz
         =now()+interval '1 hour';rollback""") == "t")
    check("the unscreened page cannot carry an old verdict", sql("""begin;
        update classified_asks_live set card=card||jsonb_build_object('price_kind','bid','low_ask_until',now()+interval '1 day')
         where vehicle_id in (select vehicle_id from vehicle_card_claims);
        set role anon; select classified_ask_board_scoped('Dodge',p_hours=>168)#>>'{rows,0,low_ask_until}' is null;
        rollback""") == "t")
    check("model and paging happen after selection",
          sql(board("true,true,p_make=>'Ford'")) == "0|0|" and
          sql(board("true,true,p_make=>'Dodge',p_offset=>1")) == "1|0|")
    check("source cannot be widened", sql(board("false,true,p_sources=>array['craigslist']")) == "0|0|")
    check("an old cursor is measured only against selected asks", sql("""set role anon; select
        (b->>'new_since')::int=1 and (b->>'newest_seen_at')::timestamptz < now()-interval '1 hour'
        from (select classified_ask_finds(true,true,p_new_since=>now()-interval '3 hours') b)s""") == "t")
    for clause in ["seller_type='dealer'", "seller_type=null", "seller_type='likely_private'",
                   "observation_id=gen_random_uuid()", "source_url=source_url||'1'"]:
        check("reject " + clause, sql("begin; update vehicle_card_claims set " + clause + ";" +
              board("false,true") + ";rollback") == "0|0|")
    check("claim hidden by RLS", sql("begin; drop policy readable_fixture on vehicle_card_claims;" +
          board("false,true") + ";rollback") == "0|0|")
    check("a specialist dealer remains eligible on price", sql("""begin;
        update vehicle_card_claims set seller_type='dealer';""" +
        board("true,false,p_make=>'Dodge'") + ";rollback") == "1|1|dealer")
    import json
    for field, value in [("live_until", "2000-01-01"), ("witnessed_at", "2099-01-01"),
                         ("price_kind", "bid"), ("position,asked,n", 9),
                         ("position,asked,at_or_below", 2), ("position,sold,thin", True),
                         ("position,sold,year_from", 1969), ("position,sold,p25", 10000),
                         ("position,sold,as_of", "bad"), ("position,asked,as_of", "2000-01-01"),
                         ("position,asked,p50", None), ("asking_price", 10100), ("event_id", "other")]:
        change = "jsonb_set(card,'{" + field + "}','" + json.dumps(value) + "')"
        check("exclude " + field, sql("begin; update classified_asks_live set card=" + change +
              " where vehicle_id in (select vehicle_id from vehicle_card_claims);" + both + ";rollback") == "0|0|")
    marketplace_screen_checks(run, sql, board)
    run("-f", down, "-f", down)
    check("board rollback exact", sql("select pg_get_functiondef(oid) from pg_proc where proname='classified_ask_board_scoped'") == old)


def cover_checks(run, sql, definitions):
    up = "supabase/migrations/20261214011400_classified_listing_cover.sql"
    down = "supabase/rollbacks/20261214011400_classified_listing_cover_down.sql"
    before = sql(definitions)
    vid = "'00000000-0000-4000-8000-000000000004'::uuid"
    sql(f"""alter table vehicles add column vin text;
        create view vehicle_images as select gen_random_uuid() id, {vid} vehicle_id,
          'https://img/' || label image_url, label='old' is_primary,
          case when label='old' then coalesce(current_setting('fixture.cdn',true),'https://www.ebay.com/itm/3')
            else 'https://www.ebay.com/itm/4/' end source_url,
          current_setting('fixture.hold',true)='superseded' is_superseded,
          case current_setting('fixture.hold',true) when 'null' then null when 'sensitive' then true else false end is_sensitive,
          current_setting('fixture.hold',true)='document' is_document, false is_duplicate,
          current_setting('fixture.hold',true) vision_gate_status, null::text image_vehicle_match_status,
          0 display_order,now() created_at from (values ('old'),('new')) x(label);
        create function vehicle_image_privacy_withheld(uuid) returns boolean language sql stable
          as 'select coalesce(current_setting(''fixture.hold'',true)=''private'',false)';
        create function vehicle_image_gallery_eligible(vehicle_images) returns boolean language sql stable
          as 'select ($1).is_document is not true and not vehicle_image_privacy_withheld(($1).id)'""")
    run("-f", up, "-f", up)
    def fixture(table, **overrides):
        columns = sql(f"select string_agg(attname,',' order by attnum) from pg_attribute "
                      f"where attrelid='{table}'::regclass and attnum>0 and not attisdropped").split(',')
        fields = ','.join(overrides.get(k,k) + ' as ' + k for k in columns)
        return f"alter table {table} rename to original_{table};create view {table} as select {fields} from original_{table};"
    start = 'begin;' + fixture('vehicles', primary_image_url="'https://img/old'::text",
                               model="coalesce(current_setting('fixture.model',true),model)")
    read = f"select coalesce(card->>'image','held') from classified_asks_live_compute(array[{vid}]);rollback"
    check("same vehicle, other listing primary loses", sql(start + read) == "https://img/new")
    for condition in ["sensitive", "null", "superseded", "document", "review_needed", "private"]:
        check("no cross-ad fallback " + condition, sql(start + f"set local fixture.hold='{condition}';" + read) == "held")
    for model, result in [("Sunglasses", ""), ("Engine Cover", ""), ("Charger with engine cover", "https://img/new")]:
        check("item screen " + model, sql(start + f"set local fixture.model='{model}';" + read) == result)
    fb = start + fixture('vehicle_events', source_platform="'facebook_marketplace'::text",
                         source_url="'https://www.facebook.com/marketplace/item/987654321'::text") + f"""
        set local fixture.cdn='https://x.fbcdn.net/a';
        create or replace view marketplace_listings as select {vid} vehicle_id,
          '987654321'::text facebook_id, 9000::numeric current_price, 'project'::text description,
          'https://www.facebook.com/marketplace/item/987654321/'::text url, now() last_seen_at,
          'active'::text status, null::text image_url, array['https://x.fbcdn.net/a'] all_images,
          null::numeric price, null::timestamptz first_seen_at;"""
    check("CDN original on same gallery", sql(fb + read) == "https://img/old")
    check("private primary withheld", sql(fb + "set local fixture.hold='private';" + read) == "held")
    check("CDN other listing", sql(fb.replace("987654321/", "987654322/") + read) == "held")
    comparison = "supabase/migrations/20261214011800_classified_ebay_comparison.sql"
    restore = "supabase/rollbacks/20261214011800_classified_ebay_comparison_down.sql"
    prior = sql(definitions)
    pool = "begin;" + fixture("mv_family_year_prices", basis="'asked'::text", n="10",
                             by_source="""'{"Craigslist":10}'::jsonb""", as_of="now()")
    ranks = f"""select card#>>'{{position,asked,n}}',card#>>'{{position,asked,at_or_below}}',
        card#>>'{{position,asked,by_source,Craigslist}}'
        from classified_asks_live_compute(array[{vid}]);rollback"""
    check("legacy eBay deduction hides tenth comparable", sql(pool + ranks) == "9||10")
    run("-f", comparison, "-f", comparison)
    check("excluded venue keeps ten asks and five at or below", sql(pool + ranks) == "10|5|10")
    peer = f"""create or replace view marketplace_listings as select {vid} vehicle_id,
        '987654321'::text facebook_id, 9000::numeric current_price, 'project'::text description,
        'https://www.facebook.com/marketplace/item/987654321/'::text url, now() last_seen_at,
        'active'::text status, null::text image_url, null::text[] all_images,
        7500::numeric price, now()-interval '2 days' first_seen_at;"""
    check("other ask for this vehicle prevents self comparison", sql(pool + peer + ranks) == "||")
    for excluded in [peer.replace("2 days", "380 days"), peer.replace("'active'", "'blocked'")]:
        check("ineligible cross-listing does not shrink the pool", sql(pool + excluded + ranks) == "10|5|10")
    check("included source still excludes itself", sql(pool + fixture("vehicle_events",
          source_platform="'craigslist'::text") + ranks) == "9||10")
    # A priced dealer listing is outside the asking pool even when it predates
    # the price calculation. Ten genuine comparables must still give a rank.
    contributors = "supabase/migrations/20261230041534_classified_ask_contributors.sql"
    reverse = "supabase/rollbacks/20261230041534_classified_ask_contributors_down.sql"
    signature = """select oid,md5(prosrc),proacl,prosecdef,provolatile,proconfig
        from pg_proc where oid='classified_asks_live_compute(uuid[])'::regprocedure"""
    before_peers = sql(signature)
    dealer = fixture("vehicle_events", source_platform="'classiccars'::text")
    compare = f"""select card#>>'{{position,basis}}',card#>>'{{position,share}}',
        card#>>'{{position,asked,thin}}',card#>>'{{position,asked,p50}}'
        from classified_asks_live_compute(array[{vid}]);rollback"""
    original = f"""select md5((card-'position'-'merit')::text),card#>'{{position,sold}}',
        sold_positioned,source_platform,current_price,observation_id
        from classified_asks_live_compute(array[{vid}]);rollback"""
    kept = sql(pool + dealer + original)
    check("old dealer count loses a real comparable", sql(pool + dealer + ranks) == "9||10")
    run("-f", contributors, "-f", contributors)
    check("dealer retains the tenth comparable", sql(pool + dealer + ranks) == "10|5|10")
    check("dealer rank has the full denominator", sql(pool + dealer + compare).startswith("asked|0.500|false|"))
    check("other card and sale facts survive", sql(pool + dealer + original) == kept)
    check("dealer potential self through Marketplace", sql(pool + dealer + peer + ranks) == "||")
    for excluded in [peer.replace("2 days", "380 days"), peer.replace("'active'", "'blocked'"),
                     peer.replace("'active'", "'duplicate'"), peer.replace("7500::numeric", "0::numeric")]:
        check("ineligible peer keeps dealer comparison", sql(pool + dealer + excluded + ranks) == "10|5|10")
    for source in ("ebay_motors", "GR Auto Gallery", "Streetside Classics", "gatewayclassiccars",
                   "www.gatewayclassiccars.com"):
        outside = fixture("vehicle_events", source_platform=f"'{source}'::text")
        check("outside pool " + source, sql(pool + outside + ranks) == "10|5|10")
    for source in ("facebook_marketplace", "craigslist", "ksl"):
        inside = fixture("vehicle_events", source_platform=f"'{source}'::text")
        check("contributor excludes itself " + source, sql(pool + inside + ranks) == "9||10")
    # The expired auction at fixture 3 can represent a prior eligible ask on
    # the same vehicle. It contributes to the array but cannot win the live ad.
    earlier = "'00000000-0000-4000-8000-000000000003'::uuid"
    def paired(source, clock):
        return fixture("vehicle_events",
                       vehicle_id=f"case when vehicle_id={earlier} then {vid} else vehicle_id end",
                       source_platform=f"case when vehicle_id={earlier} then '{source}' else 'classiccars' end",
                       created_at=f"case when vehicle_id={earlier} then {clock} else created_at end")
    check("dealer could match its own prior KSL ask",
          sql(pool + paired("ksl", "current_date - 365") + ranks) == "||")
    for source, clock in [("ksl", "current_date - 366"), ("craigslist", "current_date"),
                          ("ebay_motors", "current_date - 3")]:
        check("outside the asking window or source " + source,
              sql(pool + paired(source, clock) + ranks) == "10|5|10")
    run("-f", reverse, "-f", reverse)
    check("dealer rollback restores exact function and access", sql(signature) == before_peers)
    check("dealer rollback restores prior comparison", sql(pool + dealer + ranks) == "9||10")

    pages = "supabase/migrations/20261214022200_classified_first_pages.sql"
    clocks = """select vehicle_id,event_id,folded_at,witnessed_at,listed_at,live_until,current_price,
        card-'image'-'position'-'merit' from classified_asks_live order by vehicle_id"""
    sql(f"""create table saved_pages as select * from classified_asks_live;
        create table page_input as select * from classified_asks_live_compute(array[{vid}]);
        update classified_asks_live f set card=c.card||jsonb_build_object('image','https://img/stale'),
          event_id=c.event_id,source_platform=c.source_platform,current_price=c.current_price,live_until=c.live_until,
          witnessed_at=c.witnessed_at, family_id=c.family_id, listed_at=now()-interval '1 hour'
        from page_input c where f.vehicle_id=c.vehicle_id""")
    saved = sql(clocks)
    run("-f", pages)
    cards = "select vehicle_id,card from classified_asks_live order by vehicle_id"
    refreshed = sql(cards)
    check("stale public image replaced on the same listing",
          sql(f"select card->>'image' from classified_asks_live where vehicle_id={vid}") == "https://img/new")
    run("-f", pages)
    check("first pages preserve clocks and unrelated terms", sql(clocks) == saved)
    check("first pages idempotent", sql(cards) == refreshed)
    sql("""update classified_asks_live f set card=s.card, sold_positioned=s.sold_positioned,
        event_id=s.event_id,source_platform=s.source_platform,current_price=s.current_price,live_until=s.live_until,
        witnessed_at=s.witnessed_at,family_id=s.family_id,listed_at=s.listed_at,
        asked_positioned=s.asked_positioned,position_share=s.position_share,exit7=s.exit7
        from saved_pages s where f.vehicle_id=s.vehicle_id""")
    run("-f", restore, "-f", restore)
    check("comparison rollback restores definition and access", sql(definitions) == prior)
    run("-f", down, "-f", down)
    check("cover function and grants restored", sql(definitions) == before)


def national_project_checks(run, sql):
    """The actual invoker over public listing fixtures. No private Marketplace table."""
    up = "supabase/migrations/20261215233600_classified_project_read.sql"
    down = "supabase/rollbacks/20261215233600_classified_project_read_down.sql"
    defs = """select oid,md5(prosrc),proacl,prosecdef,provolatile,proconfig
        from pg_proc where proname='classified_ask_finds'"""
    before = sql(defs)
    basis = "select md5(jsonb_agg(f order by vehicle_id)::text) from classified_asks_live f"
    prior = sql(basis)
    run("-f", up, "-f", up)
    call = "classified_ask_finds(false,false,p_hours=>72,p_sort=>'projects',p_min_taste=>null"
    for extra in [",p_make=>'Chevrolet'", ",p_regions=>array['MI']", ",p_min_taste=>40"]:
        sql("select " + call.replace(",p_min_taste=>null", "") + extra + ")", error="national 72-hour")
    sql("select " + call.replace("false,false", "true,false") + ")", error="national 72-hour")
    sql("select " + call.replace("=>72", "=>168") + ")", error="national 72-hour")

    # Expected Nuke read, separate seller label and supporting/adverse evidence.
    cases = [
        ("For parts only. Frame rot, motor needs work. Must take entire vehicle.", "donor", "parts_only", "frame,engine"),
        ("Frame rot, motor needs work. Must take entire vehicle.", "donor", "", "frame,engine"),
        ("For parts only.", "open", "parts_only", ""),
        ("For parts only. Runs and drives. Needs a rear end.", "project", "parts_only", "running,rear"),
        ("Could be used for parts or work. Starts up and runs. Needs a rear end.", "project", "options", "running,rear"),
        ("Parts car. Good usable panels. Clean title. No engine or trans.", "donor", "parts", "body,clean_title,missing_pair"),
        ("For parts or project. Runs and drives. Significant frame and body rust.", "donor", "options", "running,frame"),
        ("Project car. Runs great. Rebuilt 5 speed transmission. Frame rot.", "donor", "project", "running,rebuilt_gearbox,frame"),
        ("Engine turns over by hand. No radiator. Not tried to start it.", "project", "", "by_hand,radiator"),
        ("Engine runs strong. Needs high-pressure fuel pump. Clean title.", "project", "", "running,clean_title,fuel"),
        ("Good: engine/transmission Bad: radiator needs to be replaced.", "project", "", "radiator"),
        ("Does not run. Spare motor for parts in the back.", "open", "", "no_run"),
        ("Not for parts only. Needs an engine.", "project", "", "engine"),
        ("Parts truck. Ran when parked. No frame rot.", "open", "parts", ""),
        ("Parts only. Update: no longer for parts only.", "", "", ""),
        ("For parts only if nobody buys it.", "", "", ""),
        ("Included spare parts only. Good transport.", "", "", ""),
        ("Not a parts truck. Runs and drives.", "", "", ""),
        ("No engine or transmission issues. Runs great.", "", "", ""),
        ("Full part out only. Engine runs. Parts truck.", "", "", ""),
        ("Engine only. Parts truck. Good body.", "", "", ""),
        ("Wanted: parts car. Needs a rear end.", "", "", ""),
        ("Project car. $250 per month.", "", "", ""),
        ("Needs a motor. $1500 down.", "", "", ""),
        ("Sale pending. For parts only. Frame rot.", "", "", ""),
        ("For parts only? No. No frame rot.", "", "", ""),
        ("No frame rot. Runs well. Spare engine for parts.", "", "", ""),
        ("Frame rot repaired. Good daily driver.", "", "", ""),
        ("Does not run. Cash. Would be a project car.", "open", "project", "no_run"),
        ("Project truck. Does not run. The engine is bad.", "project", "project", "engine,no_run"),
        ("For parts only. Frame rot? None.", "open", "parts_only", ""),
        ("No engine or transmission leaks. Clean title.", "", "", ""),
        ("No engine or transmission faults. Good vehicle.", "", "", ""),
        ("Project car. Engine runs? No. Missing title.", "open", "project", "title_issue"),
        ("For parts only. Engine runs. No title.", "open", "parts_only", "running,title_issue"),
        ("For parts only. Update: not selling it for parts.", "", "", ""),
        ("Include a parts car. Daily driver.", "", "", ""),
        ("Parts truck. Only moves in reverse. May need transmission work.", "project", "parts", "reverse_only"),
        ("No motor no transmission parts truck or put together.", "donor", "options", "missing_pair"),
        ("For parts only. No frame rot. Rear end was fixed.", "open", "parts_only", ""),
        ("Project car. Runs and drives. Window frame is shot.", "open", "project", "running"),
        ("Project truck. Frame needs work for the convertible top.", "open", "project", ""),
        ("Not saying the frame is shot.", "", "", ""),
        ("Door frame rot. Runs well.", "", "", ""),
        ("Windshield frame rust. Runs well.", "", "", ""),
        ("No frame repairs required. Drives great.", "", "", ""),
        ("Project truck. Needs frame work for the convertible top.", "open", "project", ""),
        ("Frame needs work? No.", "", "", ""),
        ("Needs frame work. Update: no longer needs frame work.", "", "", ""),
        ("Starter motor needs work. Good vehicle.", "", "", ""),
        ("Bad wiper motor. Window motor needs replacement.", "", "", ""),
        ("Project car. Frame is shot? No.", "open", "project", ""),
        ("Parts car. Frame rot repaired.", "open", "parts", ""),
        ("Body rust and the frame is shot.", "donor", "", "frame"),
        ("Frame needs welding to pass inspection.", "donor", "", "frame"),
        ("Needs frame repair. Update: frame repaired.", "", "", ""),
        ("If it needs frame work, I will pass.", "", "", ""),
        ("Frame work completed.", "", "", ""),
        ("Frame needs no repairs.", "", "", ""),
        ("Project car. No frame rot or other damage.", "open", "project", ""),
        ("Project car. Runs and drives. Failed inspection for brakes. No rust.", "open", "project", "running"),
        ("Project truck. Runs well. Failed inspection for rust.", "donor", "project", "running,inspection_rust"),
        ("Project car. Runs and drives. Failed inspection for rust? No.", "open", "project", "running"),
        ("Parts car. Runs and drives. Failed inspection for lights. Minor rust.", "open", "parts", "running"),
        ("Parts truck. Runs and drives. Won't pass inspection because of frame rust.", "donor", "parts", "running,inspection_rust"),
        ("Engine runs. Failed inspection for brakes, but no frame rust.", "", "", ""),
        ("Project car. Runs well. Failed inspection for rust. Rust has been repaired.", "open", "project", "running"),
        ("Runs great. Failed inspection for rust, now passes inspection.", "", "", ""),
        ("Runs great. Never failed inspection for rust.", "", "", ""),
        ("Runs great. Failed inspection for brakes, not rust.", "", "", ""),
        ("Parts car. Runs and drives. Failed inspection for rust protection sticker.", "open", "parts", "running"),
        ("Parts truck. Runs well. NYS inspection says cannot be road worthy after January 2027 due to inspection/rust - farm truck.", "donor", "parts", "running,inspection_rust"),
        ("Project car. Runs and drives. No collision damage.", "open", "project", "running"),
        ("Project car. Engine runs. Flood damage? No.", "open", "project", "running"),
        ("Project truck. Engine runs. No evidence of flood damage.", "open", "project", "running"),
        ("Project car. Engine runs. Accident last year. Airbags deployed.", "donor", "project", "running,impact"),
        ("Project car. Engine runs. Airbags deployed? No.", "open", "project", "running"),
        ("Project car. Engine runs. No airbags deployed.", "open", "project", "running"),
        ("Project car. Engine runs. Collision damage repaired.", "open", "project", "running"),
        ("Project car. Engine runs. Flood damage to interior.", "donor", "project", "running,impact"),
    ]
    values = ",".join("(%d,'%s')" % (i, body.replace("'", "''")) for i, (body, *_) in enumerate(cases, 1))
    # Each region gets room, including asks outside any price or taste cohort.
    # Synthetic views live solely inside the disposable test transaction.
    # A second pass invalidates exactly one link for each expected row.
    setup = """begin;
        alter view public.vehicle_observations rename to old_project_observations;
        alter table public.vehicle_events rename to old_project_events;
        alter table public.vehicles rename to old_project_vehicles;
        alter table public.classified_asks_live rename to old_project_cards;
        create table public.project_cases as select i,ad,md5('car'||i)::uuid as car,md5('ask'||i)::uuid as ev,
            md5('post'||i)::uuid as obs,1000+i as price,
            case when i=29 then 'craigslist' when i=30 then 'ebay_motors' else 'facebook_marketplace' end as src,
            case when i=29 then 'https://www.craigslist.org/view/d/repair/abcd'
                 when i=30 then 'https://www.ebay.com/itm/123456789012'
                 else 'https://www.facebook.com/marketplace/item/912345678'||i||'/' end as url,
            (array['NC','FL','VA','AL','DC','AK','NY','GA','TX','MA','NM','CA','UT','TN','OK','MD'])[1+(i-1)/5] as st
          from (values """ + values + """) t(i,ad);
        create view public.candidate with (security_invoker=true) as
          select *,case when current_setting('fixture.broken',true)='yes' then i else 0 end fault
          from project_cases;
        create view public.vehicles with (security_invoker=true) as
          select car id,fault<>9 is_public,case when fault=34 then now() end deleted_at,
              case when fault=35 then 'non_vehicle_item' end listing_kind,
              case when fault=38 then md5('merged')::uuid end merged_into_vehicle_id from candidate;
        create view public.vehicle_events with (security_invoker=true) as
          select ev id,car vehicle_id,src source_platform,url source_url,
            case when fault=12 then 100 else price end current_price,'listing' event_type,
            case when fault=31 then 'pending' else 'active' end event_status,case when fault=10 then now() end ended_at,
            case when i=30 then jsonb_build_object('price_kind','buy_it_now','observation_id',obs)
                 when i=29 then jsonb_build_object('observation_id',obs) else '{}'::jsonb end metadata
          from candidate;
        create table public.project_reports as select c.*,s.observation_source_id
          from candidate c join classified_ask_sources s on s.source_platform=src;
        alter table project_reports enable row level security;
        create policy test_read on project_reports for select using(fault<>1 and fault<41);
        create function public.observation_is_public(text,jsonb) returns boolean language sql immutable
            as 'select not ($2 ? ''hidden'')';
        create view public.vehicle_observations with (security_invoker=true) as
          select case when n=1 then obs else md5('other')::uuid end id,car vehicle_id,
            case when fault=13 then md5('wrong')::uuid else observation_source_id end source_id,
            case when fault=4 then url||'2' else url end source_url, 'listing' kind, fault=2 is_superseded,
            case when fault=3 then 'image' else 'vehicle' end subject_type,
            case when fault=8 or i in (29,30) then now()-interval '1 day' else now() end observed_at,
            case when fault=7 then now()+interval '1 day' else now() end ingested_at,
            case when fault=30 then 'ebay_browse_search_v1' when i=29 then 'html_parse'
              when i=30 then 'ebay_browse_api_v1' else 'fb_direct_input' end extraction_method,
            case when i=30 then '{}'::jsonb when fault=6 then jsonb_build_object('listing_asking_price',price,'hidden',true)
                 else jsonb_build_object('listing_asking_price',case when fault=5 then 42 else price end) end structured_data,
            ad content_text
          from project_reports,generate_series(1,case when fault=14 then 2 else 1 end) n;
        create view public.classified_asks_live with (security_invoker=true) as
          select car vehicle_id,ev event_id,src source_platform,price current_price,1989 as year,
            case when fault=39 then now()-interval '4 days' else now() end seen_at,now() witnessed_at,case when fault=11 then now() else now()+interval '6 days' end live_until,
            case when fault=40 then 'ON' else coalesce(st,'TX') end region_code,
            i>80 as asked_positioned,i>80 as sold_positioned,case when i>80 then 0.05 end::float8 position_share,
            now()-make_interval(mins=>i) as listed_at,null::text tier,80 taste,
            null::float8 latitude,null::float8 longitude,null::float8 exit7,md5('family')::uuid family_id,
            case when i in (29,30) and fault<>29 then obs end observation_id,
            jsonb_build_object('vehicle_id',car,'event_id',ev,'source',src,
              'url',url,'year',1989,'make','Test','model','Truck','asking_price',price,
              'price_kind',case when i=30 then 'buy_it_now' end,'image','https://images.example/car',
              'observation_id',case when i in (29,30) and fault<>29 then obs end,'private_sentinel','never publish') card
          from candidate;
        grant select on public.project_cases, public.candidate, public.project_reports, public.vehicle_observations,
            public.vehicle_events, public.vehicles, public.classified_asks_live, public.classified_ask_sources
          to anon,authenticated;"""
    rows = """select r->>'asking_price', r#>>'{project,call}',coalesce(r#>>'{project,seller}',''),
        array_to_string(array(select jsonb_array_elements_text(r#>'{project,facts}')),',')
        from jsonb_array_elements(""" + call + """)->'rows') r where r->>'make'='Test' order by 1;"""
    expected = "\n".join(f"{1000+i}|{kind}|{poster}|{facts}" for i, (_, kind, poster, facts) in enumerate(cases, 1) if kind)
    for role in ["anon", "authenticated"]:
        actual = sql(setup + "set local role " + role + ";" + rows + "rollback;")
        check("separate poster and Nuke assessments, including disagreement " + role + "\n" +
              "\n".join(sorted(set(actual.splitlines()) ^ set(expected.splitlines()))), actual == expected)
        linkage = sql(setup + "set local role " + role + ";select r#>>'{project,matched_by}' " +
                      "from jsonb_array_elements(" + call + ")->'rows') r " +
                      "where (r->>'asking_price')::int in (1001,1029,1030) order by r->>'asking_price';rollback;")
        check("unique fallback and revisited keyed captures " + role, linkage == "item\npointer\npointer")
        ranked = sql(setup + "set local role " + role + ";select r#>>'{rows,0,asking_price}'," +
                     "r#>>'{rows,1,asking_price}',r::text not like '%private_sentinel%'," +
                     "r::text not like '%Frame rot%',r#>>'{rows,0,project,priority}' from (select " +
                     call + ",p_limit=>2) r) q;rollback;")
        check("rank by surviving evidence with safe output " + role, ranked == '1008|1010|t|t|3')
        summary = sql(setup + "set local role " + role + ";select r#>>'{coverage,regions}'," +
                      "r#>>'{coverage,sampled}',r#>>'{coverage,with_account}',r#>>'{coverage,matching}'," +
                      "r#>>'{coverage,by_source,craigslist}',r#>>'{coverage,by_source,ebay_motors}'," +
                      "r#>>'{coverage,by_call,project}',jsonb_array_length(r->'rows') " +
                      "from (select " + call + ",p_limit=>1) r) q;rollback;")
        check("coverage precedes paging " + role,
              summary == f"16|80|80|{len(expected.splitlines())}|1|1|{sum(c[1] == 'project' for c in cases)}|1")
    broken = setup.replace("begin;", "begin;set local fixture.broken='yes';")
    check("withdrawn, conflicting, stale, private and ambiguous evidence suppressed",
          sql(broken + "set local role anon;" + rows + "rollback;") == "")
    project_lead_checks(run, sql, defs, basis, setup, rows, expected, call, broken)
    run("-f", down, "-f", down)
    check("project rollback and read-only inventory", sql(defs) == before and sql(basis) == prior)


def project_lead_checks(run, sql, defs, basis, setup, rows, expected, call, broken):
    """Reuse the public listing fixture for both views of the same low asks."""
    up = "supabase/migrations/20261216014600_classified_project_leads.sql"
    down = "supabase/rollbacks/20261216014600_classified_project_leads_down.sql"
    before, prior = sql(defs), sql(basis)
    run("-f", up, "-f", up)
    leads = call.replace("'projects'", "'project_leads'")
    discovery = leads.replace("'project_leads'", "'discovery'").replace("false,false", "true,false") + ",p_limit=>160"
    for wrong in [leads.replace("false,false", "true,false"), discovery.replace("true,false", "false,false"),
                  discovery + ",p_offset=>1", discovery.replace("=>160", "=>161"), leads + ",p_sources=>array['craigslist']",
                  discovery.replace("=>72", "=>168"), discovery + ",p_model=>'Truck',p_make=>'Test'"]:
        sql("select " + wrong + ")", error="national 72-hour")
    # Price qualification has its own real-card contract above. Supply controlled
    # membership here, leaving the full newest reader and both new sorts intact.
    fixture = """
        alter function public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)
            rename to old_project_qualification;
        create function public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)
            returns timestamptz language sql stable as 'select $7+interval ''1 hour''';"""
    # All additional cars are in Texas. The ten lowest shares are also
    # eligible by price. A car meeting two or three tests is counted once.
    cases = [
        ("No title or drivetrain. Was a race car.", "donor", "", "missing_drivetrain,title_issue"),
        ("No drivetrain.", "open", "", "missing_drivetrain"),
        ("No drivetrain problems. Runs well.", "", "", ""),
        ("No title or drivetrain?", "", "", ""),
        ("Originally had no drivetrain. Runs well.", "", "", ""),
        ("No drivetrain. Drivetrain installed.", "", "", ""),
        ("Project car. Runs and drives. No drivetrain.", "open", "project", ""),
        ("No drivetrain, no leaks. Daily driver.", "", "", ""),
        ("Engine turns over by hand. No radiator. Not tried to start it.", "project", "", "by_hand,radiator"),
        ("Project car. Not parting out.", "open", "project", ""),
        ("Parts car. Good usable panels. Clean title. No engine or trans.", "donor", "parts", "body,clean_title,missing_pair"),
        ("Parts car! Take whatever you need. Ask for prices on everything.", "", "", ""),
        ("For parts. Will sell the whole car 2000$", "", "", ""),
        ("For parts. Selling the whole truck for $1,094.", "open", "parts", ""),
        ("For parts only. Frame rot. Must take entire vehicle.", "donor", "parts_only", "frame"),
        ("The transmission appears to be stuck in second gear.", "project", "", "gearbox"),
        ("It needs repairs or is suitable for parting out.", "open", "options", ""),
        ("Non running vehicle. No engine or transmission. Clean title. Non refundable deposit due at time of purchase.",
         "donor", "", "clean_title,missing_pair"),
        ("No engine or transmission. Non-refundable deposit.", "", "", ""),
        ("Needs engine work. Does not run.", "project", "", "engine,no_run"),
        ("No longer needs engine work.", "", "", ""),
        ("Bad fuel pump, good engine. Rebuilt title in hand.", "project", "", "fuel,title_issue"),
        ("Bad fuel pump. Fuel pump was replaced.", "", "", ""),
        ("Parting out this project truck. Good motor.", "", "", ""),
        ("No title or drive train. Original body.", "donor", "", "missing_drivetrain,title_issue"),
        ("Project car. No drivetrain, issues resolved.", "open", "project", ""),
        ("For parts. The whole car is $2,750.", "", "", ""),
        ("Project car. No drivetrain. Now drives.", "open", "project", ""),
        ("Project car. Frame rot. @font-face { color: red }", "", "", ""),
        ("Sitting for ten years. No title or drivetrain. Clean title.", "open", "", "missing_drivetrain,title_issue"),
        ("Completed project. Runs well.", "", "", ""),
        ("For parts only. Must take entire vehicle. Take what you need and scrap the rest.", "open", "parts_only", ""),
        ("Parts car. Take what you need for $25 each.", "", "", ""),
    ]
    values = ",".join("(%d,'%s')" % (i, body.replace("'", "''")) for i, (body, *_) in enumerate(cases, 81))
    # Match the declaration only to the same eBay item and observation.
    fixture += """
        alter table vehicle_card_claims rename to old_project_claims;
        create view vehicle_card_claims with (security_invoker=true) as
        select car as vehicle_id, obs as observation_id,
          case when current_setting('fixture.relisted',true)='yes' then url||'3' else url end as source_url,
          'dealer'::text as seller_type,null::text title_status from candidate;
        grant select on vehicle_card_claims to anon,authenticated;"""
    expanded = setup.replace(") t(i,ad)", "," + values + ") t(i,ad)") + fixture
    expected_new = "\n".join(f"{1000+i}|{kind}|{poster}|{facts}" for i, (_, kind, poster, facts) in enumerate(cases, 81) if kind)
    shape = """select r->>'method',r#>>'{coverage,regions}',r#>>'{coverage,sampled}',
        r#>>'{coverage,added}',r#>>'{coverage,added_matching}',
        (select count(distinct x->>'vehicle_id') from jsonb_array_elements(r->'rows') x),
        (select count(*) from jsonb_array_elements(r->'rows') x where (x#>>'{project,by_board}')::boolean
          and (x#>>'{project,by_price}')::boolean is false and (x#>>'{project,by_share}')::boolean is false)
        from (select """ + leads + ",p_limit=>200) r) q;rollback;"
    for role in ["anon", "authenticated"]:
        assume = "set local role " + role + ";"
        check("preserve v1 seller and Nuke assessments " + role,
              sql(setup + assume + rows + "rollback;") == expected)
        check("v1 method and compatible coverage " + role, sql(setup + assume +
              "select r->>'method',r#>'{coverage,added}' is null,r#>'{rows,0,project,by_board}' is null "
              "from (select " + call + ") r) q;rollback;") == "classified_projects_v1|t|t")
        current = sql(expanded + assume + rows.replace(call, leads + ",p_limit=>200") + "rollback;")
        combined = expected + "\n" + expected_new
        check("separate quoted terms, price conflicts and independent assessments " + role + "\n"
              + "\n".join(sorted(set(current.splitlines()) ^ set(combined.splitlines()))), current == combined)
        count = len(combined.splitlines())
        extra = sum(bool(k) for _, k, _, _ in cases[10:])
        check("national counts before paging, no duplicate asks " + role,
              sql(expanded + assume + shape) == f"classified_projects_v2|16|113|23|{extra}|{count}|{extra}")
        check("v2 rejects private or withdrawn evidence " + role,
              sql(broken + assume + rows.replace(call, leads) + "rollback;") == "")
        declarations = """select string_agg(x->>'seller_type',',') from jsonb_array_elements(""" + leads + """,
            p_limit=>200)->'rows') x;rollback;"""
        check("one exact eBay declaration " + role, sql(expanded + assume + declarations) == "dealer")
        check("different seller item stays unknown " + role, sql(expanded + assume +
              "set local fixture.relisted='yes';" + declarations) == "")
        pending = expanded.replace("fault=31 then 'pending'", "i=112 then 'pending'")
        check("stale assessed vehicle excluded from prices and reviews " + role, sql(pending + assume +
              "select not exists(select from jsonb_array_elements((r->'rows')||(r->'reviews')) c " +
              "where c->>'asking_price'='1112') from (select " + discovery +
              ") r) q;rollback;") == "t")
        result = sql(expanded + assume + """
            select r->>'method',r->>'scanned',
              (select array_agg(x->>'asking_price' order by n) from jsonb_array_elements(r->'rows') with ordinality u(x,n)),
              jsonb_array_length(r->'reviews'),(r->'reviews')::text not like '%private_sentinel%',
              not exists(select from jsonb_array_elements(r->'reviews') y
                where y#>>'{project,by_board}'<>'true'
                   or not exists(select from jsonb_array_elements(r->'rows') a where y->'event_id'=a->'event_id'))
              from (select """ + discovery + ") r) q;rollback;")
        prices = ",".join(str(i) for i in range(1081,1114) if i not in (1092,1093,1099,1104,1107,1113))
        check("newest price order minus disqualified offers, never emit testimony " + role,
              result == f"classified_discovery_v1|33|{{{prices}}}|{len(expected_new.splitlines())}|t|t")
    # The first ten by share are in the state sample. The next 150
    # are included only through the price page. Later offers stay out.
    large = setup.replace(") t(i,ad)", ","
        + ",".join(f"({i},'Project truck. Needs engine work.')" for i in range(81, 251)) + ") t(i,ad)") + fixture
    check("160 offers per price page including overlaps", sql(large + "set local role anon;select "
          "r#>>'{coverage,added}',r#>>'{coverage,sampled}',r#>>'{coverage,added_matching}',"
          "jsonb_array_length(r->'rows') from (select "
          + leads + ",p_limit=>1) r) q;rollback;") == "150|240|150|1")
    transmission_checks(run, sql, defs, basis, setup, fixture, call, leads, discovery)
    run("-f", down, "-f", down)
    check("exact project leads rollback and unchanged source cards", sql(defs) == before and sql(basis) == prior)


def transmission_checks(run, sql, defs, basis, setup, fixture, call, leads, discovery):
    """The same testimony must mean the same thing on every project surface."""
    up = "supabase/migrations/20261216030400_classified_transmission_evidence.sql"
    down = "supabase/rollbacks/20261216030400_classified_transmission_evidence_down.sql"
    before, prior = sql(defs), sql(basis)
    run("-f", up, "-f", up)
    # Include the observed repair wording, plus high-risk false positives
    # where a running donor would otherwise be credited with another asset.
    cases = [
        ("Sedan. Needs transmission rebuilt,, will go into low gear and reverse. Great for parts or put another trans.",
         "project|options|gearbox|1"),
        ("The transmission needs to be rebuilt.", "project||gearbox|1"),
        ("It needs a rebuilt transmission.", "project||gearbox|1"),
        ("Needs the transmission rebuilt.", "project||gearbox|1"),
        ("Transmission needs a rebuild.", "project||gearbox|1"),
        ("Needs a trans rebuild.", "project||gearbox|1"),
        ("Truck needs trans rebuilt, runs great. Frame rot.", "donor||running,frame,gearbox|2"),
        ("Runs great. Rebuilt 5 speed transmission. Frame rot.", "donor||running,rebuilt_gearbox,frame|3"),
        ("Project car. The transmission was rebuilt in 2021.", "open|project|rebuilt_gearbox|0"),
        ("Project car. Has a rebuilt transmission.", "open|project|rebuilt_gearbox|0"),
        ("Project car. I had the transmission rebuilt.", "open|project|rebuilt_gearbox|0"),
        ("Project car. Transmission rebuilt.", "open|project|rebuilt_gearbox|0"),
        ("Parts car. Transmission was rebuilt. Now needs a transmission.", "open|parts||0"),
        ("Parts car. Transmission was rebuilt. Transmission needs another rebuild.", "open|parts||0"),
        ("Parts car. Rebuilt transmission. Only moves in reverse.", "project|parts|reverse_only|1"),
        ("Parts car. Rebuilt transmission. Needs installation.", "open|parts||0"),
    ] + [("Parts car. " + phrase, "open|parts||0") for phrase in [
        "Needs transmission rebuilt?", "Transmission needs a rebuild?", "Maybe it needs a rebuilt transmission.",
        "If it needs transmission rebuilt, let me know.", "No longer needs transmission rebuilt.",
        "Transmission not rebuilt.", "Not a rebuilt transmission.", "Was the transmission rebuilt?",
        "Transmission was rebuilt?", "Rebuilt transmission?", "Looking for a rebuilt transmission.",
        "Might need a rebuilt transmission.", "It needed the transmission rebuilt.", "Want the transmission rebuilt.",
        "Needs a motor mount, rebuilt transmission.", "Cost to get transmission rebuilt.",
        "Includes a spare rebuilt transmission.", "Will have transmission rebuilt.", "Without a rebuilt transmission.",
    ]]
    values = ",".join("(%d,'%s')" % (i, body.replace("'", "''")) for i, (body, _) in enumerate(cases, 1))
    # Keep these same items in the state sample and on the low-ask page.
    prefix, data = setup.split("from (values ")
    _, suffix = data.split(") t(i,ad)")
    ads = (prefix + "from (values " + values + ") t(i,ad)" + suffix).replace("i>80", "i>0") + fixture
    expected = "\n".join(f"{1000+i}|{result}" for i, (_, result) in enumerate(cases, 1))
    for role in ["anon", "authenticated"]:
        for reader, key in [(call, "rows"), (leads, "rows"), (discovery, "reviews")]:
            result = sql(ads + "set local role " + role + ";select r->>'asking_price', r#>>'{project,call}',"
                         "coalesce(r#>>'{project,seller}',''),array_to_string(array(select jsonb_array_elements_text("
                         "r#>'{project,facts}')),','),r#>>'{project,priority}' from jsonb_array_elements(" +
                         reader + ")->'" + key + "') r order by 1;rollback;")
            check("repair vs completed work " + role + " " + reader + "\n"
                  + "\n".join(sorted(set(result.splitlines()) ^ set(expected.splitlines()))), result == expected)
    display_name_checks(run, sql, defs, basis, setup, fixture, call, leads, discovery)
    run("-f", down, "-f", down)
    check("transmission rollback and unchanged source cards", sql(defs) == before and sql(basis) == prior)


def display_name_checks(run, sql, defs, basis, setup, fixture, call, leads, discovery):
    """Same listing on each surface, with a separate search event and a detail event."""
    up = "supabase/migrations/20261216054800_classified_display_names.sql"
    down = "supabase/rollbacks/20261216054800_classified_display_names_down.sql"
    before, prior = sql(defs), sql(basis)
    run("-f", up, "-f", up)

    # Reuse the Craigslist row, including its real pointer rules. Change only
    # what the public reader can see about its name and the matching title.
    prefix, data = setup.split("from (values ")
    _, suffix = data.split(") t(i,ad)")
    ads = (prefix + "from (values (29,'Project car. Clean title.')) t(i,ad)" + suffix)
    ads = ads.replace("i>80", "i>0").replace("'model','Truck'", "'model',current_setting('fixture.raw')")
    fixture += """
        create table public.canonical_makes as select 'TEST'::text as canonical_name,'Tst'::text as short_name;
        grant select on public.canonical_makes to anon,authenticated;
        alter view public.vehicles rename to fixture_vehicles;
        create view public.vehicles with (security_invoker=true) as
          select v.*,1989 as year,'Test' as make,current_setting('fixture.raw') as model,
                 current_setting('fixture.normalized') as normalized_model,
                 case when current_setting('fixture.problem')='source' then 'verified'
                      else 'title_only_card' end as model_source
          from fixture_vehicles v;
        alter view public.vehicle_events rename to fixture_events;
        create view public.vehicle_events with (security_invoker=true) as
          with f as (select *,current_setting('fixture.problem') problem from fixture_events)
          select e.*,null::text as source_listing_id from fixture_events e
          union all
          select md5('card'||n)::uuid,case when problem='id' then md5('wrong')::uuid else vehicle_id end,
            source_platform,case when problem='url' then source_url||'x' else source_url end,
            case when problem='price' then 1333 else current_price end,event_type,
            case when problem='sold' then 'sold' else event_status end,ended_at,
            jsonb_build_object('card_title',current_setting('fixture.title'),'private','hidden-title-data'),
            case when problem='token' then 'card:abcd2' else 'card:abcd' end
          from f,generate_series(1,case when problem='multiple' then 2 else 1 end) n
          where problem<>'missing';
        grant select on public.vehicles,public.vehicle_events to anon,authenticated;"""
    ads += fixture
    cases = [
        ("Sport 2", "Sport", "1989 Test Sport 2 Door Coupe T Top", "Sport"),
        ("nova 2", "Nova", "1989 Tst nova 2 door project car", "nova"),
        ("Sport 2", "Sport", "1989 Other Sport 2 Door Coupe T Top", "Sport 2"),
        ("Trail 4", "Trail", "*****1989 Test Trail 4-Door 4x4 Mechanics Special*****", "Trail"),
        ("Trail Sport 4", "Trail", "1989 Test Trail Sport 4 x 4", "Trail Sport 4x4"),
        ("C250 coupe 1", "C-Class", "1989 Test C250 coupe. $1,029 cash deal", "C250 coupe"),
        ("C250 coupe 1", "C-Class", "1989 Test C250 coupe. $1,099 cash deal", "C250 coupe 1"),
        ("911 Targa 4", "911", "1989 Test 911 Targa 4 (Certificate of Destruction)", "911 Targa 4"),
        ("Model 3", "Model 3", "1989 Test Model 3", "Model 3"),
        ("Discovery 4", "Discovery 4", "1989 Test Discovery 4 door SUV", "Discovery 4"),
        ("Trail 4", "Trail", "1989 Test Trail 4 door parts for sale", "Trail 4"),
        ("Trail 4", "Trail", "1988 Test Trail 4 door sedan", "Trail 4"),
        ("Trail 4", "Trail", "1989 Test van / 1989 Test Trail 4 door SUV", "Trail 4"),
        ("Trail 4", "Trail", "1989 Test Trail 2 door coupe", "Trail 4"),
        ("Trail 4", "Trail", "1989 Test Trail 4 speed manual", "Trail 4"),
    ]
    examples = [(a, b, t, "ok", expected) for a, b, t, expected in cases]
    examples += [(*cases[0][:3], issue, cases[0][0])
                 for issue in ("source", "id", "url", "price", "token", "sold", "missing", "multiple")]
    for role in ["anon", "authenticated"]:
        query = [ads, "set local role " + role + ";"]
        for raw, standard, title, problem, _ in examples:
            query.append(f"""set local fixture.raw='{raw}';set local fixture.normalized='{standard}';
              set local fixture.title='{title}';set local fixture.problem='{problem}';
              with boards as materialized (select {call}) a,{leads}) b,{discovery}) c)
              select a#>>'{{rows,0,model}}',b#>>'{{rows,0,model}}',c#>>'{{rows,0,model}}',c#>>'{{reviews,0,model}}',
                c#>>'{{reviews,0,project,seller}}',c#>>'{{reviews,0,project,call}}',c#>>'{{rows,0,asking_price}}',
                jsonb_array_length(c->'rows'),c::text not like '%hidden-title-data%'
              from boards;""")
        expected = ["|".join([label] * 4 + ["project", "open", "1029", "1", "t"]) for *_, label in examples]
        observed = sql("\n".join(query) + "rollback;").splitlines()
        mismatch = [(x, y, z) for x, y, z in zip(examples, expected, observed) if y != z]
        check("display names, both halves of the same offer " + role + " " + str(mismatch[:3]), observed == expected)
    combined_absence_checks(run, sql, defs, basis, setup, fixture, call, leads, discovery)
    run("-f", down, "-f", down)
    check("display name rollback and unchanged source cards", sql(defs) == before and sql(basis) == prior)


def disclosure_fixture(setup, fixture, cases):
    values = ",".join("(%d,'%s')" % (i, body.replace("'", "''")) for i, (body, _) in enumerate(cases, 1))
    prefix, data = setup.split("from (values ")
    _, suffix = data.split(") t(i,ad)")
    ads = (prefix + "from (values " + values + ") t(i,ad)" + suffix).replace("i>80", "i>0") + fixture
    ads += """set local fixture.problem='missing';set local fixture.raw='Truck';
        set local fixture.normalized='Truck';set local fixture.title='';"""
    return ads


def combined_absence_checks(run, sql, defs, basis, setup, fixture, call, leads, discovery):
    """The ad's opinion stays separate from its concrete, current disclosures."""
    up = "supabase/migrations/20261216075000_classified_missing_drivetrain.sql"
    down = "supabase/rollbacks/20261216075000_classified_missing_drivetrain_down.sql"
    before, prior = sql(defs), sql(basis)
    run("-f", up, "-f", up)
    cases = [
        ("Yard art. NO drive train and NO interior , just a body. PARTS CAR !NO TITLE .",
         "donor|parts|missing_drivetrain,title_issue|0"),
        ("No drive-train and no interior. No title.", "donor||missing_drivetrain,title_issue|0"),
        ("No drive train & no interior. No title.", "donor||missing_drivetrain,title_issue|0"),
        ("Parts car. No drivetrain and no interior.", "open|parts|missing_drivetrain|0"),
        ("Parts car. No title or drivetrain.", "donor|parts|missing_drivetrain,title_issue|0"),
        ("Parts car. Clean title. No drive train and no interior.", "open|parts|clean_title,missing_drivetrain|0"),
        ("Parts car. No drivetrain and no interior. No title. Runs and drives.", "open|parts|title_issue|0"),
        ("Parts car. No title.", "open|parts|title_issue|0"),
    ] + [("Parts car. No title. " + text, "open|parts|title_issue|0") for text in [
        "No drivetrain issues.", "No drive train and no interior problems.",
        "No drivetrain and no interior?", "No drivetrain and no interior, no issues.",
        "Originally had no drivetrain and no interior.", "No drivetrain and no interior when I bought it.",
        "No drivetrain and no interior. Drivetrain installed.",
        "No drivetrain and no interior. Both now installed.",
        "No interior.", "No drivetrain leaks and no interior damage.",
    ]]
    ads = disclosure_fixture(setup, fixture, cases)
    expected = "\n".join(f"{1000+i}|{result}" for i, (_, result) in enumerate(cases, 1))

    def outcomes(reader, key, role):
        return sql(ads + "set local role " + role + ";select r->>'asking_price', r#>>'{project,call}',"
                   "coalesce(r#>>'{project,seller}',''),array_to_string(array(select jsonb_array_elements_text("
                   "r#>'{project,facts}')),','),r#>>'{project,priority}' from jsonb_array_elements(" +
                   reader + ")->'" + key + "') r order by 1;rollback;")

    legacy = outcomes(call, "rows", "anon")
    for role in ["anon", "authenticated"]:
        for reader, key in [(leads, "rows"), (discovery, "reviews")]:
            result = outcomes(reader, key, role)
            check("combined drivetrain disclosure " + role + " " + key + "\n"
                  + "\n".join(sorted(set(result.splitlines()) ^ set(expected.splitlines()))), result == expected)
    frame_disclosure_checks(run, sql, defs, basis, setup, fixture, call, leads, discovery)
    run("-f", down, "-f", down)
    check("combined disclosure rollback and unchanged source cards", sql(defs) == before and sql(basis) == prior)
    check("legacy project sample stays identical", legacy == outcomes(call, "rows", "anon"))


def frame_disclosure_checks(run, sql, defs, basis, setup, fixture, call, leads, discovery):
    """Assess what might be useful without losing a seller's warning about driving."""
    up = "supabase/migrations/20261216082700_classified_frame_disclosures.sql"
    down = "supabase/rollbacks/20261216082700_classified_frame_disclosures_down.sql"
    before, prior = sql(defs), sql(basis)
    cases = [
        ("Truck runs but is too dangerous to drive. I am selling it for parts. "
         "The body and bed are still in good condition with decent tires. "
         "It needs a tow as the battery is dead and the frame is unsafe to drive on. Clean title.",
         "donor|parts|running,body,clean_title,frame|3|true|true"),
        ("For parts only. Frame rot, engine needs work.", "donor|parts_only|frame,engine|0||"),
        ("Parts car. The frame is unsafe to drive on.", "donor|parts|frame|0|true|"),
        ("Clean title. Truck runs. The frame is unsafe to drive.", "donor||running,clean_title,frame|2|true|"),
        ("Project car. The battery is dead.", "open|project||0||true"),
        ("Parts car. The body is in good condition.", "open|parts|body|0||"),
        ("Parts car. Battery is dead. Does not run.", "open|parts|no_run|0||true"),
        ("Parts truck. The frame is unsafe to drive on. The battery is dead. Battery replaced.",
         "donor|parts|frame|0|true|"),
        ("Truck runs. Frame rot. Does not run.", "donor||frame|0||"),
    ] + [("Parts car. " + text, "open|parts||0||") for text in [
        "The window frame is unsafe to drive on.", "The frame is unsafe to drive on?",
        "The frame is unsafe to drive on. Frame replaced.", "If the frame is unsafe to drive, tow it.",
        "I am not saying the frame is unsafe to drive on.", "The frame was unsafe to drive on.",
        "The frame is unsafe to drive on. Frame is solid.", "Look closely. Frame is not unsafe to drive.",
        "Truck runs, but stalls.", "Truck runs, poorly.", "Truck runs. The engine is seized.",
        "Truck runs?", "Truck runs hot.", "The truck runs but stalls.", "Not sure if the truck runs.",
        "The battery is dead?", "If the battery is dead and it will not crank, try another.",
        "The body and bed were in good condition.", "The body is in good condition?",
        "The body is in good condition with holes.", "The body is in good condition, except for rust.",
        "The body is in good condition. The bed has holes.", "The body is in good condition with dents.",
        "The body is not in good condition.", "The body is in good condition. Body damage.",
    ]]
    ads = disclosure_fixture(setup, fixture, cases)
    expected = "\n".join(f"{1000+i}|{result}" for i, (_, result) in enumerate(cases, 1))

    def outcomes(reader, key, role):
        return sql(ads + "set local role " + role + ";select r->>'asking_price', r#>>'{project,call}',"
                   "coalesce(r#>>'{project,seller}',''),array_to_string(array(select jsonb_array_elements_text("
                   "r#>'{project,facts}')),','),r#>>'{project,priority}',r#>'{project,unsafe_frame}',"
                   "r#>'{project,dead_battery}' from jsonb_array_elements(" + reader + ")->'" + key +
                   "') r order by 1;rollback;")

    legacy = outcomes(call, "rows", "anon")
    run("-f", up, "-f", up)
    for role in ["anon", "authenticated"]:
        for reader, key in [(leads, "rows"), (discovery, "reviews")]:
            result = outcomes(reader, key, role)
            check("frame and battery disclosures " + role + " " + key + "\n"
                  + "\n".join(sorted(set(result.splitlines()) ^ set(expected.splitlines()))), result == expected)
    check("legacy frame rules stay unchanged", legacy == outcomes(call, "rows", "anon"))
    run("-f", down, "-f", down)
    check("frame disclosure rollback and unchanged source cards", sql(defs) == before and sql(basis) == prior)


def parts_only_checks(run, sql):
    up = "supabase/migrations/20261215222300_classified_parts_only.sql"
    down = "supabase/rollbacks/20261215222300_classified_parts_only_down.sql"
    defs = """select oid,md5(prosrc),proacl,prosecdef,provolatile,proconfig from pg_proc
        where proname in ('classified_marketplace_ask_terms','classified_ask_finds','classified_low_ask_until')
        order by oid"""
    saved = sql(defs)
    # One otherwise price-qualified fixture. No Marketplace text is public.
    basis = """select vehicle_id,event_id,folded_at,witnessed_at,live_until,
        md5((card-'marketplace_parts_only')::text) from classified_asks_live order by vehicle_id"""
    prior = sql(basis)
    terms = """select coalesce(public.classified_marketplace_ask_terms(
        vehicle_id,url,current_price,last_seen_at)->>'marketplace_parts_only','')
        from public.marketplace_listings"""
    explicit = "For parts only. Frame rot. Call the seller."
    start = f"set fixture.text='{explicit}'"
    run("-c", start, "-f", up, "-f", up)
    check("standalone parts-only offer recognized", sql(start + ";" + terms) == "true")
    for line, restricted in [
        ("PARTS ONLY!", True), ("For parts only", True), ("For parts only. No title.", True),
        ("Not for parts only.", False), ("For parts only? No.", False),
        ("For parts only if nobody wants the car.", False), ("Parts only available with car.", False),
        ("For parts only. Update: no longer for parts only.", False),
        ("For parts or repair", False), ("Needs a rear end. Could be used for parts.", False),
        ("Selling it as a parts truck, you get the whole truck.", False),
        ("For parts only. $450 per month.", False),
    ]:
        check("parts wording " + line, sql(f"set fixture.text='{line}';" + terms) == ("true" if restricted else ""))
    for mismatch in ["vehicle_id", "url", "current_price", "last_seen_at"]:
        other = {"vehicle_id": "gen_random_uuid()", "url": "url||'1'", "current_price": "current_price+1",
                 "last_seen_at": "last_seen_at-interval '2 days'"}[mismatch]
        check("reject unrelated " + mismatch, sql(start + ";" + terms.replace(mismatch, other)) == "")
    check("unrelated fields and every clock preserved", sql(basis) == prior)
    check("project claims remain eligible", sql("""begin;
        update classified_asks_live set card=card-'marketplace_parts_only';
        set role anon; select r->>'condition',r->>'low_ask_until' is not null,
            r#>>'{position,asked,n}' is not null from jsonb_array_elements(
            classified_ask_finds(true,false,p_make=>'Dodge',p_hours=>168)->'rows') r;rollback""")
          == "parts truck|t|t")
    # Recompute the mark from the checked item. It can coexist with a
    # previously declared condition. A subsequent fold replaces the card.
    mark = start + """;update classified_asks_live f set card=f.card||jsonb_build_object(
        'marketplace_parts_only',classified_marketplace_ask_terms(
           f.vehicle_id,f.card->>'url',f.current_price,f.witnessed_at)->'marketplace_parts_only')
        where f.vehicle_id in (select vehicle_id from vehicle_card_claims);"""
    check("a changed offer can lose the parts-only mark", sql("begin;" + mark +
          "set fixture.text='Complete project, needs work.';" + terms + ";rollback") == "")
    for role in ["anon", "authenticated"]:
        for call in ["classified_ask_board(p_hours=>168)",
                     "classified_ask_board_scoped('Dodge',p_hours=>168,p_sort=>'position')",
                     "classified_ask_finds(false,false,p_make=>'Dodge',p_hours=>168)"]:
            check("same warning, original price and no comparison " + role + " " + call,
                  sql("begin;" + mark + f"""set role {role}; select r->>'condition',r->>'asking_price',
                      r->>'position' is null,r->>'low_ask_until' is null,r::text not like '%Call the seller%'
                      from jsonb_array_elements({call}->'rows') r
                      where r->>'source'='facebook_marketplace'; rollback""")
                  == "parts truck · for parts only|10000|t|t|t")
        check("parts-only absent from recommendations and count " + role, sql("begin;" + mark + f"""
            set role {role}; select b->>'matching',jsonb_array_length(b->'rows')
            from (select classified_ask_finds(true,false,p_make=>'Dodge',p_hours=>168) b) x;
            rollback""") == "0|0")
    national_project_checks(run, sql)
    run("-f", down, "-f", down)
    check("exact parts rollback and access", sql(defs) == saved and sql(basis) == prior)


def project_terms_checks(run, sql, board, numeric, restore):
    private = "supabase/migrations/20261213143307_classified_private_seller_scope.sql"
    undo = "supabase/rollbacks/20261213143307_classified_private_seller_scope_down.sql"
    up = "supabase/migrations/20261213172200_classified_project_terms.sql"
    down = "supabase/rollbacks/20261213172200_classified_project_terms_down.sql"
    run("-f", private, "-f", numeric)
    # A disposable view over the RLS-protected claims fixture, never a testimony write.
    sql("""alter table vehicle_observations rename to old_observations;
        create view vehicle_observations with (security_invoker=true) as
        select vehicle_id,observation_id id,'listing'::text kind,
          'https://x.craigslist.org/101'::text source_url,
          current_setting('fixture.obsolete',true) is not distinct from 'yes' as is_superseded,
          coalesce(current_setting('fixture.ad',true),'Project (Does not run ) new paint') content_text,
          jsonb_build_object('condition','good','listing_asking_price',10000,
            'title_status',current_setting('fixture.title',true)) structured_data
        from vehicle_card_claims where current_setting('fixture.ad',true) is not null;
        grant select on vehicle_observations, vehicle_card_claims to anon, authenticated;
        create table saved_project_card as select vehicle_id,card from classified_asks_live
          where vehicle_id in (select vehicle_id from vehicle_card_claims);
        update classified_asks_live set card=card||'{"marketplace_ask_screened":true}'
          where vehicle_id in (select vehicle_id from vehicle_card_claims)""")
    definitions = """select oid,md5(prosrc),proacl,prosecdef,provolatile,proconfig from pg_proc
        where proname in ('classified_ask_finds','classified_low_ask_until','classified_asks_live_compute')
        order by oid"""
    before = sql(definitions)
    state = """select vehicle_id,event_id,folded_at,witnessed_at,live_until,
        md5((card-'marketplace_title'-'marketplace_condition')::text)
        from classified_asks_live order by vehicle_id"""
    prior = sql(state)
    ad = "No title so selling it as a parts truck, you get the whole truck. Text only."
    run("-c", f"set fixture.text='{ad}'", "-f", up, "-f", up)
    check("labels preserve other fields and clocks", sql(state) == prior)
    helper = "classified_marketplace_ask_terms"
    sig = helper + "(uuid,text,numeric,timestamptz)"
    check("project reader is internal", sql(f"""select not has_function_privilege('anon','{sig}','execute')
        and not has_function_privilege('authenticated','{sig}','execute')
        and has_function_privilege('service_role','{sig}','execute')""") == "t")
    read = """set role anon; select r->>'title_status',r->>'condition',
        (r->>'low_ask_until' is not null),r::text not like '%Text only%'
        from jsonb_array_elements(classified_ask_finds(LOW,false,p_make=>'Dodge',p_hours=>168)->'rows') r"""
    for arg in ["true", "false"]:
        check("whole project retained and marked " + arg,
              sql(read.replace("LOW", arg)) == "missing|parts truck|t|t")
    call = f"""select a->>'marketplace_ask_screened',a->>'marketplace_title',a->>'marketplace_condition'
        from (select {helper}(vehicle_id,url,current_price,last_seen_at) a from marketplace_listings) x"""
    title_up = "supabase/migrations/20261213180000_classified_title_disclosures.sql"
    title_down = "supabase/rollbacks/20261213180000_classified_title_disclosures_down.sql"
    title_definition = f"select prosrc,proacl from pg_proc where oid='{sig}'::regprocedure"
    original_title = sql(title_definition)
    sql("update classified_asks_live set card=card-'marketplace_title' where card ? 'marketplace_title'")
    run("-c", "set fixture.text='Old shifter no title will provide bill of sale $2250'",
        "-f", title_up, "-f", title_up)
    check("bill of sale disclosure in the public comparison",
          sql(read.replace("LOW", "true")) == "missing|parts truck|t|t" and sql(state) == prior)
    for text, expected in [
        ("Old truck no title will provide bill of sale", "true|missing|"),
        ("No Title NO TITLE ....", "true|missing|"),
        ("No title but have previous owners number", "true|missing|"),
        ("Project no title but have guys info", "true|missing|"),
        ("Project no title but have the title now", "true||"),
        ("No title no title issues", "true||"),
        ("No title will provide bill of sale. Clean title.", "true||"),
        ("A bill of sale only", "true||"),
        ("No title. No motor, no transmission.", "true|missing|no engine or transmission"),
        ("No title issues. No engine or transmission problems.", "true||"),
        ("No title, but now have the title.", "true||"),
        ("Not a parts truck.", "true||"), ("Included a parts car.", "true||"),
        ("318ti parts car. Take whole.", "true||parts car"),
        ("Truck\n**For Parts or Repair**", "true||for parts or repair"),
        ("Does not run hot.", "true||"), ("Does not run.", "true||does not run"),
        ("No title. $450 per month.", "false||"),
    ]:
        check("specific disclosure " + repr(text), sql("set fixture.text='" + text + "';" + call) == expected)
    run("-f", title_down, "-f", title_down)
    check("exact title helper rollback", sql(title_definition) == original_title)
    for price in [2, 4, 21, 99, 100, 123, 500, 3000]:
        change = f"""begin; update classified_asks_live set current_price={price},
            card=card||jsonb_build_object('asking_price',{price})
            where vehicle_id in (select vehicle_id from vehicle_card_claims);"""
        keep = price >= 100 and price != 123
        check("comparison amount " + str(price), sql(change + board("true,false,p_make=>'Dodge'") +
              ";rollback") == ("1|1|" if keep else "0|0|"))
        check("ordinary listing amount " + str(price), sql(change + board("false,false,p_make=>'Dodge'") +
              ";rollback") == "1|1|")
    switch = """begin; set fixture.ad='Coupe (Does not run ) text only';
        update classified_asks_live set source_platform='craigslist',
          card=card||'{"source":"craigslist","url":"https://x.craigslist.org/101"}'
        where vehicle_id in (select vehicle_id from vehicle_card_claims);"""
    frame_up = "supabase/migrations/20261213181627_classified_frame_disclosures.sql"
    frame_down = "supabase/rollbacks/20261213181627_classified_frame_disclosures_down.sql"
    before_frame = sql(definitions)
    run("-f", frame_up, "-f", frame_up)
    public = read.replace("LOW", "true")
    check("seller condition retained beside the warning",
          sql(switch + public + ";rollback") == "|good · ad says “does not run”|t|t")
    ordinary = read.replace("LOW", "false")
    check("no overheating false hit", sql(switch +
          "set fixture.ad='Does not run hot.';" + public + ";rollback") == "|good|t|t")
    check("include frame warning", sql(switch +
          "set fixture.ad='Body needs work, frame is shot.';" + public +
          ";rollback") == "|good · ad says “frame is shot”|t|t")
    # Keep both the selected condition and the qualification on the same offer.
    prefix = switch + """set fixture.title='clean';
        set fixture.ad='Starts fine, needs frame work for sticker, Text only.';"""
    expected = "clean|good · ad reports frame work needed|t|t"
    for label, query in [("low ask", public), ("inventory", ordinary),
                         ("signed in", public.replace("role anon", "role authenticated"))]:
        check("frame warning on " + label, sql(prefix + query + ";rollback") == expected)
    for text, warning in [
        ("Needs frame work.", "ad reports frame work needed"),
        ("Runs. The frame needs repair.", "ad reports frame work needed"),
        ("Frame needs welding.", "ad reports frame work needed"),
        ("NEEDS FRAME REPAIRS TO PASS INSPECTION", "ad reports frame work needed"),
        ("Body rust and the frame is shot.", "ad says “frame is shot”"),
        ("Does not run. Needs frame work.", "ad says “does not run” · ad reports frame work needed"),
        ("No frame work needed.", ""), ("It never needs frame work.", ""),
        ("Frame needs no repairs.", ""), ("Doesn't need frame repair.", ""),
        ("Frame needs work? No.", ""), ("Needs frame work for the convertible top.", ""),
        ("Window frame is shot.", ""), ("Not saying the frame is shot.", ""),
        ("If it needs frame work, I will pass.", ""), ("Frame work completed.", ""),
        ("Needs frame repair. Update: frame repaired.", ""),
        ("Needs frame work. Update: no longer needs frame work.", ""),
        ("Frame is shot? No.", ""), ("Needs framework for the tent.", ""),
    ]:
        condition = "good" + (" · " + warning if warning else "")
        check("frame clause " + repr(text), sql(switch + "set fixture.ad=$ad$" + text +
              "$ad$;" + public + ";rollback") == "|" + condition + "|t|t")
    for body, eligible in [
        ("This add is for Motor only (NOT the car)", False), ("Motor only", False),
        ("Wheels only. No trades.", False), ("Selling the transmission, not the car.", False),
        ("Rust repair $125 pr hr", False), ("Parting out the Charger", False),
        ("No engine, rust free project. Take whole.", True), ("Parts truck, selling whole.", True),
        ("Not parting out. The motor only has 5000 miles.", True),
        ("New motor. Only two owners.", True),
    ]:
        tweak = "set fixture.ad='" + body + "';"
        expected = "|good|t|t" if eligible else "|good|f|t"
        check("comparison " + body, sql(switch + tweak + public + ";rollback") ==
              (expected if eligible else ""))
        check("inventory " + body, sql(switch + tweak + ordinary + ";rollback") == expected)
    # Neither warning can outlive or cross the source checks.
    switch += "set fixture.ad='Does not run. Needs frame work.';"
    for tweak in ["set fixture.obsolete='yes'",
                  "update classified_asks_live set card=card||'{\"url\":\"https://x.craigslist.org/102\"}'",
                  "update classified_asks_live set current_price=9000,card=card||'{\"asking_price\":9000}'"]:
        check("no warning or promotion for " + tweak, sql(switch + tweak + ";" +
              ordinary + ";rollback") == "|good|f|t")
    check("search-only ad cannot borrow the body", sql(switch +
          "update classified_asks_live set card=card-'observation_id',observation_id=null;" +
          public + ";rollback") == "||t|t")
    check("different observation on card withholds warnings", sql(switch +
          "update classified_asks_live set card=card||jsonb_build_object('observation_id',gen_random_uuid());" +
          ordinary + ";rollback") == "|good|f|t")
    check("oversized body withholds warnings", sql(switch +
          "select set_config('fixture.ad','Needs frame work.' || repeat('x',32768),true) is not null;" +
          ordinary + ";rollback") == "t\n|good|f|t")
    check("RLS hides the condition and warning", sql(switch +
          "drop policy readable_fixture on vehicle_card_claims;" + ordinary + ";rollback") == "||f|t")
    # Both patches are in production. Test the actual definition pair, then
    # restore them in reverse order for the historical rollback checks.
    run("-f", title_up)
    parts_only_checks(run, sql)
    run("-f", title_down)
    run("-f", frame_down, "-f", frame_down)
    check("exact frame rollback", sql(definitions) == before_frame)
    cover_checks(run, sql, definitions)
    check("complete fold compiles", sql("""select count(*)>0 from classified_asks_live_compute(
        array['00000000-0000-4000-8000-000000000004'::uuid])""") == "t")
    run("-f", down, "-f", down)
    check("exact project rollback", sql(definitions) == before and sql(state) == prior)
    sql("""drop view vehicle_observations;
        alter table old_observations rename to vehicle_observations;
        update classified_asks_live f set card=s.card from saved_project_card s where s.vehicle_id=f.vehicle_id;
        drop table saved_project_card""")
    run("-f", restore, "-f", undo)


def marketplace_screen_checks(run, sql, board):
    up = "supabase/migrations/20261213143133_marketplace_price_basis.sql"
    down = "supabase/rollbacks/20261213143133_marketplace_price_basis_down.sql"
    functions = """select oid,md5(prosrc),proacl,prosecdef,provolatile,proconfig from pg_proc
        where proname in ('classified_asks_live_compute','classified_low_ask_until') order by oid"""
    before = sql(functions)
    # Reuse the qualified Charger. Only the derived board and local fixtures change.
    sql("""update classified_asks_live set source_platform='facebook_marketplace',
            card=card||'{"source":"facebook_marketplace","price_kind":null,
                           "url":"https://www.facebook.com/marketplace/item/987654321"}'
          where vehicle_id in (select vehicle_id from vehicle_card_claims);
        create view marketplace_listings as
          select vehicle_id,'987654321'::text as facebook_id,current_price,
                 coalesce(current_setting('fixture.text',true),'Rust free Charger project, no engine') description,
                 card->>'url' as url,witnessed_at as last_seen_at,'active'::text as status,
                 null::text image_url, null::text[] all_images, null::numeric price, null::timestamptz first_seen_at
          from classified_asks_live where vehicle_id in (select vehicle_id from vehicle_card_claims)""")
    snapshot = """select vehicle_id,event_id,folded_at,witnessed_at,live_until,
        md5((card-'marketplace_ask_screened')::text) from classified_asks_live order by vehicle_id"""
    prior = sql(snapshot)
    run("-f", up, "-f", up)
    screen = "classified_marketplace_ask_screen"
    signature = screen + "(uuid,text,numeric,timestamptz)"
    check("preserves ordinary asks, clocks and source fields", sql(snapshot) == prior)
    check("fold text check stays internal", sql(f"""select not has_function_privilege('anon','{signature}','execute')
        and not has_function_privilege('authenticated','{signature}','execute')
        and has_function_privilege('service_role','{signature}','execute')""") == "t")
    check("recent project seeded and surfaced anonymously", sql(board("true,false,p_make=>'Dodge'")) == "1|1|")
    for marker in ["card-'marketplace_ask_screened'", """card||'{"marketplace_ask_screened":false}'""",
                   """card||'{"marketplace_ask_screened":"true"}'"""]:
        change = "begin; update classified_asks_live set card=" + marker + " where vehicle_id in (select vehicle_id from vehicle_card_claims);"
        check("no promotion with " + marker, sql(change + board("true,false,p_make=>'Dodge'") + ";rollback") == "0|0|")
        check("keep in ordinary inventory", sql(change + board("false,false,p_make=>'Dodge'") + ";rollback") == "1|1|")
    numeric = "supabase/migrations/20261213163010_classified_numeric_family.sql"
    restore = "supabase/rollbacks/20261213163010_classified_numeric_family_down.sql"
    previous = sql(functions)
    run("-f", numeric, "-f", numeric)
    for make, label, model, eligible in [
        ("Porsche", "911", "Taycan Turbo S", False), ("Porsche", "911", "911 Turbo S", True),
        ("Porsche", "Taycan", "Taycan Turbo S", True), ("Porsche", "911", "9110", False),
        ("RAM", "1500", "ProMaster 2500", False), ("RAM", "1500", "ProMaster 1500", False),
        ("Ram", "1500", "2500", False), ("RAM", "1500", "RAM 1500 Tradesman", True),
        ("RAM", "ProMaster", "ProMaster 2500", True), ("Ford", "F-250", "F550 Super Duty Box Truck", False),
        ("Ford", "F-250", "Super Duty F", False), ("Ford", "F-250", "Super Duty F250", True),
        ("Ford", "F-350", "F 350 Super", True), ("Ford", "F-150", "F150 4X4", True),
        ("Chevrolet", "C10", "c/10", True), ("Dodge", "Charger", "Charger project", True),
    ]:
        tweak = f"""begin; update classified_asks_live
          set card=jsonb_set(card,'{{position,family}}',to_jsonb('{label}'::text))
            ||jsonb_build_object('make','{make}','model','{model}')
          where vehicle_id in (select vehicle_id from vehicle_card_claims);"""
        read = """set role anon; select count(*), count(*) filter(where r->>'low_ask_until' is not null)
          from jsonb_array_elements(classified_ask_finds(false,false,p_hours=>168)->'rows') r
          where r->>'vehicle_id' in (select vehicle_id::text from vehicle_card_claims)"""
        check("ordinary listing " + model + " versus " + label, sql(tweak + read + ";rollback") == ("1|1" if eligible else "1|0"))
        check("comparison " + model + " versus " + label,
              sql(tweak + board("true,false") + ";rollback") == ("1|1|" if eligible else "0|0|"))
    run("-f", restore, "-f", restore)
    check("restore original family eligibility and grants", sql(functions) == previous)
    terms = "supabase/migrations/20261213154810_marketplace_payment_terms.sql"
    revert = "supabase/rollbacks/20261213154810_marketplace_payment_terms_down.sql"
    definition = f"select oid,md5(prosrc),proacl,prosecdef,provolatile,proconfig from pg_proc where proname='{screen}'"
    old = sql(definition)
    ad = "DOWN DESDE $700 PAGOS DESDE $400 POR MES WAC"
    call = f"select {screen}(vehicle_id,url,current_price,last_seen_at) from marketplace_listings"
    check("reproduce a financing ad under the prior rule", sql(f"set fixture.text='{ad}';" + call) == "t")
    run("-c", f"set fixture.text='{ad}'", "-f", terms, "-f", terms)
    check("preserve clocks and unrelated fields", sql(snapshot) == prior)
    check("payment withdrawn from comparisons", sql(board("true,false,p_make=>'Dodge'")) == "0|0|")
    check("keep payment ad in inventory", sql(board("false,false,p_make=>'Dodge'")) == "1|1|")
    check("retain access", sql(definition).split("|")[2:] == old.split("|")[2:])
    for phrase, want in [
        (ad, "f"), ("SÓLO $500 POR MES", "f"), ("Pago mensual $550", "f"),
        ("Pagos semanales", "f"), ("Pagos quincenales", "f"), ("PAGOS   DESDE 450", "f"),
        ("Down desde $1200", "f"), ("Down from $5000 to $4200", "t"), ("Down as low as $500", "f"),
        ("Proyecto. Desde 1970 en la familia. Motor desarmado.", "t"),
        ("Top down for summer. New tires.", "t"), ("Rebuilt this month", "t"),
        ("Mustang wheels and tires\n5x114.3 lug pattern", "f"),
        ("CORSA Xtreme Cat-Back 2024 Ford Mustang", "f"),
        ("24x12 on 35s trade", "f"), ("parting out my 1969 Camaro", "f"),
        ("Silverado 4x4 2900 down payment w.a.c", "f"), ("$3,000 down", "f"),
        ("2500 de inicial", "f"), ("$725/mo", "f"), ("  ", "f"), ("$10,000", "f"),
        ("No motor, no transmission. Project.", "t"), ("Parts truck, take the whole truck.", "t"),
        ("New wheels and tires. Starts and runs.", "t"), ("Top down driving", "t")
    ]:
        check("screen " + repr(phrase), sql("set fixture.text='" + phrase + "';" + call) == want)
    for args in ["gen_random_uuid(),url,current_price,last_seen_at", "vehicle_id,url||'9',current_price,last_seen_at",
                 "vehicle_id,url,current_price+1,last_seen_at", "vehicle_id,url,current_price,last_seen_at+interval '1 hour'"]:
        check("no cross-ad evidence " + args, sql(f"select {screen}({args}) from marketplace_listings") == "f")
    check("new fold compiles on current schema", sql("""select count(*)>0 from classified_asks_live_compute(
        array['00000000-0000-4000-8000-000000000004'::uuid])""") == "t")
    project_terms_checks(run, sql, board, numeric, restore)
    run("-f", revert, "-f", revert)
    check("restore payment evaluator exactly", sql(definition) == old and sql(snapshot) == prior)
    check("rollback does not grant eligibility without a fresh check", sql(board("true,false,p_make=>'Dodge'")) == "0|0|")
    run("-f", down, "-f", down)
    check("seller text rollback exact", sql(functions) == before and sql(snapshot) == prior)



def tests(env, ci_service=False):
    client = ["psql" if ci_service else PG / "psql", "-XAtq", "-v", "ON_ERROR_STOP=1"]

    def run(*args, error=None, stdin=None):
        r = sp.run(client + list(args), env=env, text=True, capture_output=True, input=stdin, timeout=70)
        if error is not None:
            check(error, r.returncode != 0 and error in r.stderr)
        elif r.returncode:
            raise RuntimeError(r.stderr[-1500:])
        return r.stdout.strip()

    def sql(query, error=None):
        return run("-c", query, error=error)

    if not ci_service:
        run("-f", "supabase/sql/test_classified_asks_live.sql")
    else:
        check("CI disposable PG17 fixture", sql("""
          select current_database()='dm_asks_live_ci' and current_setting('server_version_num')::int/10000=17
          and to_regprocedure('cron.schedule(text,text,text)') is not null
          and not exists(select from pg_extension where extname='pg_cron')""") == "t")
    run("-f", "-", stdin=SETUP)
    original = sql(JOB)
    oid_acl = """select oid,proacl,prosecdef,provolatile,proconfig from pg_proc
      where proname in ('classified_ask_board','classified_asks_live_refold',
                        'classified_ask_board_population_refresh') order by oid"""
    definitions = """select pg_get_functiondef(oid) from pg_proc
      where pronamespace='public'::regnamespace and proname in
        ('classified_ask_board','classified_asks_live_refold') order by oid"""
    prior_definitions = sql(definitions)
    before = sql(oid_acl)
    phase = "update cron.job set schedule='%s-59/10 * * * *' where jobname='classified-asks-live-fold'"
    sql(phase % 3)
    run("-f", MIGRATION, error="Check classified phase")
    check("requires the offset migration first", sql(JOB) == original and sql(definitions) == prior_definitions)
    sql(phase % 7)
    run("-f", MIGRATION, "-f", MIGRATION)
    command = sql(JOB)
    check("phase, count, runner and active flag preserved", sql("""
      select count(*)=1 and bool_and(schedule='7-59/10 * * * *' and active and username='postgres')
      from cron.job where jobname='classified-asks-live-fold'""") == "t")
    check("old RPC metadata unchanged and stage private", before == sql(oid_acl) and sql("""
      select bool_and(not has_function_privilege(r,'public.classified_asks_live_refold_stage(boolean)','execute'))
      from unnest(array['anon','authenticated','service_role']) r""") == "t")
    check("direct caller still refreshes inline", sql(
        "select classified_asks_live_refold()->>'population_windows'") == "6")
    sql(command)
    check("same fold clock and six agreeing windows", sql(AGREEMENT) == "t")

    # A late failure after some window writes must roll back every window.
    sql("""create function fault() returns trigger language plpgsql as $$
        begin if new.window_hours=72 then raise exception 'population fault'; end if;
        return new; end $$;
        create trigger fault after update on classified_ask_board_population
        for each row execute function fault()""")
    runs, saved = int(sql(RUNS)), sql(SAVED)
    sql(original, "population fault")
    check("old path loses the entire fold", int(sql(RUNS)) == runs and sql(SAVED) == saved)
    # Replay existing fixture events without changing any source testimony.
    sql("""update platform_config set config_value=config_value||jsonb_build_object(
        'cursor_at',now()-interval '90 days') where config_key='classified_asks_live_fold_state'""")
    cursor = "select (config_value->>'cursor_at')::timestamptz > now()-interval '89 days'" + STATE
    # Force one real removal with a recently cached population. Test the
    # negative change, which newest_write_at on its own cannot represent.
    sql("""update classified_asks_live set live_until=now()-interval '1 minute'
        where vehicle_id=(select vehicle_id from classified_asks_live
          where seen_at>now()-interval '72 hours' order by seen_at desc limit 1)""")
    sql(command, "population fault")
    check("fold committed, all prior population bytes retained",
          int(sql(RUNS)) == runs+1 and sql(SAVED) == saved and sql(cursor) == "t" and
          sql("select (config_value->>'last_expired')::int>0"+STATE) == "t")
    check("anonymous gap read uses matching live counts and fallback clock", sql(BOARD) == "t")
    sql("""update classified_ask_sources set measured_at=now()-interval '2 days'
           where source_platform='craigslist'""")
    sql(command, "population fault")
    check("source receipt advances without consuming a cursor run", int(sql(RUNS)) == runs+1
          and sql(SAVED) == saved and sql("""select measured_at>now()-interval '1 minute'
          from classified_ask_sources where source_platform='craigslist'""") == "t")
    sql("drop trigger fault on classified_ask_board_population")
    sql(command)
    check("ordinary retry publishes all six", sql(AGREEMENT) == "t")

    # Scaled wall-clock test. A slow fold must leave less time for publish.
    sql("""create function pause_test() returns trigger language plpgsql as $$
        begin perform pg_sleep(tg_argv[0]::float); return null; end $$;
        create trigger delay_fold after update on platform_config
        for each statement execute function pause_test('0.30');
        create trigger delay_publish after update on classified_ask_board_population
        for each statement execute function pause_test('0.45')""")
    scaled = command.replace("'50s'", "'600ms'").replace("'50 seconds'", "'600 milliseconds'")
    saved, runs = sql(SAVED), int(sql(RUNS))
    sql(scaled, "canceling statement due to statement timeout")
    check("shared timeout keeps fold and old population",
          int(sql(RUNS)) == runs+1 and sql(SAVED) == saved)
    sql("drop trigger delay_fold on platform_config")
    sql(scaled)
    check("same publication fits without the fold delay", sql(AGREEMENT) == "t")
    sql("""drop trigger delay_publish on classified_ask_board_population;
        create trigger delay_fold after update on platform_config
        for each statement execute function pause_test('1')""")
    snapshot = sql("select config_value::text"+STATE), sql(SAVED)
    sql(scaled, "canceling statement due to statement timeout")
    check("fold cancellation preserves both stages", snapshot == (sql("select config_value::text"+STATE), sql(SAVED)))
    sql("""drop trigger delay_fold on platform_config;
        create trigger delay_publish after update on classified_ask_board_population
        for each statement execute function pause_test('1.5')""")
    saved = sql(SAVED)
    proc = sp.Popen(client+["-c", command], env=dict(env, PGAPPNAME="receipt-test"),
                    text=True, stdout=sp.PIPE, stderr=sp.PIPE)
    for _ in range(100):
        if sql("select exists(select from pg_stat_activity where application_name='receipt-test' and wait_event='PgSleep')") == "t":
            break
        time.sleep(.01)
    else:
        raise AssertionError("did not observe the population transaction")
    check("no partial publish visible", sql(SAVED) == saved and sql(BOARD) == "t")
    check("overlapping fold skips instead of waiting",
          sql("select classified_asks_live_refold()->>'skipped'") == "running")
    sql("begin; select 1"+STATE+" for update nowait; select id from vehicle_events limit 1 for update nowait; rollback")
    check("both rows lockable while publishing", proc.poll() is None)
    _, err = proc.communicate(timeout=5)
    check("writer publishes together", proc.returncode == 0 and sql(AGREEMENT) == "t" and not err)
    sql("drop trigger delay_publish on classified_ask_board_population")
    # Simulate another direct caller winning the small gap after COMMIT.
    gap = command.replace("COMMIT;", "COMMIT; SELECT pg_sleep(1);")
    proc = sp.Popen(client+["-c", gap], env=dict(env, PGAPPNAME="gap-test"),
                    text=True, stdout=sp.PIPE, stderr=sp.PIPE)
    for _ in range(100):
        if sql("select exists(select from pg_stat_activity where application_name='gap-test' and wait_event='PgSleep')") == "t":
            break
        time.sleep(.01)
    else:
        raise AssertionError("did not observe interstage delay")
    sql("select classified_asks_live_refold()")
    saved = sql(SAVED)
    _, err = proc.communicate(timeout=5)
    check("intervening fold wins, earlier clock cannot overwrite it",
          proc.returncode != 0 and "superseded before population" in err
          and sql(SAVED) == saved and sql(AGREEMENT) == "t")
    fair_turns(run, sql, command)
    sql("""update platform_config set config_value=config_value||'{"enabled":false}'::jsonb
        where config_key='classified_asks_live_fold'""")
    snapshot = sql("select config_value::text"+STATE), sql(SAVED)
    sql(command)
    check("disabled skips both stages", snapshot == (sql("select config_value::text"+STATE), sql(SAVED)))


    run("-f", ROLLBACK)
    check("rollback restores both exact definitions, metadata and previous command",
          sql(definitions) == prior_definitions and sql(oid_acl) == before and sql(JOB) == original)
    check("rollback removes only the stage and keeps phase, cursor and population",
          sql("""select schedule='7-59/10 * * * *'
                and to_regprocedure('public.classified_asks_live_refold_stage(boolean)') is null
                from cron.job where jobname='classified-asks-live-fold'""") == "t"
          and snapshot == (sql("select config_value::text"+STATE), sql(SAVED)))
    run("-f", MIGRATION)
    check("reapply after rollback", sql(JOB) == command)

    # A stale source consumes the first transaction before publication or cursor work.
    sql("""alter table monitored_auctions add column is_in_soft_close boolean;
        insert into monitored_auctions(is_live,auction_end_time) values(true,now()+interval '10 minutes')""")
    run("-f", LIFETIME, error="A monitored lot is closing")
    sql("""update monitored_auctions set is_live=false;
        alter trigger classified_ask_sources_rule_widened on classified_ask_sources rename to drift""")
    run("-f", LIFETIME, error="Check classified lifetime measurement")
    sql("alter trigger drift on classified_ask_sources rename to classified_ask_sources_rule_widened")
    check("no index on preflight failure", sql(
        "select to_regclass('public.vehicle_events_listing_lifetime') is null") == "t")

    # The existing 40 endings lived 10..49 hours. The other listings must
    # not count. A rise from 24 to 39 hours invalidates the source sweep.
    sample = """begin;
        update platform_config set config_value=config_value||'{"enabled":true}'::jsonb
          where config_key='classified_asks_live_fold';
        update classified_ask_sources set measured_at=now();
        update classified_ask_sources set measured_at=null, measured_endings=0,
          fallback_live_hours=24, swept_at=now() where source_platform='craigslist';
        select classified_asks_live_refold_stage(false)->'measured'->>'platform';
        select measured_endings, measured_live_hours, live_hours, swept_at is null
          from classified_ask_sources where source_platform='craigslist';
        update classified_ask_sources set min_endings=41, lifetime_quantile=0.5
          where source_platform='craigslist';
        select classified_ask_sources_measure('craigslist')->>'hours';
        select live_hours from classified_ask_sources where source_platform='craigslist';
        rollback"""
    expected = "craigslist\n40|39|39|t\n29\n24"
    check("existing measurement, widening and fallback", sql(sample) == expected)
    sql("create index vehicle_events_listing_lifetime on monitored_auctions(is_live)")
    run("-f", LIFETIME, error="Conflicting lifetime index definition")
    sql("drop index vehicle_events_listing_lifetime")

    # An open writer prevents the first concurrent scan. A short lock
    # timeout must cancel the build, then a retry must recover the index.
    with sp.Popen(client, env=env, text=True, stdin=sp.PIPE, stdout=sp.PIPE) as writer:
        writer.stdin.write("begin; lock vehicle_events in row exclusive mode; select 'ready';\n")
        writer.stdin.flush()
        try:
            check("writer holds its lock", writer.stdout.readline().strip() == "ready")
            run("-c", "set lock_timeout='150ms'; set statement_timeout='5s'",
                "-f", LIFETIME, error="canceling statement due to lock timeout")
        finally:
            writer.communicate("rollback;\n", timeout=5)
    check("interrupted build leaves an invalid entry", sql(
        "select not indisvalid from pg_index where indexrelid='vehicle_events_listing_lifetime'::regclass") == "t")
    limits = run("-c", "set statement_timeout='9s'; set lock_timeout='1s'",
                 "-f", LIFETIME, "-f", LIFETIME,
                 "-c", "show statement_timeout; show lock_timeout")
    check("replay preserves shorter limits and job", limits.endswith("9s\n1s") and sql(JOB) == command)
    check("covered lifetime keeps the same results", sql(sample) == expected)
    # Check the real aggregate can use just the index. Only the tiny fixture
    # needs a planner preference to avoid scanning its few heap pages.
    sql("vacuum (analyze) vehicle_events")
    body = sql("select prosrc from pg_proc where oid='classified_ask_sources_measure(text)'::regprocedure")
    start = body.index("SELECT count(*)")
    query = body[start:body.index(";", start)].replace("INTO v_n, v_h", "")
    query = query.replace("r.lifetime_quantile", "0.75").replace("p_platform", "'craigslist'")
    plan = sql("set enable_seqscan=off; explain " + query)
    check("index covers the nested percentile", "Index Only Scan using vehicle_events_listing_lifetime" in plan)

    # A legacy card can use counters from its own snapshot only. A newer
    # card keeps its original counts after the family refresh.
    run("-f", "supabase/migrations/20261213100116_classified_market_scope.sql")
    reads = """select oid,md5(prosrc),proacl,prosecdef,provolatile,proconfig from pg_proc
        where proname in ('classified_asks_live_compute','classified_ask_board_scoped') order by oid"""
    old = sql(reads)
    recency = "supabase/migrations/20261213104655_classified_sale_recency.sql"
    revert = "supabase/rollbacks/20261213104655_classified_sale_recency_down.sql"
    run("-f", recency, "-f", recency)
    vehicle = "'00000000-0000-4000-8000-000000000004'::uuid"
    sql("""update mv_family_year_prices set dated=16,n_24m=7,as_of=now() where basis='sold';
        update classified_asks_live f set card=c.card,family_id=c.family_id,year=c.year,
        live_until=now()+interval '1 day',listed_at=now()-interval '10 minutes'
        from classified_asks_live_compute(array[""" + vehicle + """]) c where f.vehicle_id=c.vehicle_id""")
    query = """set role anon; select r#>>'{position,sold,n}',r#>>'{position,sold,recency,dated}',
        r#>>'{position,sold,recency,days_730}' from jsonb_array_elements(
        classified_ask_board(p_hours=>168,p_limit=>60,p_sort=>'newest')->'rows') r
        where (r->>'vehicle_id')::uuid=""" + vehicle
    direct = "select card#>>'{position,sold,recency,dated}' from classified_asks_live where vehicle_id=" + vehicle
    check("new card includes the date sample", sql(direct) == "16" and sql(query) == "20|16|7")
    sql("update mv_family_year_prices set dated=19,n_24m=8,as_of=as_of+interval '1 day'")
    check("next family refresh cannot move a newer count onto a stored price", sql(query) == "20|16|7")
    sql("update classified_asks_live set card=card #- '{position,sold,recency}' where vehicle_id=" + vehicle)
    check("older unmarked card remains unmarked", sql(query) == "20||")
    sql("update mv_family_year_prices set as_of=as_of-interval '1 day', n=21")
    check("same instant with changed membership stays blank", sql(query) == "20||")
    sql("update mv_family_year_prices set n=20 where basis='sold'")
    check("matching legacy count on read, no write", sql(query) == "20|19|8" and sql(direct) == "")
    run("-f", revert, "-f", revert)
    check("exact function and access rollback", sql(reads) == old and sql(query) == "20||")
    # Keep the new fixtures independent of the legacy recency rollback checks.
    run("-f", recency)
    find_checks(run, sql)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--ci-service", action="store_true")
    if parser.parse_args().ci_service:
        if os.getenv("CI") != "true" or os.getenv("PGHOST") != "localhost":
            raise SystemExit("CI localhost service required")
        tests(dict(PATH=os.environ["PATH"], PGHOST="localhost", PGPORT="5432",
                   PGUSER="postgres", PGPASSWORD=os.environ["PGPASSWORD"],
                   PGDATABASE="dm_asks_live_ci"), ci_service=True)
        raise SystemExit(0)
    with tempfile.TemporaryDirectory(prefix="receipts-", dir="/tmp") as tmp:
        env = {k: v for k, v in os.environ.items() if not k.startswith("PG")}
        env.update(PGHOST=tmp, PGUSER="postgres", PGPORT="54743", PGDATABASE="dm_asks_live_receipts")
        ctl = [PG / "pg_ctl", "-D", tmp+"/data", "-w"]
        sp.run([PG / "initdb", "-D", tmp+"/data", "-U", "postgres", "-A", "trust",
                "-E", "UTF8", "--locale=C"], env=env, check=True, stdout=sp.DEVNULL)
        sp.run(ctl+["-l", tmp+"/server.log", "-o", f"-c listen_addresses= -k {tmp} -p 54743", "start"],
               env=env, check=True)
        try:
            sp.run([PG / "createdb", env["PGDATABASE"]], env=env, check=True)
            tests(env)
        finally:
            sp.run(ctl+["-m", "immediate", "stop"], env=env, check=True)
