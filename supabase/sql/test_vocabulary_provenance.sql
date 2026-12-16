-- Contract: add_vocabulary_provenance() types where a vocabulary row came from and refuses invented citations.
\set ON_ERROR_STOP 1
CREATE FUNCTION pg_temp.ok(value boolean, message text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF value IS DISTINCT FROM true THEN RAISE EXCEPTION 'not ok: %', message; END IF; RAISE NOTICE 'ok: %', message; END $$;
CREATE FUNCTION pg_temp.fails(command text, state text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN EXECUTE command; RETURN false; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = state; END $$;

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $$;
\ir ../migrations/20261216061000_vocabulary_provenance_kind.sql

CREATE TABLE public.zz_vocab (key text PRIMARY KEY, citation text);
INSERT INTO public.zz_vocab VALUES ('cited', 'scripts/x.py@abc1234: defined'), ('open', NULL);

SELECT pg_temp.ok(pg_temp.fails($q$SELECT public.add_vocabulary_provenance('zz_missing')$q$, '42P01'), 'a missing table is refused');
SELECT pg_temp.ok(pg_temp.fails($q$SELECT public.add_vocabulary_provenance('zz_vocab', 'nope')$q$, '42703'), 'a missing citation column is refused');
SELECT public.add_vocabulary_provenance('zz_vocab');
SELECT public.add_vocabulary_provenance('zz_vocab');
SELECT pg_temp.ok((SELECT count(*) = 3 FROM pg_constraint WHERE conrelid = 'public.zz_vocab'::regclass AND conname LIKE 'zz_vocab_provenance_%'), 'idempotent: three CHECKs after two runs');
SELECT pg_temp.ok((SELECT count(*) = 2 FROM public.zz_vocab WHERE provenance_kind IS NULL), 'existing rows are untouched');

SELECT pg_temp.ok(pg_temp.fails($q$UPDATE public.zz_vocab SET provenance_kind = 'made_up' WHERE key = 'cited'$q$, '23514'), 'kind must be one of the five');
SELECT pg_temp.ok(pg_temp.fails($q$UPDATE public.zz_vocab SET provenance_kind = 'generated', provenance_ref = 'generated_by:scripts/x.py@abc1234' WHERE key = 'cited'$q$, '23514'), 'a cited row cannot be generated');
SELECT pg_temp.ok(pg_temp.fails($q$UPDATE public.zz_vocab SET provenance_kind = 'repo_definition' WHERE key = 'open'$q$, '23514'), 'an uncited row cannot claim a definition');
SELECT pg_temp.ok(pg_temp.fails($q$UPDATE public.zz_vocab SET provenance_kind = 'generated', provenance_ref = 'some script' WHERE key = 'open'$q$, '23514'), 'generated needs generated_by:<path>@<commit>');
SELECT pg_temp.ok(pg_temp.fails($q$UPDATE public.zz_vocab SET provenance_kind = 'generated', provenance_ref = 'generated_by:scripts/x.py' WHERE key = 'open'$q$, '23514'), 'generated needs a commit');
SELECT pg_temp.ok(pg_temp.fails($q$UPDATE public.zz_vocab SET provenance_kind = 'unknown', provenance_ref = 'dunno' WHERE key = 'open'$q$, '23514'), 'unknown must say what was searched');

UPDATE public.zz_vocab SET provenance_kind = 'repo_definition' WHERE key = 'cited';
UPDATE public.zz_vocab SET provenance_kind = 'generated', provenance_ref = 'generated_by:scripts/x.py@abc1234 run from a model' WHERE key = 'open';
SELECT pg_temp.ok((SELECT count(*) = 2 FROM public.zz_vocab WHERE provenance_kind IS NOT NULL), 'honest provenance is accepted');
SELECT pg_temp.ok(pg_temp.fails($q$UPDATE public.zz_vocab SET citation = 'invented' WHERE key = 'open'$q$, '23514'), 'a generated row cannot later get a citation without changing its kind');
UPDATE public.zz_vocab SET citation = 'https://example.org/page (read 2026-12-16)', provenance_kind = 'source_document', provenance_ref = NULL WHERE key = 'open';
SELECT pg_temp.ok((SELECT provenance_kind = 'source_document' FROM public.zz_vocab WHERE key = 'open'), 'a row that gains a real source moves to a cited kind');

SELECT 'vocabulary provenance contract: ok';
