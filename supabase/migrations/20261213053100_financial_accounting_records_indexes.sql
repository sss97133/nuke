-- v_financial_accounting_records: two partial indexes, so the local vehicle-evidence job's read fits its 30 s bound.
--
-- WHY. watch-vehicle-evidence has failed every hour since 2026-12-09 07:13Z: the Mac's ag.nuke.vehicle-evidence job
-- (hourly at :41) has not reported since 2026-12-08 16:17Z. Its log (~/nuke-logs/vehicle-evidence/launchd.log) shows
-- the run dying in extract_books on
--   select ... from v_financial_accounting_records where owner_id = $1 and record_kind in (...)
-- "canceling statement due to statement timeout" (57 of the last ~120 runs; the script's bound is 30 s).
-- EXPLAIN (ANALYZE, BUFFERS) on prod 2026-12-13: 11.8 s on a quiet read, 115,627 buffers, 43,830 read from disk:
--   1. the view's current_runs CTE reads all of financial_document_extractions (Seq Scan, 20,865 pages, 102,042 rows)
--      to keep the 16,339 that are not superseded;
--   2. for each of 1,233 documents it fetches every line by idx_fline_document (81 rows a document, wide rows) to keep
--      the 11 that carry an accounting_record: 87,583 buffers, 21,978 read.
-- WHAT. An index that is the current runs (owner, document, run WHERE NOT is_superseded: an index-only read for the
-- CTE), and one that is the accounting-record lines by document. The view and the job are not changed.
-- financial_document_extractions is 101,544 rows (163 MB heap); financial_document_lines 92,396 rows (161 MB heap).
-- CONCURRENTLY, no BEGIN (psql -f autocommit); bounded timeouts. A failed build leaves an invalid index; a re-run
-- drops it and starts over. No row, view, grant or policy changes.
-- Revert: DROP INDEX CONCURRENTLY IF EXISTS public.idx_fext_current_runs, public.idx_fline_document_accounting_record;
SET statement_timeout = '30min';
SET lock_timeout = '10min';  -- a CONCURRENTLY build waits out older transactions under lock_timeout (20261209220500)

SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indexrelid IN (to_regclass('public.idx_fext_current_runs'), to_regclass('public.idx_fline_document_accounting_record'))
   AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index
                    WHERE relid IN ('public.financial_document_extractions'::regclass, 'public.financial_document_lines'::regclass))
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_fext_current_runs
  ON public.financial_document_extractions (owner_id, document_id, extraction_run_id) WHERE NOT is_superseded;

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_fline_document_accounting_record
  ON public.financial_document_lines (document_id) WHERE attributes ? 'accounting_record';

DO $done$
BEGIN
  IF (SELECT count(*) FROM pg_index WHERE indisvalid AND indexrelid IN (
        to_regclass('public.idx_fext_current_runs'), to_regclass('public.idx_fline_document_accounting_record'))) <> 2 THEN
    RAISE EXCEPTION 'idx_fext_current_runs / idx_fline_document_accounting_record not both valid after the build';
  END IF;
END
$done$;

COMMENT ON INDEX public.idx_fext_current_runs IS
  'The extraction runs that are current (not superseded), per owner and document: v_financial_accounting_records'' current_runs CTE reads it index-only. 20261213053100.';
COMMENT ON INDEX public.idx_fline_document_accounting_record IS
  'The lines that carry an accounting_record, by document: v_financial_accounting_records. 20261213053100.';
