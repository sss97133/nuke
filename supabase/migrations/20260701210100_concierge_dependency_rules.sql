-- P1 · the anticipation graph — what a booked need IMPLIES (L'Officiel Concierge).
--
-- decompose() (P2) walks this graph transitively: brief → need-tree. The magic of
-- the concierge is anticipation — thinking of everything before the client asks —
-- and this table IS that knowledge, made queryable.
--
-- SEED DISCIPLINE (FABLE_HANDOFF §5/§6): rows are operator domain knowledge.
-- Philippe seeds them (~20 min), engineering never guesses them. This migration
-- ships the TABLE ONLY. The INSERT shape for the seeding session:
--
--   insert into dependency_rules (trigger_need, implies_need, relation, source, conditions)
--   values ('villa_stay', 'housekeeping',      'requires', 'operator:philippe', '{}'),
--          ('villa_stay', 'transport',         'requires', 'operator:philippe', '{}'),
--          ('villa_stay', 'provisioning',      'requires', 'operator:philippe', '{}'),
--          ('yacht_day',  'provisioning',      'requires', 'operator:philippe', '{}'),
--          ('yacht_day',  'chef',              'suggests', 'operator:philippe', '{}'),
--          ('yacht_day',  'marina_transport',  'requires', 'operator:philippe', '{}');
--   -- (examples from the handoff — Philippe confirms, edits, extends)

create table if not exists public.dependency_rules (
  id uuid primary key default gen_random_uuid(),

  -- L'Officiel tenant row in organizations; null = shared/global rule.
  -- Tenant-zero = an organizations row + a user_observations access record —
  -- never a registry table (locked decision, FABLE_HANDOFF §3).
  tenant_org_id uuid references public.organizations(id),

  trigger_need text not null,        -- 'villa_stay'
  implies_need text not null,        -- 'housekeeping'
  relation text not null default 'requires'
    check (relation in ('requires', 'suggests')),

  -- evaluated by decompose(); e.g. {"min_guests": 8} or {"min_nights": 7}
  conditions jsonb not null default '{}'::jsonb,
  priority int not null default 100,

  source text not null default 'operator',   -- who asserted the rule
  created_by uuid,
  active boolean not null default true,
  created_at timestamptz not null default now(),

  unique nulls not distinct (tenant_org_id, trigger_need, implies_need)
);

create index if not exists dependency_rules_trigger_idx
  on public.dependency_rules (trigger_need) where active;

-- Deny-by-default: decompose() reads via service role; operators write via the
-- seeding session / ingest path.
alter table public.dependency_rules enable row level security;

comment on table public.dependency_rules is
  'Operator-seeded anticipation graph: trigger_need implies implies_need. decompose() computes the transitive closure of a brief over active rules. Content is operator testimony, never engineering guesswork.';
