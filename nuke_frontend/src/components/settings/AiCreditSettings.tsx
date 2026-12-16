import React, { useState, useEffect } from 'react';
import { supabase } from '../../lib/supabase';
import { useToast } from '../../hooks/useToast';

/**
 * Settings card: the prepaid balance the chat in Nuke draws on when its person has no API key of their own.
 *
 * Connecting an AI plan is not here: Anthropic does not let another company's app sign in to a person's Claude plan, so
 * Claude, ChatGPT and the rest connect to Nuke from their own side, under Agents on the profile (UserAgents.tsx). The
 * `connect-claude` function this card used to call is still deployed; nobody ever linked a plan through it (0 rows of
 * provider 'anthropic_subscription', 2026-12-15).
 *
 * Backends: `my_ai_credit_balance` RPC (derived balance), `create-api-access-checkout` (Stripe top-up, credited by
 * stripe-webhook).
 */

const TOPUPS = [
  { plan: 'wallet_10', label: '$10' },
  { plan: 'wallet_25', label: '$25' },
  { plan: 'wallet_50', label: '$50' },
];

const AiCreditSettings: React.FC = () => {
  const { showToast } = useToast();
  const [balanceCents, setBalanceCents] = useState<number | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => { refresh(); }, []);

  const refresh = async () => {
    // A read that failed is not a balance of $0.00.
    const { data: cents, error } = await supabase.rpc('my_ai_credit_balance');
    setBalanceCents(error ? null : Number(cents ?? 0));
  };

  const topUp = async (plan: string) => {
    setBusy(true);
    try {
      const base = window.location.origin;
      const { data, error } = await supabase.functions.invoke('create-api-access-checkout', {
        body: { subscription_type: plan, success_url: `${base}/settings?topup=success`, cancel_url: `${base}/settings?topup=cancelled` },
      });
      if (error || !data?.checkout_url) throw new Error(error?.message || 'checkout failed');
      window.location.href = data.checkout_url;
    } catch (e: any) {
      showToast(`Top-up failed: ${e.message}`, 'error');
      setBusy(false);
    }
  };

  const dollars = balanceCents == null ? null : (balanceCents / 100).toFixed(2);

  const LABEL: React.CSSProperties = { display: 'block', fontSize: '9px', fontWeight: 'bold', letterSpacing: '1px', textTransform: 'uppercase' };
  const BTN_GHOST: React.CSSProperties = { fontSize: '11px', padding: '6px 12px', background: '#fff', color: '#000', border: '2px solid #000', borderRadius: 0, cursor: 'pointer', fontFamily: 'Arial, sans-serif' };

  return (
    <div style={{ border: '2px solid #000', borderRadius: 0, padding: '16px', fontFamily: 'Arial, sans-serif', display: 'grid', gap: '14px' }}>
      {/* Balance + top-up */}
      <div>
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '8px' }}>
          <span style={{ ...LABEL, color: '#666' }}>Credit balance</span>
          <span style={{ fontSize: '14px', fontWeight: 'bold', fontFamily: "'Courier New', monospace" }}>{dollars == null ? '—' : `$${dollars}`}</span>
        </div>
        <div style={{ display: 'flex', gap: '8px' }}>
          {TOPUPS.map((t) => (
            <button key={t.plan} disabled={busy} onClick={() => topUp(t.plan)} style={{ ...BTN_GHOST, flex: 1 }}>
              Add {t.label}
            </button>
          ))}
        </div>
        <p style={{ fontSize: '11px', color: '#888', margin: '8px 0 0', lineHeight: 1.4 }}>
          Prepaid — you can never be charged more than your balance.
        </p>
      </div>
    </div>
  );
};

export default AiCreditSettings;
