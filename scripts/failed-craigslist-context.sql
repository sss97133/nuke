-- Read a bounded set of recent detail snapshots, independent of feed reappearance.
-- Keep unparseable pages in the denominator. The queue status is current.
with recent as materialized (
  select id, listing_url, fetched_at, success
  from listing_page_snapshots
  where platform = 'craigslist' and fetched_at >= now() - interval '24 hours'
    and listing_url like '%/d/%'
  order by fetched_at desc limit 2000
), latest as (
  select distinct on (listing_url) * from recent order by listing_url, fetched_at desc, id
), failures as materialized (
  select l.* from latest l join import_queue q using (listing_url)
  where q.status = 'failed'
  order by l.fetched_at desc, l.id limit 50
)
select f.*, case when f.success and octet_length(s.html) <= 1000000 then s.html end as html
from failures f join listing_page_snapshots s on s.id = f.id
order by f.fetched_at desc, f.id
