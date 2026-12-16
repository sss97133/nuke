/**
 * Which kind of money a number on a listing page is, decided from the page and not from the model.
 *
 * A page shows several amounts that are not asks: the current bid on a live auction, the price a car sold for,
 * an estimate, the prices of the other vehicles listed below. The model used to pour them all into one `price`,
 * and the extractor wrote that to vehicles.asking_price: on 2026-12-14 two duPont REGISTRY Live auctions got
 * their current bids ($12,500 and $800,000) as asking prices.
 *
 * Now the model names the kind of each amount it reports, and every amount is checked against the page text:
 * the amount has to appear in the text, and the label that sits closest to it ("Current bid", "Sold for",
 * "Estimate", "Total Price") has to agree with the kind the model named. An amount whose nearest label says
 * something else is dropped, and a dropped amount is null: wrong data is worse than none.
 */

export type PriceKind = 'asking' | 'current_bid' | 'sold' | 'estimate'
export type ListingState = 'for_sale' | 'auction_live' | 'sold' | 'auction_ended_sold' | 'auction_ended_unsold' | 'unknown'

export interface ResolvedListing {
  state: ListingState
  asking_price: number | null
  current_bid: number | null
  sold_price: number | null
  estimate_low: number | null
  estimate_high: number | null
  /** Amounts the page did not back, with the reason. Logged and returned, never written. */
  dropped: string[]
}

const LABELS: { kind: PriceKind | 'unlabeled'; re: RegExp }[] = [
  { kind: 'sold', re: /sold\s+(?:for|at|price)|sold:|hammer(?:\s+price)?|final\s+(?:sale\s+)?price|sale\s+price|sold\s+by|winning\s+bid|realized|selling\s+price/gi },
  { kind: 'current_bid', re: /(?:current|high(?:est)?|leading|opening|starting)\s+bid|\bbid\s*(?:by|:)|\bbids?\b/gi },
  { kind: 'estimate', re: /estimate[ds]?|\best\.|appraised|valued\s+at/gi },
  { kind: 'asking', re: /total\s+price|asking(?:\s+price)?|list(?:ed)?\s+price|\bprice\s*:|priced\s+at|buy\s+(?:it\s+)?now|offered\s+at|\bmsrp\b|(?<!sold\s+)(?<!bid\s+)\bfor\s*$/gi },
]

const BEFORE = 45
const AFTER = 28

/** The kind of the label nearest the amount at text[start,end), or 'unlabeled'. */
export function labelNear(text: string, start: number, end: number): PriceKind | 'unlabeled' {
  const before = text.slice(Math.max(0, start - BEFORE), start)
  const after = text.slice(end, end + AFTER)
  let best: { kind: PriceKind; dist: number } | null = null
  for (const { kind, re } of LABELS) {
    if (kind === 'unlabeled') continue
    for (const m of before.matchAll(re)) {
      const dist = before.length - (m.index! + m[0].length)
      if (!best || dist < best.dist) best = { kind, dist }
    }
    for (const m of after.matchAll(re)) {
      const dist = m.index!
      if (!best || dist < best.dist) best = { kind, dist }
    }
  }
  return best ? best.kind : 'unlabeled'
}

function amountPattern(amount: number): RegExp {
  const grouped = amount.toLocaleString('en-US').replace(/,/g, ',\\s?')
  return new RegExp(`(?<![\\d,.])\\$?\\s?(?:${grouped}|${amount})(?![\\d]|,\\d)`, 'g')
}

/** Kinds of label next to each place the amount appears in the text. */
export function kindsOfAmount(text: string, amount: number): (PriceKind | 'unlabeled')[] {
  const kinds: (PriceKind | 'unlabeled')[] = []
  for (const m of text.matchAll(amountPattern(amount))) kinds.push(labelNear(text, m.index!, m.index! + m[0].length))
  return kinds
}

const STATE_EVIDENCE: Record<Exclude<ListingState, 'for_sale' | 'unknown'>, RegExp> = {
  sold: /\bsold\b|sale\s+(?:is\s+)?complete/i,
  auction_ended_sold: /\bsold\b|winning\s+bid|hammer|sale\s+(?:is\s+)?complete/i,
  auction_ended_unsold: /reserve\s+(?:was\s+)?not\s+met|no\s+sale|not\s+sold|unsold|bid\s+to\b|auction\s+(?:has\s+)?ended|ended/i,
  auction_live: /current\s+bid|time\s+(?:left|remaining)|ends?\s+in|bid\s+now|place\s+(?:a\s+)?bid|live\s+auction|bidding/i,
}
// Site chrome and neighbours, which say "sold" without saying this vehicle sold.
const NOT_ABOUT_THIS_VEHICLE = /sold\s+inventory|sold\s+(?:cars|vehicles|archive|listings)|recently\s+sold|similar|related|you\s+may\s+also|sold\s+as[-\s]is/i

const squash = (s: string) => s.replace(/\s+/g, ' ').trim().toLowerCase()

/** The state the model read, kept only if the quote it gives is on the page and says it. */
export function verifyState(claimed: unknown, evidence: unknown, text: string, notes: string[]): ListingState {
  const states: ListingState[] = ['for_sale', 'auction_live', 'sold', 'auction_ended_sold', 'auction_ended_unsold', 'unknown']
  const state = states.includes(claimed as ListingState) ? (claimed as ListingState) : 'unknown'
  if (state === 'for_sale' || state === 'unknown') return state
  const quote = typeof evidence === 'string' ? squash(evidence) : ''
  if (quote.length < 6 || !squash(text).includes(quote)) { notes.push(`state ${state}: quote not on the page`); return 'unknown' }
  if (NOT_ABOUT_THIS_VEHICLE.test(quote)) { notes.push(`state ${state}: quote is site chrome`); return 'unknown' }
  if (!STATE_EVIDENCE[state].test(quote)) { notes.push(`state ${state}: quote does not say it`); return 'unknown' }
  return state
}

function positive(v: unknown): number | null {
  const n = typeof v === 'number' ? v : typeof v === 'string' && /^\s*\$?[0-9][0-9,]*(\.\d+)?\s*$/.test(v) ? parseFloat(v.replace(/[$,\s]/g, '')) : NaN
  return Number.isFinite(n) && n > 0 ? Math.round(n) : null
}

/**
 * The listing's money, kind by kind. `claimed` is the model's JSON; `text` is the page text it read;
 * `declaredAsking` is the page's own machine-readable ask (Open Graph product tags, schema.org offers).
 */
export function resolveListing(
  claimed: Record<string, unknown>,
  text: string,
  declaredAsking: number | null = null,
  /** A schema.org offer price the page does not present as an ask (an auction page's offer). Never an asking price. */
  offerNotAsk: number | null = null,
): ResolvedListing {
  const dropped: string[] = []
  const state = verifyState(claimed.listing_state, claimed.state_evidence, text, dropped)

  const check = (field: string, kind: PriceKind, raw: unknown): number | null => {
    const amount = positive(raw)
    if (raw != null && amount == null) { dropped.push(`${field}: ${JSON.stringify(raw)} is not an amount`); return null }
    if (amount == null) return null
    const kinds = kindsOfAmount(text, amount)
    if (kinds.length === 0) { dropped.push(`${field}: ${amount} is not on the page`); return null }
    if (kind === 'asking' && offerNotAsk && amount === offerNotAsk && !kinds.includes('asking')) {
      dropped.push(`${field}: ${amount} is the auction page's schema.org offer, not labelled as an ask or buy-now price`)
      return null
    }
    const ok = kinds.some((k) => k === kind || (k === 'unlabeled' && kind === 'asking' && state !== 'auction_live'))
    if (!ok) { dropped.push(`${field}: ${amount} is labelled ${[...new Set(kinds)].join('/')} on the page, not ${kind}`); return null }
    return amount
  }

  // A model that still answers with the old single `price` is making an asking claim.
  let asking = check('asking_price', 'asking', claimed.asking_price ?? claimed.price)
  const currentBid = check('current_bid', 'current_bid', claimed.current_bid)
  const soldPrice = check('sold_price', 'sold', claimed.sold_price)
  const estimateLow = check('estimate_low', 'estimate', claimed.estimate_low)
  const estimateHigh = check('estimate_high', 'estimate', claimed.estimate_high)

  // The page's own declaration of this vehicle's current ask beats a model reading prose beside other vehicles' prices.
  const sellable = state === 'for_sale' || state === 'unknown'
  if (sellable && declaredAsking && asking !== declaredAsking) {
    if (asking) dropped.push(`asking_price: ${asking} replaced by the page's declared ask ${declaredAsking}`)
    asking = declaredAsking
  }
  // An ended or sold listing has no ask. A live auction has one only if the page labels it so, which check() already required.
  if (state === 'sold' || state === 'auction_ended_sold' || state === 'auction_ended_unsold') asking = null

  // A bid is a bid only on an auction; a sold price needs a sold state.
  const bidAllowed = state === 'auction_live' || state === 'auction_ended_unsold' || state === 'unknown'
  const bid = bidAllowed ? currentBid : null
  if (currentBid && !bid) dropped.push(`current_bid: ${currentBid} dropped, the listing is ${state}`)
  const sold = state === 'sold' || state === 'auction_ended_sold' ? soldPrice : null
  if (soldPrice && !sold) dropped.push(`sold_price: ${soldPrice} dropped, the page does not say this vehicle sold`)

  return { state, asking_price: asking, current_bid: bid, sold_price: sold, estimate_low: estimateLow, estimate_high: estimateHigh, dropped }
}
