-- One comp per sale: the rule in get_comps_scored_ungated, cut out of the migration and run over made-up candidates. Usage: MIGRATION=<file> psql ...
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
SET TIME ZONE 'UTC';
\set address `sed -n '/FUNCTION public.normalize_listing_url/,/^\$[a-z_]*\$;/Ip' supabase/migrations/20261018130000_mecum_normalize_listing_url_and_dedup.sql`
:address
\set rules `sed -n '/^CREATE TABLE IF NOT EXISTS public.sale_read_sale_key_rules/,/^);/p;/^INSERT INTO public.sale_read_sale_key_rules/,/DO NOTHING;/p;/CREATE OR REPLACE FUNCTION public.sale_read_sale_key(/,/^\$\$;/p' supabase/migrations/20261204233300_vehicle_sale_read_one_row_a_sale.sql`
:rules
CREATE TABLE raw_cands(id int, rid uuid, dup_of uuid, cur text, price numeric, auction_end_date timestamptz, source_url text, want text);
CREATE FUNCTION u(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid $$;
INSERT INTO raw_cands VALUES
 -- Mecum writes one lot under two addresses; the row that states its currency stays
 (1,u(11),null,null, 93500,'2023-01-14','https://www.mecum.com/lots/FL23-545129/1969-chevrolet-camaro/','out'),
 (1,u(12),null,'USD',93500,'2023-01-14','https://www.mecum.com/lots/545129/1969-chevrolet-camaro/','in'),
 -- Bonhams: two hosts, one lot; one row filed as the duplicate of the other
 (2,u(21),u(22),'GBP',119100,'2013-12-01','https://cars.bonhams.com/auction/1/lot/2/a/','out'),
 (2,u(22),null, 'GBP',119100,'2013-12-01','https://www.bonhams.com/auction/1/lot/2/a','in'),
 -- a filed duplicate at an address of its own
 (3,u(31),u(32),'USD',100,'2024-01-01','https://example.com/copy','out'),
 (3,u(32),null, 'USD',100,'2024-01-01','https://example.com/lot/9','in'),
 -- a filed duplicate whose original is not among the sales: the sale stays
 (4,u(41),u(49),'USD',100,'2024-01-01','https://example.com/lot/4','in'),
 -- one lot, days apart
 (5,u(51),null,'USD',187000,'2024-01-15','https://www.barrett-jackson.com/s/docket/vehicle/e-type-1','out'),
 (5,u(52),null,'USD',187000,'2024-01-20','https://barrett-jackson.com/s/docket/vehicle/e-type-1/','in'),
 -- sold twice: the same amount weeks apart at two addresses, and one address a year apart
 (6,u(61),null,'USD',114690,'2024-06-11','https://bringatrailer.com/listing/1992-porsche-911-america-roadster-5','in'),
 (6,u(62),null,'USD',114690,'2024-08-05','https://bringatrailer.com/listing/1992-porsche-911-america-roadster-5-2','in'),
 (7,u(71),null,'USD',100,'2023-01-01','https://example.com/lot/7','in'),
 (7,u(72),null,'USD',200,'2024-01-01','https://example.com/lot/7','in'),
 -- one address on two cars, and rows without an address
 (8,u(81),null,'USD',100,'2024-01-01','https://example.com/lot/8','in'),
 (8,u(82),null,'USD',100,'2023-06-01','https://example.com/lot/80','in'),
 (9,u(91),null,'USD',100,'2024-01-01','https://example.com/lot/8','in'),
 (9,u(92),null,'USD',100,'2024-06-01','https://example.com/lot/88','in'),
 (10,u(101),null,'USD',100,'2024-01-01',null,'in'),
 (10,u(102),null,'USD',100,'2024-01-01',null,'in');
\set file `cat "$MIGRATION"`
SELECT 'CREATE TABLE got AS WITH '||rtrim(btrim(split_part(split_part(:'file','  ranked AS MATERIALIZED (',2),E'\n  -- native amount x sale-date',1),E' \n'),',')||' SELECT * FROM one_sale' AS q \gset
SELECT replace(:'q','CREATE TABLE got AS WITH ','CREATE TABLE got AS WITH ranked AS MATERIALIZED (') AS q \gset
:q;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM got)>0, 'the rule was not found in the migration';
  ASSERT NOT EXISTS (SELECT 1 FROM raw_cands r LEFT JOIN got g USING (rid) WHERE (g.rid IS NOT NULL) <> (r.want='in')),
    (SELECT string_agg(r.rid::text||' '||r.want, ', ') FROM raw_cands r LEFT JOIN got g USING (rid) WHERE (g.rid IS NOT NULL) <> (r.want='in'));
END $$;
SELECT 'one comp per sale: ok' result;
