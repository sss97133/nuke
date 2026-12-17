// Operator-only companion to the retained bid study. Do not query
// these evidence tables from a browser or expose their nonpublic fields.
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const uuidSql = id => {
  if (typeof id !== 'string' || !uuid.test(id)) throw Error('Expected a study UUID');
  return "'" + id + "'::uuid";
};
const limits = "SET LOCAL transaction_read_only=on; SET LOCAL statement_timeout='4s'; SET LOCAL lock_timeout='400ms'; ";
const visible = `v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    AND i.vehicle_image_gallery_eligible IS TRUE AND i.is_sensitive IS FALSE
    AND i.is_duplicate IS NOT TRUE AND i.is_document IS NOT TRUE AND i.is_superseded IS NOT TRUE`;
const digest = "encode(sha256(convert_to(i.image_url,'UTF8')),'hex')";

// Qualify at most one candidate per sale. An inferred date or a vehicle
// primary on its own cannot establish that the photograph was in this ad.
export function candidateSql(lots) {
  if (!lots.length || lots.length > 2) throw Error('Expected the opening auction pair');
  const ids = lots.map(l => uuidSql(l.id)).join(',');
  return limits + `SELECT a.id AS sale, media.image_id, media.digest
FROM public.auction_events_canonical a
JOIN public.vehicles v ON v.id=a.vehicle_id
JOIN public.listing_page_photo_evidence p ON p.auction_event_id=a.id AND p.vehicle_id=a.vehicle_id
  AND rtrim(p.listing_url,'/')=rtrim(a.source_url,'/')
  AND p.platform='bat' AND p.http_status=200 AND p.retired_at IS NULL
  AND p.page_fetched_at BETWEEN a.auction_end_date AND now()
JOIN LATERAL (
  SELECT i.id AS image_id, ${digest} AS digest
  FROM public.vehicle_image_listing_links l
  JOIN public.vehicle_images_public i ON i.id=l.image_id AND i.vehicle_id=l.vehicle_id
    AND i.image_url=l.cited_image_url
  WHERE l.auction_event_id=a.id AND l.vehicle_id=a.vehicle_id AND l.retired_at IS NULL
    AND rtrim(l.listing_url,'/')=rtrim(a.source_url,'/') AND l.created_at<=now()
    AND l.listing_end_date=(a.auction_end_date AT TIME ZONE 'UTC')::date
    AND ${visible}
    AND i.image_url LIKE 'https://bringatrailer.com/wp-content/uploads/%'
    AND public.bat_upload_key(i.image_url)=ANY(p.gallery_keys)
    AND NOT EXISTS (
      SELECT 1 FROM public.listing_page_photo_evidence other
      WHERE other.vehicle_id=a.vehicle_id AND other.auction_event_id<>a.id
        AND other.platform='bat' AND other.retired_at IS NULL
        AND public.bat_upload_key(i.image_url)=ANY(other.gallery_keys)
    )
  ORDER BY i.is_primary DESC NULLS LAST, i.position NULLS LAST, i.id LIMIT 1
) media ON true
WHERE a.id IN (${ids}) AND a.source IN ('bat','bringatrailer') AND a.outcome='sold'
ORDER BY a.id;`;
}

// Read every field of the release projection under the same anonymous
// policy as the study. A changed image at the same ID cannot inherit a link.
export function publicSql(candidates) {
  if (candidates.length > 2) throw Error('Too many image candidates');
  const keys = candidates.map(({ sale, image_id, digest }) => {
    if (typeof digest !== 'string' || !/^[0-9a-f]{64}$/.test(digest)) throw Error('Invalid image digest');
    return '(' + uuidSql(sale) + ',' + uuidSql(image_id) + ",'" + digest + "')";
  });
  const held = keys.length ? 'VALUES ' + keys.join(',') : 'SELECT NULL::uuid,NULL::uuid,NULL::text WHERE false';
  return limits + `SET LOCAL ROLE anon; SET LOCAL "request.jwt.claims"='{"role":"anon"}';
SET LOCAL "request.jwt.claim.sub"=''; SET LOCAL "request.jwt.claim.role"='anon';
WITH wanted(sale,image_id,digest) AS (${held}), matched AS (
  SELECT a.id, a.vehicle_id, a.source_url, a.auction_end_date, i.id AS image_id, i.image_url
  FROM wanted w
  JOIN public.auction_events a ON a.id=w.sale
  JOIN public.vehicles v ON v.id=a.vehicle_id
  JOIN public.vehicle_images_public i ON i.id=w.image_id AND i.vehicle_id=v.id AND ${digest}=w.digest
  WHERE a.outcome='sold' AND a.source IN ('bat','bringatrailer') AND ${visible}
)
SELECT current_user, auth.role(), auth.uid() AS viewer, now() AS checked,
  coalesce(jsonb_agg(m ORDER BY m.id),'[]'::jsonb) AS photos FROM matched m;`;
}
