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

  // Fallback: strip all HTML
  if (extracted.length < 500) {
    extracted = html.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ')
  }
  return decodeEntities(extracted).trim()
}

function metaContent(html: string, key: string): string | null {
  const re = new RegExp(`<meta[^>]+(?:property|name)=["']${key.replace(/[\\^$.*+?()[\]{}|:]/g, '\\key.replace(/[:.]/g, '\\$&')')}["'][^>]*>`, 'i')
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
  const declaredWas = sale && original && original !== sale ? original : null

  const ogImage = metaContent(html, 'og:image')
  const anchors = [...ldImageUrls(vehicleNode), ...(ogImage ? [ogImage] : [])]
  const images = anchors.length ? galleryFromHtml(html, anchors) : []
  return { title, titleYear, declaredAsking, declaredWas, images }
}

/** The page's own declarations, put before the text so the 30k cut never drops them. */
export function factsPreamble(f: PageFacts): string {
  const lines = ['PAGE DECLARATIONS (machine-readable, about THIS vehicle):']
  if (f.title) lines.push(`Title: ${f.title}`)
  if (f.declaredAsking) lines.push(`Declared current asking price: $${f.declaredAsking.toLocaleString('en-US')}`)
  if (f.declaredWas) lines.push(`Struck-through earlier list price (not the current ask): $${f.declaredWas.toLocaleString('en-US')}`)
  return lines.length > 1 ? lines.join('\n') + '\n\n' : ''
}
