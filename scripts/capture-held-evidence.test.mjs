import assert from 'node:assert/strict';
import test from 'node:test';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { heldEvidence, queryFor } from './capture-held-evidence.mjs';

const uid = '88888888-0000-4000-8000-000000000001';
const args = ['--held-evidence', '--user-id', uid, '--arrived-utc', '2024-02-29'];
test('only bounded read-only windows and complete results', () => {
  for (const extra of [['--apply'], ['--hour', '24'], ['--user-id', "foo'"], ['--arrived-utc', '2024-02-31']]) {
    assert.throws(() => queryFor([...args, ...extra]));
  }
  assert.deepEqual(queryFor([...args, '--hour', '23']).window,
    ['2024-02-29T23:00:00.000Z', '2024-03-01T00:00:00.000Z']);
  const result = { arrivals: 0, held: 0, ambiguous_review: 0, frames: [], checked_at: new Date().toISOString(), configured: true };
  for (const invalid of [{}, [], [{ ...result, arrivals: 501 }], [{ ...result, configured: false }]]) {
    assert.throws(() => heldEvidence(args, () => invalid));
  }
  assert.equal(heldEvidence(args, () => [result]).eligible, 0);
});

// Disposable, socket-only cluster. Fixtures contain no account, image or vehicle data.
test('PostgreSQL links only current, scoped lines to live same-run candidates', () => {
  const dir = mkdtempSync(join(tmpdir(), 'held-'));
  const db = join(dir, 'db');
  const run = (bin, argv, input) => execFileSync(bin, argv, {
    input, encoding: 'utf8', stdio: 'pipe', env: { PATH: process.env.PATH, LC_ALL: 'C' },
  });
  let started = false;
  try {
    run('initdb', ['-D',db,'--auth=trust','-E','UTF8','--no-locale']);
    run('pg_ctl', ['-D',db,'-l',join(dir,'pg.log'),'-o',`-k '${dir}' -c listen_addresses=''`,'-w','start']);
    started = true;
    const { sql } = queryFor(args);
    const raw = run('psql', ['-X','-qAt','-v','ON_ERROR_STOP=1','-h',dir,'-d','postgres'], `
      CREATE FUNCTION vehicle_image_holds_wrong_bytes(int) RETURNS bool LANGUAGE sql AS 'SELECT $1=8';
      CREATE FUNCTION capture_set_photo_admits(text,uuid,jsonb) RETURNS bool LANGUAGE sql AS 'SELECT true';
      CREATE FUNCTION vehicle_model_family(text,text) RETURNS text LANGUAGE sql AS 'SELECT lower($2)';
      CREATE FUNCTION vin_match_key(text) RETURNS text LANGUAGE sql AS 'SELECT upper($1)';
      CREATE TABLE vehicle_images AS
        SELECT id,'${uid}'::uuid user_id,'capture_relay_ios'::text as source,'2024-02-29 12:00Z'::timestamptz created_at,
         now() taken_at,NULL::uuid vehicle_id,NULL::jsonb exif_data,id=3 is_sensitive,false is_external,false is_document,
         false doc_flag,false is_duplicate,NULL::int duplicate_of,false is_superseded,NULL::int superseded_by,
         'pending' vision_gate_status,'none' redaction_level,NULL::text image_vehicle_match_status,'fixture' image_url,
         'completed' ai_processing_status,
         jsonb_build_object('classifier_failed',false,'classification',jsonb_build_object(
           'image_type','vehicle_exterior','classifier_ok',true,'v2',jsonb_build_object(
           'prompt_version','v1','text_lines','[{"text":"make","confidence":0.95},{"text":"family","confidence":0.95}]'::jsonb,
           'vin',jsonb_build_object('value',lpad(id::text,10,'0'),'checksum_ok',false)))) ai_scan_metadata
        FROM generate_series(1,11) id;
      CREATE TABLE image_pipeline_stages AS SELECT 'classifier' stage,1 required_version;
      CREATE TABLE image_stage_current AS SELECT id image_id,'classifier' stage,1 producer_version,now() observed_at,
        'succeeded' outcome,md5(CASE WHEN id=6 THEN 'changed' ELSE 'fixture' END) input_fingerprint FROM vehicle_images;
      CREATE TABLE image_stage_receipts AS SELECT 11 image_id,'classifier' stage,now()+interval '1 hour' observed_at;
      CREATE TABLE capture_set_review AS SELECT 1 id,'${uid}'::uuid user_id,1 run_id,'set' set_key,
         'open' status,ARRAY[1,2,3,4,5,6,7,8,9,10,11] image_ids;
      INSERT INTO capture_set_review VALUES(2,'${uid}',2,'other','open',ARRAY[5]);
      CREATE TABLE capture_landing_config AS SELECT 1 id,'${uid}'::uuid user_id,ARRAY[md5('3')::uuid] protected_vehicle_ids;
      CREATE TABLE vehicles AS SELECT md5(n::text)::uuid id,'${uid}'::uuid owner_id,NULL::uuid user_id,
          'make' make,'family' model,NULL::date deleted_at,NULL::uuid merged_into_vehicle_id,'active' status FROM generate_series(1,3) n;
      CREATE TABLE vehicle_model_aliases AS SELECT 'family' alias_norm,'family' family;
      CREATE TABLE capture_set_members AS SELECT id image_id,id candidate_id FROM vehicle_images;
      CREATE TABLE capture_set_candidates AS SELECT id,user_id,CASE WHEN id=2 THEN 9 ELSE 1 END run_id,'set' set_key,
          NULL::date revoked_at,md5('1')::uuid vehicle_id,1 rank FROM vehicle_images;
      CREATE TABLE photo_text_lines AS SELECT id*10+n id,id image_id,user_id,NULL::uuid vehicle_id,
         'classifier_v2' source,n line_idx,CASE WHEN id=4 THEN 'old' ELSE 'v1' END prompt_version,
         CASE WHEN id=9 THEN 'stale' WHEN n=0 THEN 'make' ELSE 'family' END AS text,
         NULL::jsonb region,CASE WHEN id=10 THEN 0.9 ELSE 0.95 END confidence
         FROM vehicle_images CROSS JOIN generate_series(0,1) n WHERE id<>2 OR n=1;
      CREATE TABLE image_privacy_rules AS SELECT 'plate' field_name,true enabled,'custody' applies_to,4 min_alnum;
      CREATE TABLE photo_extracted_fields AS SELECT id,id image_id,user_id,NULL::uuid vehicle_id,
         CASE WHEN id=7 THEN 'plate' ELSE 'vin' END field_name,lpad(id::text,10,'0') value,
         'classifier_v2' source,'v1' prompt_version,false is_superseded FROM vehicle_images WHERE id IN (1,2,7);
      BEGIN READ ONLY;
      SELECT json_agg(a) FROM (${sql.trim().slice(0,-1)}) a;
      COMMIT;
    `);
    const rows = JSON.parse(raw);
    const { frames } = rows[0];
    assert.deepEqual(frames.map(f => f.image_id), [1,2,4,9,10]);
    assert.deepEqual(frames.map(f => f.matches), [2,2,0,0,0]);
    assert.deepEqual(frames.map(f => f.paired), [2,0,0,0,0]);
    assert.deepEqual(frames[1].prior_candidates, []);
    assert.deepEqual(frames[0].alternatives.map(a => a.make_lines), [[10],[10]]);
    const report = heldEvidence(args, () => rows);
    assert.equal(report.reviews_with_distinct_vin_readings,1);
    assert.equal(report.reviews_with_failed_checksum,1);
    assert.equal(report.ambiguous_review,1);
    assert.equal(report.same_frame_pair_in_top_candidate,1);
    assert.equal(report.other_exclusions,5);
    assert.ok(!JSON.stringify(report).includes(uid));
  } finally {
    if (started) run('pg_ctl', ['-D',db,'-m','fast','-w','stop']);
    rmSync(dir, { recursive: true, force: true });
  }
});
