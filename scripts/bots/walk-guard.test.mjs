import test from 'node:test';
import assert from 'node:assert/strict';
import { blockedReason } from './walk-guard.mjs';

const DB = 'https://qkgaybvrernstplzjaam.supabase.co';
test('reads pass', () => {
  for (const [method, url] of [
    ['GET', `${DB}/rest/v1/vehicles?select=id`],
    ['POST', `${DB}/rest/v1/rpc/market_pulse_live`],
    ['POST', `${DB}/functions/v1/universal-search`],
    ['POST', 'https://nuke.ag/mcp/advisor'],
    ['GET', `${DB}/auth/v1/user`],
  ]) assert.equal(blockedReason(method, url), null, `${method} ${url}`);
});
test('writes, sign-in and analytics are stopped', () => {
  for (const [method, url] of [
    ['POST', `${DB}/auth/v1/signup`],
    ['POST', `${DB}/auth/v1/otp`],
    ['POST', `${DB}/rest/v1/feed_signals`],
    ['PATCH', `${DB}/rest/v1/vehicles?id=eq.1`],
    ['DELETE', `${DB}/rest/v1/vehicles?id=eq.1`],
    ['POST', `${DB}/rest/v1/rpc/record_feed_signals`],
    ['POST', `${DB}/functions/v1/ingest-observation`],
    ['POST', `${DB}/functions/v1/extract-bat-core`],
    ['POST', `${DB}/storage/v1/object/vehicle-images/a.jpg`],
    ['POST', 'https://nuke.ag/_vercel/insights/view'],
  ]) assert.ok(blockedReason(method, url), `${method} ${url}`);
});
