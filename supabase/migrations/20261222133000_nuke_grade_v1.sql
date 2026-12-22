-- Nuke grade v1: versioned grade tables, rule rows, pure scorer, evidence collector and reader.
-- Written 2026-12-20 for docs/features/nuke-grade/HANDOFF.md; shipped 2026-12-22 with the grade switched off.
-- Serves the brief: the brief says a claim becomes a fact only by agreement across independent readings; this
--   turns that rule into one cited, as-of grade per vehicle that is ungraded when public scrutiny is absent.
-- Touches: creates nuke_grade_formulas, nuke_grade_scrutiny_rules, nuke_vehicle_grades, nuke_grade_queue,
--   nuke_grade_gap_kinds, nuke_grade_backfill_requests and six functions. Reads vehicles, field_evidence,
--   field_evidence_source_type_map, vehicle_vin_evidence, vehicle_observations, observation_sources, auction_events,
--   auction_event_duplicate_mark, vehicle_listing_documents, vehicle_documents, vehicle_images. Writes to none of them.
--   Registers nuke_grade_scrutiny_rules in reference_table_registry (one row).
--   Leaves vehicle_grades, compute_vehicle_grade, persist_vehicle_grade and vehicles.quality_grade untouched.
-- No trigger on any existing table and no cron job here: a queue worker comes in its own migration with a budget.
-- The formula is inserted as 'draft'; the reader returns ungraded ('no_active_formula') until Skylar activates it.
-- Gaps (Skylar 2026-12-20: "grading is a flower of an underlying system ... if the underlying shows its incomplete
--   but available then that read is trigger to ... fix"): every grade read lists the evidence it found incomplete
--   but fillable, and a refresh files each one as a typed backfill request. A later budgeted worker claims them.
-- Before activation, fix these in nuke_grade_evidence (review of PR 5291; each changes scores, none matters while off):
--   (a) vehicle_vin_evidence origins are URL hosts, field_evidence origins are source slugs: one listing can count twice;
--   (b) a lot with one cross-vehicle mark and one unmarked copy is read as uncontested;
--   (c) placeholder values such as UNKNOWN pass nuke_grade_identity_ok and count as an identity value;
--   (d) imported gallery photos carry the importer's user_id and merge with that user's own captures;
--   (e) observation URLs are compared without dropping query strings, so a confirmed lot can read as untied.
-- Revert: drop the six nuke_grade_* / nuke_vehicle_grade_* functions, then the six tables. Nothing else reads them.

set lock_timeout = '5s';
set statement_timeout = '55s';

begin;

-- 1. Formula versions ------------------------------------------------------------------------------------------
create table public.nuke_grade_formulas (
  formula_version text primary key,
  definition      jsonb not null,
  status          text not null check (status in ('draft', 'active', 'retired')),
  created_at      timestamptz not null default now(),
  decided_by      text,
  decided_at      timestamptz
);
create unique index nuke_grade_formulas_one_active on public.nuke_grade_formulas ((true)) where status = 'active';
comment on table public.nuke_grade_formulas is
  'Versioned Nuke grade formulas (HANDOFF.md section 6). At most one active; none active means grading is off. definition holds weights, curves, caps and label bands.';

-- 2. Public-scrutiny rule rows: which evidence kinds count. A new kind is a row, never code or a venue name.
create table public.nuke_grade_scrutiny_rules (
  formula_version text not null references public.nuke_grade_formulas (formula_version),
  kind_key        text not null,
  counts          boolean not null,
  weight          numeric not null check (weight >= 0),
  qualifies       text not null,   -- how a row earns this kind, in words (the collector implements it)
  evidence_table  text,            -- null = no evidence store exists yet
  basis           text not null,
  decided_by      text,            -- null until the owner decides
  decided_at      timestamptz,
  primary key (formula_version, kind_key)
);
comment on table public.nuke_grade_scrutiny_rules is
  'Which kinds of public scrutiny count toward a Nuke grade, per formula version, with weight and basis. decided_by is null until the owner decides.';

-- 3. Grade values: one row per vehicle per formula version, written incrementally, read by the reader.
create table public.nuke_vehicle_grades (
  vehicle_id        uuid not null references public.vehicles (id) on delete cascade,
  formula_version   text not null references public.nuke_grade_formulas (formula_version),
  status            text not null check (status in ('graded', 'ungraded')),
  grade             numeric(3, 1) check (grade between 1.0 and 10.0),
  grade_label       text,
  ungraded_reason   text,
  components        jsonb not null,  -- per component: score, origins, cited evidence ids, rule key
  evidence_as_of    timestamptz,
  input_fingerprint text not null,
  computed_at       timestamptz not null default now(),
  primary key (vehicle_id, formula_version),
  constraint nuke_vehicle_grades_null_when_ungraded check ((status = 'graded') = (grade is not null)),
  constraint nuke_vehicle_grades_reason_when_ungraded check ((status = 'ungraded') = (ungraded_reason is not null))
);
comment on table public.nuke_vehicle_grades is
  'Computed Nuke grade per vehicle and formula version, with cited components and an as-of date. Written only by nuke_vehicle_grade_refresh, which does nothing while no formula is active.';

-- 4. Recompute queue keyed by vehicle (filled by a later, budgeted job; no hot-table triggers).
create table public.nuke_grade_queue (
  vehicle_id  uuid primary key references public.vehicles (id) on delete cascade,
  enqueued_at timestamptz not null default now(),
  reason      text
);
comment on table public.nuke_grade_queue is
  'Vehicles whose grade evidence changed and needs a recompute. Empty until a budgeted worker ships in its own migration.';

-- 4b. Gap kinds: evidence the grade read finds incomplete but fillable. A new kind is a row.
create table public.nuke_grade_gap_kinds (
  gap_kind         text primary key,
  component        text not null check (component in ('identity', 'scrutiny', 'documents', 'photos')),
  detects          text not null,  -- what the evidence collector finds, in words
  fix              text not null,  -- what the backfill does
  scores_meanwhile text not null,  -- how the grade treats it until filled
  active           boolean not null default true
);
comment on table public.nuke_grade_gap_kinds is
  'Kinds of incomplete but fillable evidence a grade read can find, what fills each, and how the grade scores it meanwhile.';

-- 4c. Backfill requests raised by grade reads. One open row per gap subject; closed when a later read no longer finds it.
create table public.nuke_grade_backfill_requests (
  id            bigint generated always as identity primary key,
  vehicle_id    uuid not null references public.vehicles (id) on delete cascade,
  gap_kind      text not null references public.nuke_grade_gap_kinds (gap_kind),
  subject_table text not null,
  subject_id    text not null,
  status        text not null default 'open' check (status in ('open', 'claimed', 'filled', 'unfillable')),
  first_seen_at timestamptz not null default now(),
  last_seen_at  timestamptz not null default now(),
  claimed_at    timestamptz,
  resolved_at   timestamptz,
  note          text,
  unique (gap_kind, subject_table, subject_id)
);
create index nuke_grade_backfill_requests_open on public.nuke_grade_backfill_requests (gap_kind, first_seen_at) where status = 'open';
create index nuke_grade_backfill_requests_vehicle on public.nuke_grade_backfill_requests (vehicle_id);
comment on table public.nuke_grade_backfill_requests is
  'Backfill requests filed by grade refreshes: one row per gap and subject, closed when a later refresh no longer finds the gap. Nothing claims them until a budgeted worker ships.';

alter table public.nuke_grade_gap_kinds enable row level security;
alter table public.nuke_grade_backfill_requests enable row level security;
alter table public.nuke_grade_formulas enable row level security;
alter table public.nuke_grade_scrutiny_rules enable row level security;
alter table public.nuke_vehicle_grades enable row level security;
alter table public.nuke_grade_queue enable row level security;
-- No policies and no API-role grants: the tables are reached only through the functions below.
revoke all on table public.nuke_grade_formulas, public.nuke_grade_scrutiny_rules, public.nuke_vehicle_grades,
  public.nuke_grade_queue, public.nuke_grade_gap_kinds, public.nuke_grade_backfill_requests from public, anon, authenticated;
revoke all on sequence public.nuke_grade_backfill_requests_id_seq from public, anon, authenticated;

-- 5. Identity value guard: a value that is a bare year or under 5 characters is never an identity key.
create function public.nuke_grade_identity_ok(p_value text)
returns boolean language sql immutable parallel safe set search_path = '' as $$
  select p_value is not null and p_value !~ '^(19|20)[0-9]{2}$' and length(p_value) >= 5
$$;

-- 6. Pure scorer. Takes the evidence summary and the formula; reads no table, so it is testable without writes.
--    It never reads a source or venue name: lot kind, tie and contest status decide.
create function public.nuke_grade_score(p_evidence jsonb, p_definition jsonb, p_rules jsonb)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare
  id jsonb := coalesce(p_evidence -> 'identity', '{}');
  n_ind int := coalesce((id ->> 'n_ind')::int, 0);
  n_values int := coalesce((id ->> 'n_values')::int, 0);
  cls text := id ->> 'class';
  has_decode boolean := coalesce((id ->> 'has_decode')::boolean, false);
  validated boolean;
  i_score numeric := 0; s_score numeric; d_score numeric; v_score numeric;
  w_tied numeric := 0; n_untied int := 0; n_tied int := 0; n_contested int := 0; n_not_counted int := 0;
  w numeric; vw numeric := 0; vw_un numeric := 0;
  lot jsonb; rule jsonb; ph jsonb;
  held int := coalesce((p_evidence #>> '{documents,held}')::int, 0);
  doc_origins int := coalesce((p_evidence #>> '{documents,origins}')::int, 0);
  wt jsonb := p_definition -> 'weights';
  reason text; grade numeric; cap numeric := 10; lbl text; band jsonb;
begin
  -- I: identity by class, plus independent witness origins
  validated := (cls = 'valid_17' or (cls = 'pre1981_chassis' and has_decode)) and n_values <= 1 and n_ind > 0;
  if n_ind > 0 then
    i_score := least(10, case when cls = 'valid_17' or (cls = 'pre1981_chassis' and has_decode) then 5
                              when cls = 'pre1981_chassis' then 3 else 1 end + 2 * (n_ind - 1));
    if n_values > 1 then i_score := least(i_score, 2); end if;
  end if;

  -- S: public scrutiny from counted lots
  for lot in select * from jsonb_array_elements(coalesce(p_evidence -> 'lots', '[]')) loop
    rule := null;
    select r into rule from jsonb_array_elements(p_rules) r where r ->> 'kind_key' = lot ->> 'kind';
    if rule is null or not (rule ->> 'counts')::boolean then n_not_counted := n_not_counted + 1;
    elsif coalesce((lot ->> 'contested')::boolean, false) then n_contested := n_contested + 1;
    elsif coalesce((lot ->> 'tied')::boolean, false) then
      n_tied := n_tied + 1;
      w_tied := w_tied + (rule ->> 'weight')::numeric
                * (1 + 0.5 * least(1, log(1 + coalesce((lot ->> 'comments')::numeric, 0)) / 2));
    else n_untied := n_untied + 1;
    end if;
  end loop;
  w := w_tied + least(0.5, 0.5 * n_untied);
  s_score := round((10 * (1 - exp(-w / 1.5)))::numeric, 1);

  -- D: held documents (claims in text never reach this summary)
  d_score := case when held = 0 then 0
                  else round(least(10, least(8, 4 + 1.5 * log(2, held::numeric)) + case when doc_origins >= 2 then 2 else 0 end), 1) end;

  -- V: photo origins, volume saturating at 20 photos per origin
  for ph in select * from jsonb_array_elements(coalesce(p_evidence #> '{photos,origins}', '[]')) loop
    if coalesce((ph ->> 'attributed')::boolean, false)
      then vw := vw + least(1, log(1 + (ph ->> 'n')::numeric) / log(21));
      else vw_un := vw_un + 0.5 * least(1, log(1 + (ph ->> 'n')::numeric) / log(21));
    end if;
  end loop;
  v_score := round((10 * (1 - exp(-(vw + least(1, vw_un)) / 1.5)))::numeric, 1);

  -- Ungraded rule
  if w = 0 then
    reason := case when n_not_counted > 0 then 'open_or_cancelled_lot'
                   when n_contested > 0 then 'lot_held_by_other_vehicle' else 'no_lot' end;
  elsif n_tied = 0 and i_score = 0 and d_score = 0 and v_score = 0 then
    reason := 'lot_unconfirmed_nothing_else';
  end if;

  if reason is null then
    if n_values > 1 then cap := 4.0; elsif not validated then cap := 6.0; end if;
    grade := least(cap, round(1 + 9 * ((wt ->> 'identity')::numeric * i_score + (wt ->> 'scrutiny')::numeric * s_score
                                       + (wt ->> 'documents')::numeric * d_score + (wt ->> 'photos')::numeric * v_score) / 10, 1));
    for band in select * from jsonb_array_elements(p_definition -> 'labels') loop
      if grade >= (band ->> 'min')::numeric then lbl := band ->> 'label'; end if;
    end loop;
  end if;

  return jsonb_build_object(
    'gaps', coalesce(p_evidence -> 'gaps', '[]'),
    'status', case when reason is null then 'graded' else 'ungraded' end,
    'grade', grade, 'grade_label', lbl, 'ungraded_reason', reason,
    'caps', jsonb_build_object('identity_validated', validated, 'identity_conflict', n_values > 1, 'cap', cap),
    'components', jsonb_build_object(
      'identity',  jsonb_build_object('score', i_score, 'origins', n_ind, 'value', id -> 'value', 'class', cls,
                                      'cites', coalesce(id -> 'cites', '[]'), 'open_gaps', (select count(*) from jsonb_array_elements(coalesce(p_evidence -> 'gaps', '[]')) x where x ->> 'component' = 'identity'),
                                      'rule', 'identity_by_class/v1'),
      'scrutiny',  jsonb_build_object('score', s_score, 'tied_lots', n_tied, 'untied_lots', n_untied,
                                      'contested_lots', n_contested, 'not_counted_lots', n_not_counted,
                                      'cites', coalesce(p_evidence -> 'lots', '[]'), 'open_gaps', (select count(*) from jsonb_array_elements(coalesce(p_evidence -> 'gaps', '[]')) x where x ->> 'component' = 'scrutiny'),
                                      'rule', 'nuke_grade_scrutiny_rules'),
      'documents', jsonb_build_object('score', d_score, 'held', held, 'origins', doc_origins,
                                      'private_count', coalesce(p_evidence #> '{documents,private_count}', '0'),
                                      'cites', coalesce(p_evidence #> '{documents,cites}', '[]'), 'open_gaps', (select count(*) from jsonb_array_elements(coalesce(p_evidence -> 'gaps', '[]')) x where x ->> 'component' = 'documents'),
                                      'rule', 'held_documents/v1'),
      'photos',    jsonb_build_object('score', v_score, 'origins', coalesce(p_evidence #> '{photos,origins}', '[]'),
                                      'open_gaps', (select count(*) from jsonb_array_elements(coalesce(p_evidence -> 'gaps', '[]')) x where x ->> 'component' = 'photos'),
                                      'rule', 'photo_origins/v1')));
end $$;

-- 7. Evidence collector for one vehicle (keyed lookups only). Follows merges to the live vehicle.
create function public.nuke_grade_evidence(p_vehicle_id uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  vid uuid := p_vehicle_id; nxt uuid; hops int := 0; vyear int;
  ident jsonb; lots jsonb; docs jsonb; photos jsonb; gaps jsonb; as_of timestamptz;
begin
  loop
    select v.merged_into_vehicle_id, v.year into nxt, vyear from public.vehicles v where v.id = vid;
    exit when nxt is null or hops >= 4;
    vid := nxt; hops := hops + 1;
  end loop;

  with fam_map as (
    select distinct on (observation_source_slug) observation_source_slug slug, method
    from public.field_evidence_source_type_map where observation_source_slug is not null
    order by observation_source_slug, method),
  idw as (
    select upper(regexp_replace(f.proposed_value, '[^A-Za-z0-9]', '', 'g')) val,
      case coalesce(m.method, 'listing_page') when 'image_read' then 'reading' when 'decode' then 'decode'
           when 'system' then 'record' else 'claim' end fam,
      coalesce(m.observation_source_slug, regexp_replace(lower(f.source_type), '(_listing|_import)$', '')) origin,
      'field_evidence:' || f.id cite
    from public.field_evidence f
    left join public.field_evidence_source_type_map m on m.raw_source_type = f.source_type
    where f.vehicle_id = vid and f.field_name = 'vin' and coalesce(f.status, '') not in ('rejected', 'superseded')
    union all
    select upper(regexp_replace(e.vin_value, '[^A-Za-z0-9]', '', 'g')), 'claim',
      coalesce(lower(split_part(regexp_replace(e.source_url, '^https?://(www\.)?', ''), '/', 1)), 'vin_evidence'),
      'vehicle_vin_evidence:' || e.id
    from public.vehicle_vin_evidence e where e.vehicle_id = vid and e.retired_at is null
    union all
    select upper(regexp_replace(coalesce(o.source_vin, o.structured_data ->> 'vin'), '[^A-Za-z0-9]', '', 'g')),
      case when fm.method = 'decode' or s.category::text = 'registry' then 'decode'
           when fm.method = 'image_read' then 'reading'
           when fm.method = 'system' or s.category::text = 'internal' then 'record' else 'claim' end,
      coalesce(s.slug, 'observation'), 'vehicle_observations:' || o.id
    from public.vehicle_observations o
    left join public.observation_sources s on s.id = o.source_id
    left join fam_map fm on fm.slug = s.slug
    where o.vehicle_id = vid and not coalesce(o.is_superseded, false)
      and coalesce(o.source_vin, o.structured_data ->> 'vin') is not null),
  idv as (
    select w.val, min(q.vin_format_class) cls,
      count(distinct w.fam || ':' || w.origin) filter (where w.fam in ('claim', 'reading')) n_ind,
      bool_or(w.fam = 'decode') has_decode, jsonb_agg(distinct w.cite) cites
    from idw w cross join lateral public.vin_format_check(w.val, vyear) q
    where public.nuke_grade_identity_ok(w.val)
    group by w.val),
  top as (
    select val, cls, n_ind, has_decode, cites, count(*) filter (where n_ind > 0) over () n_values
    from idv order by n_ind desc, has_decode desc, val limit 1)
  select jsonb_build_object('value', val, 'class', cls, 'n_ind', n_ind, 'has_decode', has_decode,
                            'n_values', n_values, 'cites', cites)
  into ident from top;

  with raw as (
    select a.id, a.outcome, a.comments_count, a.auction_end_date,
      lower(regexp_replace(regexp_replace(coalesce(a.canonical_listing_url, a.source_url), '^https?://(www\.)?', ''), '/+$', '')) u,
      case when a.source_listing_id is not null
           then a.source || ':' || lower(a.source_listing_id) || ':' || coalesce(a.auction_end_date::date::text, '') end k2,
      coalesce(a.hammer_price, a.winning_bid, a.high_bid) price,
      exists (select 1 from public.auction_event_duplicate_mark d
              where d.event_id = a.id and d.scope = 'cross_vehicle' and d.retired_at is null)
        or exists (select 1 from public.auction_events b where b.id = a.duplicate_of and b.vehicle_id <> a.vehicle_id) contested
    from public.auction_events a where a.vehicle_id = vid),
  c1 as (select *, case when k2 is null then u else min(u) over (partition by k2) end c1 from raw),
  k as (select *, min(c1) over (partition by u) lot_key from c1),
  l as (
    select lot_key,
      case when bool_or(outcome in ('sold', 'reserve_not_met', 'bid_to', 'no_sale') and price is not null) then 'public_lot_closed_priced'
           when bool_or(outcome in ('sold', 'reserve_not_met', 'bid_to', 'no_sale')) then 'public_lot_closed_unpriced'
           when bool_or(outcome in ('live', 'pending')) then 'public_lot_open'
           else 'public_lot_cancelled' end kind,
      bool_and(contested) contested, array_agg(distinct u) urls, max(comments_count) comments, count(*) rows_in_lot,
      max(auction_end_date) ended, jsonb_agg('auction_events:' || id) cites, min(id::text) rep_id
    from k group by lot_key)
  select coalesce(jsonb_agg(jsonb_build_object(
           'lot_key', l.lot_key, 'kind', l.kind, 'contested', l.contested, 'comments', l.comments,
           'rows', l.rows_in_lot, 'ended', l.ended, 'cites', l.cites, 'rep_id', l.rep_id,
           'tied', exists (select 1 from public.vehicle_observations o
                           where o.vehicle_id = vid and not coalesce(o.is_superseded, false)
                             and lower(regexp_replace(regexp_replace(o.source_url, '^https?://(www\.)?', ''), '/+$', '')) = any (l.urls)
                             and upper(regexp_replace(coalesce(o.source_vin, o.structured_data ->> 'vin'), '[^A-Za-z0-9]', '', 'g')) = ident ->> 'value'))),
         '[]'), max(l.ended)
  into lots, as_of from l;

  select jsonb_build_object(
    'held', (select count(distinct d.image_id) from public.vehicle_listing_documents d where d.vehicle_id = vid and d.revoked_at is null)
            + (select count(*) from public.vehicle_documents vd where vd.vehicle_id = vid),
    'origins', (select count(distinct coalesce(vi.source, '?')) from public.vehicle_listing_documents d
                left join public.vehicle_images vi on vi.id = d.image_id where d.vehicle_id = vid and d.revoked_at is null)
               + (select count(distinct vd.uploaded_by) from public.vehicle_documents vd where vd.vehicle_id = vid),
    'private_count', (select count(*) from public.vehicle_documents vd where vd.vehicle_id = vid and vd.privacy_level = 'private'),
    -- cites name public documents only; the rest count toward the score and are never linked
    'cites', coalesce((select jsonb_agg('vehicle_listing_documents:' || d.id) from public.vehicle_listing_documents d
                       where d.vehicle_id = vid and d.revoked_at is null), '[]')
               || coalesce((select jsonb_agg('vehicle_documents:' || vd.id) from public.vehicle_documents vd
                            where vd.vehicle_id = vid and vd.privacy_level = 'public'), '[]'))
  into docs;

  select jsonb_build_object('origins', coalesce(jsonb_agg(jsonb_build_object('key', okey, 'n', n, 'attributed', attributed)), '[]'))
  into photos
  from (select case when i.user_id is not null then 'user:' || i.user_id else 'src:' || coalesce(i.source, '?') end okey,
               count(*) n, bool_or(i.user_id is not null or i.source_url is not null) attributed
        from public.vehicle_images i
        where i.vehicle_id = vid and not coalesce(i.is_duplicate, false) and not coalesce(i.is_superseded, false)
        group by 1) g;

  as_of := greatest(as_of,
    (select max(created_at) from public.field_evidence where vehicle_id = vid and field_name = 'vin'),
    (select max(created_at) from public.vehicle_images where vehicle_id = vid),
    (select max(created_at) from public.vehicle_documents where vehicle_id = vid));

  -- Gaps: incomplete but fillable evidence this read found. Kinds must exist in nuke_grade_gap_kinds.
  select coalesce(jsonb_agg(gap), '[]') into gaps from (
    select jsonb_build_object('gap_kind', 'lot_closed_unpriced', 'component', 'scrutiny',
                              'subject_table', 'auction_events', 'subject_id', x ->> 'rep_id') gap
    from jsonb_array_elements(lots) x where x ->> 'kind' = 'public_lot_closed_unpriced' and not (x ->> 'contested')::boolean
    union all
    select jsonb_build_object('gap_kind', 'lot_open_past_end', 'component', 'scrutiny',
                              'subject_table', 'auction_events', 'subject_id', x ->> 'rep_id')
    from jsonb_array_elements(lots) x
    where x ->> 'kind' = 'public_lot_open' and (x ->> 'ended')::timestamptz < now() - interval '7 days'
    union all
    select jsonb_build_object('gap_kind', 'lot_untied', 'component', 'scrutiny',
                              'subject_table', 'auction_events', 'subject_id', x ->> 'rep_id')
    from jsonb_array_elements(lots) x
    where x ->> 'kind' in ('public_lot_closed_priced', 'public_lot_closed_unpriced')
      and not (x ->> 'contested')::boolean and not (x ->> 'tied')::boolean
    union all
    select jsonb_build_object('gap_kind', 'identity_missing', 'component', 'identity',
                              'subject_table', 'vehicles', 'subject_id', vid::text)
    where coalesce((ident ->> 'n_ind')::int, 0) = 0 and jsonb_array_length(lots) > 0
    union all
    select jsonb_build_object('gap_kind', 'identity_unvalidated_chassis', 'component', 'identity',
                              'subject_table', 'vehicles', 'subject_id', vid::text)
    where ident ->> 'class' = 'pre1981_chassis' and not coalesce((ident ->> 'has_decode')::boolean, false)
      and coalesce((ident ->> 'n_ind')::int, 0) > 0
    union all
    select jsonb_build_object('gap_kind', 'identity_rejected_value', 'component', 'identity',
                              'subject_table', 'vehicle_vin_evidence', 'subject_id', e.id::text)
    from public.vehicle_vin_evidence e
    where e.vehicle_id = vid and e.retired_at is null
      and not public.nuke_grade_identity_ok(upper(regexp_replace(e.vin_value, '[^A-Za-z0-9]', '', 'g')))) g;

  return jsonb_build_object('vehicle_id', vid, 'asked_id', p_vehicle_id, 'identity', coalesce(ident, '{}'),
                            'lots', lots, 'documents', docs, 'photos', photos, 'gaps', gaps, 'as_of', as_of);
end $$;

-- 8. Compute (no write) and refresh (writes nuke_vehicle_grades and nuke_grade_backfill_requests only) for one vehicle.
create function public.nuke_vehicle_grade_compute(p_vehicle_id uuid, p_formula_version text default null)
returns jsonb language plpgsql stable set search_path = '' as $$
declare f public.nuke_grade_formulas; rules jsonb; ev jsonb;
begin
  select * into f from public.nuke_grade_formulas
  where formula_version = coalesce(p_formula_version, (select formula_version from public.nuke_grade_formulas where status = 'active'));
  if f.formula_version is null then
    return jsonb_build_object('status', 'ungraded', 'ungraded_reason', 'no_active_formula');
  end if;
  select coalesce(jsonb_agg(to_jsonb(r)), '[]') into rules from public.nuke_grade_scrutiny_rules r where r.formula_version = f.formula_version;
  ev := public.nuke_grade_evidence(p_vehicle_id);
  return public.nuke_grade_score(ev, f.definition, rules)
         || jsonb_build_object('formula_version', f.formula_version, 'vehicle_id', ev -> 'vehicle_id',
                               'evidence_as_of', ev -> 'as_of', 'input_fingerprint', md5(ev::text || rules::text || f.definition::text));
end $$;

create function public.nuke_vehicle_grade_refresh(p_vehicle_id uuid)
returns void language plpgsql volatile set search_path = '' as $$
declare r jsonb := public.nuke_vehicle_grade_compute(p_vehicle_id);
begin
  if r ->> 'formula_version' is null then return; end if;
  insert into public.nuke_vehicle_grades as g (vehicle_id, formula_version, status, grade, grade_label, ungraded_reason,
                                               components, evidence_as_of, input_fingerprint, computed_at)
  values ((r ->> 'vehicle_id')::uuid, r ->> 'formula_version', r ->> 'status', (r ->> 'grade')::numeric, r ->> 'grade_label',
          r ->> 'ungraded_reason', r -> 'components', (r ->> 'evidence_as_of')::timestamptz, r ->> 'input_fingerprint', now())
  on conflict (vehicle_id, formula_version) do update
    set status = excluded.status, grade = excluded.grade, grade_label = excluded.grade_label,
        ungraded_reason = excluded.ungraded_reason, components = excluded.components,
        evidence_as_of = excluded.evidence_as_of, input_fingerprint = excluded.input_fingerprint, computed_at = now()
    where g.input_fingerprint is distinct from excluded.input_fingerprint;  -- unchanged evidence writes nothing

  -- File each gap as a backfill request (the read is the trigger), and close requests this read no longer finds.
  insert into public.nuke_grade_backfill_requests as b (vehicle_id, gap_kind, subject_table, subject_id)
  select (r ->> 'vehicle_id')::uuid, x ->> 'gap_kind', x ->> 'subject_table', x ->> 'subject_id'
  from jsonb_array_elements(r -> 'gaps') x
  join public.nuke_grade_gap_kinds k on k.gap_kind = x ->> 'gap_kind' and k.active
  on conflict (gap_kind, subject_table, subject_id) do update
    set vehicle_id = excluded.vehicle_id,  -- a merge can move the subject to another vehicle
        last_seen_at = now(),
        status = case when b.status = 'filled' then 'open' else b.status end,
        resolved_at = case when b.status = 'filled' then null else b.resolved_at end;

  update public.nuke_grade_backfill_requests b
     set status = 'filled', resolved_at = now()
   where b.vehicle_id = (r ->> 'vehicle_id')::uuid and b.status in ('open', 'claimed')
     and not exists (select 1 from jsonb_array_elements(r -> 'gaps') x
                     where x ->> 'gap_kind' = b.gap_kind and x ->> 'subject_table' = b.subject_table
                       and x ->> 'subject_id' = b.subject_id);
end $$;

-- 9. Reader the app calls. Reads the stored value of the active formula; never computes on the phone's request.
--    Public reader rule (.claude/rules/db-safety.md): the live vehicle must be is_public = true and deleted_at is null.
--    Documents and photos score on rows a visitor may not see, so the reader leaves out how many documents are held or
--    private, and gives photo origins as a count, not as uploader ids.
create function public.nuke_vehicle_grade_read(p_vehicle_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare vid uuid := p_vehicle_id; nxt uuid; visible boolean; hops int := 0; fv text; g public.nuke_vehicle_grades; comps jsonb;
begin
  loop
    select v.merged_into_vehicle_id, (v.is_public = true and v.deleted_at is null) into nxt, visible
    from public.vehicles v where v.id = vid;
    exit when nxt is null or hops >= 4;
    vid := nxt; hops := hops + 1;
  end loop;
  if visible is not true then
    return jsonb_build_object('vehicle_id', p_vehicle_id, 'status', 'ungraded', 'ungraded_reason', 'not_public');
  end if;
  select formula_version into fv from public.nuke_grade_formulas where status = 'active';
  if fv is null then
    return jsonb_build_object('vehicle_id', vid, 'status', 'ungraded', 'ungraded_reason', 'no_active_formula');
  end if;
  select * into g from public.nuke_vehicle_grades where vehicle_id = vid and formula_version = fv;
  if g.vehicle_id is null then
    return jsonb_build_object('vehicle_id', vid, 'formula_version', fv, 'status', 'ungraded', 'ungraded_reason', 'not_computed');
  end if;
  comps := g.components #- '{documents,private_count}' #- '{documents,held}' #- '{documents,origins}';
  comps := jsonb_set(comps, '{photos,origins}', to_jsonb(jsonb_array_length(coalesce(comps #> '{photos,origins}', '[]'))));
  return jsonb_build_object('vehicle_id', vid, 'formula_version', fv, 'status', g.status, 'grade', g.grade,
                            'grade_label', g.grade_label, 'ungraded_reason', g.ungraded_reason,
                            'evidence_as_of', g.evidence_as_of, 'computed_at', g.computed_at, 'components', comps,
                            'open_backfill_requests', (select count(*) from public.nuke_grade_backfill_requests b
                                                       where b.vehicle_id = vid and b.status in ('open', 'claimed')));
end $$;

revoke all on function public.nuke_grade_identity_ok(text) from public, anon, authenticated;
revoke all on function public.nuke_grade_score(jsonb, jsonb, jsonb) from public, anon, authenticated;
revoke all on function public.nuke_vehicle_grade_refresh(uuid) from public, anon, authenticated;
revoke all on function public.nuke_vehicle_grade_compute(uuid, text) from public, anon, authenticated;
revoke all on function public.nuke_grade_evidence(uuid) from public, anon, authenticated;
revoke all on function public.nuke_vehicle_grade_read(uuid) from public;
grant execute on function public.nuke_vehicle_grade_read(uuid) to anon, authenticated, service_role;

-- 10. Formula v1 (draft) and its proposed rule rows. Which kinds count is Skylar's decision (decided_by null).
insert into public.nuke_grade_formulas (formula_version, status, definition) values (
  'nuke_grade/v1-draft', 'draft',
  '{"meaning": "how well Nuke knows this car: identity, public scrutiny, held evidence",
    "scale": [1.0, 10.0],
    "weights": {"identity": 0.35, "scrutiny": 0.30, "documents": 0.15, "photos": 0.20},
    "caps": {"identity_not_validated": 6.0, "identity_conflict": 4.0},
    "labels": [{"min": 1.0, "label": "Thin"}, {"min": 3.0, "label": "Known"}, {"min": 5.0, "label": "Well known"},
               {"min": 7.0, "label": "Documented"}, {"min": 9.0, "label": "Fully documented"}]}'::jsonb);

insert into public.nuke_grade_scrutiny_rules (formula_version, kind_key, counts, weight, qualifies, evidence_table, basis) values
  ('nuke_grade/v1-draft', 'public_lot_closed_priced', true, 1.0,
   'auction_events.outcome in (sold, reserve_not_met, bid_to, no_sale) with hammer_price, winning_bid or high_bid held',
   'auction_events', 'Skylar 2026-12-08: auctions are public scrutiny. Proposed default.'),
  ('nuke_grade/v1-draft', 'public_lot_closed_unpriced', true, 1.0,
   'same outcomes, no price held', 'auction_events',
   'Skylar 2026-12-20: a missing price is a gap that triggers backfill (gap kind lot_closed_unpriced). The lot still counts meanwhile: the price is not part of the scrutiny score.'),
  ('nuke_grade/v1-draft', 'public_lot_open', false, 0,
   'auction_events.outcome in (live, pending)', 'auction_events', 'Proposed default: counts once the lot closes.'),
  ('nuke_grade/v1-draft', 'public_lot_cancelled', false, 0,
   'any other auction_events.outcome', 'auction_events', 'Proposed default.'),
  ('nuke_grade/v1-draft', 'concours_appearance', true, 1.0, 'no evidence store yet', null, 'HANDOFF.md principle 7.'),
  ('nuke_grade/v1-draft', 'museum_appearance', true, 1.0, 'no evidence store yet', null, 'HANDOFF.md principle 7.'),
  ('nuke_grade/v1-draft', 'registry_entry', true, 1.0, 'no evidence store yet', null, 'HANDOFF.md principle 7.');

-- Rule 3 (20261215204500_reference_citations.sql): a rule table cites its sources; basis is the citation column.
select public.register_reference_table('nuke_grade_scrutiny_rules', 'enforced', 'policy', 'basis');

insert into public.nuke_grade_gap_kinds (gap_kind, component, detects, fix, scores_meanwhile) values
  ('lot_closed_unpriced', 'scrutiny', 'a closed public lot with no hammer, winning or high bid held',
   'backfill the price from the lot''s own record', 'counts at full weight; price is not part of the score'),
  ('lot_open_past_end', 'scrutiny', 'a lot still live or pending 7 or more days after its end date',
   'backfill the outcome from the lot''s own record', 'not counted until the outcome lands'),
  ('lot_untied', 'scrutiny', 'a counted lot whose own record carries no VIN matching the car',
   'read the VIN from the lot''s own record', 'half weight, 0.5 in total for all untied lots'),
  ('identity_missing', 'identity', 'a car with a lot but no identity witness',
   'read the VIN or chassis number from the lot''s own record', 'identity 0, grade capped at 6.0'),
  ('identity_unvalidated_chassis', 'identity', 'a pre-1981 chassis number with no decode rule agreeing',
   'propose decode rule rows for that make and years (vehicle_decode_rule_proposals)', 'identity base 3, grade capped at 6.0'),
  ('identity_rejected_value', 'identity', 'VIN evidence whose value is a bare year or under 5 characters',
   'retire the row and fix the extractor that wrote it', 'ignored');

-- 11. Tests on the pure scorer (no table writes). Raise on failure so the migration refuses to apply.
do $$
declare
  def jsonb := (select definition from public.nuke_grade_formulas where formula_version = 'nuke_grade/v1-draft');
  rules jsonb := (select jsonb_agg(to_jsonb(r)) from public.nuke_grade_scrutiny_rules r where formula_version = 'nuke_grade/v1-draft');
  base jsonb := '{"identity": {"value": "FIXTURE00001", "class": "pre1981_chassis", "n_ind": 1, "has_decode": false, "n_values": 1},
                  "documents": {"held": 0, "origins": 0}, "photos": {"origins": [{"key": "src:x", "n": 40, "attributed": true}]}, "lots": []}';
  lot_bat jsonb := '[{"kind": "public_lot_closed_priced", "tied": true, "contested": false, "comments": 70, "rows": 1, "source": "bat"}]';
  lot_cl  jsonb := '[{"kind": "public_lot_closed_priced", "tied": true, "contested": false, "comments": 70, "rows": 1, "source": "craigslist"}]';
  lot_copies jsonb := '[{"kind": "public_lot_closed_priced", "tied": true, "contested": false, "comments": 70, "rows": 132, "source": "bat"}]';
  r0 jsonb; r1 jsonb; r2 jsonb; r3 jsonb;
begin
  r0 := public.nuke_grade_score(base, def, rules);
  assert r0 ->> 'status' = 'ungraded' and r0 ->> 'ungraded_reason' = 'no_lot' and r0 -> 'grade' = 'null'::jsonb,
    'no public scrutiny must be ungraded with no number';
  r1 := public.nuke_grade_score(jsonb_set(base, '{lots}', lot_bat), def, rules);
  assert r1 ->> 'status' = 'graded' and (r1 ->> 'grade')::numeric between 1 and 10, 'a closed tied lot must grade the car';
  r2 := public.nuke_grade_score(jsonb_set(base, '{lots}', lot_cl), def, rules);
  assert r1 -> 'grade' = r2 -> 'grade', 'changing only the listing source must change nothing';
  r3 := public.nuke_grade_score(jsonb_set(base, '{lots}', lot_copies), def, rules);
  assert r1 -> 'grade' = r3 -> 'grade', 'copies of one listing must not raise the grade';
  assert (r1 #>> '{components,identity,score}')::numeric > 0, 'a pre-1981 chassis must count as identity evidence';
  assert public.nuke_grade_score(jsonb_set(jsonb_set(base, '{lots}', lot_bat), '{gaps}',
           '[{"gap_kind": "lot_untied", "component": "scrutiny", "subject_table": "auction_events", "subject_id": "x"}]'), def, rules)
           #>> '{components,scrutiny,open_gaps}' = '1', 'a gap must show on its component';
  assert public.nuke_grade_score(jsonb_set(jsonb_set(base, '{lots}', lot_bat), '{gaps}', '[{"gap_kind": "lot_untied", "component": "scrutiny"}]'), def, rules) -> 'grade'
         = r1 -> 'grade', 'listing a gap must not change the grade by itself';
  assert not public.nuke_grade_identity_ok('1958') and public.nuke_grade_identity_ok('H8YG408566'),
    'a bare year is not an identity key; a pre-1981 chassis is';
  assert public.nuke_grade_score(jsonb_set(base, '{lots}',
           '[{"kind": "public_lot_open", "tied": true, "contested": false}]'), def, rules) ->> 'ungraded_reason' = 'open_or_cancelled_lot',
    'an open lot must not grade the car yet';
  assert public.nuke_grade_score(jsonb_set(base, '{lots}',
           '[{"kind": "public_lot_closed_priced", "tied": false, "contested": true}]'), def, rules) ->> 'ungraded_reason' = 'lot_held_by_other_vehicle',
    'a lot held by another vehicle must add nothing';
end $$;

commit;
