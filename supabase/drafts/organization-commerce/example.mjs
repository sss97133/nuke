// Synthetic, offline development fixture. No Shopify credentials or network.
import { createHmac } from 'node:crypto';
import { verifyInventoryWebhook } from './shopify.mjs';
const secret = 'synthetic-only';
const rawBody = Buffer.from('{"inventory_item_id":9001,"location_id":8001,"available":7,"updated_at":"2026-12-01T09:00:00Z"}');
const headers = {
  'X-Shopify-Hmac-Sha256': createHmac('sha256',secret).update(rawBody).digest('base64'),
  'X-Shopify-Topic':'inventory_levels/update',
  'X-Shopify-Shop-Domain':'fixture.myshopify.com',
  'X-Shopify-Webhook-Id':'70000000-0000-4000-8000-000000000001',
};
console.log(JSON.stringify(verifyInventoryWebhook({
  rawBody, headers, secret, connectionId:'50000000-0000-4000-8000-000000000001',
  shopDomain:'fixture.myshopify.com',
})));
