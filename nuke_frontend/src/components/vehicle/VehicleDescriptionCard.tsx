import React, { useState, useEffect } from 'react';
import { useLocation } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { readVehicleDescriptions } from '../../lib/vehicleDescriptions';
import { FaviconIcon } from '../common/FaviconIcon';
import { listingDescriptionsFromSpecs, listingDescriptionText, orderListingReports, type ClassifiedOffer, type ListingDescription } from './listingDescriptions';
import { CollapsibleWidget } from '../ui/CollapsibleWidget';
import { Text } from '../../kit/Text';
import { decodeHtmlEntities } from '../../utils/htmlEntities';
import { formatRecordedBid } from '../../utils/currency';

function focusCitation(node: HTMLElement) {
  node.focus({ preventScroll: true });
  node.scrollIntoView?.({ block: 'start', behavior: 'instant' });
  // Both the sticky header and the content above the description can arrive
  // late. Keep the citation in view only until the reader takes control.
  const profile = node.closest('.vehicle-profile-page');
  if (!profile || typeof ResizeObserver === 'undefined') return;
  const observer = new ResizeObserver(() => {
    const change = node.getBoundingClientRect().top - parseFloat(getComputedStyle(node).scrollMarginTop);
    if (Math.abs(change) > 1) window.scrollBy({ top: change, behavior: 'instant' });
  });
  observer.observe(profile);
  const controller = new AbortController();
  const stop = () => { observer.disconnect(); controller.abort(); };
  for (const event of ['pointerdown', 'touchstart', 'wheel', 'keydown']) {
    window.addEventListener(event, stop, { passive: true, capture: true, signal: controller.signal });
  }
  return stop;
}

function reportText(entry: ListingDescription) {
  const text = listingDescriptionText(entry.text);
  // Plain lines from an HTML parser can still contain encoded ampersands.
  // The HTML-to-text path already decoded its entities. Render as React text.
  return entry.extraction_method === 'html_parse' && text === entry.text ? decodeHtmlEntities(text) : text;
}

function startsWithMarketFont(line: string) {
  if (!line.startsWith('@font-face')) return false;
  const rule = line.slice(0, 512).split('}', 1)[0];
  if (!/font-family:\s*["']Market Sans["']/.test(rule)) return false;
  const font = rule.match(/src:\s*url\(["']?([^)"'\s]+)/)?.[1];
  if (!font) return false;
  try {
    return new URL(font).origin === 'https://ir.ebaystatic.com';
  } catch {
    return false;
  }
}

// Some plain-text eBay imports put the entire page stylesheet on line
// one. Fold only recognized templates, never search through seller prose
// for a last brace. The original text remains available without a write.
function ListingText({ text }: { text: string }) {
  const end = text.indexOf('\n');
  if (end < 0) return <>{text}</>;
  const line = text.slice(0, end).trim();
  const dealer = /^\.ebay-description,\s*\.name h1\s*\{\s*font-family:/i.test(line);
  if (!line.endsWith('}') || (!dealer && !startsWithMarketFont(line))) return <>{text}</>;

  // The navigation line, when present, ends at the repeated gallery label.
  // Public readers replace the store's phone number with the CONTACT_REDACTED words.
  const controls = text.slice(end + 1, end + 2049).match(
    /^(?:(?:\(\d{3}\) \d{3}-\d{4}|\[contact through Nuke\]){1,2}\r?\n)?Visit eBay Store\s+1\d*of\d+\s+(?:Full size photos(?:Video)?\r?\n\r?\n){2}/,
  );
  const start = end + 1 + (controls?.[0].length ?? 0);
  const prose = text.slice(start);
  if (!prose.trim()) return <>{text}</>;
  // The seller's words come first; the eBay page's own text sits closed under them.
  return <>
    {prose}
    <details>
      <summary>Imported page formatting{controls && ' and controls'}</summary>
      <textarea aria-label="Original listing page formatting" rows={5} readOnly value={text.slice(0, start)} />
    </details>
  </>;
}

interface VehicleDescriptionCardProps {
  vehicleId: string;
  initialDescription?: string | null;
  offer?: ClassifiedOffer | null;
  waitingForAd?: boolean;
  isEditable: boolean;
  onUpdate?: (description: string) => void;
}

export const VehicleDescriptionCard: React.FC<VehicleDescriptionCardProps> = ({
  vehicleId,
  initialDescription,
  offer,
  waitingForAd,
  isEditable,
  onUpdate
}) => {
  const [description, setDescription] = useState(initialDescription || '');
  const [isEditing, setIsEditing] = useState(false);
  const [editValue, setEditValue] = useState('');
  const [saving, setSaving] = useState(false);
  const [isAIGenerated, setIsAIGenerated] = useState(false);
  const [generatedAt, setGeneratedAt] = useState<string | null>(null);
  const [history, setHistory] = useState<{ vehicle: string; entries: ListingDescription[] }>();
  const loaded = history?.vehicle === vehicleId;
  const listingDescriptions = loaded ? history.entries : [];
  const { hash } = useLocation();
  const cited = /^#listing-([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})$/i.exec(hash)?.[1]?.toLowerCase();
  const target = cited && listingDescriptions.find(entry => entry.source_observation_id.toLowerCase() === cited);
  const missing = cited && loaded && !target;
  const anchor = React.useRef<HTMLElement>(null);

  // The fragment selects an already public report for this vehicle. Never
  // substitute the first listing for a missing or no-longer-readable one.
  useEffect(() => {
    if (!cited || !loaded || !anchor.current) return;
    return focusCitation(anchor.current);
  }, [cited, loaded, vehicleId, waitingForAd]);
  const [generating, setGenerating] = useState(false);
  const [sourceInfo, setSourceInfo] = useState<{
    url?: string;
    source?: string;
    date?: string;
  } | null>(null);

  const getSourceDomain = (u?: string | null): string | null => {
    try {
      if (!u) return null;
      const url = new URL(u);
      return url.hostname.replace(/^www\./, '');
    } catch {
      return null;
    }
  };

  const formatEntryDate = (iso?: string | null): string => {
    try {
      if (!iso) return 'Date unknown';
      const d = new Date(iso);
      if (Number.isNaN(d.getTime())) return 'Date unknown';
      return iso;
    } catch {
      return 'Date unknown';
    }
  };

  useEffect(() => {
    let active = true;
    // The same vehicle gate as the specs reader; no mutable raw metadata or auction-date fallback.
    setHistory(undefined);
    setDescription(initialDescription || '');
    const load = async () => {
      const [descriptions, reports] = await Promise.all([
        // A failed summary read must not hide the seller reports beside it.
        readVehicleDescriptions([vehicleId]).catch(() => null),
        supabase.rpc('get_vehicle_specs', { p_vehicle_id: vehicleId }),
      ]);
      if (!active) return;
      const data = descriptions?.get(vehicleId);
      if (data) {
        setDescription(data.description || '');
        setIsAIGenerated(data.description_source === 'ai_generated');
        setGeneratedAt(data.description_generated_at);
        // Manual summaries do not inherit a mutable listing URL as their citation.
        setSourceInfo({ source: data.description_source ?? undefined, date: data.description_generated_at ?? undefined });
      }
      setHistory({ vehicle: vehicleId, entries: reports.error ? [] : listingDescriptionsFromSpecs(reports.data) });
    };
    load().catch(err => {
      if (!active) return;
      setHistory({ vehicle: vehicleId, entries: [] });
      console.warn('Failed to load description evidence:', err);
    });
    return () => { active = false; };
  }, [vehicleId]);

  const handleSave = async () => {
    setSaving(true);
    try {
      const { error } = await supabase
        .from('vehicles')
        .update({
          description: editValue,
          description_source: 'user_input',
          updated_at: new Date().toISOString()
        })
        .eq('id', vehicleId);

      if (!error) {
        setDescription(editValue);
        setSourceInfo({ source: 'user_input' });
        setIsAIGenerated(false);
        setIsEditing(false);
        if (onUpdate) onUpdate(editValue);
      }
    } catch (err) {
      console.error('Failed to save description:', err);
    } finally {
      setSaving(false);
    }
  };

  const handleEdit = () => {
    setEditValue(description);
    setIsEditing(true);
  };

  const handleCancel = () => {
    setEditValue('');
    setIsEditing(false);
  };

  const handleGenerate = async () => {
    if (!vehicleId) return;
    setGenerating(true);
    try {
      const { data, error } = await supabase.functions.invoke('generate-vehicle-description', {
        body: { vehicle_id: vehicleId }
      });
      if (error) throw error;
      const next = (data as any)?.description;
      if (typeof next === 'string' && next.trim()) {
        setDescription(next);
        setIsAIGenerated(true);
        setGeneratedAt(new Date().toISOString());
        if (onUpdate) onUpdate(next);
      }
      // Refresh the generated summary without changing source testimony.
      const refreshed = (await readVehicleDescriptions([vehicleId])).get(vehicleId);
      if (refreshed) {
        setDescription(refreshed.description || '');
        setIsAIGenerated(refreshed.description_source === 'ai_generated');
        setGeneratedAt(refreshed.description_generated_at);
      }
    } catch (err: any) {
      console.error('Failed to generate description:', err);
    } finally {
      setGenerating(false);
    }
  };

  const isEmpty = !description || description.trim().length === 0;
  const summaryRepeatsSource = listingDescriptions.some(entry => entry.text.trim() === description.trim() || reportText(entry).trim() === description.trim());

  const reports = orderListingReports(listingDescriptions, offer);
  const foldSummary = reports[0]?.primary && !isAIGenerated && sourceInfo?.source !== 'user_input';
  if (!isEditable && (waitingForAd || (offer && !loaded))) return null;

  // Progressive density: hide entirely when no description and user can't edit
  if (isEmpty && !isEditable && listingDescriptions.length === 0 && !missing) return null;

  return (
    <CollapsibleWidget
      variant="profile"
      className="vehicle-profile-section"
      title="Description"
      defaultCollapsed={false}
      action={isEditable && !isEditing ? (
        <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }} onClick={(e) => e.stopPropagation()}>
          <button
            className="btn-utility"
            style={{ fontSize: '8px', padding: '2px 6px' }}
            onClick={handleGenerate}
            disabled={generating}
            title="Generate a factual description from known vehicle data and evidence"
          >
            {generating ? 'Generating...' : 'Generate'}
          </button>
          <button
            className="btn-utility"
            style={{ fontSize: '8px', padding: '2px 6px' }}
            onClick={handleEdit}
          >
            Edit
          </button>
        </div>
      ) : undefined}
    >
      <div>
        {isEditing ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 'var(--space-2)' }}>
            <textarea
              value={editValue}
              onChange={(e) => setEditValue(e.target.value)}
              maxLength={500}
              rows={6}
              placeholder="Describe the vehicle, modifications, history..."
              style={{
                width: '100%',
                fontSize: '12px',
                padding: '8px',
                border: '1px solid var(--border)', resize: 'vertical',
                fontFamily: 'inherit'
              }}
            />
            <div style={{ fontSize: '9px', color: 'var(--text-muted)', textAlign: 'right' }}>
              {editValue.length}/500
            </div>
            <div style={{ display: 'flex', gap: '8px', justifyContent: 'flex-end' }}>
              <button
                className="button button-secondary"
                style={{ fontSize: '11px', padding: '4px 12px' }}
                onClick={handleCancel}
                disabled={saving}
              >
                Cancel
              </button>
              <button
                className="button button-primary"
                style={{ fontSize: '11px', padding: '4px 12px' }}
                onClick={handleSave}
                disabled={saving}
              >
                {saving ? 'Saving...' : 'Save'}
              </button>
            </div>
          </div>
        ) : (
          <div>
            {missing && <section ref={anchor} role="status" tabIndex={-1} className="vp-listing-unavailable">
              <Text role="body">The cited listing text is unavailable for this vehicle. Other descriptions may refer to a different listing.</Text>
            </section>}
            {/* Keep unversioned prose available separately from the price report. */}
            {isEmpty && listingDescriptions.length === 0 && isEditable ? (
              <div style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
                No description yet. Use Generate or Edit to create one.
              </div>
            ) : !isEmpty && !summaryRepeatsSource && !foldSummary ? (
              <div>
                <div style={{ fontFamily: 'Arial, Helvetica, sans-serif', fontSize: '11px', lineHeight: 1.7, whiteSpace: 'pre-wrap', color: 'var(--text)' }}>
                  {sourceInfo?.source === 'user_input' || isAIGenerated ? description : <ListingText text={description} />}
                </div>
                {/* Source attribution */}
                {(sourceInfo?.url || isAIGenerated) && (
                  <div style={{ marginTop: '8px', fontSize: '9px', color: 'var(--text-muted)', display: 'flex', alignItems: 'center', gap: '6px' }}>
                    {sourceInfo?.url && (
                      <>
                        <FaviconIcon url={sourceInfo.url} matchTextSize={true} textSize={8} />
                        <a href={sourceInfo.url} target="_blank" rel="noopener noreferrer" style={{ textDecoration: 'underline' }}>
                          {getSourceDomain(sourceInfo.url)}
                        </a>
                      </>
                    )}
                    {isAIGenerated && <span>AI-generated</span>}
                    {generatedAt && <span>• {new Date(generatedAt).toLocaleDateString()}</span>}
                  </div>
                )}
              </div>
            ) : null}
            {reports.map(({ entry, primary, report }) => (
              <details key={entry.source_observation_id} id={'listing-' + entry.source_observation_id}
                open={cited ? target === entry : offer ? primary : listingDescriptions.length === 1} className="vp-listing-report">
                <summary ref={target === entry ? anchor : null}>
                  {report ? <>
                    <Text role="label">{primary ? (offer?.removed ? 'Ad before removal' : 'Ad text') : 'Earlier ad text'} · Craigslist</Text>
                    <Text as="div" role="caption">Ask {formatRecordedBid(report.amount, report.unit)} · <time dateTime={report.at}>
                      {new Date(report.at).toLocaleString('en-US', { month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit', timeZoneName: 'short' })}
                    </time></Text>
                  </> : <Text role="label">{entry.extraction_method === 'retained_listing_property_projection_v1'
                    ? 'Recorded field' : 'Preserved listing text'} · {getSourceDomain(entry.source_url)}</Text>}
                </summary>
                <Text as="div" role="body"><ListingText text={reportText(entry)} /></Text>
                <Text as="div" role="caption">
                  <a href={entry.source_url} target="_blank" rel="noopener noreferrer">Listing source ↗</a>
                  {' · '}<a href={`/vehicle/${vehicleId}/observation/${entry.source_observation_id}`}>Observation ↗</a>
                  <details><summary>Source record</summary>
                  <div>Recorded observation: {formatEntryDate(entry.recorded_observed_at)} · Captured: {formatEntryDate(entry.source_captured_at)} · Received: {formatEntryDate(entry.ingested_at)}</div>
                  <div>Original listing event date unknown. Original source completeness unknown. Source text shown without shortening; HTML formatting is displayed as plain text. Original evidence remains in the observation.</div>
                  <div>Method: {entry.extraction_method || 'Unknown'} · Model self-score (not corroboration): {entry.confidence ?? 'Unknown'}</div>
                  </details>
                </Text>
              </details>
            ))}
            {foldSummary && !isEmpty && !summaryRepeatsSource && (
              <details className="vp-listing-report">
                <summary><Text role="label">Other vehicle description</Text></summary>
                <Text as="div" role="body"><ListingText text={description} /></Text>
              </details>
            )}
          </div>
        )}
      </div>
    </CollapsibleWidget>
  );
};

export default VehicleDescriptionCard;
