-- One passive checkpoint per arrival / filing change. Field transitions have
-- their own grain. A shared observation must never multiply a decision or a cost.
-- Forward only. Never infer a historical prior from today's consensus.
begin;
set local lock_timeout = '1s';
set local statement_timeout = '8s';

do $guard$
begin
  if (select count(*) from pg_stat_activity where pid <> pg_backend_pid()
      and state = 'active' and query ilike any(array['%vehicle_images%',
          '%vehicle_field_consensus%', '%image_stage_receipts%', '%vehicle_field_evidence%'])) > 2
     or exists (select from pg_stat_activity where pid <> pg_backend_pid()
          and state = 'active' and query_start < now() - interval '10 seconds'
          and query ~* '\mupdate\M' and query ilike any(array['%vehicle_images%',
          '%vehicle_field_consensus%', '%image_stage_receipts%', '%vehicle_field_evidence%'])) then
    raise exception 'Decision history DDL deferred: active writers';
  end if;
end $guard$;


-- The live resolver ranks all eligible reports but historically only carried
-- the winner's key through computed. Reuse its exact population and ranking.
-- Refuse a changed projection before touching any object. Preserve the existing
-- function, grants, manual decisions, parent lock and idempotent replay.
do $check_fold$
declare
  f text := pg_get_functiondef('public.detect_field_conflicts(uuid)'::regprocedure);
  anchor text;
begin
  foreach anchor in array array[
    'count(*) FILTER (WHERE r.field_value <> r.best_value)::integer AS conflicting,',
    'supporting_count,conflicting_count,all_values,source_observation_id,as_of_at)',
    'supporting, conflicting, all_values, id, v_as_of',
    'conflicting_count = EXCLUDED.conflicting_count,',
    'OR vehicle_field_consensus.all_values IS DISTINCT FROM EXCLUDED.all_values'
  ] loop
    if length(f) - length(replace(f,anchor,'')) <> length(anchor) then
      raise exception 'Decision history requires the ranked listing fold, projection changed';
    end if;
  end loop;
  if position('supporting_observation_ids' in f) > 0 then
    raise exception 'Listing fold already supplies supporting keys, recheck decision history';
  end if;
end $check_fold$;


insert into public.image_pipeline_stages
  (stage, producer, required_version, required, uses_model, description)
values ('decision_checkpoint','capture_decision_checkpoint',1,false,false,
        'Passive filing snapshot. No worker, model, quota or queue.');

-- Keep private field values out of the pipeline's general-purpose detail.
create table public.vehicle_decision_checkpoints (
  receipt_id bigint primary key references public.image_stage_receipts(id) on delete cascade,
  recorded_at timestamptz not null,
  taken_at timestamptz,
  event_kind text not null check (event_kind in ('arrival','filed','moved','unfiled')),
  previous_vehicle_id uuid references public.vehicles(id) on delete set null,
  vehicle_id uuid references public.vehicles(id) on delete cascade,
  prior_fields jsonb,
  check ((vehicle_id is null) = (prior_fields is null))
);
create index vehicle_decision_checkpoints_vehicle_idx on public.vehicle_decision_checkpoints(vehicle_id);
create index vehicle_decision_checkpoints_previous_idx on public.vehicle_decision_checkpoints(previous_vehicle_id)
  where previous_vehicle_id is not null;

-- The before/after pair is the actual row transition, even if another fact
-- arrived between the photo's filing and the update. NULL state = absent field.
create table public.vehicle_field_decision_history (
  decision_id bigint generated always as identity primary key,
  vehicle_id uuid not null references public.vehicles(id) on delete cascade,
  field_name text not null,
  recorded_at timestamptz not null default clock_timestamp(),
  recorded_tx xid8 not null default pg_current_xact_id(),
  before_state jsonb,
  after_state jsonb,
  check (before_state is not null or after_state is not null)
);
create index vehicle_field_decision_history_idx
  on public.vehicle_field_decision_history(vehicle_id, field_name, decision_id);

-- Freeze the witness set at the instant of the decision. A NULL witness
-- retains an otherwise keyed basis when a photo has not been linked yet.
create table public.vehicle_decision_basis (
  decision_id bigint not null references public.vehicle_field_decision_history(decision_id) on delete cascade,
  observation_id uuid not null references public.vehicle_observations(id) on delete cascade,
  witness_id uuid references public.observation_witnesses(id) on delete cascade,
  old_roles text[] not null,
  new_roles text[] not null,
  unique nulls not distinct (decision_id, observation_id, witness_id)
);
create index vehicle_decision_basis_obs_idx on public.vehicle_decision_basis(observation_id, decision_id);
create index vehicle_decision_basis_witness_idx on public.vehicle_decision_basis(witness_id) where witness_id is not null;

-- A review is an external comparison, not a financial transaction. Retain
-- withdrawals and corrections so a past score can be audited or retracted.
create table public.vehicle_decision_reviews (
  review_id bigint generated always as identity primary key,
  evidence_id uuid not null references public.vehicle_field_evidence(id) on delete cascade,
  vehicle_id uuid not null references public.vehicles(id) on delete cascade,
  field_name text not null,
  recorded_at timestamptz not null default clock_timestamp(),
  recorded_tx xid8 not null default pg_current_xact_id(),
  -- Preserve the reviewed source as recorded by the keyed evidence row.
  reviewed_source uuid,
  reviewed_type text,
  known_at_review pg_snapshot not null default pg_current_snapshot(),
  active boolean not null,
  answer text,
  check (active = (answer is not null))
);
create index vehicle_decision_reviews_idx on public.vehicle_decision_reviews(vehicle_id, field_name, review_id desc);
create index vehicle_decision_reviews_source_idx on public.vehicle_decision_reviews(evidence_id, review_id desc);

alter table public.vehicle_decision_checkpoints enable row level security;
alter table public.vehicle_field_decision_history enable row level security;
alter table public.vehicle_decision_basis enable row level security;
alter table public.vehicle_decision_reviews enable row level security;
revoke all on public.vehicle_decision_checkpoints, public.vehicle_field_decision_history,
  public.vehicle_decision_basis, public.vehicle_decision_reviews from public, anon, authenticated, service_role;
grant select on public.vehicle_decision_checkpoints, public.vehicle_field_decision_history,
  public.vehicle_decision_basis, public.vehicle_decision_reviews to service_role;
revoke all on sequence public.vehicle_field_decision_history_decision_id_seq,
  public.vehicle_decision_reviews_review_id_seq from public, anon, authenticated, service_role;

create function public.decision_field_state(c public.vehicle_field_consensus)
returns jsonb language sql stable strict set search_path = '' as $$
  select jsonb_build_object('value', c.consensus_value, 'confidence', c.consensus_confidence,
    'method', c.resolution_method, 'supporting', c.supporting_count, 'conflicting', c.conflicting_count,
    'as_of', c.as_of_at, 'resolved_at', c.resolved_at)
$$;

create function public.capture_decision_checkpoint()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  t timestamptz := clock_timestamp();
  rid bigint;
  prior jsonb;
  previous_id uuid;
  kind text := 'arrival';
  n integer := 1;
begin
  if tg_op = 'UPDATE' then
    if old.vehicle_id is not distinct from new.vehicle_id then return null; end if;
    previous_id := old.vehicle_id;
    kind := case when new.vehicle_id is null then 'unfiled'
                 when old.vehicle_id is null then 'filed' else 'moved' end;
    -- The filing UPDATE holds the image row lock across this allocation.
    select coalesce(max(attempt),0) + 1 into n from public.image_stage_receipts
      where image_id = new.id and stage = 'decision_checkpoint' and producer_version = 1;
  end if;
  if new.vehicle_id is not null then
    select coalesce(jsonb_object_agg(c.field_name, public.decision_field_state(c)), '{}'::jsonb)
      into prior from public.vehicle_field_consensus c where c.vehicle_id = new.vehicle_id;
  end if;
  -- Passive receipts do not complete work items. The worker RPC would enqueue
  -- new work on every upload. The existing usage trigger excludes non-model stages.
  insert into public.image_stage_receipts
    (image_id, stage, producer, producer_version, outcome, attempt, observed_at)
    values (new.id,'decision_checkpoint','capture_decision_checkpoint',1,'succeeded',n,t)
    returning id into rid;
  insert into public.vehicle_decision_checkpoints
    (receipt_id,recorded_at,taken_at,event_kind,previous_vehicle_id,vehicle_id,prior_fields)
    values (rid,t,new.taken_at,kind,previous_id,new.vehicle_id,prior);
  return null;
exception when others then
  raise warning 'decision checkpoint skipped [%]', sqlstate;
  return null;
end $$;

create function public.write_field_decision(
  prior public.vehicle_field_consensus, result public.vehicle_field_consensus)
returns void language plpgsql set search_path = '' as $$
declare
  v uuid := coalesce(result.vehicle_id,prior.vehicle_id);
  did bigint;
begin
  -- Parent removal already retires its dependent history.
  if result.id is null and not exists (select from public.vehicles where id = v) then return; end if;
  insert into public.vehicle_field_decision_history(vehicle_id,field_name,before_state,after_state)
    values (v,coalesce(result.field_name,prior.field_name),
            public.decision_field_state(prior), public.decision_field_state(result))
    returning decision_id into did;

  insert into public.vehicle_decision_basis(decision_id,observation_id,witness_id,old_roles,new_roles)
  with links as (
    select b.id, r.role, r.is_new
    from (values
      ('source', false, array[prior.source_observation_id]),
      ('support',false, prior.supporting_observation_ids),
      ('conflict',false,prior.conflicting_observation_ids),
      ('source', true, array[result.source_observation_id]),
      ('support',true, result.supporting_observation_ids),
      ('conflict',true,result.conflicting_observation_ids)
    ) r(role,is_new,ids)
    cross join lateral unnest(r.ids) b(id) where b.id is not null
  ), roles as (
    select id,
      coalesce(array_agg(distinct role order by role) filter (where not is_new),'{}') was,
      coalesce(array_agg(distinct role order by role) filter (where is_new),'{}') now_in
    from links group by id
  )
  select did, o.id, w.id, b.was, b.now_in from roles b
    join public.vehicle_observations o on o.id = b.id and o.vehicle_id = v
    left join public.observation_witnesses w on w.observation_id = o.id;
end $$;

create function public.capture_field_decision()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform public.write_field_decision(null,new);
  elsif tg_op = 'DELETE' then
    perform public.write_field_decision(old,null);
  elsif (old.vehicle_id,old.field_name) is distinct from (new.vehicle_id,new.field_name) then
    perform public.write_field_decision(old,null);
    perform public.write_field_decision(null,new);
  elsif (old.consensus_value,old.consensus_confidence,old.resolution_method,
         old.supporting_count,old.conflicting_count,old.source_observation_id,
         old.supporting_observation_ids,old.conflicting_observation_ids)
    is distinct from
        (new.consensus_value,new.consensus_confidence,new.resolution_method,
         new.supporting_count,new.conflicting_count,new.source_observation_id,
         new.supporting_observation_ids,new.conflicting_observation_ids) then
    perform public.write_field_decision(old,new);
  end if;
  return null;
exception when others then
  raise warning 'field decision skipped [%]', sqlstate;
  return null;
end $$;

create function public.capture_decision_review()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  was_active boolean := false;
  answer_text text;
begin
  if tg_op = 'UPDATE' then
    was_active := old.verified_by_user is true;
    if (old.vehicle_id,old.field_name,old.value_text,old.value_number,old.value_date,
        old.verified_by_user,old.flagged_as_incorrect,old.source_id,old.source_type)
      is not distinct from
       (new.vehicle_id,new.field_name,new.value_text,new.value_number,new.value_date,
        new.verified_by_user,new.flagged_as_incorrect,new.source_id,new.source_type) then
      return null;
    end if;
  end if;
  -- A changed answer with a carried-over verification invalidates the old
  -- comparison. A fresh verification is required to score it again.
  if not was_active and new.verified_by_user is true and new.flagged_as_incorrect is not true
     and new.source_id is not null then
    answer_text := coalesce(nullif(btrim(new.value_text),''),new.value_number::text,
                            to_char(new.value_date,'YYYY-MM-DD'));
  end if;
  if answer_text is not null or was_active then
    insert into public.vehicle_decision_reviews
      (evidence_id,vehicle_id,field_name,active,answer,reviewed_source,reviewed_type)
      values (new.id,new.vehicle_id,new.field_name,answer_text is not null,answer_text,new.source_id,new.source_type);
  end if;
  return null;
exception when others then
  raise warning 'decision review skipped [%]', sqlstate;
  return null;
end $$;

revoke all on function public.decision_field_state(public.vehicle_field_consensus),
  public.write_field_decision(public.vehicle_field_consensus,public.vehicle_field_consensus),
  public.capture_decision_checkpoint(), public.capture_field_decision(),
  public.capture_decision_review() from public, anon, authenticated, service_role;

-- Diagnostic loss is scoped to the decision. A reported confidence is not
-- assumed to be a calibrated probability. Exact disagreement is one error.
-- Only explicitly USD-denominated numeric fields have an absolute dollar error.
create function public.decision_loss_change(field_key text, was text, became text, answer text)
returns jsonb language sql immutable set search_path = '' as $$
  select case
    when answer is null then jsonb_build_object('status','awaiting_review')
    when nullif(btrim(was),'') is null or nullif(btrim(became),'') is null then
      jsonb_build_object('status','missing_comparison')
    when right(field_key,4) = '_usd'
      and was ~ '^[+-]?[0-9]{1,18}([.][0-9]{1,8})?$'
      and became ~ '^[+-]?[0-9]{1,18}([.][0-9]{1,8})?$'
      and answer ~ '^[+-]?[0-9]{1,18}([.][0-9]{1,8})?$' then
      jsonb_build_object('status','reviewed','rule','absolute_error_usd_v1',
        'loss_before',abs(was::numeric-answer::numeric),'loss_after',abs(became::numeric-answer::numeric),
        'loss_reduction',abs(was::numeric-answer::numeric)-abs(became::numeric-answer::numeric))
    when right(field_key,4) = '_usd' then jsonb_build_object('status','unsupported_amount')
    else jsonb_build_object('status','reviewed','rule','exact_text_error_v1',
        'loss_before',(btrim(was) <> btrim(answer))::int,'loss_after',(btrim(became) <> btrim(answer))::int,
        'loss_reduction',(btrim(was) <> btrim(answer))::int-(btrim(became) <> btrim(answer))::int)
    end
$$;

-- One indexed read for one photo. Include late links in the audit trail
-- without treating them as prior knowledge. Only the decision has a score.
create function public.image_decision_history(p_image_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
with receipts as materialized (
  select r.id,r.stage from public.image_stage_receipts r where r.image_id = p_image_id
), checkpoints as (
  select c.* from receipts r join public.vehicle_decision_checkpoints c on c.receipt_id = r.id
  where r.stage = 'decision_checkpoint'
), costs as (
  select count(*) as attempts, count(u.list_cost_usd) priced,
         sum(u.list_cost_usd) as known_list_cost_usd
  from receipts r join public.image_pipeline_stages s on s.stage = r.stage and s.uses_model
    left join public.api_usage_logs u on u.receipt_id = r.id
), witnesses as materialized (
  select w.id,w.observation_id,w.witness_role,o.is_superseded,o.vehicle_id
    from public.observation_witnesses w join public.vehicle_observations o on o.id = w.observation_id
   where w.image_id = p_image_id
), links as (
  select w.observation_id, w.id, w.witness_role, w.is_superseded, w.vehicle_id,
    b.decision_id,b.old_roles,b.new_roles,coalesce(bool_or(b.witness_id = w.id),false) as at_decision
    from witnesses w join public.vehicle_decision_basis b on b.observation_id = w.observation_id
    group by w.observation_id,w.id,w.witness_role,w.is_superseded,w.vehicle_id,
             b.decision_id,b.old_roles,b.new_roles
), linked as (
  select l.decision_id,
    bool_or(l.at_decision) as present,
    bool_or(l.at_decision and cardinality(l.new_roles) > 0 and l.new_roles <> l.old_roles) as changed_basis,
    bool_or(l.is_superseded is true or l.vehicle_id is distinct from d.vehicle_id) as withdrawn,
    jsonb_agg(jsonb_build_object('observation_id',l.observation_id,'role',l.witness_role,
       'before',l.old_roles,'after',l.new_roles,'at_decision',l.at_decision)
       order by l.observation_id,l.witness_role) as evidence
    from links l join public.vehicle_field_decision_history d using(decision_id)
   group by l.decision_id
), decisions as (
  select d.decision_id,d.recorded_at,d.vehicle_id,d.field_name,d.before_state,d.after_state,
    b.evidence,
    case when not b.present then 'late_link'
         when b.withdrawn then 'withdrawn'
         when not b.changed_basis then 'previous_or_retained'
         when exists (select from public.vehicle_decision_basis x
                    left join public.observation_witnesses w on w.id = x.witness_id
                    where x.decision_id = d.decision_id and cardinality(x.new_roles)>0
                      and w.image_id is distinct from p_image_id)
            then 'shared_basis'
         else 'witnessed' end as link_status,
    reviews.review_ids,
    case when d.before_state->>'method' = 'unresolved' or d.after_state->>'method' = 'unresolved'
            then jsonb_build_object('status','missing_comparison')
         when cardinality(reviews.review_ids)>0 and exists (
           select from (values (d.before_state,false),(d.after_state,true)) state(s,is_new)
           where coalesce((s->>'supporting')::int,0) + coalesce((s->>'conflicting')::int,0)
             > (select count(distinct x.observation_id) from public.vehicle_decision_basis x
                 where x.decision_id = d.decision_id
                 and cardinality(case when state.is_new then x.new_roles else x.old_roles end)>0)
         ) then jsonb_build_object('status','incomplete_basis')
         when reviews.n > 1 then jsonb_build_object('status','conflicting_reviews')
         else public.decision_loss_change(d.field_name,d.before_state->>'value',
                  d.after_state->>'value',reviews.answer) end as decision_value
    from linked b join public.vehicle_field_decision_history d using(decision_id)
    left join lateral (
      select count(distinct r.answer) n, min(r.answer) answer, array_agg(r.review_id order by r.review_id) review_ids
        from public.vehicle_decision_reviews r join public.vehicle_field_evidence e on e.id = r.evidence_id
       where r.vehicle_id = d.vehicle_id and r.field_name = d.field_name and r.active
         and r.recorded_at > d.recorded_at and r.recorded_tx <> d.recorded_tx
         and pg_visible_in_snapshot(d.recorded_tx,r.known_at_review)
         and e.verified_by_user is true and e.flagged_as_incorrect is not true
         and e.vehicle_id = d.vehicle_id and e.field_name = d.field_name
         and e.source_id = r.reviewed_source and e.source_type is not distinct from r.reviewed_type
         and r.answer = coalesce(nullif(btrim(e.value_text),''),e.value_number::text,
                                 to_char(e.value_date,'YYYY-MM-DD'))
         -- Reject every input, regardless of which witness opened the history.
         and not exists (
           select from public.vehicle_decision_basis x
            where x.decision_id = d.decision_id and (x.observation_id = e.source_id
              or exists (select from public.observation_witnesses w
                          where w.observation_id = x.observation_id and w.image_id = e.source_id)))
         and not exists (select from public.vehicle_decision_reviews later
                          where later.evidence_id = r.evidence_id and later.review_id > r.review_id)
    ) reviews on true
)
select jsonb_build_object(
   'coverage',case when exists (select from checkpoints where event_kind = 'arrival') then 'from_arrival'
                   when exists (select from checkpoints) then 'from_filing' else 'no_checkpoint' end,
   'checkpoints',coalesce((select jsonb_agg(to_jsonb(c) order by c.receipt_id) from checkpoints c),'[]'),
   'observation_count',(select count(distinct observation_id) from witnesses),
   'observation_status',case
     when not exists (select from witnesses) then 'no_keyed_observation'
     when not exists (select from linked) then 'no_linked_transition'
     when not exists (select from linked where present) then 'late_links_only'
     else 'transition_recorded' end,
   'current_filing',vehicle_id,
   'current_filing_matches_checkpoint',vehicle_id is not distinct from
      (select c.vehicle_id from checkpoints c order by c.receipt_id desc limit 1)
      and exists (select from checkpoints),
   'decisions',coalesce((select jsonb_agg(to_jsonb(d) order by d.decision_id) from decisions d),'[]'),
   'processing', (select to_jsonb(c) from costs c),
   'economic_value_usd',null)
from public.vehicle_images where id = p_image_id
$$;
revoke all on function public.image_decision_history(uuid), public.decision_loss_change(text,text,text,text)
  from public, anon, authenticated;
grant execute on function public.image_decision_history(uuid), public.decision_loss_change(text,text,text,text)
  to service_role;
comment on function public.image_decision_history(uuid) is
  'Private. Decision loss reduction vs later user verification, positive is better. Never sum over photos. List cost is not spend. No causal savings or payment inferred.';

-- These typed vectors transport keys to the decision trigger. Its normalized
-- basis holds the foreign keys. A legacy row is enriched on its next real
-- change. Replaying an untouched row must not invent a decision at deployment.
do $extend_fold$
declare f text := pg_get_functiondef('public.detect_field_conflicts(uuid)'::regprocedure);
begin
  f := replace(f,'count(*) FILTER (WHERE r.field_value <> r.best_value)::integer AS conflicting,',
    $projection$count(*) FILTER (WHERE r.field_value <> r.best_value)::integer AS conflicting,
      array_agg(r.id order by r.id) filter (where r.field_value = r.best_value) as agreeing_ids,
      coalesce(array_agg(r.id order by r.id) filter (where r.field_value <> r.best_value),'{}'::uuid[]) as dissenting_ids,$projection$);
  f := replace(f,'supporting_count,conflicting_count,all_values,source_observation_id,as_of_at)',
    'supporting_count,conflicting_count,all_values,source_observation_id,as_of_at,supporting_observation_ids,conflicting_observation_ids)');
  f := replace(f,'supporting, conflicting, all_values, id, v_as_of',
    'supporting, conflicting, all_values, id, v_as_of, agreeing_ids, dissenting_ids');
  f := replace(f,'conflicting_count = EXCLUDED.conflicting_count,',
    $projection$conflicting_count = EXCLUDED.conflicting_count,
      supporting_observation_ids = EXCLUDED.supporting_observation_ids,
      conflicting_observation_ids = EXCLUDED.conflicting_observation_ids,$projection$);
  f := replace(f,'OR vehicle_field_consensus.all_values IS DISTINCT FROM EXCLUDED.all_values',
    $projection$OR vehicle_field_consensus.all_values IS DISTINCT FROM EXCLUDED.all_values
        OR (cardinality(vehicle_field_consensus.supporting_observation_ids) > 0 AND
          (vehicle_field_consensus.supporting_observation_ids,vehicle_field_consensus.conflicting_observation_ids)
          IS DISTINCT FROM (EXCLUDED.supporting_observation_ids,EXCLUDED.conflicting_observation_ids))$projection$);
  execute f;
end $extend_fold$;
comment on column public.vehicle_field_consensus.supporting_observation_ids is
  'Ranked reports agreeing with the winner, including the winner. Legacy rows may lack keys until the next material change. The decision basis retains typed edges.';
comment on column public.vehicle_field_consensus.conflicting_observation_ids is
  'Ranked reports disagreeing with the winner. Legacy rows may lack keys until the next material change. The decision basis retains typed edges.';


-- Install last. The filing checkpoint precedes the a06/a07 landing triggers.
create trigger capture_field_decision after insert or update or delete on public.vehicle_field_consensus
  for each row execute function public.capture_field_decision();
create trigger capture_decision_review after insert or update on public.vehicle_field_evidence
  for each row when (new.verified_by_user is true) execute function public.capture_decision_review();
create trigger withdraw_decision_review after update on public.vehicle_field_evidence
  for each row when (old.verified_by_user is true and new.verified_by_user is not true)
  execute function public.capture_decision_review();
create trigger a02_decision_refiling after update on public.vehicle_images
  for each row when (old.vehicle_id is distinct from new.vehicle_id)
  execute function public.capture_decision_checkpoint();
create trigger a02_decision_checkpoint after insert on public.vehicle_images
  for each row execute function public.capture_decision_checkpoint();
commit;
