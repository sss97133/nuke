-- Explain what a person can conclude from work history, agent output and vehicle counts.
-- Compare each prior description under the same lock COMMENT takes. Keep concurrent edits.
-- Revert with supabase/rollbacks/20261230183147_describe_evidence_fields_down.sql.
BEGIN;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog;

DO $descriptions$
DECLARE
  item record;
  relation_name text;
  locked_name text;
  target oid;
  existing text;
  actual_type text;
BEGIN
  FOR item IN
    SELECT * FROM (VALUES
      ('private', 'card_production_scope_reviews', NULL, NULL, 'Reviewed meaning of a cited vehicle_production_data revision. A new or changed source must earn its own admission. The selection never parses source prose to determine applicability.', 'Reviewed meaning of one vehicle_production_data row revision. Changed fields included in card_production_revision require a fresh decision. Source pages can change without altering that digest.'),
      ('private', 'card_production_scope_reviews', 'production_row_id', 'uuid', NULL, 'Source row in vehicle_production_data. Pair with source_revision to distinguish successive reviews of one row.'),
      ('private', 'card_production_scope_reviews', 'source_revision', 'text', NULL, 'Hex SHA-256 of the UTF-8 JSONB array of row ID, make, model, year, total, rarity reason, URL, trim, body and engine, in that order. This binds the reviewed fields only.'),
      ('private', 'card_production_scope_reviews', 'make_id', 'uuid', NULL, 'Canonical make for the reviewed family. The reader requires an active make matching the car and any canonical make already assigned.'),
      ('private', 'card_production_scope_reviews', 'model_key', 'text', NULL, 'Reviewed family label matched against the car''s normalized or raw model. Suffixes require further checks.'),
      ('private', 'card_production_scope_reviews', 'model_year', 'integer', NULL, 'Year key used to find possible matches to the car. period_kind explains the figure''s actual time basis.'),
      ('private', 'card_production_scope_reviews', 'measure', 'text', NULL, 'What the source counted, including production, exports, sales or a milestone. Only production qualifies for a mark.'),
      ('private', 'card_production_scope_reviews', 'period_kind', 'text', NULL, 'Distinguishes model year from calendar year and cumulative counts through a year. Only model_year can qualify.'),
      ('private', 'card_production_scope_reviews', 'geography', 'text', NULL, 'Reported geographic coverage shown with the receipt. Consult geographic_gate for the evidence required of the car.'),
      ('private', 'card_production_scope_reviews', 'geographic_gate', 'text', NULL, 'Assembly gates require a checked VIN plant country. Unresolved US scope and unverified markets block selection. as_reported adds no plant test.'),
      ('private', 'card_production_scope_reviews', 'scope_kind', 'text', NULL, 'Population covered. Among eligible counts, variant outranks body, then model. A required body raises specificity within each group.'),
      ('private', 'card_production_scope_reviews', 'disposition', 'text', NULL, 'A reference keeps the citation available without a mark. An eligible row still has to pass checks against the car and competing counts.'),
      ('private', 'card_production_scope_reviews', 'variant_labels', 'text[]', NULL, 'Accepted identity labels for a variant. At least one car label must be present and all available trim, series and model suffix labels must be covered.'),
      ('private', 'card_production_scope_reviews', 'required_body', 'text', NULL, 'When specified, the car''s normalized body must match this value. A missing body then leaves eligibility unconfirmed.'),
      ('private', 'card_production_scope_reviews', 'uncertainty', 'text', NULL, 'Reviewer wording returned with the count to preserve limits or ambiguity in what the source establishes.'),
      ('private', 'card_production_scope_reviews', 'reviewed_at', 'timestamp with time zone', NULL, 'Time this scope judgment was recorded, independent of publication date and vehicle build year.'),
      ('public', 'actor_capabilities', NULL, NULL, 'Proven capabilities for an actor. NEVER self-reported — derived from component_events evidence chain.', 'Skill summaries for work actors. A hand-entered record can coexist with one evidence_fold row per actor and skill. The fold uses attributed component events, reported work, customer acceptances and inspection findings. Provider profiles distinguish the two origins and leave qualification and licensing unassessed.'),
      ('public', 'actor_capabilities', 'id', 'uuid', NULL, 'Identifies this skill summary. A derived row can be removed and recreated with another ID if supporting evidence disappears and later returns.'),
      ('public', 'actor_capabilities', 'actor_id', 'uuid', NULL, 'Work actor in actors.id credited with the skill. A provider account needs a separate evidenced link to that actor for profile attribution.'),
      ('public', 'actor_capabilities', 'capability_type', 'text', 'The specific capability proven.', 'Skill key used in provider profiles and requirement matching. Read derivation to distinguish a hand-entered skill from one supported by attributed work.'),
      ('public', 'actor_capabilities', 'complexity_tier', 'text', 'Demonstrated complexity: basic, intermediate, advanced, expert, master.', 'For derived skills, the highest mapped tier among positive records, from basic through master. NULL when none carries a tier. Legacy rows require a tier.'),
      ('public', 'actor_capabilities', 'evidence_count', 'integer', 'Number of component_events documenting this capability at this tier.', 'For evidence_fold, the number of supporting basis records across all tiers, equal to direct_count plus corroborating_count. One job can contribute several. Legacy counts lack recorded basis IDs.'),
      ('public', 'actor_capabilities', 'first_demonstrated', 'date', NULL, 'On derived rows, the earliest known date among current supporting records. Earlier undocumented work remains possible.'),
      ('public', 'actor_capabilities', 'last_demonstrated', 'date', NULL, 'On derived rows, the latest known date among current supporting records. A later conflict alone does not advance this date.'),
      ('public', 'actor_capabilities', 'best_outcome_vehicle_id', 'uuid', NULL, 'Optional reference to vehicles.id for an example outcome. Deleting that vehicle clears the reference. The fold selects no example.'),
      ('public', 'actor_capabilities', 'best_outcome_description', 'text', NULL, 'Optional description of the outcome cited for this skill. The fold supplies no outcome narrative or ranking.'),
      ('public', 'actor_capabilities', 'avg_spec_compliance', 'numeric(5,2)', NULL, 'Optional average specification compliance on a 0 to 100 scale. The fold supplies neither a value nor a denominator. NULL means unreported.'),
      ('public', 'actor_capabilities', 'notes', 'text', NULL, 'Public context for this skill. The fold inserts a pointer to the basis records on creation and leaves existing notes unchanged on refresh.'),
      ('public', 'actor_capabilities', 'created_at', 'timestamp with time zone', NULL, 'When this summary row was inserted. The work supporting it can predate the row.'),
      ('public', 'actor_capabilities', 'updated_at', 'timestamp with time zone', NULL, 'Row update time maintained by the update trigger. Recomputing unchanged evidence can advance it.'),
      ('public', 'actor_capabilities', 'direct_count', 'integer', NULL, 'Supporting records from customer-accepted completions, accepted inspectors'' signed findings or performed specifications submitted through an evidenced actor link.'),
      ('public', 'actor_capabilities', 'corroborating_count', 'integer', NULL, 'Supporting records from attributed component events or performed specifications lacking direct submitter attribution. Excludes conflicts.'),
      ('public', 'actor_capabilities', 'against_count', 'integer', NULL, 'Requested specifications that conflict with reported work for this skill. Shown as a caution without subtracting from support or deciding fault.'),
      ('public', 'actor_capabilities', 'folded_at', 'timestamp with time zone', NULL, 'Time captured at the start of the actor recomputation that supplied this summary and its basis. Legacy rows need no fold timestamp.'),
      ('public', 'actor_capability_basis', NULL, NULL, 'Basis ids behind each evidence_fold actor_capabilities row (capability_fold_actor rewrites an actor''s rows). Service-only: basis ids can name private jobs.', 'Service-only evidence for or against crediting a skill to an actor. capability_fold_actor replaces that actor''s records. A conflict can exist without a positive skill summary. Source identifiers can refer to private jobs.'),
      ('public', 'actor_capability_basis', 'actor_id', 'uuid', NULL, 'Actor in actors.id whose work attribution is being evaluated. One recomputation replaces all basis records for this actor.'),
      ('public', 'actor_capability_basis', 'capability_type', 'text', NULL, 'Skill supported or challenged by this source. Join with actor_id to the derived skill summary when one exists.'),
      ('public', 'actor_capability_basis', 'basis_kind', 'text', NULL, 'Selects the source behind basis_id and the rule used to interpret it. A single work order can contribute several kinds of evidence.'),
      ('public', 'actor_capability_basis', 'basis_id', 'uuid', NULL, 'Source UUID from component_events, work_order_completion_acceptances or the signed findings in vehicle_observations. Both specification kinds use work_order_resource_specifications.id, pointing to the performed record for support or the requested record for conflict.'),
      ('public', 'actor_capability_basis', 'direction', 'text', NULL, 'A value of for contributes support. A value of against flags a requested specification conflicting with reported work on the same line and is counted separately.'),
      ('public', 'actor_capability_basis', 'strength', 'text', NULL, 'Attribution class. Direct requires linked signer or submitter evidence. Corroborating includes component attribution, other performed reports and conflicts. Read direction separately.'),
      ('public', 'actor_capability_basis', 'work_order_id', 'uuid', NULL, 'Optional originating work order for service review. Several records and several skills can trace to the same job.'),
      ('public', 'actor_capability_basis', 'line_item_id', 'uuid', NULL, 'Specification line or first work order line by ID linked to a component event. Job-level acceptance and inspection evidence leave this empty.'),
      ('public', 'actor_capability_basis', 'demonstrated_on', 'date', NULL, 'Event date, falling back for specifications to the performed observation day. A conflict uses that same performed date. Acceptances use signature day and findings use observation day. Timestamps are read in UTC.'),
      ('public', 'actor_capability_basis', 'complexity_tier', 'text', NULL, 'Optional tier supplied by the process or operation rule. Findings and conflicts carry no tier. Only support contributes to the summary tier.'),
      ('public', 'actor_capability_basis', 'reason', 'text', NULL, 'Explanation generated by the attribution rule. For a conflict it compares the requested and reported material and process keys.'),
      ('public', 'actor_capability_basis', 'folded_at', 'timestamp with time zone', NULL, 'Time assigned across the actor''s replacement batch, shared with the resulting skill summaries. It can change without new work.'),
      ('public', 'agent_configs', NULL, NULL, 'Configuration for autonomous agents that run extraction/monitoring without manual intervention', 'Named dispatch settings for trigger_agent_execution. An enabled row can be called. Check scheduling, actual runs and outcomes separately.'),
      ('public', 'agent_configs', 'id', 'uuid', NULL, 'Configuration row key. Dispatch looks up the unique agent name.'),
      ('public', 'agent_configs', 'agent_name', 'text', NULL, 'Unique selector passed to trigger_agent_execution to find the enabled configuration.'),
      ('public', 'agent_configs', 'agent_type', 'text', NULL, 'Dispatch type read by trigger_agent_execution when preparing the HTTP request.'),
      ('public', 'agent_configs', 'is_active', 'boolean', NULL, 'Only true permits lookup for dispatch by trigger_agent_execution. A running schedule requires separate evidence.'),
      ('public', 'agent_configs', 'schedule_cron', 'text', NULL, 'Declared cron expression. The dispatch routine computes next_run_at independently of this field.'),
      ('public', 'agent_configs', 'config_json', 'jsonb', NULL, 'Configuration supplied to the dispatch request. Its structure depends on the agent.'),
      ('public', 'agent_configs', 'last_run_at', 'timestamp with time zone', NULL, 'Time trigger_agent_execution recorded a dispatch attempt. Completion requires separate evidence.'),
      ('public', 'agent_configs', 'next_run_at', 'timestamp with time zone', NULL, 'Dispatch routine sets this four hours after last_run_at, independent of schedule_cron.'),
      ('public', 'agent_configs', 'success_count', 'integer', NULL, 'Stored success counter. The dispatch routine leaves it unchanged and no increment path was verified.'),
      ('public', 'agent_configs', 'failure_count', 'integer', NULL, 'Stored failure counter. Zero can also mean no failures were recorded.'),
      ('public', 'agent_configs', 'created_at', 'timestamp with time zone', NULL, 'Configuration insertion time by default, independent of the first dispatch.'),
      ('public', 'agent_configs', 'updated_at', 'timestamp with time zone', NULL, 'Writer-maintained configuration timestamp. Dispatch can change the run stamps without refreshing this field.'),
      ('public', 'agent_messages', NULL, NULL, 'Inter-agent email inbox. Agents check on startup, send via agent-email edge function.', 'Recipient copies routed by agent-email. A role inbox can mark a copy read on fetch. External delivery, acknowledgment and action each need separate evidence.'),
      ('public', 'agent_messages', 'id', 'uuid', NULL, 'Key of one recipient copy. A broadcast produces separate message IDs.'),
      ('public', 'agent_messages', 'thread_id', 'uuid', NULL, 'Thread grouping key copied from a parent reply. agent-email explicitly inserts null for a new conversation, overriding the UUID default.'),
      ('public', 'agent_messages', 'reply_to_id', 'uuid', NULL, 'Optional parent message ID. The direct reply link can survive a missing thread key.'),
      ('public', 'agent_messages', 'from_role', 'text', NULL, 'Sender role supplied to agent-email for display and routing. A role label alone cannot verify the sender.'),
      ('public', 'agent_messages', 'to_role', 'text', NULL, 'Inbox role for this copy. A broadcast expands into recipients before insertion.'),
      ('public', 'agent_messages', 'from_email', 'text', NULL, 'Sender address derived from the role mapping or fallback for email display and replies.'),
      ('public', 'agent_messages', 'to_email', 'text', NULL, 'Recipient address resolved at insertion, when available. Internal routing uses to_role.'),
      ('public', 'agent_messages', 'subject', 'text', NULL, 'Subject displayed in the inbox and passed to the outbound gate for eligible founder mail.'),
      ('public', 'agent_messages', 'body', 'text', NULL, 'Private message text stored for the recipient and used for the outbound copy when applicable.'),
      ('public', 'agent_messages', 'sent_via', 'text', NULL, 'Route selected before sending. A resend label can remain on a message held by the outbound gate.'),
      ('public', 'agent_messages', 'resend_id', 'text', NULL, 'Optional ID returned by sendOutbound and saved after insertion. Delivery requires separate confirmation.'),
      ('public', 'agent_messages', 'created_at', 'timestamp with time zone', NULL, 'When this recipient copy entered the inbox, independent of external delivery.'),
      ('public', 'agent_messages', 'read_at', 'timestamp with time zone', NULL, 'When the copy was marked read. Inbox fetch marks returned rows by default, even without a reply.'),
      ('public', 'agent_messages', 'metadata', 'jsonb', NULL, 'Optional per-copy JSON. The agent-email insert leaves the default empty object in place.'),
      ('public', 'agent_registrations', NULL, NULL, NULL, 'One external agent registration with its declared coverage, review tier and observation source. Account connections use api_keys.agent_registration_id and the key owner. Registration alone grants no account ownership.'),
      ('public', 'agent_registrations', 'id', 'text', NULL, 'Text registration ID generated with an ag_ prefix by api-v1-agent-register. Linked keys point here through agent_registration_id.'),
      ('public', 'agent_registrations', 'name', 'text', NULL, 'Unique name supplied at registration. Use the registration ID for key joins.'),
      ('public', 'agent_registrations', 'description', 'text', NULL, 'Optional self-description supplied by the registering agent.'),
      ('public', 'agent_registrations', 'platform', 'text', NULL, 'Agent-reported hosting platform or runtime. No independent platform verification is recorded here.'),
      ('public', 'agent_registrations', 'model_identifier', 'text', NULL, 'Model identifier supplied by the registrant. Individual submissions can require separate model attribution.'),
      ('public', 'agent_registrations', 'version', 'text', NULL, 'Agent-reported version at registration. It does not track deployment changes automatically.'),
      ('public', 'agent_registrations', 'capabilities', 'text[]', NULL, 'Declared capabilities shown by the metrics endpoint. Access rights depend on key scopes.'),
      ('public', 'agent_registrations', 'makes_covered', 'text[]', NULL, 'Vehicle makes the registrant says it covers. Null leaves coverage unspecified.'),
      ('public', 'agent_registrations', 'regions_covered', 'text[]', NULL, 'Registrant-declared geographic coverage. This field cannot establish actual regional submissions.'),
      ('public', 'agent_registrations', 'contact_url', 'text', NULL, 'Optional contact link supplied by the registrant. Ownership remains unverified here.'),
      ('public', 'agent_registrations', 'webhook_url', 'text', NULL, 'Optional callback destination supplied at registration. Its presence does not establish a successful subscription.'),
      ('public', 'agent_registrations', 'trust_tier', 'integer', NULL, 'Tier constrained to 1 through 3. New agents start at 1. review-agent-submissions uses the tier to restore rate limits.'),
      ('public', 'agent_registrations', 'status', 'text', NULL, 'Registration lifecycle state. Allowed values are active, suspended, disabled and pending_review. Check the linked key separately.'),
      ('public', 'agent_registrations', 'observation_source_id', 'uuid', NULL, 'Source record created for attribution of this agent''s submissions in observation_sources.'),
      ('public', 'agent_registrations', 'api_key_id', 'uuid', NULL, 'Optional back-link set after key creation. Older rows may be unvalidated. Account readers join from api_keys.agent_registration_id.'),
      ('public', 'agent_registrations', 'registered_from_ip', 'text', NULL, 'Private client IP recorded during registration. Shared addresses cannot establish identity.'),
      ('public', 'agent_registrations', 'registered_at', 'timestamp with time zone', NULL, 'When the registration was recorded, independent of the first submission or owner connection.'),
      ('public', 'agent_registrations', 'last_seen_at', 'timestamp with time zone', NULL, 'Contact time refreshed by metrics reads and heartbeats. A recent contact can occur without a new observation.'),
      ('public', 'agent_registrations', 'updated_at', 'timestamp with time zone', NULL, 'Registration edit timestamp defaulting to insertion time. Metrics heartbeats update last_seen_at separately.'),
      ('public', 'agent_registry', NULL, NULL, NULL, 'Catalog of agent roles referenced by agent_tasks.agent_type. The role describes intended work and a prompt template. It cannot establish a running worker, task acceptance or permission to act.'),
      ('public', 'agent_registry', 'id', 'text', NULL, 'Stable role key referenced by agent_tasks.agent_type. The SQL claimant supplies a matching type for role-specific work.'),
      ('public', 'agent_registry', 'name', 'text', NULL, 'Role display name. ContractTransparency can compare this label to the curator name without an identity link.'),
      ('public', 'agent_registry', 'focus', 'text', NULL, 'Description of the work the role is intended to handle.'),
      ('public', 'agent_registry', 'capabilities', 'text[]', NULL, 'Declared skills for the role. claim_next_task does not check these labels before assignment.'),
      ('public', 'agent_registry', 'prompt_template', 'text', NULL, 'Suggested role instructions. nuke-spawn loads a role-specific CLAUDE.md when available and does not read this template.'),
      ('public', 'agent_registry', 'created_at', 'timestamp with time zone', NULL, 'When the role was first recorded, independent of any worker start.'),
      ('public', 'agent_registry', 'platform', 'text', NULL, 'Optional platform label attached to the role. Runtime platform requires separate verification.'),
      ('public', 'agent_registry', 'is_external', 'boolean', NULL, 'Descriptive external-role flag. A matching external registration must be established independently.'),
      ('public', 'agent_registry', 'status', 'text', NULL, 'Role status label defaulting to active. The SQL task claim path does not check this field.'),
      ('public', 'agent_registry', 'updated_at', 'timestamp with time zone', NULL, 'Writer-maintained role edit time. The seed upsert can refresh role text without changing this timestamp.'),
      ('public', 'agent_registry', 'owner_user_id', 'uuid', NULL, 'Optional owner UUID with no user foreign key here. Confirm ownership independently.'),
      ('public', 'agent_registry', 'trust_level', 'text', NULL, 'Descriptive trust label defaulting to unverified. External submission review uses agent_registrations.trust_tier separately.'),
      ('public', 'agent_registry', 'model_identifier', 'text', NULL, 'Optional model label for this role. Actual model use requires run evidence.'),
      ('public', 'agent_registry', 'version', 'text', NULL, 'Optional version label on the role. No deployment is inferred from this value.'),
      ('public', 'agent_rule_evaluations', NULL, NULL, NULL, 'One recorded holdout evaluation with optional contributor, field family and scoring granularity. Compare scores only within a matching holdout and criterion. These measurements convey no permission to accept a claim.'),
      ('public', 'agent_rule_evaluations', 'id', 'bigint', NULL, 'Sequence-backed key for an evaluation record. Use evaluated_at to determine when scoring occurred.'),
      ('public', 'agent_rule_evaluations', 'contributor_id', 'uuid', NULL, 'Optional link to the contributor associated with this score. Deleting that contributor cascades to its linked evaluations.'),
      ('public', 'agent_rule_evaluations', 'holdout_definition', 'text', NULL, 'Recorded description of the held-out cases. Missing text leaves the evaluation population unspecified.'),
      ('public', 'agent_rule_evaluations', 'family', 'text', NULL, 'Field family under evaluation, linked to field_families.family when present.'),
      ('public', 'agent_rule_evaluations', 'n', 'integer', NULL, 'Recorded size of the evaluated sample. A missing or nonpositive denominator cannot support a hit rate.'),
      ('public', 'agent_rule_evaluations', 'hits', 'integer', NULL, 'Cases counted as hits under the recorded criterion. Verify the count falls between zero and n before reuse.'),
      ('public', 'agent_rule_evaluations', 'precision_level', 'text', NULL, 'Scoring granularity when provided. Day, month and event measure different matches.'),
      ('public', 'agent_rule_evaluations', 'evaluated_at', 'timestamp with time zone', NULL, 'Recorded evaluation time, defaulting to insertion time. Source event dates are separate.'),
      ('public', 'agent_rule_evaluations', 'measured_precision', 'numeric', NULL, 'Recorded precision. Check the score against hits divided by a positive n at the same granularity. No generated formula enforces this relationship.'),
      ('public', 'agent_tasks', NULL, NULL, 'Agent task queue: one row per task with type, status, priority, claim and result (grain: one task). Writer: SQL claim_next_task; scripts nuke-spawn.mjs, otto-spawn.mjs, ralph-spawn.mjs. Rows 2026-01-31 .. 2026-07-19.', 'One task with a requested role, priority, claim and reported result. claim_next_task checks known prerequisites. A direct claim by nuke-spawn can bypass that check. Work outside this queue needs separate evidence.'),
      ('public', 'agent_tasks', 'id', 'uuid', NULL, 'Task UUID referenced by agent_context.task_id and usable in other tasks'' dependency lists.'),
      ('public', 'agent_tasks', 'title', 'text', NULL, 'Short task label supplied to the worker in the nuke-spawn prompt.'),
      ('public', 'agent_tasks', 'description', 'text', NULL, 'Optional instructions included with the title when nuke-spawn prepares the task.'),
      ('public', 'agent_tasks', 'agent_type', 'text', NULL, 'Target role ID in agent_registry. claim_next_task also considers untyped work for any requested type.'),
      ('public', 'agent_tasks', 'status', 'text', NULL, 'Queue state. Pending, claimed, in_progress, completed, failed and blocked are allowed. Completion is a recorded claim requiring outcome evidence.'),
      ('public', 'agent_tasks', 'priority', 'integer', NULL, 'Higher numeric values are selected first. SQL breaks ties by oldest creation time. The suggested 1 to 100 range is unenforced.'),
      ('public', 'agent_tasks', 'claimed_by', 'text', NULL, 'Session label recorded by the claimant. It does not authenticate a worker or identify the task owner.'),
      ('public', 'agent_tasks', 'claimed_at', 'timestamp with time zone', NULL, 'When the task was reserved. The launcher can record this before the worker starts.'),
      ('public', 'agent_tasks', 'started_at', 'timestamp with time zone', NULL, 'Reported start time. nuke-spawn sets it while claiming the task, before launching the worker.'),
      ('public', 'agent_tasks', 'completed_at', 'timestamp with time zone', NULL, 'Writer-reported completion time. Verify the result and intended effect separately.'),
      ('public', 'agent_tasks', 'result', 'jsonb', NULL, 'Worker-supplied result JSON. nuke-spawn requests a summary, but the queue enforces no evidence format.'),
      ('public', 'agent_tasks', 'error', 'text', NULL, 'Optional failure detail supplied by the worker or launcher. Absence does not imply success.'),
      ('public', 'agent_tasks', 'depends_on', 'uuid[]', NULL, 'Prerequisite UUIDs. claim_next_task checks matched unfinished rows. Missing IDs and direct nuke-spawn claims bypass that check.'),
      ('public', 'agent_tasks', 'metadata', 'jsonb', NULL, 'Additional task context supplied by writers. The SQL claim routine does not use it to determine eligibility.'),
      ('public', 'agent_tasks', 'created_at', 'timestamp with time zone', NULL, 'Time queued, used by claim_next_task to prefer older tasks at equal priority.'),
      ('public', 'agent_tasks', 'updated_at', 'timestamp with time zone', NULL, 'Writer-maintained edit time refreshed by claim_next_task. Direct launcher updates can leave this timestamp unchanged.'),
      ('public', 'agent_vehicle_fact_folds', 'vehicle_id', 'uuid', NULL, 'One latest rebuild record per car, including a checked car with no matching agent_vehicle_facts groups.'),
      ('public', 'agent_vehicle_facts', 'vehicle_id', 'uuid', NULL, 'Car whose eligible observations were grouped. One car can have several platform, model and filer groups.'),
      ('public', 'agent_vehicle_facts', 'agent', 'text', NULL, 'Assistant platform key resolved from a connected submission, then from the recorded model, falling back to other. It conveys no user authority.'),
      ('public', 'agent_vehicle_facts', 'facts', 'integer', NULL, 'Number of eligible observation rows in this group at the last rebuild. Several rows can describe one event.'),
      ('public', 'agent_vehicle_facts', 'first_at', 'timestamp with time zone', NULL, 'Earliest ingestion time among qualifying rows in this group. The underlying event may have occurred earlier.'),
      ('public', 'agent_vehicle_facts', 'newest_at', 'timestamp with time zone', NULL, 'Most recent ingestion time among qualifying rows in this group. Check folded_at separately for refresh time.'),
      ('public', 'agent_work_surface_syncs', 'id', 'bigint', NULL, 'Identifies a reload receipt. Use synced_at to judge its age.'),
      ('public', 'agent_work_surface_syncs', 'synced_at', 'timestamp with time zone', NULL, 'Database time of the reload. The overlap views use the latest receipt to test freshness.'),
      ('public', 'agent_work_surface_syncs', 'open_prs', 'integer', NULL, 'Open pull request count supplied by the caller. A single pull request can account for many file rows.'),
      ('public', 'agent_work_surface_syncs', 'rows', 'integer', NULL, 'File and pull request pairs inserted by this reload, after deduplication.'),
      ('public', 'agent_work_surface_syncs', 'run_ref', 'text', NULL, 'Caller-supplied reference for tracing the reload to a run when available. It carries no guarantee of future refreshes.'),
      ('public', 'agent_work_surfaces', 'pr_number', 'integer', NULL, 'Repository pull request number. Paired with a file path to identify one changed file in the snapshot.'),
      ('public', 'agent_work_surfaces', 'branch', 'text', NULL, 'Source branch of the pull request at observation time. Branch names can be reused.'),
      ('public', 'agent_work_surfaces', 'base_branch', 'text', NULL, 'Target branch at observation time. A target other than main can connect this change to a preceding pull request.'),
      ('public', 'agent_work_surfaces', 'agent', 'text', NULL, 'Agent inferred from contributor, trailer or branch signals. Null means no recognized agent. This label cannot authenticate a person.'),
      ('public', 'agent_work_surfaces', 'is_draft', 'boolean', NULL, 'Draft flag supplied for the pull request, defaulting to false. Check live review and merge status separately.'),
      ('public', 'agent_work_surfaces', 'pr_updated_at', 'timestamp with time zone', NULL, 'Last pull request update reported by GitHub. Discussion and metadata changes can also move this timestamp.'),
      ('public', 'agent_work_surfaces', 'observed_at', 'timestamp with time zone', NULL, 'Database time this file and pull request pair entered the snapshot. Check agent_work_surface_syncs before treating it as current.'),
      ('public', 'capability_evidence_map', 'kind', 'text', NULL, 'Selects the lookup rule for source_key. Process, component and task rules classify work. Requirement template and keyword rules identify skills sought.'),
      ('public', 'capability_evidence_map', 'source_key', 'text', NULL, 'Unique within kind. Process and component rules use dotted or underscored prefixes, task rules use a task alone or task:system, and requirement rules pair a template slug or phrase with a skill after a colon.'),
      ('public', 'capability_evidence_map', 'system_key', 'text', NULL, 'System assigned by a component_system rule, used with task type to look up a more specific task_system rule. Empty for other kinds.'),
      ('public', 'capability_evidence_map', 'capability_type', 'text', NULL, 'Skill returned by the rule. A component_system row can leave this empty to classify a system without assigning a default skill.'),
      ('public', 'capability_evidence_map', 'complexity_tier', 'text', NULL, 'Optional complexity assigned to evidence matched by this rule. An empty tier contributes no level to the actor''s summary.'),
      ('public', 'capability_evidence_map', 'note', 'text', NULL, 'Optional explanation of the mapping. Matching uses the keys, and the required source and rationale live in citation.'),
      ('public', 'card_production_rarity_scale', 'tier', 'text', NULL, 'Tier key shared with the card palette. Here it labels a production interval independently of foil assignment.'),
      ('public', 'card_production_rarity_scale', 'production_range', 'int8range', NULL, 'Nonempty interval of positive unit counts. Integer ranges include the lower bound and exclude any finite upper bound. Intervals cannot overlap.'),
      ('public', 'card_production_rarity_scale', 'mark_key', 'text', NULL, 'Unique rendering key for the production mark attached to this tier.'),
      ('public', 'card_production_rarity_scale', 'mark_description', 'text', NULL, 'Human description of the mark''s appearance. Use production_range for the numeric rule.'),
      ('public', 'library_career_map_builds', 'user_id', 'uuid', NULL, 'Account whose private photo map was rebuilt. The next build for this auth.users ID replaces this row.'),
      ('public', 'library_career_map_builds', 'built_at', 'timestamp with time zone', NULL, 'Transaction start time recorded by library_career_map_build. Freshness depends on the inventory it read.'),
      ('public', 'library_career_map_builds', 'rules', 'jsonb', NULL, 'Snapshot of platform_config.library_career_map used for this build. The map reader reuses its date cutoff, gap and attachment windows.'),
      ('public', 'library_career_map_builds', 'inventory', 'jsonb', NULL, 'Input counts, excluded dates, run IDs and last-seen times from library_inventory. Refresh compares newest_last_seen_at to the latest observation.'),
      ('public', 'library_career_map_builds', 'places', 'integer', NULL, 'Count of active library_places for this account after grouping cells. Retired places are excluded.'),
      ('public', 'library_career_map_builds', 'cells', 'integer', NULL, 'Number of distinct coarse coordinate pairs with eligible dated inventory in this build. Several cells can belong to one place.'),
      ('public', 'library_career_map_builds', 'duration_ms', 'integer', NULL, 'Elapsed milliseconds from entry to the build record write, including any wait for the account lock.'),
      ('public', 'library_inventory_census', 'id', 'bigint', NULL, 'Identity of one source report. For image reports from the same origin with equal finish times, coverage takes the greatest ID.'),
      ('public', 'library_inventory_census', 'user_id', 'uuid', NULL, 'Account whose library the source counted. Signed-in readers and direct inserts are restricted to their own auth.users ID.'),
      ('public', 'library_inventory_census', 'run_id', 'uuid', NULL, 'Enumeration ID from the producer. The recording functions ignore a retry with the same account, run, origin and media type.'),
      ('public', 'library_inventory_census', 'origin_source', 'text', NULL, 'Library label such as ios_photokit or mac_photos. Coverage selects one latest image report per origin and allows for overlapping libraries.'),
      ('public', 'library_inventory_census', 'origin_device_id', 'text', NULL, 'Optional device label supplied with this count. Devices sharing an origin compete for the same latest report.'),
      ('public', 'library_inventory_census', 'origin_scope', 'text', NULL, 'Access reported as full or limited. The recorder defaults omission to full. A limited latest report suppresses the coverage percentage.'),
      ('public', 'library_inventory_census', 'media_type', 'text', NULL, 'Kind of media counted in this report. capture_library_coverage_v1 uses only image, the default.'),
      ('public', 'library_inventory_census', 'total_count', 'integer', NULL, 'Assets the source could enumerate in this scope. The recorder checks that monthly counts plus undated_count equal this total.'),
      ('public', 'library_inventory_census', 'month_counts', 'jsonb', NULL, 'Counts by asset creation month in month_tz, keyed YYYY-MM. Coverage uses the largest count per month across latest origins.'),
      ('public', 'library_inventory_census', 'undated_count', 'integer', NULL, 'Assets counted in the total without a creation month. Coverage keeps these in a separate undated bucket.'),
      ('public', 'library_inventory_census', 'month_tz', 'text', NULL, 'Source time zone used to assign creation months. The recorder defaults to America/Los_Angeles. Coverage reads the supplied buckets as given.'),
      ('public', 'library_inventory_census', 'started_at', 'timestamp with time zone', NULL, 'Optional time the producer began enumerating this library.'),
      ('public', 'library_inventory_census', 'finished_at', 'timestamp with time zone', NULL, 'Producer''s enumeration finish time. It determines the latest report per origin and the age of the oldest contributing report.'),
      ('public', 'library_inventory_census', 'recorded_at', 'timestamp with time zone', NULL, 'Database transaction time by default when the report arrived. A delayed insert can describe an older enumeration.'),
      ('public', 'library_inventory_census', 'producer', 'text', NULL, 'App build or script version the source reports for this enumeration, to trace changes in counting behavior.'),
      ('public', 'library_place_cells', 'user_id', 'uuid', NULL, 'Owner of this private map. The account and both coarse coordinates identify one cell in the latest build.'),
      ('public', 'library_place_cells', 'cell_lat', 'numeric(6,2)', NULL, 'Latitude in degrees at 0.01-degree precision from library_inventory.loc_lat_coarse. Matched with longitude inside the account.'),
      ('public', 'library_place_cells', 'cell_lon', 'numeric(7,2)', NULL, 'Longitude in degrees at 0.01-degree precision from library_inventory.loc_lon_coarse. Each degree shifts the solar-day calculation by 240 seconds.'),
      ('public', 'library_place_cells', 'place_id', 'uuid', NULL, 'Current library_places ID assigned to this cell by the build. Its seed can be a different cell, and membership can change on rebuild.'),
      ('public', 'library_place_cells', 'photos', 'integer', NULL, 'Located inventory rows in this cell dated on or after the configured cutoff. This count weights the place center.'),
      ('public', 'library_place_cells', 'days', 'integer', NULL, 'Distinct photo dates in this cell after shifting UTC by longitude. Recount distinct dates across a place because cells can share a day.'),
      ('public', 'library_place_names', 'id', 'uuid', NULL, 'Identity of one naming decision. The map cites this ID in name_rows so a later correction can supersede the exact label.'),
      ('public', 'library_place_names', 'name', 'text', NULL, 'Private label the owner supplied for a map place. The recorder normalizes whitespace and accepts 1–80 characters. Blank input withdraws the label.'),
      ('public', 'library_place_names', 'said_at', 'timestamp with time zone', NULL, 'Server time the owner recorded this label. The map prefers a direct place match, then the newest statement within that priority.'),
      ('public', 'organization_contributors', NULL, NULL, 'Like vehicle_contributors: tracks all users who contribute to an org profile', 'Contributor roles and join requests for organizations. An affiliation may identify a user or an agent. Membership checks depend on status and role. Business ownership and limited standing to offer as a verified claimant have separate records.'),
      ('public', 'organization_contributors', 'id', 'uuid', NULL, 'Identifier of the affiliation row targeted by role and status updates. One account can have separate affiliations at different organizations.'),
      ('public', 'organization_contributors', 'organization_id', 'uuid', NULL, 'Organization in organizations.id where the role applies. Deleting the organization removes its contributor rows.'),
      ('public', 'organization_contributors', 'user_id', 'uuid', NULL, 'Optional auth.users account for the affiliation. Each identified account has at most one row per organization. An agent identifier is required if the account is absent.'),
      ('public', 'organization_contributors', 'role', 'text', NULL, 'Contributor role at this organization. A pending role can describe a request. The self-update policy requires the existing role to remain unchanged.'),
      ('public', 'organization_contributors', 'end_date', 'date', NULL, 'Recorded end of this role. The web vehicle access check uses it to test current tenure or overlap with the organization''s vehicle dates. Empty leaves the upper bound open.'),
      ('public', 'organization_contributors', 'status', 'text', NULL, 'Affiliation state of pending, active or inactive. The default is active, but self-requests and new contractor entries begin pending. The career map treats NULL as active while vehicle access checks require active explicitly.'),
      ('public', 'organization_contributors', 'contribution_count', 'integer', NULL, 'Stored contribution tally. Each contractor work insert starts it at one or increments the existing count without changing the existing role or status.'),
      ('public', 'organization_contributors', 'notes', 'text', NULL, 'Optional text about this affiliation. The contributor read policy permits public reads, so private verification material belongs elsewhere.'),
      ('public', 'organization_contributors', 'created_at', 'timestamp with time zone', NULL, 'Time the affiliation row was created. It can differ from both the start of the role and the first work performed.'),
      ('public', 'organization_contributors', 'updated_at', 'timestamp with time zone', NULL, 'Writer-maintained update time. The contractor count update sets it explicitly. There is no general timestamp trigger on this table.'),
      ('public', 'organization_contributors', 'agent_id', 'text', NULL, 'Text identifier for an agent contributor. No foreign key binds it to a user or work actor. A row can also carry user_id.'),
      ('public', 'organization_contributors', 'actor_type', 'text', NULL, 'Contributor category, user or agent, defaulting to user. The database does not require the category to agree with the populated identifier.'),
      ('public', 'organization_contributors', 'verification_method', 'text', 'How the role was established: self_claimed|owner_approval|proof_of_work|document. Default self_claimed (unverified). See engineering-manual/20 §7.', 'Recorded basis for the role. New values are limited to self_claimed (the unverified default), owner_approval, proof_of_work, document or domain_email. Current business claims use organization_verified_claimants separately.'),
      ('public', 'organization_contributors', 'verified_at', 'timestamp with time zone', NULL, 'Recorded verification time for the role, if supplied. Pending self-requests leave it empty. It does not determine membership status.'),
      ('public', 'organization_contributors', 'claim_evidence', 'jsonb', NULL, 'Optional claim details retained on an affiliation. Document and domain claims carrying a method were moved to organization_verified_claimants, where current business claims are recorded.'),
      ('public', 'vehicle_production_data', NULL, NULL, 'Production numbers and rarity by make, model, year, body, trim and engine option (grain: one production configuration). Created by 20250117000001_vehicle_production_data; read by compute-vehicle-valuation. Rows 2025-11-09 .. 2026-06-23.', 'Reported vehicle counts and valuation inputs by make, model, year and optional configuration. Nullable qualifiers allow several rows for a family. Consult card_production_scope_reviews for the measure, period and applicability of each cited revision.'),
      ('public', 'vehicle_production_data', 'id', 'uuid', NULL, 'Identifies one source row across edits. Pair with the current source revision to find its card review.'),
      ('public', 'vehicle_production_data', 'make', 'text', NULL, 'Make label on the reported figure. The card reader checks the car against the active canonical make in the review.'),
      ('public', 'vehicle_production_data', 'model', 'text', NULL, 'Model wording for this figure. It may name a family or include a variant. Consult the review before matching a car.'),
      ('public', 'vehicle_production_data', 'year', 'integer', NULL, 'Year associated with the count. Check period_kind for model year, calendar year or cumulative cutoff.'),
      ('public', 'vehicle_production_data', 'body_style', 'text', NULL, 'Body qualifier recorded for the count. A missing qualifier leaves body coverage unspecified.'),
      ('public', 'vehicle_production_data', 'trim_level', 'text', NULL, 'Reported trim qualifier included in the revision. The review defines which variant labels can match.'),
      ('public', 'vehicle_production_data', 'engine_option', 'text', NULL, 'Engine qualifier carried in the revision. By itself it cannot establish the engine fitted to an individual car.'),
      ('public', 'vehicle_production_data', 'total_produced', 'integer', NULL, 'Reported units for this row. Check the reviewed measure and period before using as production. Sales, exports and cumulative milestones also occur.'),
      ('public', 'vehicle_production_data', 'us_production', 'integer', NULL, 'US quantity as recorded. Check the source to distinguish assembly location from destination or sales market.'),
      ('public', 'vehicle_production_data', 'canadian_production', 'integer', NULL, 'Canada quantity as recorded. Confirm the geographic basis and whether it is already included in the total.'),
      ('public', 'vehicle_production_data', 'mexican_production', 'integer', NULL, 'Mexico quantity as recorded. Confirm the geographic basis before comparing it with plant or market counts.'),
      ('public', 'vehicle_production_data', 'export_production', 'integer', NULL, 'Reported exports. Destinations can overlap country figures and exports can already be included in total production.'),
      ('public', 'vehicle_production_data', 'rarity_level', 'text', NULL, 'Stored rarity category used in valuation. Card rarity is assigned separately from a selected production count.'),
      ('public', 'vehicle_production_data', 'rarity_reason', 'text', NULL, 'Source or editorial wording about rarity and coverage. Changing this text changes the revision reviewed for cards.'),
      ('public', 'vehicle_production_data', 'msrp', 'numeric(10,2)', NULL, 'Recorded suggested retail price. Check source, model configuration and currency before comparing prices.'),
      ('public', 'vehicle_production_data', 'current_market_value_low', 'numeric(10,2)', NULL, 'Lower estimate of market value. No dedicated currency or valuation date accompanies this bound.'),
      ('public', 'vehicle_production_data', 'current_market_value_high', 'numeric(10,2)', NULL, 'Upper estimate of market value. Treat it as an estimate until independently supported by dated transactions.'),
      ('public', 'vehicle_production_data', 'collector_demand_score', 'integer', NULL, 'Optional demand rating from 1 to 10 used by valuation. It does not measure a number of buyers or sales.'),
      ('public', 'vehicle_production_data', 'data_source', 'text', NULL, 'Attribution label for the figure. The revision check covers source_url and scope wording separately and omits this label.'),
      ('public', 'vehicle_production_data', 'source_url', 'text', NULL, 'Citation locator required for card evidence. A URL change invalidates the prior review. Content at the same URL can change independently.'),
      ('public', 'vehicle_production_data', 'last_updated', 'timestamp with time zone', NULL, 'Recorded refresh time, defaulting to insertion time. Check the underlying publication for the period covered.'),
      ('public', 'vehicle_production_data', 'verified_by', 'text', NULL, 'Text credit for a verification step. It can name a census batch and carries no account or permission guarantee.'),
      ('public', 'vehicle_production_data', 'verification_date', 'timestamp with time zone', NULL, 'Time recorded for verification of this entry. Card applicability has its own reviewed_at time.'),
      ('public', 'vehicle_production_data', 'created_at', 'timestamp with time zone', NULL, 'When this row was created in Nuke. The build period belongs to the source.'),
      ('public', 'vehicle_production_data', 'updated_at', 'timestamp with time zone', NULL, 'Row maintenance timestamp, initially the transaction time. Its default alone cannot track subsequent edits.'),
      ('public', 'vehicle_production_data', 'quarantined', 'boolean', NULL, 'True excludes this row from card evidence. Check each direct reader separately before assuming the row is withheld everywhere.'),
      ('public', 'vehicle_production_data', 'quarantine_reason', 'text', NULL, 'Explanation for holding the row back. The card exclusion is controlled by quarantined.'),
      ('public', 'work_session_capture_sources', 'source', 'text', NULL, 'Exact vehicle_images.source label eligible for work-day inference. The frame still needs a camera time and must pass vehicle and attribution checks.'),
      ('public', 'work_session_capture_sources', 'note', 'text', NULL, 'Reason this capture source is eligible. The work derivation reads the source and attribution flag, leaving this rationale for reviewers.'),
      ('public', 'work_session_capture_sources', 'added_at', 'timestamp with time zone', NULL, 'Database transaction time by default when this eligibility rule was inserted. Derivation can consider photos taken earlier.'),
      ('public', 'work_session_parts', NULL, NULL, 'Parts recorded in a work session, with cost, vendor and the receipt image they were read from (grain: work session x part). Named by auto-sort-photos; 1 row (2026-02-06).', 'A recorded parts line with optional session, vehicle and receipt links. finalize_work_session sums linked total_cost values as supplied. Verify quantity and unit price against the receipt before relying on the amount.'),
      ('public', 'work_session_parts', 'id', 'uuid', NULL, 'Generated ID for one recorded part line. Repeated extraction of the same receipt item can produce separate IDs.'),
      ('public', 'work_session_parts', 'work_session_id', 'uuid', NULL, 'Optional work_sessions link used to sum parts at finalization. Auto-sort looks for an in-progress session on the processing day in UTC. Deleting the session removes linked lines.'),
      ('public', 'work_session_parts', 'part_name', 'text', NULL, 'Recorded line description. Auto-sort copies the item name read from the receipt, which may be abbreviated.'),
      ('public', 'work_session_parts', 'part_number', 'text', NULL, 'Optional part identifier as recorded. Auto-sort leaves it unset, and the schema does not identify a catalog.'),
      ('public', 'work_session_parts', 'quantity', 'integer', NULL, 'Recorded unit count. Auto-sort substitutes one for a missing or zero quantity. The count alone cannot establish units installed.'),
      ('public', 'work_session_parts', 'unit_cost', 'numeric(10,2)', NULL, 'Recorded per-unit amount. Auto-sort substitutes the line total if unit price is missing or zero. Currency is unspecified.'),
      ('public', 'work_session_parts', 'total_cost', 'numeric(10,2)', NULL, 'Line amount summed by finalize_work_session. Auto-sort falls back to unit price for a missing or zero total without multiplying by quantity.'),
      ('public', 'work_session_parts', 'vendor', 'text', NULL, 'Merchant text from the receipt when supplied by auto-sort. It carries no verified organization link.'),
      ('public', 'work_session_parts', 'receipt_image_id', 'uuid', NULL, 'Optional link to the vehicle_images row used as receipt evidence. Deleting that image clears this link and keeps the part line.'),
      ('public', 'work_session_parts', 'purchase_date', 'date', NULL, 'Optional recorded purchase day. Auto-sort writes the date read from the page to receipt_date and leaves this field unset.'),
      ('public', 'work_session_parts', 'extracted_from_image', 'boolean', NULL, 'Recorded image-extraction flag. Auto-sort omits it even for receipt photos, so the default false cannot establish manual entry.'),
      ('public', 'work_session_parts', 'extraction_confidence', 'numeric(3,2)', NULL, 'Optional score for the extraction. No scale is enforced and auto-sort leaves this field unset.'),
      ('public', 'work_session_parts', 'created_at', 'timestamp with time zone', NULL, 'Time the part line was recorded, defaulting to database transaction time. Purchase and receipt dates are separate.'),
      ('public', 'work_session_parts', 'vehicle_id', 'uuid', NULL, 'Optional vehicle ID supplied independently of the session. Auto-sort uses the suggested vehicle. No foreign key enforces that link.'),
      ('public', 'work_session_parts', 'receipt_date', 'date', NULL, 'Optional date read from the receipt page by auto-sort. The processing day used to seek a session can differ.')
    ) AS edits(ns, rel, field, expected_type, prior, replacement)
    ORDER BY ns, rel, field NULLS FIRST
  LOOP
    relation_name := format('%I.%I', item.ns, item.rel);
    IF locked_name IS DISTINCT FROM relation_name THEN
      EXECUTE format('LOCK TABLE ONLY %s IN SHARE UPDATE EXCLUSIVE MODE', relation_name);
      target := relation_name::regclass;
      locked_name := relation_name;
    END IF;
    IF item.field IS NULL THEN
      existing := obj_description(target, 'pg_class');
    ELSE
      SELECT col_description(target, attnum), format_type(atttypid, atttypmod)
        INTO STRICT existing, actual_type
        FROM pg_attribute
       WHERE attrelid = target AND attname = item.field AND attnum > 0 AND NOT attisdropped;
      IF actual_type IS DISTINCT FROM item.expected_type THEN
        RAISE EXCEPTION 'Review changed type of %.%', relation_name, item.field;
      END IF;
    END IF;
    IF existing IS DISTINCT FROM item.prior THEN
      CONTINUE;
    END IF;
    IF item.field IS NULL THEN
      EXECUTE format('COMMENT ON TABLE %s IS %L', relation_name, item.replacement);
    ELSE
      EXECUTE format('COMMENT ON COLUMN %s.%I IS %L', relation_name, item.field, item.replacement);
    END IF;
  END LOOP;
END;
$descriptions$;

-- A missing field or table description must stay visible after this batch.
-- Count application tables, including retained backups, once per parent.
-- Views, partition children, staging schemas and platform catalogs are outside
-- this measure. Presence alone cannot establish that the wording is correct.
INSERT INTO public.done_checks AS existing (key, expectation, said_done_in, stall_days, count_sql)
VALUES (
  'application-descriptions',
  'Every application table and field has a PostgreSQL description. Verify each against its writer, reader and a case that must stay separate.',
  '20261230183147_describe_evidence_fields', 3,
  $count$WITH rel AS (
  SELECT c.oid
  FROM pg_catalog.pg_class c
  JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname IN ('public', 'private', 'civic', 'island', 'lofficiel', 'ui_registry')
    AND c.relkind IN ('r', 'p') AND NOT c.relispartition
), targets AS (
  SELECT oid AS objoid, 0 AS objsubid FROM rel
  UNION ALL
  SELECT a.attrelid, a.attnum FROM rel r
  JOIN pg_catalog.pg_attribute a ON a.attrelid = r.oid
  WHERE a.attnum > 0 AND NOT a.attisdropped
)
SELECT count(*) FILTER (WHERE d.description IS NULL OR d.description !~ '[^[:space:]]') AS left_n,
       count(*) AS of_n
FROM targets t
LEFT JOIN pg_catalog.pg_description d
  ON d.classoid = 'pg_catalog.pg_class'::regclass
 AND d.objoid = t.objoid AND d.objsubid = t.objsubid$count$
)
ON CONFLICT (key) DO UPDATE SET closed_at = NULL, closed_reason = NULL
WHERE existing.said_done_in = excluded.said_done_in
  AND existing.count_sql = excluded.count_sql
  AND existing.closed_reason = 'The evidence descriptions migration was reversed.';

COMMIT;
