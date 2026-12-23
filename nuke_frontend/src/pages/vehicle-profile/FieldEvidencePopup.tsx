/**
 * FieldEvidencePopup — the click-through terminus for any dossier field.
 *
 * Shows the value, source claims, qualified image citations and related image areas.
 * This is the reusable pattern for the computation surface's "every data point is a query" principle.
 *
 * See: docs/library/technical/design-book/09-click-through-chains.md
 */
import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { humanSourceName, sourceLogoUrl } from '../../live/liveFloorDisplay';
import { Rows, Row, day, itemLabel, valueText } from '../../kit';
import PrefetchLink from '../../components/PrefetchLink';
import { Button } from '../../components/ui/button';
import { usePopup } from '../../components/popups/usePopup';
import { useVehicleImageEvidence, relatedFieldImages, referenceFieldImages, isReferenceImage, hasImageAnalysis, webSourceUrl, heroFacetImages } from './hooks/useVehicleImageEvidence';
import { useFieldProvenance, citedFieldImages, currentImageObservations, evidenceRelationLabel, provenanceCoverageUnavailable, formatProvenanceValue, groupRepeatedReports, ENGINE_PROPERTY_IDS, withheldFieldWords } from './hooks/useFieldProvenance';
import { useFieldEvidence, type FieldEvidenceGroup } from './hooks/useFieldEvidence';
import FieldProvenanceDrawer from './FieldProvenanceDrawer';
import { CorrectionReceipt } from './FinancialReceiptRecords';
import { optimizeImageUrl } from '../../lib/imageOptimizer';
import { openVehiclePhoto } from './VehiclePhotoLightbox';
import type { FieldProvenance } from './hooks/useFieldProvenance';
import type { EvidenceImage } from './hooks/useVehicleImageEvidence';
import type { FeedVehicle } from '../../feed/types/feed';
import { VEHICLE_POPUP_COLUMNS } from '../../components/popups/vehiclePopupColumns';
import type { Vehicle } from './types';
import { ListingChassis, listingChassis } from './ListingChassis';
import './vehicle-evidence.css';

const VehiclePopup = React.lazy(() => import('../../components/popups/VehiclePopup').then(module => ({ default: module.VehiclePopup })));

type ProfileFieldContext = {
  subject: Pick<Vehicle, 'id' | 'make' | 'model' | 'year'> & Partial<Vehicle>;
  matchField?: string;
};

interface FieldEvidencePopupProps {
  field: string;
  label: string;
  value: string;
  vehicleId: string;
  evidence?: FieldEvidenceGroup;
  /** Optional VIN decode data (passed for VIN field) */
  vinDecode?: Record<string, any> | null;
  context?: ProfileFieldContext;
  presentation?: 'citations';
  listingSubject?: Vehicle;
}

/** The selected attribute remains framed by this vehicle; peer matches never replace its evidence. */
function FieldContext({ field, label, value, context, answer, reports, images, references, details }: {
  field: string; label: string; value: string; context: ProfileFieldContext; answer: React.ReactNode;
  reports: FieldProvenance['observations']; images: EvidenceImage[]; references: EvidenceImage[]; details: React.ReactNode;
}) {
  const { openPopup } = usePopup();
  const subject = context.subject;
  const canScope = !!subject.make && !!subject.model && field !== 'make';
  const [sameModel, setSameModel] = useState(true);
  // The click shows its answer at once: peers load with the popup, no second click to reveal them.
  const showPeers = true;
  const matchField = context.matchField || field;
  const allowed = ['year', 'make', 'model', 'series', 'trim', 'body_style', 'drivetrain', 'transmission', 'transmission_model'];
  const subjectValue = (key: string) => subject[key as keyof Vehicle];
  const filters: [string, string | number][] = allowed.includes(matchField)
    ? [[matchField, matchField === 'year' ? Number(value) : String(subjectValue(matchField) || value)]]
    : field === 'location'
      ? ['city', 'state'].flatMap(key => typeof subjectValue(key) === 'string' && subjectValue(key) ? [[key, subjectValue(key) as string] as [string, string]] : [])
      : field === 'engine_type'
        ? ['engine_type', 'engine_size'].flatMap(key => typeof subjectValue(key) === 'string' && subjectValue(key) ? [[key, subjectValue(key) as string] as [string, string]] : []) : [];
  if (filters.length && canScope && sameModel) {
    filters.push(['make', subject.make!], ['model', subject.model!]);
    if (subject.year) filters.push(['year', subject.year]);
  }
  if (field === 'model' && subject.make) filters.push(['make', subject.make]);
  const peers = useQuery({
    queryKey: ['profile-field-matches', subject.id, filters],
    enabled: showPeers && filters.length > 0,
    staleTime: 60_000,
    queryFn: async ({ signal }) => {
      let query = supabase.from('vehicles').select(`${VEHICLE_POPUP_COLUMNS},thumbnail_url:primary_image_url`, { count: 'exact' })
        .eq('is_public', true).is('deleted_at', null).or('listing_kind.is.null,listing_kind.neq.non_vehicle_item').neq('id', subject.id);
      // Recorded labels differ only by case across sources ("TRANS AM" / "Trans Am"); match them case-insensitively, never by pattern.
      for (const [column, filterValue] of filters) query = typeof filterValue === 'string' && !/[*%_\\]/.test(filterValue)
        ? query.ilike(column, filterValue) : query.eq(column, filterValue);
      const { data, error, count } = await query.order('updated_at', { ascending: false }).limit(8).abortSignal(signal);
      if (error) throw error;
      return { rows: (data || []) as (Pick<FeedVehicle, 'id' | 'year' | 'make' | 'model' | 'trim' | 'thumbnail_url' | 'created_at'> & Partial<FeedVehicle>)[], count };
    },
  });
  const rank = (column: string) => { const at = ['year', 'make', 'model'].indexOf(column); return at < 0 ? 3 : at; };
  const scopeLabel = [...new Set([...filters].sort((a, b) => rank(a[0]) - rank(b[0])).map(([, filterValue]) => String(filterValue)))].join(' ');
  const peerTotal = peers.data?.count ?? peers.data?.rows.length ?? 0;
  const specific = reports.filter((report, index) => reports.findIndex(other => other.id === report.id) === index).filter(report => report.value?.trim().toLowerCase() === value.trim().toLowerCase()
    || (field === 'drivetrain' && /\bNP\d{3}\b|transfer case|t-case/i.test(report.content || '')));
  return <div className="vp-field-context">
    <div className="vp-field-context__answer" aria-label={`${label} source`}>{answer}</div>
    {specific.filter(report => report.content?.trim()).slice(0, 2).map(report => <article key={report.id} className="vp-field-context__report">
      {report.content && <p>{report.content}</p>}
      <small>{(report.source_slug || 'Retained report').replace(/_/g, ' ')}{report.observed_at && <> · {day(report.observed_at)}</>}</small>
    </article>)}
    {images.length > 0 && <section aria-label={`${value} related photographs`}>
      <h3>Related photographs</h3>
      <div className="vp-field-context__images" data-image-context="physical">{images.slice(0, 6).map(image => <button key={image.id} type="button" onClick={() => openVehiclePhoto(image.id)} aria-label={`Inspect ${image.vehicle_zone?.replace(/_/g, ' ') || label}`}>
        <img src={tileUrl(image)} alt="" width={160} height={110} loading="lazy" />
      </button>)}</div>
    </section>}
    {references.length > 0 && <section aria-label={`${value} reference material`}>
      <h3>Reference material</h3>
      <div className="vp-field-context__images" data-image-context="reference">{references.slice(0, 6).map(image => <button key={image.id} type="button" onClick={() => openVehiclePhoto(image.id)} aria-label={`Inspect reference: ${image.vehicle_zone?.replace(/_/g, ' ') || label}`}>
        <img src={tileUrl(image)} alt="" width={160} height={110} loading="lazy" />
      </button>)}</div>
    </section>}
    {filters.length > 0 && field !== 'location' && !(peers.isSuccess && peerTotal === 0) && <section aria-label={`${value} data segment`}>
      <div className="vp-field-context__segment-head">
        <h3>{peers.isSuccess ? (peerTotal === 0 ? `No other public profile is recorded as ${scopeLabel}` : `${peerTotal.toLocaleString('en-US')} other public profile${peerTotal === 1 ? '' : 's'} recorded as ${scopeLabel}`) : `Other profiles recorded as ${scopeLabel}`}</h3>
        {canScope && <button type="button" onClick={() => setSameModel(current => !current)}>{sameModel ? 'Include every make' : `Only ${subject.year || ''} ${subject.make} ${subject.model}`}</button>}
      </div>
      {peers.isPending && <p role="status">Reading related profiles…</p>}
      {peers.isError && <p role="status">Related profiles could not be read. <button type="button" onClick={() => void peers.refetch()}>Retry</button></p>}
      <div className="vp-field-context__peers">{peers.data?.rows.map(peer => <button type="button" key={peer.id} onClick={() => openPopup(
        <React.Suspense fallback={<p role="status">Reading profile…</p>}><VehiclePopup vehicle={peer} showRelatedSales={false} /></React.Suspense>,
        [peer.year, peer.make, peer.model, peer.trim].filter(Boolean).join(' '), 560,
        false,
      )}>
        {peer.thumbnail_url && <img src={optimizeImageUrl(peer.thumbnail_url, 'thumbnail') || peer.thumbnail_url} alt="" width={56} height={42} loading="lazy"
          onError={event => { event.currentTarget.style.visibility = 'hidden'; }} />}
        <span>{[peer.year, peer.make, peer.model, peer.trim].filter(Boolean).join(' ')}</span>
      </button>)}</div>
      {peerTotal > (peers.data?.rows.length ?? 0) && <p className="vp-field-context__note">Newest {peers.data?.rows.length} shown.</p>}
    </section>}
    <details className="vp-field-context__evidence"><summary>Audit trail</summary>{details}</details>
  </div>;
}

/** Popup tiles use the transcoded derivative: originals may be HEIC, which browsers do not render. */
const tileUrl = (image: { thumbnail_url?: string | null; medium_url?: string | null; image_url?: string | null }) =>
  optimizeImageUrl(image.thumbnail_url || image.medium_url || image.image_url, 'thumbnail') || image.thumbnail_url || image.medium_url || image.image_url || '';

const SOURCE_LABELS: Record<string, string> = {
  owner_import_listing: 'Owner listing import',
  gm_vin_chart: 'GM VIN chart (pre-1981)',
  ai_visual: 'Photo reading',
  system_update: 'System update',
  vin_decode: 'VIN decode (NHTSA)',
  nhtsa: 'NHTSA',
  bat: 'Bring a Trailer',
  bat_import: 'Bring a Trailer',
  ai_extraction: 'AI extraction',
  vision: 'Vision analysis',
  user: 'User input',
  enrichment: 'Data enrichment',
};

const TRUST_ORDER = ['vin_decode', 'nhtsa', 'bat', 'user', 'ai_extraction', 'vision', 'enrichment'];

function trustRank(sourceType: string): number {
  const s = sourceType.toLowerCase();
  for (let i = 0; i < TRUST_ORDER.length; i++) {
    if (s.includes(TRUST_ORDER[i])) return i;
  }
  return TRUST_ORDER.length;
}

function sourceLabel(sourceType: string): string {
  const s = sourceType.toLowerCase();
  for (const [key, label] of Object.entries(SOURCE_LABELS)) {
    if (s.includes(key)) return label;
  }
  return sourceType.replace(/_/g, ' ');
}

function recordSummary(count: number, capturedAt: string | null): string {
  return capturedAt ? `${count} records from one capture` : `${count} records from this page`;
}

function recordLabel(entry: FieldProvenance['observations'][number], index: number): string {
  if (entry.extraction_method === 'retained_listing_property_projection_v1') return 'Field reading';
  if (entry.extraction_method === 'retained_native_fields_v1') return 'Listing record';
  return `Record ${index + 1}`;
}

function savedAt(iso: string): string {
  const stamp = new Date(iso);
  if (!Number.isFinite(stamp.getTime()) || !iso.includes('T')) return day(iso);
  return `${day(iso)} · ${stamp.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' })}`;
}

const FieldEvidencePopup: React.FC<FieldEvidencePopupProps> = ({
  field, label, value, vehicleId, evidence, vinDecode, context, presentation, listingSubject,
}) => {
  const { closeTop } = usePopup();
  const reportDetails = (obs: FieldProvenance['observations'][number]) => <>
    {obs.extraction_method === 'backfill-from-vehicles' && <small>Copied from a Nuke vehicle record</small>}
    {(obs.content || obs.source_observation_id) && <details>
      <summary>Read retained evidence</summary>
      {obs.content && <div className="ev-proof-limitation" style={{ whiteSpace: 'pre-wrap' }}>
        <span className="ev-label">OBSERVATION EXCERPT · UP TO 400 CHARACTERS</span>
        <p>{obs.content}</p>
      </div>}
      {obs.source_observation_id && <>
        {/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(obs.source_observation_id)
          && <PrefetchLink to={`/vehicle/${vehicleId}/observation/${obs.source_observation_id}`} onClick={closeTop}>Inspect retained source record</PrefetchLink>}
        <div>Source observation time: {obs.source_observed_at || 'Unknown'} · Source record time: {obs.source_recorded_at || 'Unknown'}</div>
        {obs.source_event_time_status === 'unknown' && <div>Source event time: Unknown</div>}
        {obs.independent_source === false && <p>This report derives from the retained source record; it is not an independent confirmation.</p>}
        {obs.identity_resolution_status === 'unverified' && <p>This report leaves vehicle identity unverified.</p>}
        {obs.factory_configuration_status === 'unknown' && obs.current_configuration_status === 'unknown'
          && <p>Factory and current configuration are unknown in this report.</p>}
      </>}
    </details>}
    <div style={{ color: 'var(--text-secondary)' }}>Observation time: {obs.observed_at ? new Date(obs.observed_at).toLocaleString() : 'Unknown'} · Ingest time: {obs.ingested_at ? new Date(obs.ingested_at).toLocaleString() : 'Unavailable'}</div>
    <div style={{ color: 'var(--text-secondary)' }}>Method: {obs.extraction_method || 'Unavailable'} · Model self-score (not corroboration): {obs.confidence == null ? 'Unavailable' : obs.confidence}</div>
  </>;
  const inventory = useVehicleImageEvidence(vehicleId, context ? field : undefined, field);
  const provenance = useFieldProvenance(vehicleId, field);
  const drivetrainContext = useFieldProvenance(context && field === 'drivetrain' ? vehicleId : '', 'transmission');
  const claims = useFieldEvidence(vehicleId);
  const claimGroup = evidence || claims.evidence[field];
  const contextualRows = inventory.data?.images || [];
  const facetCited = inventory.data?.citedImages || [];
  const facetCitedIds = new Set(facetCited.map(item => item.image.id));
  const rows = [...contextualRows, ...facetCited.map(item => item.image)
    .filter(image => !contextualRows.some(row => row.id === image.id))];
  const images = relatedFieldImages(contextualRows, field).filter(image => !facetCitedIds.has(image.id));
  const references = referenceFieldImages(contextualRows, field).filter(image => !facetCitedIds.has(image.id));
  const citations = citedFieldImages(provenance.data, rows);
  const citedIds = new Set(citations.map(image => image.id));
  const imagesLoading = inventory.isLoading || provenance.isLoading;
  const awaiting = rows.filter(image => !hasImageAnalysis(image)).length;
  const imageReadFailed = !!inventory.error || !!provenance.error || (!provenance.isLoading && provenance.data === null);
  const imageObservations = currentImageObservations(provenance.data, rows);
  const unavailableImageObservations = (provenance.data?.image_observations || [])
    .filter(source => !imageObservations.includes(source));
  const isEngineProperty = !!ENGINE_PROPERTY_IDS[field];
  const resolvedValue = isEngineProperty
    ? (provenance.data?.canonical?.status === 'resolved' ? provenance.data.canonical.value : null)
    : provenance.data?.value;
  const hasClaimImageReference = !!claimGroup?.sources.some(source => source.source_image_id);
  const hasRecordedImageReference = !!inventory.data?.citations?.length || hasClaimImageReference || imageObservations.length > 0 || !!provenance.data?.source_image_url || (provenance.data?.evidence || []).some(source => source.image_id && (source.source !== 'field_evidence' || source.verified === true));

  const sources = claimGroup?.sources || (provenance.data?.evidence || [])
    .filter(source => source.source !== 'field_evidence' || source.verified === true)
    .map((source, index) => ({ id: `${source.source}-${index}`, source_type: source.source_type || source.source, field_value: source.value, created_at: source.at }));
  const sortedSources = [...sources].sort((a, b) => trustRank(a.source_type) - trustRank(b.source_type));

  if (!context && !provenance.isLoading && provenance.data === null && !provenance.error) {
    return <div className="field-evidence-popup"><p role="status">Field evidence is unavailable or this record is private.</p></div>;
  }
  // A field the caller may not read: say it is private, never "no source claim" and never an empty card.
  if (provenance.data?.withheld) {
    return <div className="field-evidence-popup" data-withheld={provenance.data.withheld_reason ?? 'withheld'}>
      <p role="status">{withheldFieldWords(provenance.data.withheld_reason)}</p>
    </div>;
  }
  if (!context && provenanceCoverageUnavailable(provenance.data)) {
    return <div className="field-evidence-popup"><p role="status">Source evidence could not be loaded completely for this field. Coverage is unknown.</p>
      <Button type="button" variant="secondary" disabled={provenance.isFetching} onClick={() => void provenance.refetch()}>Retry source evidence</Button>
    </div>;
  }

  // The value's first click shows the cited object and original quotation.
  // System copies and unrelated area photographs are not additional support.
  if (presentation === 'citations') {
    const chassis = field === 'vin' && !value && listingSubject?.id === vehicleId && !provenance.error
      ? listingChassis(listingSubject, provenance.data) : null;
    const correction = provenance.data?.current_correction;
    const readings = claimGroup?.sources.filter(source => source.source_type !== 'system_update') || [];
    const directValueImages = heroFacetImages(facetCited, inventory.data?.citations || []);
    const imageIds = new Set([
      ...directValueImages.map(image => image.id),
      ...readings.map(source => source.source_image_id),
      ...(provenance.data?.evidence || []).filter(source => source.source !== 'field_evidence').map(source => source.image_id),
      ...imageObservations.map(source => source.image_id),
    ].filter(Boolean));
    const witnesses = rows.filter(image => imageIds.has(image.id));
    const reports = groupRepeatedReports(provenanceCoverageUnavailable(provenance.data) ? [] : provenance.data?.observations || []);
    return <div className="field-citations" aria-label={`${label} sources`}>
      {chassis && <article className="field-citations__report">
        <ListingChassis claim={chassis} />
        <p>One auction listing reports this number. It does not establish the vehicle’s identity.</p>
      </article>}
      {correction && <CorrectionReceipt key={`${vehicleId}:${correction.correction_id}`} vehicleId={vehicleId} citation={correction} />}
      {(imagesLoading || claims.loading) && <p role="status">Reading sources…</p>}
      {(imageReadFailed || claims.error) && <p role="status">Some source evidence could not be read.
        <button type="button" onClick={() => {
          if (inventory.error) void inventory.refetch();
          if (provenance.error) void provenance.refetch();
          if (claims.error) void claims.refetch();
        }}>Retry sources</button>
      </p>}
      {witnesses.map(image => <figure key={image.id}>
        <button type="button" aria-label={`Inspect cited photograph for ${label}`} onClick={() => { closeTop(); openVehiclePhoto(image.id); }}>
          <img src={optimizeImageUrl(image.image_url, 'large') || image.image_url} alt={`Cited photograph for ${label}`} width={900} height={675} />
        </button>
        <figcaption>
          {readings.filter(source => source.source_image_id === image.id).map(source => <div key={source.id}>
            <strong>{source.field_value}</strong>
            {source.extraction_context && <p>{source.extraction_context.replace(/^photo-pipeline landing v\d+:\s*/i, '')}</p>}
            <small>{source.source_type.replace(/_/g, ' ')} reading</small>
          </div>)}
          {imageObservations.filter(source => source.image_id === image.id).map(source => <div key={source.observation_id}>
            {source.image_region?.label && <p>{source.image_region.label}</p>}
            {source.limitation && <p>{source.limitation}</p>}
          </div>)}
        </figcaption>
      </figure>)}
      {!imagesLoading && unavailableImageObservations.map(source => <p key={source.observation_id}>
        Current image citation unavailable. <PrefetchLink to={`/vehicle/${vehicleId}/observation/${source.observation_id}`} onClick={closeTop}>
          Inspect retained source record
        </PrefetchLink>
      </p>)}
      {readings.filter(source => source.source_image_id && !witnesses.some(image => image.id === source.source_image_id)).map(source =>
        <p key={source.id}><PrefetchLink to={`/vehicle/${vehicleId}/image/${source.source_image_id}`} onClick={closeTop}>
          {source.field_value} · inspect cited image
        </PrefetchLink></p>)}
      {reports.map(({ report, repeats, capturedAt }) => {
        const publisher = humanSourceName(report.source_slug) || 'Source report';
        const mark = sourceLogoUrl(report.source_slug);
        const original = webSourceUrl(report.source_url);
        // A page snapshot's generic content can be a title or stylesheet. Only
        // the field reading and its quoted source value describe this datum.
        const fieldValue = report.value?.trim() ? report.value : null;
        const quoted: unknown = report.source_value;
        const excerpt = typeof quoted === 'string' && quoted.trim() ? quoted
          : typeof quoted === 'boolean' || (typeof quoted === 'number' && Number.isFinite(quoted)) ? String(quoted) : null;
        return <article key={report.id} className="field-citations__report">
          <header>
            <strong>{mark && <img src={mark} width={34} height={20} alt="" />}{publisher}</strong>
            {capturedAt ? <small>Captured <time dateTime={capturedAt}>{day(capturedAt)}</time></small>
              : report.ingested_at && <small>Saved <time dateTime={report.ingested_at}>{day(report.ingested_at)}</time></small>}
          </header>
          {report.extraction_method === 'backfill-from-vehicles' && <small>Copied from a Nuke vehicle record</small>}
          {fieldValue && <p className="field-citations__reported-value">{fieldValue}</p>}
          {excerpt && excerpt !== fieldValue && <blockquote>{excerpt}</blockquote>}
          {!fieldValue && !excerpt && <p>This report has no recorded field reading.</p>}
          <div className="field-citations__actions">
            {original && <a href={original} target="_blank" rel="noopener noreferrer">Open original source</a>}
            {!repeats.length && <PrefetchLink to={`/vehicle/${vehicleId}/observation/${report.id}`} onClick={closeTop}>Inspect source record</PrefetchLink>}
          </div>
          {repeats.length > 0 && <details className="field-citations__records">
            <summary>{recordSummary(repeats.length + 1, capturedAt)}</summary>
            <small>Saved by Nuke · local time</small>
            {[report, ...repeats].map((entry, index) => (
              <PrefetchLink key={entry.id} to={`/vehicle/${vehicleId}/observation/${entry.id}`} onClick={closeTop}>
                <span>{recordLabel(entry, index)}</span>
                {entry.ingested_at && <small><time dateTime={entry.ingested_at}>{savedAt(entry.ingested_at)}</time></small>}
              </PrefetchLink>
            ))}
          </details>}
        </article>;
      })}
      {!chassis && !correction && !imagesLoading && !claims.loading && !imageReadFailed && !claims.error && witnesses.length === 0 && imageIds.size === 0 && reports.length === 0 &&
        <p>{value ? `“${value}” has no supporting citation in this field’s reader.` : 'This field’s reader has no supporting citation.'}</p>}
      {(field === 'trim' || field === 'engine_type' || field === 'engine_size') && witnesses.length > 0 &&
        <p className="field-citations__note">Lettering identifies what is written on the part. Factory trim and engine specification need their own evidence.</p>}
    </div>;
  }

  const evidenceContent = (
    <div className="field-evidence-popup">
      <header className="field-evidence-heading">
        <div className="ev-label">{label}</div>
        {!isEngineProperty && <div className={`field-evidence-value${field === 'vin' ? ' field-evidence-value--identifier' : ''}`}>{value}</div>}
      </header>

      {provenance.data?.current_correction && <CorrectionReceipt key={`${vehicleId}:${provenance.data.current_correction.correction_id}`} vehicleId={vehicleId} citation={provenance.data.current_correction} />}

      {provenance.data && <div style={{ marginBottom: 8 }}>
        <span className="ev-label">{isEngineProperty ? 'RESOLVED SOURCE CLAIM' : 'RECORDED VEHICLE VALUE'}</span>{' '}
        <strong>{resolvedValue ? formatProvenanceValue(field, resolvedValue) : 'Unknown'}</strong>
        {isEngineProperty && provenance.data.canonical?.status === 'unavailable'
          ? <p role="status">The resolved value could not be read. Source reports below remain attributed claims.</p>
          : !resolvedValue && <p>The canonical value is unknown. Source reports below remain attributed claims.</p>}
        {isEngineProperty && resolvedValue && <p>Resolved from retained reports; this does not establish factory or current physical configuration.</p>}
        {field === 'vin' && (provenance.data as any).identifier_consensus?.citation_summary && <p role="status" data-testid="identifier-consensus">
          {(provenance.data as any).identifier_consensus.status === 'resolved' ? 'Corroborated by ' : 'Claimed by '}
          {(provenance.data as any).identifier_consensus.citation_summary}
          {(provenance.data as any).identifier_consensus.status === 'conflict' ? ' · sources disagree' : ''}
        </p>}
        {claimGroup?.hasConflict && claimGroup.conflictType === 'genuine'
          ? <p role="status">Source claims differ. No resolution is established by this display.</p>
          : sortedSources.length > 1 && <p role="status">Multiple source claims are shown. This display does not establish whether differences have been resolved.</p>}
      </div>}

      {/* VIN decode section */}
      {field === 'vin' && vinDecode && Object.keys(vinDecode).length > 0 && (
        <div style={{ marginBottom: '8px' }}>
          <div className="field-evidence-section-title">
            NHTSA decode
          </div>
          <div className="field-evidence-decode">
            {Object.entries(vinDecode)
              .filter(([, v]) => v != null && v !== '' && v !== 'Not Applicable')
              .slice(0, 12)
              .map(([k, v]) => (
                <React.Fragment key={k}>
                  <span className="field-evidence-term">
                    {k.replace(/_/g, ' ')}
                  </span>
                  <span>{String(v)}</span>
                </React.Fragment>
              ))
            }
          </div>
        </div>
      )}

      {/* Evidence sources */}
      {claimGroup && claimGroup.sources.length > 0 ? <FieldProvenanceDrawer
        fieldName={field} fieldLabel={label} group={claimGroup} isOpen onToggle={() => {}} onNavigate={closeTop}
        drawerId={`popup-provenance-${field}`}
      /> : sortedSources.length > 0 && (
        <div style={{ marginBottom: '8px' }}>
          <div className="field-evidence-section-title">
            {sortedSources.length} source claim{sortedSources.length !== 1 ? 's' : ''}
          </div>
          {sortedSources.map((src, i) => (
            <div key={src.id || i} className="field-evidence-source-claim">
              <span className="field-evidence-term">{sourceLabel(src.source_type)}</span>
              <span>{src.field_value || '\u2014'}</span>
            </div>
          ))}
        </div>
      )}
      {claims.error && <p role="status">Claim details and correction history could not be read.</p>}
      {claims.loading && <p role="status">Reading claim details and correction history…</p>}

      {/* Claim-specific references from the existing provenance reader. */}
      {!imagesLoading && facetCited.length > 0 && <div className="ev-citation-grid">
        {facetCited.filter(item => !citedIds.has(item.image.id)).map(({ image, citations: associations }) => <article key={image.id} className="ev-image-proof">
          <button type="button" aria-label={`Inspect cited photograph for ${label}`} onClick={() => { closeTop(); openVehiclePhoto(image.id); }}>
            <img src={optimizeImageUrl(image.image_url, 'medium') || image.image_url} alt={`Cited source for ${label.toLowerCase()}`} width={900} height={675} loading="lazy" />
          </button>
          {associations.map((citation, index) => <p key={index}>
            {{ current: 'Current', as_built: 'As built', decode: 'Decoded', derived: 'Derived' }[citation.facet]} · {itemLabel({ key: citation.itemKey, facet: citation.facet })} · {' '}
            {{ source: 'Source reading', conflict_side: 'Conflicting report', examined: 'Examined source', availability: 'Availability reference' }[citation.relation]}
            {valueText(citation.sideValue ?? citation.source.value) && `: ${valueText(citation.sideValue ?? citation.source.value)}`}
          </p>)}
        </article>)}
      </div>}
      {!imagesLoading && citations.length > 0 && (
        <div className="field-image-citations">
          <div className="ev-label">IMAGE-CITED OBSERVATIONS · {citations.length} IMAGE{citations.length !== 1 ? 'S' : ''}</div>
          <p>Ordered by coded specification, visible appearance/control, then component inference. This is an inspection order, not a probability of correctness.</p>
          <div className="ev-citation-grid">
            {citations.map(image => (
              <article key={image.id} className="ev-image-proof">
                <a href={image.image_url} target="_blank" rel="noopener noreferrer">
                  <img src={image.medium_url || optimizeImageUrl(image.image_url, 'medium') || image.image_url} alt={`Cited source for ${label.toLowerCase()}`} width={900} height={675} loading="lazy" />
                  <span>Inspect source image {image.id.slice(0, 8)} ↗</span>
                </a>
                {imageObservations.filter(obs => obs.image_id === image.id).map(obs => (
                  <div key={obs.observation_id} className="ev-image-assessment">
                    <span className="ev-label">{evidenceRelationLabel(obs.visual_relation)}</span>
                    <strong>{obs.value || 'Value not recorded'}</strong>
                    {obs.image_region?.label && <p>Visible region: {obs.image_region.label}</p>}
                    {obs.limitation && <p className="ev-proof-limitation">{obs.limitation}</p>}
                    {obs.reference?.url && /^https:\/\//.test(obs.reference.url) && <a href={`${obs.reference.url}#page=${obs.reference.pdf_page || 1}`} target="_blank" rel="noopener noreferrer">Manufacturer reference · PDF page {obs.reference.pdf_page || 'unknown'} ↗</a>}
                    <p className="ev-footnote">Agent review · {obs.observed_at ? day(obs.observed_at) : 'Review time unknown'} · Capture time unknown{obs.agent_model ? ` · ${obs.agent_model}` : ' · Model identifier not recorded'}</p>
                  </div>
                ))}
                {imageObservations.every(obs => obs.image_id !== image.id) && <p>Legacy recorded image citation. Its observation detail is not available here.</p>}
              </article>
            ))}
          </div>
          {imageObservations.length > 1 && imageObservations.every(obs => obs.source_family && obs.source_family === imageObservations[0].source_family) && <p className="ev-footnote">These photographs come from the same source family. Multiple views are not independent source confirmations.</p>}
        </div>
      )}
      {groupRepeatedReports((provenance.data?.observations || []).filter(obs => !imageObservations.some(imageObs => imageObs.observation_id === obs.id)),
        provenance.data?.canonical?.observation_id).map(({ report: obs, repeats, capturedAt }) => (
        <div key={obs.id} className="field-evidence-report">
          <div className="ev-label">SOURCE REPORT · <PrefetchLink to={`/vehicle/${vehicleId}/observation/${obs.id}`} onClick={closeTop}>Inspect observation {obs.id}</PrefetchLink></div>
          {isEngineProperty && provenance.data?.canonical?.observation_id === obs.id && <div className="ev-label">RESOLVED REPORT</div>}
          {webSourceUrl(obs.source_url) ? <a href={webSourceUrl(obs.source_url)!} target="_blank" rel="noopener noreferrer">{obs.source_slug || 'Source observation'} ↗</a> : <span>{obs.source_slug || 'Source observation'} · Link unavailable</span>}
          <span> · {obs.value ? formatProvenanceValue(field, obs.value) : 'Value not recorded'}</span>
          {repeats.length > 0 && <details>
            <summary>{recordSummary(repeats.length + 1, capturedAt)}</summary>
            <p>These records repeat one source claim. They come from the same listing.</p>
            {repeats.map(repeat => (
              <div key={repeat.id}>
                <PrefetchLink to={`/vehicle/${vehicleId}/observation/${repeat.id}`} onClick={closeTop}>Inspect observation {repeat.id}</PrefetchLink>
                {repeat.source_observation_id ? reportDetails(repeat)
                  : <span> · Observation time: {repeat.observed_at ? new Date(repeat.observed_at).toLocaleString() : 'Unknown'}</span>}
              </div>
            ))}
          </details>}
          {reportDetails(obs)}
        </div>
      ))}
      {/* A zone match identifies an area to inspect; it does not support a particular claim. */}
      {!imagesLoading && images.length > 0 && (
        <div>
          <div className="field-evidence-section-title">
            Related images · Area match ({images.length})
          </div>
          <p>Area matches help inspection; they do not confirm {value}.</p>
          <div className="field-evidence-related-images" data-image-context="physical">
            {images.map(img => (
              <a href={img.image_url} target="_blank" rel="noopener noreferrer" key={img.id} aria-label={`Inspect related image: ${(img.vehicle_zone || field).replace(/_/g, ' ')}`}>
                <img
                  src={img.thumbnail_url || optimizeImageUrl(img.image_url, 'thumbnail') || img.image_url}
                  alt={img.vehicle_zone || field}
                  width={150} height={150}
                  loading="lazy"
                />
                {img.vehicle_zone && (
                  <span>
                    {img.vehicle_zone.replace(/_/g, ' ')}
                  </span>
                )}
              </a>
            ))}
          </div>
        </div>
      )}

      {!imagesLoading && references.length > 0 && <div>
        <div className="field-evidence-section-title">Reference material ({references.length})</div>
        <div className="field-evidence-related-images" data-image-context="reference">
          {references.map(img => <a href={img.image_url} target="_blank" rel="noopener noreferrer" key={img.id} aria-label={`Inspect reference: ${(img.vehicle_zone || field).replace(/_/g, ' ')}`}>
            <img src={img.thumbnail_url || optimizeImageUrl(img.image_url, 'thumbnail') || img.image_url} alt={img.vehicle_zone || field} width={150} height={150} loading="lazy" />
          </a>)}
        </div>
      </div>}

      {provenance.isLoading && <p role="status">Reading source evidence…</p>}
      {inventory.isLoading && <p role="status">Reading image evidence…</p>}
      {provenance.error && <div className="field-evidence-read-status">
        <p role="alert">Source evidence could not be read. Its absence has not been established.</p>
        <Button type="button" variant="secondary" disabled={provenance.isFetching} onClick={() => void provenance.refetch()}>Retry source evidence</Button>
      </div>}
      {inventory.error && <div className="field-evidence-read-status">
        <p role="alert">Image evidence could not be read. Its absence has not been established.</p>
        <Button type="button" variant="secondary" disabled={inventory.isFetching} onClick={() => void inventory.refetch()}>Retry image evidence</Button>
      </div>}
      {!imagesLoading && !imageReadFailed && citations.length === 0 && (
        <div className="field-evidence-gap">
          <div className="ev-label">{hasRecordedImageReference ? 'IMAGE CITATION OUTSIDE CURRENT GALLERY' : 'IMAGE CITATION MISSING'}</div>
          <p>{hasClaimImageReference ? 'The claim records an image reference above. Inspect that record for its attribution and supersession history.' : hasRecordedImageReference ? 'An image reference exists but could not be validated in the visible inventory.' : `No image citation is recorded for ${label.toLowerCase()}.`}</p>
          {awaiting > 0 && <p><strong>{awaiting}</strong> of {rows.length} visible image records are not marked complete by the image-processing pipeline. They may contain relevant evidence.</p>}
          {images.length === 0 && awaiting === 0 && <p>No matching image area is indexed in the records read.</p>}
          {inventory.data && !inventory.data.complete && <p>Showing {rows.length} of {inventory.data.total ?? 'an unknown number of'} visible records. This is a partial inventory.</p>}
        </div>
      )}
      {!imagesLoading && !imageReadFailed && sortedSources.length === 0 && citations.length === 0 && !provenance.data?.observations.length && <p>No source claim was returned for this field. The displayed value needs a source.</p>}
    </div>
  );
  // First line of the click: the value, who recorded it and when, or that nothing does.
  const leadClaim = sortedSources[0];
  const leadReport = provenanceCoverageUnavailable(provenance.data) ? undefined : provenance.data?.observations?.[0];
  const shortDay = (at?: string | null) => at ? day(at) : null;
  const subject = context?.subject as (Partial<Vehicle> & { is_replica?: boolean | null }) | undefined;
  // A tribute's trim is the record's trim under tribute_badge_rule_v1 (migration 20261110090000): no factory badge.
  const tribute = field === 'trim' && !!subject?.is_replica && !!subject?.trim;
  const recorded = leadClaim?.field_value ?? leadReport?.value ?? null;
  // A VIN decode is the registry reading; it leads over listing, photo and system claims.
  const vinReport = leadReport?.extraction_method?.startsWith('vin_decode') ? leadReport : undefined;
  // Distinct sources by key: the observation writer mirrors each report into field_evidence, so a report
  // and its field claim share one source key (e.g. gm_vin_chart) and count once.
  const sourceCount = new Set([
    ...(claimGroup?.sources.map(source => source.source_type) ?? []),
    ...(provenanceCoverageUnavailable(provenance.data) ? [] : provenance.data?.observations ?? []).map(report => report.source_slug || 'report'),
  ]).size;
  const methodReport = vinReport ?? (!leadClaim ? leadReport : undefined);
  const reportSource = (report: NonNullable<typeof leadReport>) => {
    const name = sourceLabel(report.source_slug || 'Source report');
    const url = webSourceUrl(report.source_url);
    return url ? <a href={url} target="_blank" rel="noopener noreferrer">{name} ↗</a> : name;
  };
  const answer = imagesLoading || claims.loading ? <p role="status">Reading source…</p> : <Rows title="This vehicle">
    <Row label={label.replace(/^./, c => c.toUpperCase())}>{value}</Row>
    {tribute && <Row label="Recorded trim">{subject!.trim}</Row>}
    {tribute && <Row label="Tribute">Yes · vehicles.is_replica</Row>}
    {tribute && <Row label="Rule">tribute_badge_rule_v1 · a tribute earns no factory trim badge</Row>}
    {!tribute && recorded && recorded.trim().toLowerCase() !== value.trim().toLowerCase() && <Row label="Recorded">{recorded}</Row>}
    <Row label="Source">{provenance.data?.current_correction ? 'Receipt correction'
      : vinReport ? reportSource(vinReport)
        : leadClaim ? sourceLabel(leadClaim.source_type)
          : leadReport ? reportSource(leadReport)
            : 'None admitted'}</Row>
    {vinReport && subject?.vin && <Row label="Read from VIN">{subject.vin}</Row>}
    {methodReport?.extraction_method && <Row label="Method" role="caption">{methodReport.extraction_method}</Row>}
    {(provenance.data?.current_correction?.page_date || vinReport?.observed_at || (leadClaim && !leadClaim.source_type.startsWith('agent_') && leadClaim.created_at) || leadReport?.observed_at)
      && <Row label="Recorded on">{shortDay(provenance.data?.current_correction?.page_date || vinReport?.observed_at || (leadClaim && !leadClaim.source_type.startsWith('agent_') ? leadClaim.created_at : null) || leadReport?.observed_at)}</Row>}
    {sourceCount > 1 && <Row label="Other sources" role="measure">{sourceCount - 1}</Row>}
  </Rows>;
  return context ? <FieldContext field={field} label={label} value={value} context={context} answer={answer}
    reports={[
      ...(provenanceCoverageUnavailable(provenance.data) ? [] : provenance.data?.observations || []),
      ...(context && field === 'drivetrain' && !provenanceCoverageUnavailable(drivetrainContext.data)
        ? (drivetrainContext.data?.observations || []).filter(report => /\bNP\d{3}\b|transfer case|t-case/i.test(report.content || '')) : []),
    ]}
    images={[...citations.filter(image => !isReferenceImage(image)), ...images.filter(image => !citedIds.has(image.id))]}
    references={[...citations.filter(isReferenceImage), ...references.filter(image => !citedIds.has(image.id))]}
    details={provenanceCoverageUnavailable(provenance.data)
      ? <p role="status">Source evidence could not be loaded completely for this field. <Button type="button" variant="secondary" disabled={provenance.isFetching} onClick={() => void provenance.refetch()}>Retry source evidence</Button></p>
      : !provenance.isLoading && provenance.data === null && !provenance.error
        ? <p role="status">Field evidence is unavailable or this record is private.</p> : evidenceContent} /> : evidenceContent;
};

export default FieldEvidencePopup;
