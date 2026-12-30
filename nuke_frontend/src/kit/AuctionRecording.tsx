import React from 'react';
import { createPortal } from 'react-dom';
import { day, formatMeasure, sourceEventDate } from './format';
import { Text } from './Text';
import type { Claim } from './types';

type Props = {
  claim: Claim;
  recording: { href: string; embed: string | null };
  sourceName: string;
  logoUrl: string | null;
  url: string | null;
  lotNumber: string | null;
  auctionName: string | null;
  lotLine: string;
  startLabel: string | null;
  closeVideo: () => void;
};

export default function AuctionRecording({
  claim, recording, sourceName, logoUrl, url, lotNumber, auctionName, lotLine, startLabel, closeVideo,
}: Props) {
  const video = claim.source.video;
  const eventDate = sourceEventDate(claim.source);
  const recordingDay = eventDate === undefined ? day(claim.priceEvent?.on ?? claim.observed_at)
    : eventDate?.precision === 'unrecorded' ? 'Date on file ' + day(eventDate.on) : day(eventDate?.on);
  const priceDisplay =
    claim.source.video?.priceText ??
    (typeof claim.value === 'number' && claim.unit === 'USD' ? formatMeasure(claim.value, 'USD') : String(claim.value));

  return createPortal(
    <div
      className="k-video-modal-backdrop"
      role="dialog"
      aria-modal="true"
      aria-label="Auction broadcast"
      onKeyDown={e => { if (e.key === 'Escape') { e.stopPropagation(); closeVideo(); } }}
      onClick={closeVideo}
    >
      <div className="k-video-modal" onClick={(e) => e.stopPropagation()}>
        <div className="k-video-modal__head">
          <div className="k-video-modal__brand">
            {logoUrl && <img className="k-video-modal__logo" src={logoUrl} alt={sourceName} />}
            <div className="k-video-modal__titles">
              <Text role="label">
                {[sourceName, auctionName, lotNumber ? `LOT ${lotNumber}` : null].filter(Boolean).join(' · ')}
              </Text>
              <Text role="entity" dense>
                {claim.source.video?.title || `${sourceName} broadcast`}
              </Text>
            </div>
          </div>
          <div className="k-video-modal__meta">
            <Text role="measure">{priceDisplay}</Text>
            <button
              type="button"
              className="k-video-modal__close" autoFocus
              aria-label="Close auction video"
              onClick={closeVideo}
            >
              ×
            </button>
          </div>
        </div>
        <div className="k-video-modal__body">
          {recording.embed ? (
            <div className="k-video-modal__player">
              <iframe
                className="k-video-modal__iframe"
                src={recording.embed}
                title={claim.source.video?.title || 'Auction broadcast'}
                allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture"
                allowFullScreen
              />
            </div>
          ) : (
            <div className="k-video-modal__stage">
              {claim.source.video?.imageUrl && (
                <img
                  className="k-video-modal__hero"
                  src={claim.source.video.imageUrl}
                  alt={claim.source.video?.title || sourceName}
                />
              )}
              <div className="k-video-modal__overlay">
                {logoUrl && <img className="k-video-modal__stage-logo" src={logoUrl} alt={sourceName} />}
                <Text role="label">
                  {[lotLine || sourceName, recordingDay].filter(Boolean).join(' · ')}
                </Text>
                <Text role="figure">{priceDisplay}</Text>
                <div className="k-video-modal__cta-row">
                  <a
                    className="k-video-modal__watch-btn"
                    href={recording.href}
                    target="_blank"
                    rel="noreferrer"
                  >
                    <span aria-hidden="true">▶</span>
                    <span>Play broadcast ↗</span>
                  </a>
                  {url && (
                    <a
                      className="k-video-modal__lot-btn"
                      href={url}
                      target="_blank"
                      rel="noreferrer"
                    >
                      {lotNumber ? `Open Official Lot ${lotNumber} ↗` : 'Open Official Lot Record ↗'}
                    </a>
                  )}
                </div>
              </div>
            </div>
          )}
        </div>
        {recording.embed && (
          <div className="k-video-modal__source">
            {video?.lotPresentation && <Text role="caption">Footage of the lot. The auction result supplies the price.</Text>}
            <a className="k-body k-claim__link" href={recording.href} target="_blank" rel="noreferrer">
              Open on YouTube{startLabel ? ` at ${startLabel}` : ''} ↗
            </a>
          </div>
        )}
      </div>
    </div>,
    document.body
  );
}
