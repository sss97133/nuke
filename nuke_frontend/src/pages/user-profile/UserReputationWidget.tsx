import React from 'react';
import { useUserProfile } from './UserProfileContext';
import { CollapsibleWidget } from '../../components/ui/CollapsibleWidget';

interface ScoreConfig {
  label: string;
  key: string;
  /** `failed` names the lists whose read failed or has not answered: a score built on one is unknown, not low. */
  getValue: (profile: any, stats: any, failed: string[]) => number | null;
  maxValue: number;
}

const SCORES: ScoreConfig[] = [
  {
    label: 'Reputation',
    key: 'reputation',
    getValue: (p) => p?.reputation_score ?? null,
    maxValue: 100,
  },
  {
    label: 'Contributions',
    key: 'contributions',
    getValue: (_p, s, failed) => {
      if (['listings', 'bids', 'comments'].some((r) => failed.includes(r))) return null;
      const c = (s?.total_comments || 0) + (s?.total_listings || 0) + (s?.total_bids || 0);
      return c > 0 ? Math.min(100, c) : null;
    },
    maxValue: 100,
  },
  {
    label: 'Verification',
    key: 'verification',
    getValue: (p) => {
      const v = p?.verification_status;
      if (!v) return null;
      if (v === 'verified') return 100;
      if (v === 'pending') return 50;
      return 10;
    },
    maxValue: 100,
  },
  {
    label: 'Auction Success',
    key: 'auction-success',
    getValue: (_p, s, failed) => {
      if (failed.includes('bids') || failed.includes('auction_wins')) return null;
      const wins = s?.total_auction_wins || 0;
      const bids = s?.total_bids || 0;
      // More wins than captured bids means the bid record is incomplete, not a rate above 100%.
      if (bids === 0 || wins > bids) return null;
      return Math.round((wins / bids) * 100);
    },
    maxValue: 100,
  },
  {
    label: 'Comment Quality',
    key: 'comment-quality',
    getValue: (p) => p?.comment_quality_score ?? null,
    maxValue: 100,
  },
];

const UserReputationWidget: React.FC = () => {
  const { profile, stats, comprehensiveData } = useUserProfile();
  const failed: string[] = [...(comprehensiveData?.reads_failed ?? []), ...(comprehensiveData?.reads_pending ?? [])];
  const successRate = SCORES.find((s) => s.key === 'auction-success')!.getValue(profile, stats, failed);

  const hasAnyScore = SCORES.some((s) => s.getValue(profile, stats, failed) != null);
  if (!hasAnyScore) return null;

  return (
    <div
      className="up-reputation"
      data-reputation-score={profile?.reputation_score ?? undefined}
      data-verification-level={profile?.verification_status ?? undefined}
      data-auction-success-rate={successRate ?? undefined}
    >
      <CollapsibleWidget variant="profile" title="Reputation Scores">
        {SCORES.map((score) => {
          const val = score.getValue(profile, stats, failed);
          const pct = val != null ? (val / score.maxValue) * 100 : 0;
          return (
            <div className="score-row" key={score.key}>
              <div className="score-row__label">{score.label}</div>
              <div className="score-row__bar">
                <div
                  className="score-row__bar-fill"
                  style={{ width: `${pct}%` }}
                />
              </div>
              <div
                className={`score-row__value${val == null ? ' score-row__value--null' : ''}`}
              >
                {val != null ? val : '--'}
              </div>
            </div>
          );
        })}
      </CollapsibleWidget>
    </div>
  );
};

export default UserReputationWidget;
