/** Pure adapter. No HTTP, environment lookups or credential storage. */
import { createHmac, randomUUID, timingSafeEqual } from 'node:crypto';

export const API_VERSION = '2026-10';
function requireValue(ok, field) {
  if (!ok) throw new TypeError('Invalid ' + field);
}
function uuid(id) {
  requireValue(typeof id === 'string' && /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(id), 'UUID');
  return id.toLowerCase();
}
function decimal(id) {
  requireValue(typeof id === 'string' || typeof id === 'bigint' || Number.isSafeInteger(id), 'Shopify ID type');
  const raw = String(id);
  requireValue(/^[1-9]\d{0,18}$/.test(raw) && BigInt(raw) <= 9223372036854775807n, 'Shopify ID');
  return raw;
}
function count(qty) {
  requireValue(Number.isInteger(qty) && Math.abs(qty) <= 1_000_000_000, 'quantity');
  return qty;
}
function header(headers, name) {
  const values = headers instanceof Headers ? [headers.get(name)] :
    Object.entries(headers).filter(([k]) => k.toLowerCase() === name).map(([,v]) => v);
  const [v] = values;
  requireValue(values.length === 1 && typeof v === 'string' && v && !/[,\s]/.test(v), name);
  return v;
}
function timestamp(s) {
  // Retain original subsecond precision and timezone for PostgreSQL.
  requireValue(typeof s === 'string' &&
    /^\d{4}-\d{2}-\d{2}T[0-2]\d:[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$/.test(s) &&
    Number.isFinite(Date.parse(s)) && Number(s.slice(11,13)) < 24 &&
    new Date(s.slice(0,10)).toISOString().slice(0,10) === s.slice(0,10), 'updated_at');
  return s;
}

// Connection and shop come from trusted configuration, never the webhook body.
// The signature authenticates exact body bytes. It does not sign routing headers.
export function verifyInventoryWebhook({rawBody, headers, connectionId, shopDomain, secret}) {
  requireValue(rawBody instanceof Uint8Array && rawBody.length <= 1_048_576, 'raw bytes');
  requireValue((typeof secret === 'string' || secret instanceof Uint8Array) && secret.length > 0, 'secret');
  const signature = header(headers, 'x-shopify-hmac-sha256');
  const expected = createHmac('sha256', secret).update(rawBody).digest('base64');
  requireValue(/^[a-zA-Z0-9+/]{43}=$/.test(signature) &&
    timingSafeEqual(Buffer.from(signature), Buffer.from(expected)), 'webhook signature');
  requireValue(typeof shopDomain === 'string' && /^[a-z0-9][a-z0-9-]*\.myshopify\.com$/i.test(shopDomain) &&
    header(headers, 'x-shopify-shop-domain').toLowerCase() === shopDomain.toLowerCase(), 'shop');
  requireValue(header(headers, 'x-shopify-topic') === 'inventory_levels/update', 'topic');
  const deliveryId = uuid(header(headers, 'x-shopify-webhook-id'));
  // A JSON number may exceed 2^53. The reviver source preserves the wire integer.
  const level = JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(rawBody), (k,v,ctx) => {
    if ((k === 'inventory_item_id' || k === 'location_id') && typeof v === 'number') {
      return decimal(ctx?.source ?? v);
    }
    if (k === 'available' && typeof v === 'number' && ctx?.source) {
      requireValue(/^-?\d+$/.test(ctx.source), 'quantity');
    }
    return v;
  });
  requireValue(level && typeof level === 'object' && !Array.isArray(level), 'inventory level');
  return {
    p_connection_id: uuid(connectionId),
    p_delivery_id: deliveryId,
    p_inventory_item_id: decimal(level.inventory_item_id),
    p_location_id: decimal(level.location_id),
    p_available: count(level.available),
    p_observed_at: timestamp(level.updated_at),
  };
}

const query = `mutation SetAvailable($input: InventorySetQuantitiesInput!, $key: String!) {
  inventorySetQuantities(input: $input) @idempotent(key: $key) {
    inventoryAdjustmentGroup {
      referenceDocumentUri
      changes { name quantityAfterChange item { id } location { id } }
    }
    userErrors { code field message }
  }
}`;

// Build only for locally authoritative stock. Never opt out of compare-and-swap.
export function inventoryRequest({operationId, inventoryItemId, locationId, expected, quantity}) {
  const key = uuid(operationId);
  const input = {
    name: 'available', reason: 'correction',
    referenceDocumentUri: 'nuke://inventory/operation/' + key,
    quantities: [{
      inventoryItemId: 'gid://shopify/InventoryItem/' + decimal(inventoryItemId),
      locationId: 'gid://shopify/Location/' + decimal(locationId),
      changeFromQuantity: count(expected), quantity: count(quantity),
    }],
  };
  return {query, variables:{input, key}};
}

// A missing or contradictory receipt cannot acknowledge the durable operation.
export function inventoryResult(request, status, body) {
  const unknown = {state:'ambiguous'};
  if (status !== 200 || (body?.errors != null &&
    (!Array.isArray(body.errors) || body.errors.length))) return unknown;
  const result = body?.data?.inventorySetQuantities;
  if (!Array.isArray(result?.userErrors)) return unknown;
  const {userErrors, inventoryAdjustmentGroup:group} = result;
  if (userErrors.length) {
    const codes = userErrors.map(error => error?.code);
    if (group || codes.some(code => !code || code === 'IDEMPOTENCY_CONCURRENT_REQUEST')) return unknown;
    const stale = codes.some(code => ['CHANGE_FROM_QUANTITY_STALE','COMPARE_QUANTITY_STALE'].includes(code));
    return {state:stale ? 'stale' : 'rejected', codes};
  }
  const {input, key} = request.variables;
  if (!group || group.referenceDocumentUri !== input.referenceDocumentUri ||
      !Array.isArray(group.changes)) return unknown;
  const [item] = input.quantities;
  const changes = group.changes.filter(x => x?.name === 'available');
  if (changes.length !== 1 || changes[0].item?.id !== item.inventoryItemId ||
      changes[0].location?.id !== item.locationId ||
      changes[0].quantityAfterChange !== item.quantity) return unknown;
  return {state:'applied', operationId:key, quantity:item.quantity};
}

const stockFields = `
  id displayName sku product { id }
  inventoryItem {
    id tracked
    inventoryLevel(locationId: $location) {
      updatedAt location { id } quantities(names:["available"]) { name quantity }
    }
  }`;
const catalogQuery = `query StockPage($location: ID!, $after: String) {
  productVariants(first: 25, after: $after) {
    nodes { ${stockFields} }
    pageInfo { hasNextPage endCursor }
  }
}`;
const refreshQuery = `query StockRead($location: ID!, $variant: ID!) {
  productVariant(id: $variant) { ${stockFields} }
}`;
function identifier(gid,kind) {
  const prefix='gid://shopify/'+kind+'/';
  requireValue(typeof gid==='string' && gid.startsWith(prefix),kind);
  return decimal(gid.slice(prefix.length));
}

// A catalog observation carries the source IDs that the existing partner
// feed needs. Missing levels, untracked stock and an actual zero differ.
function readVariant(node,connection,location) {
  const inventory=node?.inventoryItem;
  requireValue(typeof inventory?.tracked==='boolean' && typeof node.displayName==='string','variant');
  const source={
    connection_id:connection,shopify_product_id:identifier(node.product?.id,'Product'),
    shopify_variant_id:identifier(node.id,'ProductVariant'),
    inventory_item_id:identifier(inventory.id,'InventoryItem')
  };
  const entry={name:node.displayName,sku:node.sku??null,provenance:source,location_id:location};
  const level=inventory.inventoryLevel;
  if(!inventory.tracked) return {...entry,status:'untracked'};
  if(level===null)return {...entry,status:'no_level'};
  requireValue(identifier(level?.location?.id,'Location')===location,'location');
  requireValue(Array.isArray(level.quantities) && level.quantities.length===1 &&
    level.quantities[0]?.name==='available','available level');
  return {...entry,status:'tracked',available:count(level.quantities[0].quantity),
    updated_at:timestamp(level.updatedAt)};
}

// Both transports are supplied by the existing trusted connector. Capture
// configuration once. An incoming body cannot select a shop or credentials.
// rpc(name,args) must call the service-only commerce schema and throw on error.
// admin() returns {status, body} for the configured shop's Admin GraphQL API.
export function inventorySync({connectionId,shopDomain,secret,rpc,admin}) {
  const connection = uuid(connectionId);
  requireValue(typeof shopDomain === 'string' && /^[a-z0-9][a-z0-9-]*\.myshopify\.com$/i.test(shopDomain), 'shop');
  requireValue(typeof rpc==='function','database transport');
  async function read(query,variables) {
    requireValue(typeof admin==='function','admin transport');
    const {status,body}=await admin({shopDomain,version:API_VERSION,query,variables});
    requireValue(status===200 && body?.data && !body.errors?.length,'Admin read');
    return body.data;
  }
  return {
    async catalogPage(locationId,after=null) {
      const location=decimal(locationId);
      const {productVariants:page}=await read(catalogQuery,{location:'gid://shopify/Location/'+location,after});
      requireValue(Array.isArray(page?.nodes) && typeof page?.pageInfo?.hasNextPage==='boolean','page');
      const next=page.pageInfo.hasNextPage ? page.pageInfo.endCursor : null;
      requireValue(!page.pageInfo.hasNextPage || (typeof next==='string' && next && next!==after),'next cursor');
      return {items:page.nodes.map(n=>readVariant(n,connection,location)),next};
    },
    // Read through the configured Admin connection. Preserve Shopify's
    // last change time separately from the fresh observation request time.
    async refresh({variantId,inventoryItemId,locationId}) {
      const location=decimal(locationId), variant=decimal(variantId), started=new Date().toISOString();
      const data=await read(refreshQuery,{location:'gid://shopify/Location/'+location,variant:'gid://shopify/ProductVariant/'+variant});
      const row=readVariant(data.productVariant,connection,location);
      requireValue(row.provenance.shopify_variant_id===variant &&
        row.provenance.inventory_item_id===decimal(inventoryItemId) && row.status==='tracked','current inventory mapping');
      return rpc('apply_shopify_level',{p_connection_id:connection,p_delivery_id:randomUUID(),
        p_inventory_item_id:row.provenance.inventory_item_id,p_location_id:location,p_available:row.available,
        p_observed_at:row.updated_at,p_snapshot_started_at:started,p_variant_id:variant});
    },
    receive(rawBody,headers) {
      const args=verifyInventoryWebhook({rawBody,headers,connectionId:connection,shopDomain,secret});
      return rpc('apply_shopify_level',args);
    },
    async sendNext() {
      requireValue(typeof admin==='function','admin transport');
      const job=await rpc('claim_shopify_operation',{p_connection_id:connection});
      if(!job)return null;
      let request, result;
      try {
        request=inventoryRequest(job);
        const response=await admin({shopDomain,version:API_VERSION,...request});
        result=inventoryResult(request,response.status,response.body);
      } catch {
        // A request construction error has no external effect. Once a send
        // was attempted a timeout cannot tell us whether Shopify applied it.
        result={state:request ? 'ambiguous' : 'rejected'};
      }
      await rpc('finish_shopify_operation',{p_operation_id:job.operationId,p_attempt:job.attempt,p_result:result.state});
      return {operationId:job.operationId,...result};
    }
  };
}
