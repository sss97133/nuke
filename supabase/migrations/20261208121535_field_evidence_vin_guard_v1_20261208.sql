-- field_evidence_vin_guard_v1 (watchdog, applied 2026-12-08 08:15 AST via apply_migration; recorded-applied).
-- Rejects junk VIN proposals (e.g. 'NUMBER', 'FEATURESACHANNEL') at insert/update.

create or replace function public.field_evidence_vin_guard() returns trigger language plpgsql set search_path=public as $f$
begin
  new.status := 'rejected';
  new.contradicting_signals := coalesce(new.contradicting_signals,'{}'::jsonb) || jsonb_build_object(
    'vin_guard', 'value has no digit, so it is a word from the page, not a VIN or chassis number',
    'by', 'field_evidence_vin_guard_v1_20261208');
  return new;
end $f$;
create trigger field_evidence_vin_guard before insert or update of status, proposed_value on public.field_evidence
  for each row when (new.field_name = 'vin' and new.status = 'accepted' and new.proposed_value !~ '[0-9]')
  execute function public.field_evidence_vin_guard();
comment on function public.field_evidence_vin_guard() is 'Accepted VIN evidence must contain a digit; words like NUMBER, STUDEBAKER, ANDSHARED parsed from page text are downgraded to rejected with a contradicting_signals note. Reverse: drop trigger field_evidence_vin_guard; drop function; update field_evidence set status=''accepted'', contradicting_signals = contradicting_signals - ''vin_guard'' - ''by'' where contradicting_signals->>''by''=''field_evidence_vin_guard_v1_20261208''.';
