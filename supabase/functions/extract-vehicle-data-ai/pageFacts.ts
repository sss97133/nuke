/**
 * What a listing page says about itself, read without a model: the page text the model is given, the page's own
 * price declarations (Open Graph product tags, schema.org offers), and the gallery.
 *
 * The gallery used to come from the model. Asked to list every image URL of a 1 MB page it returned none, a few,
 * or a JSON string so long it was cut off and failed to parse. The page already names its gallery: schema.org
 * `image` arrays and og:image anchor a directory, and every image the page links from that directory belongs to
 * the vehicle. Related-vehicle thumbnails live in other directories and stay out.
 */

/** Gallery cap. A duPont REGISTRY Live auction carries about 126 full-size photos; 150 leaves room for the largest galleries seen. */
export const MAX_GALLERY_IMAGES = 150

export interface PageFacts {
  title: string | null
  titleYear: number | null
  /** The page's own current ask: product:sale_price, else product:price, else product:original_price, else schema.org offers.price. */
  declaredAsking: number | null
  /** Where declaredAsking came from: an Open Graph product price tag, or only the schema.org offer. */
  declaredAskingFrom: 'og_product' | 'schema_offer' | null
  /** A struck-through list price, when the page also declares a lower current one. Never an ask. */
  declaredWas: number | null
  images: string[]
}

const NAMED: Record<string, string> = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' }

export function decodeEntities(s: string): string {
  return s
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(parseInt(n, 10)))
    .replace(/&([a-z]+);/gi, (m, n) => NAMED[n.toLowerCase()] ?? m)
}

/** Page text for the model. Moved from index.ts unchanged. */
export function htmlToText(html: string): string {
  // Remove "Pending Organization Assignments" HTML blocks first
  html = html.replace(/<div[^>]*style="[^"]*padding:\s*12px[^"]*background:\s*rgb\(254,\s*243,\s*199\)[^"]*"[^>]*>[\s\S]*?REJECT<\/div>/gi, '')

  // Remove scripts and styles
  let text = html.replace(/<script[^>]*>[\s\S]*?<\/script\s*[^>]*>/gi, '')
  text = text.replace(/<style[^>]*>[\s\S]*?<\/style\s*[^>]*>/gi, '')

  // Extract from common content elements
  const patterns = [
    /<h1[^>]*>([^<]+)<\/h1>/gi,
    /<h2[^>]*>([^<]+)<\/h2>/gi,
    /<h3[^>]*>([^<]+)<\/h3>/gi,
    /<p[^>]*>([^<]+)<\/p>/gi,
    /<div[^>]*>([^<]+)<\/div>/gi,
    /<span[^>]*>([^<]+)<\/span>/gi,
    /<li[^>]*>([^<]+)<\/li>/gi,
  ]

  let extracted = ''
  for (const pattern of patterns) {
    for (const match of html.matchAll(pattern)) extracted += match[1] + ' '
  }

  // Table rows, one line each: "label: value". Spec tables often carry the label only as a th title or an icon
  // file name (ACC: <th title="Mileage"><img src=".../mileage.svg"></th>), and the VIN row has neither, only
  // .../vin.svg. Without these rows ACC auction pages reached the model with no bid, location, mileage or VIN
  // (2026-12-16: 13 live ACC lots skipped as no_listing_signals).
  const tableLines = tableRowsAsLines(text)
  if (tableLines) extracted = tableLines + '\n' + extracted

  // Fallback: strip all HTML
  if (extracted.length < 500) {
    extracted = html.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ')
  }
  return decodeEntities(extracted).trim()
}

function cellLabel(attrs: string, inner: string): string {
  const own = decodeEntities(inner.replace(/<[^>]+>/g, ' ')).replace(/\s+/g, ' ').trim()
  if (own) return own
  const title = attrs.match(/\btitle=["']([^"']+)["']/i)?.[1]?.trim()
  if (title) return decodeEntities(title)
  const icon = inner.match(/\/([a-z0-9_-]+)\.(?:svg|png|gif|webp)(?:\?[^"']*)?["']/i)?.[1]
  return icon ? icon.replace(/[-_]+/g, ' ') : ''
}

/** Every <tr> as one line: "label: value" for a two-cell row, cells joined by " | " otherwise. */
export function tableRowsAsLines(html: string): string {
  const lines: string[] = []
  for (const table of html.matchAll(/<table\b[^>]*>([\s\S]*?)<\/table\s*>/gi)) {
    for (const tr of table[1].matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr\s*>/gi)) {
      const cells: { label: string; text: string; header: boolean }[] = []
      for (const c of tr[1].matchAll(/<(th|td)\b([^>]*)>([\s\S]*?)<\/\1\s*>/gi)) {
        const inner = c[3].replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, ' ')
        const text = decodeEntities(inner.replace(/<[^>]+>/g, ' ')).replace(/\s+/g, ' ').trim()
        cells.push({ label: /^th$/i.test(c[1]) ? cellLabel(c[2], c[3]) : text, text, header: /^th$/i.test(c[1]) })
      }
      if (!cells.length) continue
      let line: string
      if (cells.length === 2 && cells[1].text) {
        const label = (cells[0].header ? cells[0].label : cells[0].text).replace(/\s*:\s*$/, '')
        line = label ? `${label}: ${cells[1].text}` : cells[1].text
      } else {
        line = cells.map((c) => c.text).filter(Boolean).join(' | ')
      }
      if (line && !lines.includes(line)) lines.push(line)
    }
  }
  return lines.join('\n')
}

function metaContent(html: string, key: string): string | null {
  const re = new RegExp(`<meta[^>]+(?:property|name)=["']${key.replace(/[\\^$.*+?()[\]{}|:]/g, '\\$&')}["'][^>]*>`, 'i')
  const tag = html.match(re)?.[0]
  if (!tag) return null
  const v = tag.match(/content=["']([^"']*)["']/i)?.[1]
  return v == null ? null : decodeEntities(v).trim()
}

function money(v: unknown): number | null {
  const n = typeof v === 'number' ? v : parseFloat(String(v ?? '').replace(/[^0-9.]/g, ''))
  return Number.isFinite(n) && n > 0 ? Math.round(n) : null
}

// deno-lint-ignore no-explicit-any
function jsonLdNodes(html: string): any[] {
  // deno-lint-ignore no-explicit-any
  const out: any[] = []
  for (const m of html.matchAll(/<script[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi)) {
    try {
      const j = JSON.parse(m[1])
      const walk = (n: unknown) => {
        if (Array.isArray(n)) n.forEach(walk)
        else if (n && typeof n === 'object') {
          out.push(n)
          // deno-lint-ignore no-explicit-any
          walk((n as any)['@graph'])
        }
      }
      walk(j)
    } catch { /* a broken block says nothing */ }
  }
  return out
}

const VEHICLE_TYPES = /^(Car|Vehicle|Product|MotorizedBicycle|Motorcycle|IndividualProduct)$/i

// deno-lint-ignore no-explicit-any
function ldImageUrls(node: any): string[] {
  const img = node?.image
  const list = Array.isArray(img) ? img : img ? [img] : []
  return list.map((i) => (typeof i === 'string' ? i : i?.url)).filter((u): u is string => typeof u === 'string' && /^https?:/.test(u))
}

function imageCandidates(html: string): string[] {
  // The page names images in <img src>, srcset, JSON payloads (escaped slashes) and _next/image?url=<encoded>.
  let h = decodeEntities(html).replace(/\\u002F/gi, '/').replace(/\\+\//g, '/')
  try { h = decodeURIComponent(h) } catch { h = h.replace(/%2F/gi, '/').replace(/%3A/gi, ':') }
  return [...new Set(h.match(/https?:\/\/[^\s"'<>\\)(,]+?\.(?:jpe?g|png|webp)/gi) ?? [])]
}

const THUMB = /([-_.](?:thumb|thumbnail|small|tn|tiny))(\.[a-z]+)$/i

/** Gallery of the vehicle the page is about; see the file comment. */
export function galleryFromHtml(html: string, anchors: string[]): string[] {
  const dirOf = (u: string) => u.slice(0, u.lastIndexOf('/'))
  const dirs = new Set(anchors.map(dirOf))
  const ordered = [...anchors, ...imageCandidates(html).filter((u) => dirs.has(dirOf(u)))]
  const all = [...new Set(ordered)]
  const full = new Set(all.filter((u) => !THUMB.test(u)))
  const kept = all.filter((u) => !THUMB.test(u) || !full.has(u.replace(THUMB, '$2')))
  return kept
}

/** Image links in markdown (the Firecrawl fallback has no HTML). */
export function imagesFromMarkdown(md: string): string[] {
  return [...new Set([...md.matchAll(/!\[[^\]]*\]\((https?:\/\/[^)\s]+)\)/g)].map((m) => m[1]))]
}

export function extractPageFacts(html: string): PageFacts {
  const title = (metaContent(html, 'og:title') ?? decodeEntities(html.match(/<title[^>]*>([^<]*)<\/title>/i)?.[1] ?? '').trim()) || null
  const ty = title?.match(/^\s*((?:18|19|20)\d{2})\b/)
  const titleYear = ty ? parseInt(ty[1], 10) : null

  const sale = money(metaContent(html, 'product:sale_price:amount'))
  const plain = money(metaContent(html, 'product:price:amount'))
  const original = money(metaContent(html, 'product:original_price:amount'))
  const nodes = jsonLdNodes(html)
  const vehicleNode = nodes.find((n) => VEHICLE_TYPES.test(String(Array.isArray(n['@type']) ? n['@type'][0] : n['@type'] ?? '')))
  const offer = vehicleNode?.offers
  const ldPrice = money(Array.isArray(offer) ? offer[0]?.price : offer?.price)

  const declaredAsking = sale ?? plain ?? original ?? ldPrice
  const declaredAskingFrom = (sale ?? plain ?? original) ? 'og_product' : ldPrice ? 'schema_offer' : null
  const declaredWas = sale && original && original !== sale ? original : null

  const ogImage = metaContent(html, 'og:image')
  const anchors = [...ldImageUrls(vehicleNode), ...(ogImage ? [ogImage] : [])]
  const images = anchors.length ? galleryFromHtml(html, anchors) : []
  return { title, titleYear, declaredAsking, declaredAskingFrom, declaredWas, images }
}

/**
 * A live or ended auction page: it states a current or opening bid, time left, or when it ended. Read from the page
 * text (table rows included), not from the model.
 */
export function auctionSignals(text: string): boolean {
  return /(?:current|opening|starting)\s+bid\b|time\s+(?:left|remaining)\b|\bended\s+on\b/i.test(text)
}

/**
 * The declared price that may stand as this vehicle's ask. An Open Graph product price is the seller's ask. A
 * schema.org Offer price on an auction page is not: ACC auction lots declare a price there (the 1932 Ford 5-window
 * coupe: 94,000, while the page's current bid was 35,000) and never label it as an ask or buy-now price. On an
 * auction page a schema offer counts only when the visible text puts that amount next to an asking or buy-now label.
 */
export function declaredAskFor(f: PageFacts | null, pageText: string): number | null {
  if (!f?.declaredAsking) return null
  if (f.declaredAskingFrom !== 'schema_offer' || !auctionSignals(pageText)) return f.declaredAsking
  return kindsNearAsk(pageText, f.declaredAsking) ? f.declaredAsking : null
}

function kindsNearAsk(text: string, amount: number): boolean {
  const grouped = amount.toLocaleString('en-US').replace(/,/g, ',\\s?')
  const re = new RegExp(`(?<![\\d,.])\\$?\\s?(?:${grouped}|${amount})(?![\\d]|,\\d)`, 'g')
  for (const m of text.matchAll(re)) {
    const around = text.slice(Math.max(0, m.index! - 45), m.index!) + ' ' + text.slice(m.index! + m[0].length, m.index! + m[0].length + 28)
    if (/asking(?:\s+price)?|buy\s+(?:it\s+)?now|list(?:ed)?\s+price|priced\s+at/i.test(around)) return true
  }
  return false
}

/** The page's own declarations, put before the text so the 30k cut never drops them. */
export function factsPreamble(f: PageFacts, declaredAsk: number | null = f.declaredAsking): string {
  const lines = ['PAGE DECLARATIONS (machine-readable, about THIS vehicle):']
  if (f.title) lines.push(`Title: ${f.title}`)
  if (f.declaredAsking && declaredAsk) lines.push(`Declared current asking price: $${f.declaredAsking.toLocaleString('en-US')}`)
  else if (f.declaredAsking) lines.push(`Schema.org offer on this auction page: $${f.declaredAsking.toLocaleString('en-US')} (not an ask or a buy-now amount unless the page itself labels it so)`)
  if (f.declaredAsking && !declaredAsk) lines.push('AUCTION PAGE: it shows a bid, time left or an end date. A bid is not an asking price.')
  if (f.declaredWas) lines.push(`Struck-through earlier list price (not the current ask): $${f.declaredWas.toLocaleString('en-US')}`)
  return lines.length > 1 ? lines.join('\n') + '\n\n' : ''
}

/**
 * The VIN or chassis number the page's own spec table states, read without the model. ACC's VIN row carries its label
 * only as the icon file name ("vin: 50DA52957M" once the rows are lines). The model's VIN is not reliable: it is asked
 * for a "17-character VIN", and on 2026-12-16 it returned none for ACC lots whose table showed a classic chassis number
 * (1950 Mercury 50DA52957M, 1963 Pontiac 963K42586). Those lots were inserted with vin = null although another vehicle
 * held that chassis number.
 */
export function pageTableVin(text: string): string | null {
  const found = new Set<string>()
  for (const m of text.matchAll(/^\s*(?:vin|chassis(?:\s*(?:no\.?|number|#))?|serial(?:\s*(?:no\.?|number|#))?)\s*:\s*([^\n|]+?)\s*$/gim)) {
    const v = m[1].toUpperCase().replace(/[\s.\/-]+/g, '')
    if (/^[A-Z0-9]{6,17}$/.test(v) && !/^(?:NA|NONE|UNKNOWN|TBD)$/.test(v) && /\d/.test(v)) found.add(v)
  }
  return found.size === 1 ? [...found][0] : null
}
