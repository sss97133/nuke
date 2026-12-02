-- Exact installed normalizer, disposable index contract only.
create or replace function public.canonical_listing_url(u text) returns text
language sql immutable parallel safe set search_path = pg_catalog as $$
  select case when u is null or btrim(u) = '' then null else
    regexp_replace(regexp_replace(lower(split_part(split_part(btrim(u), '#', 1), '?', 1)),
                   '^https?://(www\.)?', 'https://'), '/+$', '') end
$$;
