// Every place where the site or the phone listens to the database for changes. A new one is refused until it is named here with when it is open.
// While any page listens, to anything, the database decodes its whole write log for it, about 330 s an hour: 4,811 s in the 14.6 h to
// 2026-12-31 11:08Z, its second most expensive statement, for the 763 changes of one phone's uploads. And it announces the changes of four
// tables only (publication supabase_realtime), so listening to any other table hears nothing. Read live with
//   select tablename from pg_publication_tables where pubname = 'supabase_realtime'
// For what changed while a person was away use nuke_frontend/src/hooks/useComeBack.ts; for what moves while they look, a small read on a timer.
//   node --test scripts/ci/live-listeners.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = fileURLToPath(new URL('../../', import.meta.url));
const ANNOUNCED = ['capture_upload_status', 'financial_documents', 'vehicle_listings', 'vehicle_pulse'];
const HEARS = {
  // a signed-in person's own uploads, and a car open on the phone
  'apps/nuke-capture-ios/Sources/NukeCapture/CaptureIngestStore.swift': ['capture_upload_status'],
  'apps/nuke-capture-ios/Sources/NukeCapture/VehicleDetailView.swift': ['vehicle_pulse'],
  // only while an auction held on Nuke itself runs: on that car's page, and on the auction's own page (bids are not announced)
  'components/auction/LiveAuctionBanner.tsx': ['vehicle_listings'],
  'hooks/useAuctionSubscription.ts': ['auction_bids', 'vehicle_listings'],
  // the owner's accounting page
  'components/finance/useAccountingRevision.ts': ['financial_documents'],
};
// Found listening in vain on 2026-12-31 and left: no page opens them, or only a signed-in person's own page does. The list only gets shorter.
const LEFT = {
  'components/VehicleMailbox/VehicleMailbox.tsx': ['mailbox_messages'],
  'components/auction/ScheduledAuction.tsx': ['committed_bids', 'scheduled_auctions'],
  'components/bidding/AuctionCountdown.tsx': ['auction_state_cache'],
  'components/bidding/BidExecutionStatus.tsx': ['bid_execution_queue'],
  'components/bidding/ConnectedPlatforms.tsx': ['platform_credentials'],
  'components/bidding/ProxyBidTracker.tsx': ['proxy_bid_requests', 'proxy_bid_requests'],
  'components/bidding/TwoFactorPrompt.tsx': ['pending_2fa_requests'],
  'components/notifications/NotificationCenter.tsx': ['user_notifications'],
  'components/organization/EnhancedDealerInventory.tsx': ['organization_vehicles'],
  'components/stream/LiveStreamViewer.tsx': ['stream_action_events', 'stream_chat', 'stream_tip_events'],
  'components/upload/UploadProgressNotifications.tsx': ['vehicle_images'],
  'components/vehicle/VehicleCommentsCard.tsx': ['auction_comments', 'user_comments'],
  // only while a car has a live stream
  'hooks/useVehicleMemeDrops.ts': ['content_action_events'],
  'pages/Dashboard.tsx': ['user_notifications'],
  'pages/TeamInbox.tsx': ['contact_inbox'],
  'pages/TechCapture.tsx': ['vehicle_images'],
  'pages/admin/AdminInbox.tsx': ['contact_inbox'],
  'pages/admin/BotTestDashboard.tsx': ['bot_findings'],
  'services/adminNotificationService.ts': ['admin_notifications'],
  'services/notificationService.ts': ['user_notifications'],
};

// The phone names its table by a constant.
const CONSTANTS = { 'CaptureColumns.table': 'capture_upload_status' };

/** The tables a file asks the database to announce, one per listener ('?' when the code does not name it in place). */
export function listensTo(code) {
  return [...code.matchAll(/(?:'postgres_changes'|"postgres_changes"|postgresChange\()(?=([\s\S]{0,320}))/g)].map(([, rest]) => {
    const [, literal, constant] = rest.match(/table:\s*(?:['"]([a-z_0-9]+)['"]|([\w.]+))/) ?? [];
    return literal ?? CONSTANTS[constant] ?? '?';
  }).sort();
}

test('every listener is one of these', () => {
  const files = execFileSync('git', ['ls-files', 'nuke_frontend/src/*.ts', 'nuke_frontend/src/*.tsx', 'apps/*.swift'], { cwd: ROOT, encoding: 'utf8', maxBuffer: 1 << 24 })
    .split('\n').filter(f => f && !/\.test\.|\/__tests__\/|Tests\//.test(f));
  assert.ok(files.length > 500, `${files.length} files read`);
  const found = files.map(file => [file.replace('nuke_frontend/src/', ''), listensTo(readFileSync(path.join(ROOT, file), 'utf8'))]).filter(([, tables]) => tables.length);
  assert.deepEqual(Object.fromEntries(found), { ...HEARS, ...LEFT });
});

test('the two lists say what they are: one hears something, the other nothing', () => {
  for (const [file, tables] of Object.entries(HEARS)) assert.ok(tables.some(table => ANNOUNCED.includes(table)), file);
  for (const [file, tables] of Object.entries(LEFT)) assert.ok(!tables.some(table => ANNOUNCED.includes(table)), file);
});

test('a listener is found in web and phone code, whatever its filter looks like', () => {
  assert.deepEqual(listensTo("x.on('postgres_changes', { event: '*', filter: `id=eq.${id}`, schema: 'public', table: 'vehicles' }, f)"), ['vehicles']);
  assert.deepEqual(listensTo('channel.postgresChange(AnyAction.self, schema: "public", table: "vehicle_pulse", filter: "x")'), ['vehicle_pulse']);
  assert.deepEqual(listensTo('channel.postgresChange(AnyAction.self, schema: "public", table: CaptureColumns.table, filter: "x")'), ['capture_upload_status']);
  assert.deepEqual(listensTo("on('postgres_changes', { table: 'b' }, f).on('postgres_changes', { table: 'a' }, g)"), ['a', 'b']);
  assert.deepEqual(listensTo("on('postgres_changes', options, f)"), ['?']);
  assert.deepEqual(listensTo('a comment about postgres_changes'), []);
});
