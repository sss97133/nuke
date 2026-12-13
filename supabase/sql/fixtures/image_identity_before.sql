-- Library credentials, endpoint ID, content and photographer are separate dimensions.
-- Use the same frozen library importer and insert triggers as the deferred checks.
CREATE FUNCTION fixture_library(uid integer, letter text DEFAULT '7') RETURNS jsonb
LANGUAGE sql AS $$SELECT (fixture_payload() - 'processing_mode' - 'source_provenance') ||
 jsonb_build_object('owner_verified',true,'user_id','40000000-0000-4000-8000-' || lpad(uid::text,12,'0'),
   'content_sha256',repeat(letter,64),'phash_hex','aabbccdd00112233','source','iphoto',
   'image_url',format('https://example.invalid/library/%s/%s.jpg',uid,letter))$$;

BEGIN;
SELECT ingest_image_identity_first(fixture_library(5)) AS before_first \gset
SELECT ingest_image_identity_first(fixture_library(6)) AS before_second \gset
SELECT t_assert(:'before_first'::jsonb->>'image_id'=:'before_second'::jsonb->>'image_id'
 AND :'before_first'::jsonb->>'appearance_id'=:'before_second'::jsonb->>'appearance_id'
 AND EXISTS(SELECT FROM image_identities WHERE id=(:'before_first'::jsonb->>'identity_id')::uuid
             AND photographer_id IS NOT NULL), 'pre-fix control reproduces cross-account reuse and inferred photographer');
ROLLBACK;

\ir ../../migrations/20261213043250_image_identity_custody.sql
\ir ../../migrations/20261213043250_image_identity_custody.sql
