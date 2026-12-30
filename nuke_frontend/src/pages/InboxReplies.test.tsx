// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import TeamInbox from './TeamInbox';
import AdminInbox from './admin/AdminInbox';

const mail = vi.hoisted(() => ({
  user: { id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' },
  invoke: vi.fn(),
  proof: vi.fn(),
  messages: ['First question', 'Second question'].map((subject, index) => ({
    id: `00000000-0000-4000-8000-00000000000${index + 1}`,
    subject, status: 'read', from_address: 'sender@example.invalid', to_address: 'support@example.invalid',
    received_at: '2026-12-29T12:00:00Z', body_text: 'A question', attachments: [],
  })),
}));

vi.mock('../hooks/useAuth', () => ({ useAuth: () => ({ user: mail.user, loading: false }) }));
vi.mock('../lib/supabase', () => ({ supabase: {
  auth: { getSession: async () => ({ data: { session: { user: mail.user } } }) },
  functions: { invoke: mail.invoke },
  from: (table: string) => {
    const filters: [string, unknown][] = [];
    let columns = '';
    let head = false;
    const query = {
      select: (fields: string, options?: { head?: boolean }) => {
        columns = fields;
        head = !!options?.head;
        return query;
      },
      order: () => query, limit: () => query, not: () => query, or: () => query, is: () => query,
      eq: (field: string, value: unknown) => { filters.push([field, value]); return query; },
      maybeSingle: () => mail.proof(table, columns.split(',').map(s => s.trim()), filters),
      then: (resolve: (value: unknown) => unknown) => resolve({
        data: table === 'contact_inbox' && !head ? mail.messages.map(m => ({ ...m })) : [],
        count: 0, error: null,
      }),
    };
    return query;
  },
  channel: () => {
    const channel = { on: () => channel, subscribe: () => channel };
    return channel;
  },
  removeChannel: vi.fn(),
} }));

const [first, second] = mail.messages;
const proofArgs = ['contact_inbox', ['id', 'status', 'reply_resend_id'], [['id', first.id]]] as const;
const draft = 'Here is my first answer.';
const accepted = { data: { success: true, resend_id: 'mail-1' }, error: null };
const recorded = { id: first.id, status: 'replied', reply_resend_id: 'mail-1' };

let host: HTMLDivElement, root: Root;
const composer = () => host.querySelector<HTMLTextAreaElement>('textarea[placeholder^="Reply as"]')!;
const button = (label: RegExp) => [...host.querySelectorAll('button')].find(b => label.test(b.textContent!.trim()));
const send = () => button(/^send reply$/i);
// Both detail headers put the selected message's badge next to Archive. Ignore list rows and filter tabs.
const replied = () => [...button(/^archive$/i)!.parentElement!.querySelectorAll('span')].some(s => s.textContent === 'replied');
const feedback = () => host.querySelector('[role="status"], [role="alert"]')?.textContent;
const open = (subject: string) => act(async () => {
  [...host.querySelectorAll('div')].find(d => d.textContent === subject)!.click();
});

async function typeReply(text: string) {
  await act(async () => {
    const field = composer();
    expect(field.disabled || field.readOnly).toBe(false);
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!.call(field, text);
    field.dispatchEvent(new Event('input', { bubbles: true }));
  });
  expect(composer().value).toBe(text);
}

async function submit() {
  await act(async () => send()!.click());
  expect(mail.invoke).toHaveBeenCalledTimes(1);
  expect(mail.invoke).toHaveBeenCalledWith('reply-email', expect.objectContaining({
    body: { inbox_id: first.id, reply_text: draft },
  }));
}

function expectPreserved() {
  expect(composer().value).toBe(draft);
  expect(replied()).toBe(false);
}

async function expectRetryBlocked() {
  expect(send()?.disabled).toBe(true);
  await act(async () => send()!.click());
  expect(mail.invoke).toHaveBeenCalledTimes(1);
}

describe.each([
  { name: 'TeamInbox', Inbox: TeamInbox },
  { name: 'AdminInbox', Inbox: AdminInbox },
])('$name reply confirmation', ({ Inbox }) => {
  beforeEach(async () => {
    vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
    mail.invoke.mockReset().mockResolvedValue(accepted);
    mail.proof.mockReset().mockResolvedValue({ data: recorded, error: null });
    host = document.createElement('div');
    document.body.append(host);
    root = createRoot(host);
    await act(async () => root.render(<MemoryRouter><Inbox /></MemoryRouter>));
    await open(first.subject);
    await typeReply(draft);
  });

  afterEach(async () => {
    await act(async () => root.unmount());
    host.remove();
    vi.unstubAllGlobals();
  });

  it('keeps a held reply visible and prevents a blind second send', async () => {
    mail.invoke.mockResolvedValue({ data: { held: true, outbox_id: 'hold-1' }, error: null, response: { status: 202 } });
    await submit();
    expectPreserved();
    expect(feedback()).toMatch(/held|on hold/i);
    expect(feedback()).toMatch(/not been sent|not sent/i);
    expect(mail.proof).not.toHaveBeenCalled();
    await expectRetryBlocked();
    await open(second.subject);
    expect(composer().value).toBe('');
    expect(feedback()).toBeFalsy();
    await open(first.subject);
    expectPreserved();
    expect(feedback()).toMatch(/held|on hold/i);
    await expectRetryBlocked();
  });

  it('distinguishes an outbox write failure from a recorded hold', async () => {
    mail.invoke.mockResolvedValue({
      data: { held: true, outbox_id: null, error: 'could not queue' }, error: null, response: { status: 202 },
    });
    await submit();
    expectPreserved();
    expect(feedback()).toMatch(/not sent/i);
    expect(feedback()).not.toMatch(/held|on hold/i);
    expect(send()?.disabled).toBe(false);
    expect(mail.proof).not.toHaveBeenCalled();
  });

  it('warns against resending after provider acceptance and a 409 recording failure', async () => {
    mail.invoke.mockResolvedValue({ data: null, error: { context: { status: 409 } } });
    await submit();
    expectPreserved();
    expect(feedback()).toMatch(/provider accepted/i);
    expect(feedback()).toMatch(/do not resend/i);
    expect(mail.proof).not.toHaveBeenCalled();
    await expectRetryBlocked();
  });

  it('keeps the draft after a timeout and blocks a second click', async () => {
    mail.invoke.mockRejectedValue(new Error('Timed out waiting for the reply result'));
    await submit();
    expectPreserved();
    expect(feedback()).toMatch(/could not confirm/i);
    expect(mail.proof).not.toHaveBeenCalled();
    await expectRetryBlocked();
  });

  it.each([null, { success: true }, { resend_id: 'mail-1' }])('keeps the draft on an incomplete response %j', async data => {
    mail.invoke.mockResolvedValue({ data, error: null });
    await submit();
    expectPreserved();
    expect(feedback()).toMatch(/confirm|uncertain|unknown|verify|check/i);
    expect(mail.proof).not.toHaveBeenCalled();
    await expectRetryBlocked();
  });

  it.each([
    ['a different inbox message', { ...recorded, id: second.id }],
    ['a different provider receipt', { ...recorded, reply_resend_id: 'mail-2' }],
    ['an unchanged inbox status', { ...recorded, status: 'read' }],
  ])('keeps the draft after provider acceptance with %s', async (_, data) => {
    mail.proof.mockResolvedValue({ data, error: null });
    await submit();
    expectPreserved();
    expect(feedback()).toMatch(/provider accepted/i);
    await expectRetryBlocked();
  });

  it.each(['missing receipt', 'read error', 'read timeout'])('can check the record after a %s without resending', async problem => {
    if (problem === 'read timeout') mail.proof.mockRejectedValueOnce(new Error('Read timed out'));
    else mail.proof.mockResolvedValueOnce({ data: null, error: problem === 'read error' ? { code: '42501' } : null });
    await submit();
    expectPreserved();
    expect(feedback()).toMatch(/provider accepted/i);
    await expectRetryBlocked();
    const check = button(/^check record$/i);
    expect(check?.disabled).toBe(false);
    await act(async () => check!.click());
    expect(mail.invoke).toHaveBeenCalledTimes(1);
    expect(mail.proof).toHaveBeenCalledTimes(2);
    expect(mail.proof).toHaveBeenLastCalledWith(...proofArgs);
    expect(replied()).toBe(true);
    expect(composer().value).toBe('');
  });

  it('clears only after reading the matching reply on the original message', async () => {
    let finish!: (value: unknown) => void;
    mail.proof.mockReturnValue(new Promise(resolve => { finish = resolve; }));
    await submit();
    expect(mail.proof).toHaveBeenCalledWith(...proofArgs);
    expectPreserved();
    expect(button(/^sending/i)?.disabled).toBe(true);
    await act(async () => finish({ data: recorded, error: null }));
    expect(replied()).toBe(true);
    expect(composer().value).toBe('');
  });

  it('allows one attempt when the submit button is activated twice before the response', async () => {
    let finish!: (value: unknown) => void;
    mail.invoke.mockReturnValue(new Promise(resolve => { finish = resolve; }));
    const submitButton = send()!;
    await act(async () => { submitButton.click(); submitButton.click(); });
    expect(mail.invoke).toHaveBeenCalledTimes(1);
    expectPreserved();
    await act(async () => finish(accepted));
    expect(replied()).toBe(true);
    expect(mail.proof).toHaveBeenCalledTimes(1);
  });

  it('preserves edits made to this draft during the send', async () => {
    let finish!: (value: unknown) => void;
    mail.invoke.mockReturnValue(new Promise(resolve => { finish = resolve; }));
    await submit();
    await typeReply('A newer draft for the first message.');
    await act(async () => finish(accepted));
    expect(replied()).toBe(true);
    expect(composer().value).toBe('A newer draft for the first message.');
    expect(mail.invoke).toHaveBeenCalledTimes(1);
  });

  it('keeps a second draft separate when the first reply finishes late', async () => {
    let finish!: (value: unknown) => void;
    mail.invoke.mockReturnValue(new Promise(resolve => { finish = resolve; }));
    await submit();
    await open(second.subject);
    await typeReply('A different answer.');
    await act(async () => finish(accepted));
    expect(composer().value).toBe('A different answer.');
    expect(replied()).toBe(false);
    expect(mail.proof).toHaveBeenCalledWith(...proofArgs);
    await open(first.subject);
    expect(replied()).toBe(true);
  });

  it('can close and reopen a held draft without losing the warning or enabling another send', async () => {
    mail.invoke.mockResolvedValue({ data: { held: true, outbox_id: 'hold-1' }, error: null, response: { status: 202 } });
    await submit();
    const panes = host.querySelector('.inbox-mail-view')!;
    expect(panes.getAttribute('data-open')).toBe('true');
    await act(async () => button(/^close$/i)!.click());
    expect(panes.getAttribute('data-open')).toBe('false');
    expect(composer()).toBeNull();
    await open(first.subject);
    expect(panes.getAttribute('data-open')).toBe('true');
    expectPreserved();
    expect(feedback()).toMatch(/held|on hold/i);
    await expectRetryBlocked();
  });
});
