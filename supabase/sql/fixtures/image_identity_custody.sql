SELECT ingest_image_identity_first(fixture_library(5)) AS first_file \gset
SELECT ingest_image_identity_first(fixture_library(6)) AS other_file \gset
SELECT ingest_image_identity_first(fixture_library(5) - 'phash_hex') AS repeat_file \gset
SELECT ingest_image_identity_first(fixture_library(5,'d')) AS lookalike \gset
SELECT ingest_image_identity_first(fixture_library(5)||'{"source_identifier":"other-library-item"}') AS other_item \gset

SELECT t_assert(:'first_file'::jsonb->>'identity_id'=:'other_file'::jsonb->>'identity_id'
 AND :'first_file'::jsonb->>'image_id'<>:'other_file'::jsonb->>'image_id'
 AND :'first_file'::jsonb->>'appearance_id'<>:'other_file'::jsonb->>'appearance_id'
 AND (SELECT count(DISTINCT a.seen_by) FROM image_appearances a JOIN vehicle_images i
      ON i.image_identity_id=a.image_identity_id AND i.user_id=a.seen_by
      WHERE i.file_hash=repeat('7',64))=2, 'same bytes, independent account receipts');

SELECT t_assert((:'repeat_file'::jsonb->>'reused_leaf')::boolean
 AND :'repeat_file'::jsonb->>'image_id'=:'first_file'::jsonb->>'image_id'
 AND :'repeat_file'::jsonb->>'appearance_id'=:'first_file'::jsonb->>'appearance_id'
 AND :'other_item'::jsonb->>'image_id'=:'first_file'::jsonb->>'image_id'
 AND :'other_item'::jsonb->>'appearance_id'<>:'first_file'::jsonb->>'appearance_id'
 AND :'lookalike'::jsonb->>'identity_id'<>:'first_file'::jsonb->>'identity_id'
 AND (SELECT count(*) FROM image_appearances WHERE content_hash=repeat('7',64))=3
 AND (SELECT count(*) FROM vehicle_images WHERE file_hash=repeat('7',64))=2
 AND NOT EXISTS(SELECT FROM image_identities WHERE content_hash_sha256 IN (repeat('7',64),repeat('d',64))
                AND photographer_id IS NOT NULL), 'digest beats resemblance, repeat source stays idempotent and supplier gets no author claim');

SELECT expect_refusal(fixture_library(5) - 'content_sha256','exact_content_sha256_required');
SELECT expect_refusal(fixture_library(5)||'{"content_sha256":"truncated"}','exact_content_sha256_required');
SELECT expect_refusal(fixture_library(5)||'{"file_size_bytes":1}','exact_content_requires_reconciliation');
SELECT expect_refusal(fixture_library(5)||'{"vehicle_id":"30000000-0000-4000-8000-000000000022"}','source_receipt_requires_reconciliation');
SELECT expect_refusal(fixture_library(2,'a'),'source_receipt_requires_reconciliation');

-- Legacy duplicate digests are for reconciliation. Never pick an arbitrary winner.
INSERT INTO image_identities(phash_hex,content_hash_sha256) VALUES
 ('old1',repeat('e',64)),('old2',repeat('e',64));
SELECT expect_refusal(fixture_library(5,'e'),'exact_content_requires_reconciliation');
SELECT t_assert(NOT has_function_privilege('authenticated','public.ingest_image_identity_first(jsonb)','EXECUTE')
 AND NOT has_function_privilege('anon','public.ingest_image_identity_first(jsonb)','EXECUTE')
 AND EXISTS(SELECT FROM image_identities WHERE content_hash_sha256=repeat('b',64) AND photographer_id IS NOT NULL),
 'no new caller and historical authorship pointer left intact');
SELECT 'identity first library custodians contract PASS';
-- A second ordinary request waits for the first commit and receives its receipt.
SELECT dblink_connect('library_one',format('host=%s port=%s dbname=%s user=%s',current_setting('unix_socket_directories'),current_setting('port'),current_database(),current_user));
SELECT dblink_connect('library_two',format('host=%s port=%s dbname=%s user=%s',current_setting('unix_socket_directories'),current_setting('port'),current_database(),current_user));
SELECT dblink_exec('library_one','BEGIN');
SELECT dblink_exec('library_one','SET request.jwt.claim.role=''service_role''');
SELECT dblink_exec('library_two','SET request.jwt.claim.role=''service_role''');
SELECT pid AS library_pid FROM dblink('library_two','SELECT pg_backend_pid()') AS t(pid integer) \gset
SELECT result AS library_first FROM dblink('library_one',
 $$SELECT ingest_image_identity_first(fixture_library(9,'9'))$$) AS t(result jsonb) \gset
SELECT dblink_send_query('library_two',$$SELECT ingest_image_identity_first(fixture_library(9,'9'))$$);
SELECT wait_for_fixture_lock(:library_pid);
SELECT t_assert(dblink_is_busy('library_two')=1,'parallel library requests wait on exact content');
SELECT dblink_exec('library_one','COMMIT');
SELECT result AS library_again FROM dblink_get_result('library_two') AS t(result jsonb) \gset
SELECT t_assert(:'library_first'::jsonb->>'image_id'=:'library_again'::jsonb->>'image_id'
 AND (:'library_again'::jsonb->>'reused_leaf')::boolean
 AND (SELECT count(*) FROM image_appearances WHERE content_hash=repeat('9',64))=1,
 'ordinary replay retains one file, one supplier appearance');
SELECT dblink_disconnect('library_one');
SELECT dblink_disconnect('library_two');
