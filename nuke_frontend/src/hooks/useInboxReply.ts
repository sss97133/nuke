import { useRef, useState } from 'react';
import { supabase } from '../lib/supabase';

export type InboxEmail = {
  id: string;
  email_id: string;
  from_address: string;
  from_name: string | null;
  to_address: string;
  subject: string;
  body_text: string | null;
  body_html: string | null;
  attachments: { filename?: string; content_type?: string; url?: string }[];
  status: 'unread' | 'read' | 'replied' | 'archived' | 'spam';
  received_at: string;
  replied_at: string | null;
  replied_by: string | null;
};

type Attempt =
  | { kind: 'held' | 'unknown' | 'unrecorded' | 'failed'; text: string }
  | { kind: 'verify'; text: string; receipt: string };

type Draft = { text: string; busy?: boolean; attempt?: Attempt };

const feedback = {
  held: 'Reply held for review. It has not been sent. Check the outbox before sending another copy.',
  unknown: 'Could not confirm the reply. Check the outbox and mail provider before sending again.',
  unrecorded: 'The provider accepted the reply, but the inbox update is unconfirmed. Do not resend.',
  verify: 'The provider accepted the reply. Check the inbox record before sending again.',
  failed: 'Reply was not sent. Your draft is still here.',
};

// Both inboxes use the signed-in reader. A provider ID alone cannot establish
// that this particular message has a recorded reply, or that it was delivered.
async function recorded(id: string, receipt: string): Promise<boolean> {
  const { data, error } = await supabase.from('contact_inbox')
    .select('id, status, reply_resend_id').eq('id', id).maybeSingle();
  return !error && data?.id === id && data.status === 'replied' && data.reply_resend_id === receipt;
}

async function submit(id: string, text: string): Promise<Attempt> {
  const { data, error, response } = await supabase.functions.invoke('reply-email', {
    body: { inbox_id: id, reply_text: text },
  });
  const status = response?.status ?? error?.context?.status;
  if (error) {
    if (status === 409) return { kind: 'unrecorded', text };
    if ([400, 401, 403, 404, 422].includes(status)) return { kind: 'failed', text };
    return { kind: 'unknown', text };
  }
  if (data?.held === true) {
    return { kind: data.error || !data.outbox_id ? 'failed' : 'held', text };
  }
  if (data?.success !== true || data.error || data.recorded === false || data.held ||
      typeof data.resend_id !== 'string' || !data.resend_id.trim() ||
      (status !== undefined && status !== 200)) {
    return { kind: 'unknown', text };
  }
  return { kind: 'verify', text, receipt: data.resend_id };
}

export function useInboxReply(id: string | undefined, onRecorded: (id: string) => void) {
  // Drafts stay in this mounted inbox only. An in-flight result belongs to
  // its original message, even if the user moved on or edited the draft.
  const [drafts, setDrafts] = useState<Record<string, Draft>>({});
  const pending = useRef(new Set<string>());
  const draft = id ? drafts[id] : undefined;
  const text = draft?.text ?? '';
  const prior = draft?.attempt;
  const blocked = prior && prior.kind !== 'failed' && prior.text.trim() === text.trim();
  const canSend = !!id && !draft?.busy && !!text.trim() && !blocked;

  function setText(next: string) {
    if (!id) return;
    setDrafts(all => ({ ...all, [id]: { ...all[id], text: next } }));
  }

  async function run(checkOnly: boolean) {
    if (!id || pending.current.has(id) || (checkOnly ? prior?.kind !== 'verify' : !canSend)) return;
    pending.current.add(id);
    setDrafts(all => ({ ...all, [id]: { ...all[id], busy: true } }));
    let attempt = checkOnly ? prior : undefined;
    let confirmed = false;
    try {
      if (!checkOnly) attempt = await submit(id, text);
      if (attempt?.kind === 'verify') confirmed = await recorded(id, attempt.receipt);
    } catch {
      // Keep any receipt for a read-only retry. Never repeat the send on an error.
      if (!attempt) {
        attempt = { kind: 'unknown', text };
      }
    } finally {
      pending.current.delete(id);
      const submitted = attempt?.text;
      setDrafts(all => ({
        ...all,
        [id]: {
          text: confirmed && all[id].text === submitted ? '' : all[id].text,
          attempt: confirmed ? undefined : attempt,
        },
      }));
    }
    if (confirmed) onRecorded(id);
  }

  return {
    replyText: text, setReplyText: setText, canSend,
    sending: !!draft?.busy, sendReply: () => run(false),
    notice: prior ? feedback[prior.kind] : null,
    checkRecord: prior?.kind === 'verify' ? () => run(true) : null,
  };
}
