/**
 * VehicleIntelligencePanel — surfaces comment intel, description intel, and apparition history
 * directly on the vehicle profile page. Self-guarding: returns null if no data.
 */
import React from 'react';
import { CollapsibleWidget } from '../../components/ui/CollapsibleWidget';
import { useVehicleProfile } from './VehicleProfileContext';
import { CoverageView, Rows, Text } from '../../kit';
import type { CommentIntel, DescriptionIntel, Apparition, OwnerWords } from './hooks/useVehicleIntel';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/** Extract string from polymorphic quote/insight/concern shapes */
function extractText(item: string | { quote?: string; insight?: string; concern?: string; significance?: string }): string {
  if (typeof item === 'string') return item;
  return item.quote || item.insight || item.concern || '';
}

function truncate(s: string, max: number): string {
  if (s.length <= max) return s;
  return s.slice(0, max - 1) + '\u2026';
}

function formatPrice(n: number | null | undefined): string {
  if (n == null) return '\u2014';
  return '$' + n.toLocaleString('en-US', { minimumFractionDigits: 0, maximumFractionDigits: 0 });
}

function formatDate(d: string | null | undefined): string {
  if (!d) return '\u2014';
  try {
    const dt = new Date(d);
    return dt.toLocaleDateString('en-US', { year: 'numeric', month: 'short', day: 'numeric' });
  } catch {
    return d;
  }
}

// Design tokens
const LABEL: React.CSSProperties = {
  fontFamily: 'var(--vp-font-sans)',
  fontSize: '7px',
  fontWeight: 700,
  letterSpacing: '0.1em',
  textTransform: 'uppercase',
  color: 'var(--vp-pencil)',
};

const MONO: React.CSSProperties = {
  fontFamily: 'var(--vp-font-mono)',
  fontSize: '9px',
};

const BADGE: React.CSSProperties = {
  display: 'inline-block',
  padding: '0 4px',
  border: '2px solid var(--vp-ink)',
  fontFamily: 'var(--vp-font-mono)',
  fontSize: '8px',
  fontWeight: 600,
  letterSpacing: '0.08em',
  textTransform: 'uppercase' as const,
  marginRight: '4px',
};

// ---------------------------------------------------------------------------
// Section: Stored comment summary
// ---------------------------------------------------------------------------

/** What the people who had the car say, one line a person: who and when, then their own sentence. It opens the comment. */
const OwnerWordsRows: React.FC<{ said: OwnerWords[] }> = ({ said }) => (
  <Rows title="People who had this car, in their words" count={said.length}>
    {said.map(o => {
      const whole = o.comment_text && o.comment_text.trim() !== o.words.trim() ? o.comment_text : null;
      return <details key={o.claim_id} className="k-item">
        <summary><Text role="label">{o.years ? `${o.who}, ${o.years}` : o.who}</Text> <Text role="body" className={whole ? 'k-cut' : undefined}>{truncate(o.words, 280)}</Text></summary>
        <Text role="label" as="div">{[o.author ? `@${o.author}` : null, o.said_at ? formatDate(o.said_at) : null].filter(Boolean).join(' · ')}</Text>
        {whole && <Text role="body" as="div">{whole}</Text>}
        {o.url && /^https:\/\//.test(o.url) && <Text role="caption" as="div"><a href={o.url} target="_blank" rel="noreferrer">Source: comment on the listing ↗</a></Text>}
      </details>;
    })}
  </Rows>
);

const CommunityIntelSection: React.FC<{ ci: CommentIntel | null; said: OwnerWords[] }> = ({ ci, said }) => {
  // No stored summary, or an empty one: the owners' words stand by themselves.
  const summary = ci ? commentSummary(ci) : null;
  if (!summary && said.length === 0) return null;
  return (
    <CollapsibleWidget variant="profile" title="Comment summary" defaultCollapsed={false} badge={summary?.badge}>
      <OwnerWordsRows said={said} />
      {summary?.body}
    </CollapsibleWidget>
  );
};

function commentSummary(ci: CommentIntel): { badge: React.ReactNode; body: React.ReactNode } | null {
  // A quote written since 2026-11-13 names the comment it was found in; older ones are text only.
  const quotes = (ci.key_quotes || []).slice(0, 3).map(q => ({
    text: extractText(q),
    author: typeof q === 'object' ? q.author ?? null : null,
    isSeller: typeof q === 'object' && q.is_seller === true,
    postedAt: typeof q === 'object' ? q.posted_at ?? null : null,
    url: typeof q === 'object' && q.url && /^https:\/\//.test(q.url) ? q.url : null,
    full: typeof q === 'object' ? q.comment_text ?? null : null,
  })).filter(q => q.text);
  const insights = (ci.expert_insights || []).slice(0, 3).map(extractText).filter(Boolean);
  const concerns = (ci.community_concerns || []).slice(0, 3).map(extractText).filter(Boolean);
  // The model's demand, rarity and price-trend labels are not shown: a market status comes only from a reader
  // with its sample and keys (AGENTS.md), never from a model's reading of one comment thread.
  const analyzedOn = ci.analyzed_at ? new Date(ci.analyzed_at) : null;
  const provenance = ci.model_used && analyzedOn && !Number.isNaN(analyzedOn.getTime())
    ? [
        'Stored model interpretation',
        ci.model_used,
        `written ${analyzedOn.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric', })}`,
      ].join(' · ') + '.'  // how many comments it read is the card's coverage, stated once in the head
    : null;

  const hasContent = quotes.length > 0 || insights.length > 0 || concerns.length > 0;
  if (!hasContent) return null;
  // How much of the thread the model was given: stated only when both counts were stored.
  const coverage = ci.comments_analyzed != null && ci.comment_count != null
    ? { n: ci.comments_analyzed, of: ci.comment_count, grain: 'comments read', as_of: null }  // the written date is in the line below, in the viewer's clock
    : null;

  return {
    badge: coverage
      ? <CoverageView c={coverage} className="widget__count" />
      : ci.comment_count != null ? <Text role="caption" className="widget__count">{ci.comment_count.toLocaleString('en-US')} comments</Text> : undefined,
    body: <>
      {/* Summaries written since 2026-11-12 carry their model, time and input count; older ones do not. */}
      <Text role="caption" as="p">
        {provenance ?? 'Stored interpretation · input sample, method and analysis time unavailable.'}
        {' '}Market performance remains unverified.
      </Text>
      <Rows title="What commenters wrote" count={quotes.length}>
        {quotes.map((q, i) => q.author ? (
          // The quote opens its comment in place: author, date and the stored text. The listing link is the small source line.
          <details key={i} className="k-item">
            <summary><Text role="body">{truncate(q.text, 280)}</Text></summary>
            <Text role="label" as="div">{q.isSeller ? 'Seller ' : ''}@{q.author}{q.postedAt ? ` · ${formatDate(q.postedAt)}` : ''}</Text>
            {q.full && <Text role="body" as="div">{q.full}</Text>}
            {q.url && <Text role="caption" as="div"><a href={q.url} target="_blank" rel="noreferrer">Source: comment on the listing ↗</a></Text>}
          </details>
        ) : <Text key={i} role="body" as="div" className="k-item">{truncate(q.text, 280)}</Text>)}
      </Rows>
      {/* Extraction labels do not verify contributor expertise. */}
      <Rows title="Model's reading of the comments · not verified">
        {insights.map((ins, i) => <Text key={i} role="body" as="div" className="k-item">{ins}</Text>)}
        {ci.overall_sentiment && insights.length > 0
          ? <Text role="caption" as="div" className="k-item">Model reads the comments as {truncate(ci.overall_sentiment.toLowerCase(), 16)}.</Text> : null}
      </Rows>
      <Rows title="Concerns the model read in the comments · not verified">
        {concerns.map((c, i) => <Text key={i} role="body" as="div" className="k-item">{c}</Text>)}
      </Rows>
    </>,
  };
}

// ---------------------------------------------------------------------------
// Section: Vehicle Intelligence (description intel)
// ---------------------------------------------------------------------------

const VehicleIntelSection: React.FC<{ di: DescriptionIntel }> = ({ di }) => {
  const { vehicle } = useVehicleProfile();
  const liveTitleStatus = String((vehicle as any)?.title_status || '').toLowerCase();

  // Preserve reported claims. Title status does not resolve mileage, and a conversion
  // name does not establish build quality. Only an attributed resolution can supersede them.
  const flags = (di.red_flags || []).slice(0, 5);
  const mods = di.mods || [];
  const docs = di.documentation || [];

  // owner_count and title_status are raw extraction output: owners sometimes arrives as a
  // list of owner records ({notes, previous_owner}, {name, ...}) and title as an object.
  // Only a number is a count and only a string is a title; anything else is skipped.
  const ownerCount = typeof di.owner_count === 'number' ? di.owner_count : null;
  const docTitleStatus = typeof di.title_status === 'string' ? di.title_status : null;
  const titleDiffers = liveTitleStatus && docTitleStatus && liveTitleStatus !== docTitleStatus.toLowerCase();

  const hasContent = di.condition_note || docTitleStatus || di.matching_numbers != null ||
    di.condition || ownerCount != null || flags.length > 0 || mods.length > 0 || docs.length > 0;
  if (!hasContent) return null;

  return (
    <CollapsibleWidget variant="profile" title="Description extraction" defaultCollapsed={false}>
      <div style={{ fontFamily: 'var(--vp-font-sans)', fontSize: '9px', lineHeight: '1.5' }}>
        <p style={{ margin: '0 0 8px', color: 'var(--vp-pencil)' }}>
          Stored interpretation · source sample, method and analysis time unavailable.
        </p>
        {/* Retain the reported wording, including uncertainty. */}
        {di.condition_note && (
          <div style={{ marginBottom: '8px' }}>
            {truncate(di.condition_note, 200)}
          </div>
        )}

        {/* Quick Badges */}
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: '4px', marginBottom: '8px' }}>
          {liveTitleStatus && <span style={BADGE}>RECORDED TITLE: {liveTitleStatus}</span>}
          {docTitleStatus && (!liveTitleStatus || titleDiffers) && <span style={BADGE}>EXTRACTED TITLE: {docTitleStatus}</span>}
          {di.matching_numbers != null && (
            <span style={BADGE}>
              {di.matching_numbers ? 'REPORTED MATCHING #S' : 'REPORTED NON-MATCHING'}
            </span>
          )}
          {di.condition && <span style={BADGE}>CONDITION LABEL: {di.condition}</span>}
          {ownerCount != null && <span style={BADGE}>{ownerCount} OWNER{ownerCount !== 1 ? 'S' : ''} REPORTED</span>}
        </div>
        {titleDiffers && <p style={{ margin: '0 0 8px' }}>Title values differ · resolution unverified.</p>}

        {/* Red Flags */}
        {flags.length > 0 && (
          <div style={{ marginBottom: '8px' }}>
            <div style={{ ...LABEL, marginBottom: '4px' }}>REPORTED FLAGS</div>
            {flags.map((rf, i) => (
              <div key={i} style={{ marginBottom: '2px', display: 'flex', gap: '8px', alignItems: 'baseline' }}>
                <span style={{ ...BADGE, flexShrink: 0 }}>{rf.sev}</span>
                <span>{truncate(rf.f, 100)}</span>
              </div>
            ))}
          </div>
        )}

        {/* Modifications */}
        {mods.length > 0 && (
          <div style={{ marginBottom: '8px' }}>
            <div style={{ ...LABEL, marginBottom: '4px' }}>EXTRACTED MODIFICATIONS ({mods.length})</div>
            <div style={MONO}>{mods.slice(0, 5).join(' / ')}</div>
          </div>
        )}

        {/* Documentation */}
        {docs.length > 0 && (
          <div>
            <div style={{ ...LABEL, marginBottom: '4px' }}>REPORTED DOCUMENTATION</div>
            <div style={MONO}>{docs.slice(0, 4).join(' / ')}</div>
          </div>
        )}
      </div>
    </CollapsibleWidget>
  );
};

// ---------------------------------------------------------------------------
// Section: Apparition History
// ---------------------------------------------------------------------------

const ApparitionSection: React.FC<{ apparitions: Apparition[] }> = ({ apparitions }) => {
  if (apparitions.length <= 1) return null;
  const rows = apparitions.slice(0, 6);

  return (
    <CollapsibleWidget variant="profile" title="Apparition History" defaultCollapsed={true}
      badge={<span className="widget__count">{apparitions.length}</span>}
    >
      <div style={{ fontFamily: 'var(--vp-font-mono)', fontSize: '8px', lineHeight: '1.6' }}>
        <table style={{ width: '100%', borderCollapse: 'collapse' }}>
          <thead>
            <tr>
              <th style={{ ...LABEL, textAlign: 'left', paddingBottom: '4px', width: '80px' }}>PLATFORM</th>
              <th style={{ ...LABEL, textAlign: 'left', paddingBottom: '4px', width: '50px' }}>TYPE</th>
              <th style={{ ...LABEL, textAlign: 'right', paddingBottom: '4px' }}>PRICE</th>
              <th style={{ ...LABEL, textAlign: 'right', paddingBottom: '4px' }}>DATE</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((a, i) => (
              <tr key={i} style={{ borderTop: i > 0 ? '1px solid var(--vp-border, #eee)' : undefined }}>
                <td style={{ padding: '2px 0' }}>
                  {a.url ? (
                    <a href={a.url} target="_blank" rel="noreferrer" style={{ color: 'inherit', textDecoration: 'underline' }}>
                      {truncate(a.platform, 14)}
                    </a>
                  ) : truncate(a.platform, 14)}
                </td>
                <td style={{ padding: '2px 0' }}>{a.schedule_status === 'accepted_awaiting_schedule' ? 'Accepted · awaiting schedule' : a.event_type || '\u2014'}</td>
                <td style={{ padding: '2px 0', textAlign: 'right', color: a.price ? 'var(--vp-sold)' : 'inherit' }}>
                  {formatPrice(a.price)}
                </td>
                <td style={{ padding: '2px 0', textAlign: 'right' }}>{a.schedule_status === 'accepted_awaiting_schedule' ? 'Date TBD' : formatDate(a.event_date)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </CollapsibleWidget>
  );
};

// ---------------------------------------------------------------------------
// Main Panel
// ---------------------------------------------------------------------------

const VehicleIntelligencePanel: React.FC = () => {
  const { vehicleIntel, vehicleIntelLoading } = useVehicleProfile();

  if (vehicleIntelLoading || !vehicleIntel) return null;

  const { comment_intel, description_intel, apparitions } = vehicleIntel;

  // Self-guard: return null if there's no meaningful data at all
  const hasCommentIntel = comment_intel && (
    comment_intel.overall_sentiment ||
    (comment_intel.key_quotes && comment_intel.key_quotes.length > 0) ||
    (comment_intel.expert_insights && comment_intel.expert_insights.length > 0) ||
    (comment_intel.community_concerns && comment_intel.community_concerns.length > 0) ||
    comment_intel.market_signals
  );
  const hasDescriptionIntel = description_intel && (
    description_intel.condition_note || description_intel.title_status ||
    description_intel.matching_numbers != null || description_intel.condition ||
    description_intel.owner_count != null ||
    (description_intel.red_flags && description_intel.red_flags.length > 0) ||
    (description_intel.mods && description_intel.mods.length > 0) ||
    (description_intel.documentation && description_intel.documentation.length > 0)
  );
  const hasApparitions = apparitions && apparitions.length > 1;
  const said = vehicleIntel.owner_words ?? [];

  if (!hasCommentIntel && !hasDescriptionIntel && !hasApparitions && said.length === 0) return null;

  return (
    <>
      <CommunityIntelSection ci={hasCommentIntel ? comment_intel : null} said={said} />
      {hasDescriptionIntel && description_intel && <VehicleIntelSection di={description_intel} />}
      {hasApparitions && apparitions && <ApparitionSection apparitions={apparitions} />}
    </>
  );
};

export default VehicleIntelligencePanel;
