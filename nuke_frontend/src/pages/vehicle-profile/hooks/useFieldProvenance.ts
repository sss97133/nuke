/** Reuse the existing, access-gated spec drill RPC; never render its image URLs unchecked. */
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useAuthContext } from '../../../contexts/AuthContext';
import type { EvidenceImage } from './useVehicleImageEvidence';

export interface ProvenanceCitation {
  source: string;
  value: string | null;
  source_type: string | null;
  confidence: number | null;
  verified: boolean | null;
  image_id: string | null;
  at: string | null;
}
export interface ImageObservation {
  observation_id: string;
  image_id: string;
  image_url: string;
  /** Original observation URL, when supplied by the current witness reader. */
  source_url?: string | null;
  value: string | null;
  source_slug: string | null;
  observed_at: string | null;
  ingested_at: string | null;
  extraction_method: string | null;
  agent_model: string | null;
  claim_role: string | null;
  visual_relation: string | null;
  limitation: string | null;
  image_region: { label?: string } | null;
  reference?: { url?: string; title?: string; pdf_page?: number; supplementary_pdf_page?: number } | null;
  source_family?: string | null;
  is_inferred: boolean | null;
}
export interface FieldProvenance {
  identifier_consensus?: {
    kind: string; method: string; status: string; canonical_value: string | null;
    citation_summary: string | null; shared_with_vehicles: number;
    values: {
      value: string; value_norm: string; independent_sources: number; citations: number; images: number;
      evidence_mix: Record<string, number>; text_sources: string[] | null; rule_flags: string[] | null;
      current_chassis_listing?: string;
      current_chassis_rule?: string;
    }[];
  } | null;
  field: string;
  vehicle_id?: string;
  value: string | null;
  /** get_field_provenance's withheld shape (20261125175500): the caller may not read this field; value and evidence are empty. */
  withheld?: boolean;
  /** 'column_not_public' | 'field_not_recognized' */
  withheld_reason?: string | null;
  current_correction?: {
    correction_id: string; value: string; receipt_id: string; document_id: string;
    source_table: 'vehicle_documents' | 'vehicle_images'; page_date: string; recorded_at: string;
  } | null;
  /** Existing canonical owner, qualified against the access-gated report collection. */
  canonical?: { status: 'resolved' | 'unknown' | 'unavailable'; value?: string; observation_id?: string };
  inline_source: string | null;
  source_image_url: string | null;
  evidence: ProvenanceCitation[];
  image_observations?: ImageObservation[];
  coverage?: {
    contract: 'field_provenance_aggregate_cap_v1';
    status: 'complete_current_reader' | 'refused_input_limit';
    collectionRowLimit: number;
    scanRowsBounded: false;
    responseBytesBounded: false;
  };
  observations: {
    id: string; value: string | null; source_slug: string | null; source_url: string | null; observed_at: string | null;
    // Optional until the extended reader deployment has been verified.
    ingested_at?: string | null; extraction_method?: string | null; confidence?: number | null;
    kind?: string | null;
    /** Existing reader returns at most 400 characters of observation content, not the complete source. */
    content?: string | null;
    source_observation_id?: string | null;
    source_capture_sha256?: string | null; source_extraction_method?: string | null;
    /** Original quotation, returned by the typed retained reader. */
    source_value?: string | null;
    source_observed_at?: string | null;
    source_recorded_at?: string | null;
    source_event_time_status?: string | null;
    independent_source?: boolean | null;
    identity_resolution_status?: string | null;
    factory_configuration_status?: string | null;
    current_configuration_status?: string | null;
  }[];
}

type ProvenanceObservation = FieldProvenance['observations'][number];

type ReportGroup<T> = { report: T; repeats: T[]; capturedAt: string | null };

function nativePage(report: ProvenanceObservation): boolean {
  return report.kind === 'listing' && report.extraction_method === 'retained_native_fields_v1'
    && !report.source_observation_id && !!report.source_slug && !!report.source_url
    && /^[a-f0-9]{64}$/.test(report.source_capture_sha256 ?? '')
    && !!report.observed_at && Number.isFinite(Date.parse(report.observed_at));
}

/** A field projected from a retained page can repeat the listing's own reading.
 * Follow the explicit parent only when the page, clocks, value and quotation agree. */
function listingFor<T extends ProvenanceObservation>(row: T, byId: Map<string, T>): T {
  if (row.kind !== 'specification' || row.extraction_method !== 'retained_listing_property_projection_v1'
    || row.source_extraction_method !== 'retained_native_fields_v1' || row.independent_source !== false
    || !row.source_observation_id || !row.source_recorded_at || !row.value) return row;
  const parent = byId.get(row.source_observation_id);
  if (!parent || !nativePage(parent) || parent.source_url !== row.source_url || parent.source_slug !== row.source_slug
    || parent.value !== row.value || parent.observed_at !== row.source_observed_at
    || parent.ingested_at !== row.source_recorded_at || row.observed_at !== row.source_recorded_at
    || (row.source_capture_sha256 != null && row.source_capture_sha256 !== parent.source_capture_sha256)) return row;
  if (parent.source_value !== row.source_value
    && String(parent.source_value ?? parent.value) !== String(row.source_value ?? row.value)) return row;
  return parent;
}

/** One source claim can have several readings. Keep each row and its link.
 * Only matching archived bytes and capture clocks support a single capture. */
export function groupRepeatedReports<T extends ProvenanceObservation>(observations: T[], preferredId?: string | null): ReportGroup<T>[] {
  const byId = new Map(observations.map(row => [row.id, row]));
  const groups = new Map<string, ReportGroup<T>>();
  for (const observation of observations) {
    const basis = listingFor(observation, byId);
    const key = basis.source_url
      ? JSON.stringify([basis.source_url, basis.source_slug, basis.value, basis.source_value ?? null,
        basis.source_value == null ? basis.content ?? null : null, basis.extraction_method ?? null])
      : `observation:${basis.id}`;
    const group = groups.get(key);
    const capturedAt = nativePage(basis) ? basis.observed_at : null;
    if (!group) {
      groups.set(key, { report: observation, repeats: [], capturedAt });
      continue;
    }
    const first = listingFor(group.report, byId);
    if (capturedAt !== group.capturedAt || first.source_capture_sha256 !== basis.source_capture_sha256) group.capturedAt = null;
    if (observation.id === preferredId || (group.report.id !== preferredId && first.id === observation.id)) {
      group.repeats.unshift(group.report);
      group.report = observation;
    } else group.repeats.push(observation);
  }
  return Array.from(groups.values());
}

export function provenanceCoverageUnavailable(provenance: FieldProvenance | null | undefined) {
  return !!provenance?.coverage && provenance.coverage.status !== 'complete_current_reader';
}

/** A retained image ID cannot transfer an old reading onto replacement bytes. */
export function currentImageObservations(provenance: FieldProvenance | null | undefined, images: EvidenceImage[]) {
  if (!provenance || provenanceCoverageUnavailable(provenance)) return [];
  const current = new Map(images.map(image => [image.id, image.image_url]));
  return (provenance.image_observations || []).filter(observation => {
    const url = current.get(observation.image_id);
    return !!url && observation.image_url === url
      && (observation.source_url == null || observation.source_url === url);
  });
}

export function citedFieldImages(provenance: FieldProvenance | null | undefined, images: EvidenceImage[]) {
  if (!provenance || provenanceCoverageUnavailable(provenance)) return [];
  // Recheck returned citations against this vehicle's independently filtered
  // image inventory; an arbitrary source URL is not a joined image reference.
  const ids = new Set(provenance.evidence
    .filter(e => e.source !== 'field_evidence' || e.verified === true)
    .map(e => e.image_id).filter(Boolean));
  const currentObservations = currentImageObservations(provenance, images);
  for (const observation of currentObservations) ids.add(observation.image_id);
  return images.filter(image => ids.has(image.id)).sort((a, b) => {
    const priority = (id: string) => Math.min(3, ...currentObservations.filter(o => o.image_id === id).map(o => evidenceOrder(o.visual_relation)));
    return priority(a.id) - priority(b.id);
  });
}

/** An explicit inspection order, not a calibrated truth probability. */
export function evidenceOrder(relation: string | null): number {
  return relation === 'direct_code' ? 0 : relation === 'direct_visual' ? 1 : relation === 'component_inference' ? 2 : 3;
}
export function evidenceRelationLabel(relation: string | null): string {
  return relation === 'direct_code' ? 'CODED SPECIFICATION' : relation === 'direct_visual' ? 'VISIBLE APPEARANCE / CONTROL' : relation === 'component_inference' ? 'COMPONENT INFERENCE' : 'RECORDED CITATION';
}

// Ratified core properties; engine_size remains the original combined source field.
export const ENGINE_PROPERTY_IDS: Record<string, string> = {
  engine_configuration: 'c0f743ae-dc94-4dfd-98ef-514b76f74a9b',
  engine_displacement_l: '66b2f1f6-b714-4ac0-85b6-60ba89529c1a',
};

export function bindEngineCanonical(vehicleId: string, field: string, provenance: FieldProvenance, rows: any[]): NonNullable<FieldProvenance['canonical']> {
  const row = rows.length === 1 ? rows[0] : null;
  const report = provenance.observations.find(o => o.id === row?.observation_id);
  const value = row?.structured_data?.[field];
  const validValue = field === 'engine_displacement_l'
    ? typeof value === 'number' && Number.isFinite(value) && value > 0
    : field === 'engine_configuration' && typeof value === 'string' && value.trim().length > 0;
  if (!ENGINE_PROPERTY_IDS[field] || provenance.field !== field || provenance.vehicle_id !== vehicleId
    || provenanceCoverageUnavailable(provenance) || !report || !validValue
    || row.vehicle_id !== vehicleId || row.property_id !== ENGINE_PROPERTY_IDS[field]
    || row.discriminator_value !== '__single__' || report.value !== String(value)) return { status: 'unknown' };
  return { status: 'resolved', value: String(value), observation_id: row.observation_id };
}

export function formatProvenanceValue(field: string, value: string): string {
  return field === 'engine_displacement_l' ? `${value} L` : value;
}

/** The withheld shape in words, the same on web and iOS (FieldProvenance.withheldWords). One renderer for every field. */
export function withheldFieldWords(reason: string | null | undefined): string {
  if (reason === 'column_not_public') return 'Private: only the owner and the people tied to this car can see this field.';
  if (reason === 'field_not_recognized') return 'This record has no field by that name.';
  return 'Withheld for this viewer.';
}

export function useFieldProvenance(vehicleId: string, field: string) {
  const { user, loading: authLoading } = useAuthContext();
  const read = useQuery({
    queryKey: ['field-provenance', vehicleId, field, user?.id ?? 'anonymous'],
    enabled: !!vehicleId && !!field && !authLoading,
    staleTime: 60_000,
    queryFn: async ({ signal }) => {
      const controller = new AbortController();
      const abort = () => controller.abort();
      signal.addEventListener('abort', abort, { once: true });
      const timeout = setTimeout(abort, 12_000);
      try {
        const { data, error } = await supabase.rpc('get_field_provenance', { p_vehicle_id: vehicleId, p_field: field }).abortSignal(controller.signal);
        if (error) throw error;
        const provenance = data as FieldProvenance | null;
        if (!provenance || !ENGINE_PROPERTY_IDS[field] || provenanceCoverageUnavailable(provenance)) return provenance;
        if (!provenance.observations.length) return { ...provenance, canonical: { status: 'unknown' as const } };
        // The view chooses the winner. Never rank reports or fall back to a claim in the client.
        const canonical = await supabase.from('vehicle_canonical')
          .select('vehicle_id,property_id,observation_id,structured_data,discriminator_value')
          .eq('vehicle_id', vehicleId).eq('property_id', ENGINE_PROPERTY_IDS[field])
          .eq('discriminator_value', '__single__').limit(2).abortSignal(controller.signal);
        return { ...provenance, canonical: canonical.error
          ? { status: 'unavailable' as const }
          : bindEngineCanonical(vehicleId, field, provenance, canonical.data || []) };
      } finally {
        clearTimeout(timeout);
        signal.removeEventListener('abort', abort);
      }
    },
  });
  return { ...read, data: authLoading || read.isError ? undefined : read.data, isLoading: authLoading || read.isLoading };
}
