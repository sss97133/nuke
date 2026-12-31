-- Private, read-only input to capture-sessions.mjs --held-evidence.
-- Keep the review and the photo as separate keys. A badge can match many
-- vehicles. A capture candidate has no right to propagate to another frame.
-- Scope is an arrival window, not the entire review. No pixels or text leave SQL.
WITH args AS (
  SELECT '__USER__'::uuid uid, '__START__'::timestamptz t0, '__END__'::timestamptz t1
), seed AS MATERIALIZED (
  SELECT i.id FROM vehicle_images i, args a
  WHERE i.user_id=a.uid AND i.source='capture_relay_ios'
    AND i.created_at>=a.t0 AND i.created_at<a.t1
  LIMIT 501
), review_members AS MATERIALIZED (
  SELECT DISTINCT x.image_id, r.id review_id, r.run_id, r.set_key
  FROM args a JOIN capture_set_review r ON r.user_id=a.uid AND r.status='open'
  CROSS JOIN LATERAL unnest(r.image_ids) x(image_id)
  JOIN seed s ON s.id=x.image_id
  WHERE (SELECT count(*) FROM seed)<=500
), open_reviews AS MATERIALIZED (
  SELECT *, count(*) OVER (PARTITION BY image_id) n FROM review_members
), eligible AS MATERIALIZED (
  SELECT r.review_id,r.run_id,r.set_key,i.id image_id,i.user_id,i.taken_at,
         i.ai_scan_metadata#>'{classification,v2}' v2, c.observed_at classified_at
  FROM open_reviews r JOIN vehicle_images i ON i.id=r.image_id
  JOIN image_stage_current c ON c.image_id=i.id AND c.stage='classifier'
  JOIN image_pipeline_stages s ON s.stage=c.stage AND c.producer_version>=s.required_version
  WHERE r.n=1 AND i.vehicle_id IS NULL AND i.taken_at IS NOT NULL
    AND capture_set_photo_admits(i.source,i.vehicle_id,i.exif_data)
    AND i.is_sensitive IS FALSE AND i.is_external IS FALSE
    AND i.is_document IS NOT TRUE AND i.doc_flag IS NOT TRUE
    AND i.is_duplicate IS NOT TRUE AND i.duplicate_of IS NULL
    AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL
    AND i.vision_gate_status='pending' AND coalesce(i.redaction_level,'none')='none'
    AND coalesce(i.image_vehicle_match_status,'') NOT IN ('mismatch','unrelated')
    AND i.id::text NOT LIKE '9cf5b7a4%' AND vehicle_image_holds_wrong_bytes(i.id) IS FALSE
    AND NULLIF(i.image_url,'') IS NOT NULL AND c.outcome='succeeded' AND c.input_fingerprint=md5(i.image_url)
    AND NOT EXISTS (
      SELECT FROM image_stage_receipts newer WHERE newer.image_id=i.id AND newer.stage=c.stage
        AND newer.observed_at>c.observed_at
    )
    AND i.ai_processing_status='completed' AND i.ai_scan_metadata->>'classifier_failed'='false' AND i.ai_scan_metadata#>>'{classification,classifier_ok}'='true'
    AND i.ai_scan_metadata#>>'{classification,image_type}' NOT IN ('','other','receipt_document')
    AND NOT EXISTS (
      SELECT FROM photo_extracted_fields f JOIN image_privacy_rules p
        ON p.field_name=f.field_name AND p.enabled AND p.applies_to='custody'
      WHERE f.image_id=i.id AND length(regexp_replace(upper(f.value),'[^A-Z0-9]','','g'))>=p.min_alnum
    )
), lines AS MATERIALIZED (
  -- First-write-wins text may survive a re-read. Rebind the selector, text,
  -- region and confidence to the current source, not just the image UUID.
  SELECT e.image_id,t.id line_id,regexp_replace(lower(t.text),'[^a-z0-9]','','g') word
  FROM eligible e JOIN photo_text_lines t ON t.image_id=e.image_id AND t.user_id=e.user_id
  CROSS JOIN LATERAL (SELECT e.v2->'text_lines'->t.line_idx AS v) src
  WHERE t.vehicle_id IS NULL AND t.source='classifier_v2' AND t.line_idx>=0
    AND jsonb_typeof(e.v2->'text_lines')='array' AND t.prompt_version=e.v2->>'prompt_version' AND t.text=btrim(src.v->>'text')
    AND t.region IS NOT DISTINCT FROM src.v->'region'
    AND t.confidence>=0.7 AND t.confidence<=1 AND src.v->'confidence'=to_jsonb(t.confidence)
), roster AS MATERIALIZED (
  SELECT v.id, v.make, regexp_replace(lower(v.make),'[^a-z0-9]','','g') mk,
         vehicle_model_family(v.make,v.model) fam
  FROM args a JOIN capture_landing_config cfg ON cfg.user_id=a.uid AND cfg.id=1
  JOIN vehicles v ON v.owner_id=a.uid OR v.user_id=a.uid
  WHERE v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND coalesce(v.status,'active') NOT IN ('discovered','merged','inactive','archived','rejected')
    AND v.id<>ALL(cfg.protected_vehicle_ids) AND v.id::text NOT LIKE '9cf5b7a4%'
    AND v.id<>'14447ecd-293e-4203-9045-90102559c904'
), incumbents AS MATERIALIZED (
  SELECT e.image_id, c.id candidate_id, c.vehicle_id, c.rank
  FROM eligible e JOIN capture_set_members m ON m.image_id=e.image_id
  JOIN capture_set_candidates c ON c.id=m.candidate_id AND c.user_id=e.user_id
    AND c.run_id=e.run_id AND c.set_key=e.set_key AND c.revoked_at IS NULL
  JOIN roster r ON r.id=c.vehicle_id
), model_hits AS MATERIALIZED (
  -- Exact whole line only. Make letters must come from a different line
  -- on this same frame. Both belong to the same reading and witness.
  SELECT DISTINCT l.image_id,l.line_id,r.id vehicle_id,r.fam,
    ARRAY(SELECT l2.line_id FROM lines l2 WHERE l2.image_id=l.image_id
          AND l2.line_id<>l.line_id AND l2.word=r.mk ORDER BY l2.line_id) make_lines
  FROM lines l JOIN vehicle_model_aliases a ON l.word=a.alias_norm AND length(l.word)>=5
  JOIN roster r ON r.fam=a.family AND r.mk<>''
    AND vehicle_model_family(r.make,l.word)=r.fam
), vins AS MATERIALIZED (
  -- Different candidate strings are a review signal only. Never return
  -- identifiers or assume a true VIN, a unique asset or a plate match.
  SELECT e.review_id,e.image_id,f.id field_id,vin_match_key(f.value) token,
         e.v2#>>'{vin,checksum_ok}'='false' failed
  FROM eligible e JOIN photo_extracted_fields f ON f.image_id=e.image_id AND f.user_id=e.user_id
  WHERE f.field_name='vin' AND f.source='classifier_v2' AND f.vehicle_id IS NULL
    AND f.prompt_version=e.v2->>'prompt_version' AND f.is_superseded IS NOT TRUE
    AND f.value=btrim(e.v2#>>'{vin,value}') AND length(vin_match_key(f.value))>=8
), groups AS (
  SELECT review_id,count(DISTINCT token) variants,bool_or(failed) checksum_failure FROM vins GROUP BY 1
), frames AS (
  SELECT e.review_id,e.image_id,e.taken_at,e.classified_at,
    (SELECT count(*) FROM lines l WHERE l.image_id=e.image_id) n_lines,
    (SELECT count(DISTINCT m.vehicle_id) FROM model_hits m WHERE m.image_id=e.image_id) matches,
    (SELECT count(DISTINCT m.vehicle_id) FROM model_hits m WHERE m.image_id=e.image_id AND cardinality(m.make_lines)>0) paired,
    coalesce(g.variants,0) review_vin_variants, coalesce(g.checksum_failure,false) review_checksum_failure,
    ARRAY(SELECT field_id FROM vins v WHERE v.image_id=e.image_id ORDER BY 1) vin_fields,
    ARRAY(SELECT i.candidate_id FROM incumbents i WHERE i.image_id=e.image_id ORDER BY i.rank,i.candidate_id) prior_candidates,
    (SELECT jsonb_agg(jsonb_build_object('badge_line',m.line_id,'make_lines',m.make_lines,
          'family',m.fam,'vehicle',m.vehicle_id,'candidate',i.candidate_id,'rank',i.rank)
          ORDER BY m.line_id,m.vehicle_id,i.rank,i.candidate_id)
     FROM model_hits m LEFT JOIN incumbents i USING(image_id,vehicle_id)
     WHERE m.image_id=e.image_id) alternatives
  FROM eligible e LEFT JOIN groups g USING(review_id)
)
SELECT statement_timestamp() checked_at, (SELECT count(*) FROM seed) arrivals,
       EXISTS(SELECT FROM capture_landing_config c, args a WHERE c.id=1 AND c.user_id=a.uid
         AND c.protected_vehicle_ids IS NOT NULL) configured,
       (SELECT count(DISTINCT image_id) FROM open_reviews) held,
       (SELECT count(DISTINCT image_id) FROM open_reviews WHERE n>1) ambiguous_review,
       coalesce(jsonb_agg(f ORDER BY f.image_id),'[]') frames
FROM frames f;
