/**
 * EXTRACT AUCTION COMMENTS
 * Pulls all comments from a BaT auction and analyzes them
 */

import { looksLikeQuestion } from './commentQuestion.ts'
import { isBatSystemSoldComment, parseBatPageResult, plausibleBatSalePrice } from './batResult.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { DOMParser, type Element } from 'https://deno.land/x/deno_dom@v0.1.38/deno-dom-wasm.ts'
import { requireAdminOrService, requireWriteAuth } from '../_shared/writeGuard.ts';
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { softWrite } from '../_shared/writeResult.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

async function sha256Hex(text: string): Promise<string> {
  const data = new TextEncoder().encode(text);
  const digest = await crypto.subtle.digest('SHA-256', data);
  const bytes = Array.from(new Uint8Array(digest));
  return bytes.map((b) => b.toString(16).padStart(2, '0')).join('');
}

function normalizeUrl(raw: string): string {
  try {
    const u = new URL(raw);
    u.hash = '';
    u.search = '';
    if (!u.pathname.endsWith('/')) u.pathname = `${u.pathname}/`;
    return u.toString();
  } catch {
    return String(raw).split('#')[0].split('?')[0];
  }
}

async function trySaveHtmlSnapshot(args: {
  supabase: any
  platform: string
  listingUrl: string
  fetchMethod: string
  httpStatus: number | null
  success: boolean
  errorMessage: string | null
  html: string | null
  metadata?: Record<string, unknown>
}): Promise<void> {
  const {
    supabase,
    platform,
    listingUrl,
    fetchMethod,
    httpStatus,
    success,
    errorMessage,
    html,
    metadata,
  } = args

  try {
    const htmlText = html ?? null
    const htmlSha = htmlText ? await sha256Hex(htmlText) : null
    const contentLength = htmlText ? htmlText.length : 0

    const payload: any = {
      platform,
      listing_url: listingUrl,
      fetch_method: fetchMethod,
      http_status: httpStatus,
      success,
      error_message: errorMessage,
      html: htmlText,
      html_sha256: htmlSha,
      content_length: contentLength,
      metadata: metadata || {},
    }

    // Dedup is enforced by a PARTIAL unique index in SQL:
    //   UNIQUE(platform, listing_url, html_sha256) WHERE html_sha256 IS NOT NULL
    // Supabase/PostgREST upsert cannot express the partial-index predicate, so we use plain INSERT
    // and treat unique-violation as a no-op.
    const { error } = await supabase
      .from('listing_page_snapshots')
      .insert(payload)

    if (error) {
      // 23505 = unique_violation (duplicate snapshot); ignore.
      if (String(error.code || '') === '23505') return
      console.warn('listing_page_snapshots insert failed (non-fatal):', error?.message || String(error))
    }
  } catch (e: any) {
    console.warn('listing_page_snapshots save failed (non-fatal):', e?.message || String(e))
  }
}

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })

  try {
    const supabaseUrl = (Deno.env.get('SUPABASE_URL') ?? '').trim()
    const serviceRoleKey = (projectSecretKey() ?? '').trim()

    if (!supabaseUrl) throw new Error('Missing SUPABASE_URL')
    if (!serviceRoleKey) throw new Error('Missing SUPABASE_SERVICE_ROLE_KEY')

    const supabase = createClient(supabaseUrl, serviceRoleKey, {
      global: { headers: { 'X-Nuke-Writer': 'extract-auction-comments' } },
    })

    const { auction_url, auction_event_id, vehicle_id } = await req.json()
    if (!auction_url) throw new Error('Missing auction_url')

    const auctionUrlRaw = String(auction_url)
    const auctionUrlNorm = normalizeUrl(auctionUrlRaw)
    const auctionUrlAlt = auctionUrlNorm.endsWith('/') ? auctionUrlNorm.slice(0, -1) : `${auctionUrlNorm}/`
    const urlCandidates = Array.from(new Set([auctionUrlRaw, auctionUrlNorm, auctionUrlAlt].filter(Boolean)))

    console.log(`Extracting comments from: ${auctionUrlNorm}`)

    // Resolve auction_event_id if caller didn't provide it (best-effort convenience).
    const platformGuess = auctionUrlNorm.includes('bringatrailer.com') ? 'bat' : null
    let eventId: string | null = auction_event_id ? String(auction_event_id) : null
    if (!eventId && platformGuess) {
      const { data: ev } = await supabase
        .from('auction_events')
        .select('id')
        .eq('source', platformGuess)
        .in('source_url', urlCandidates)
        .limit(1)
        .maybeSingle()
      if (ev?.id) eventId = String(ev.id)
    }
    if (!eventId) {
      console.warn('Missing auction_event_id (and could not resolve by listing_url) - proceeding without auction_event_id')
    }

    // Resolve vehicle_id for UI filters + auction pulse; prefer explicit input, else read from auction_events.
    let vehicleId: string | null = vehicle_id ? String(vehicle_id) : null
    if (!vehicleId && eventId) {
      const { data: ev2 } = await supabase
        .from('auction_events')
        .select('vehicle_id')
        .eq('id', eventId)
        .maybeSingle()
      if (ev2?.vehicle_id) vehicleId = String(ev2.vehicle_id)
    }
    if (!vehicleId && platformGuess === 'bat') {
      const { data: ext } = await supabase
        .from('vehicle_events')
        .select('vehicle_id')
        .eq('source_platform', 'bat')
        .in('source_url', urlCandidates)
        .limit(1)
        .maybeSingle()
      if (ext?.vehicle_id) vehicleId = String(ext.vehicle_id)
    }
    if (!vehicleId && platformGuess === 'bat') {
      const { data: v1 } = await supabase
        .from('vehicles')
        .select('id')
        .in('bat_auction_url', urlCandidates)
        .limit(1)
        .maybeSingle()
      if (v1?.id) vehicleId = String(v1.id)
    }
    if (!vehicleId && platformGuess === 'bat') {
      const { data: v2 } = await supabase
        .from('vehicles')
        .select('id')
        .in('discovery_url', urlCandidates)
        .limit(1)
        .maybeSingle()
      if (v2?.id) vehicleId = String(v2.id)
    }
    if (!vehicleId && platformGuess === 'bat') {
      // live lots carry only listing_url (sync-live-auctions sets it; bat_auction_url and discovery_url are null), so
      // the live-lot trigger failed here 368 times on 2026-09-29 (bat-data coverage audit). Indexed: idx_vehicles_listing_url.
      const { data: v3 } = await supabase
        .from('vehicles')
        .select('id')
        .in('listing_url', urlCandidates)
        .limit(1)
        .maybeSingle()
      if (v3?.id) vehicleId = String(v3.id)
    }
    if (!vehicleId) throw new Error('Missing vehicle_id (and could not resolve by auction_event_id, vehicle_events, or vehicles URLs)')

    // ⚠️ FREE MODE: Direct HTML fetch (no Firecrawl due to budget constraints)
    // BaT comments may be in HTML or require JS rendering - try direct fetch first
    console.log('Fetching BaT page HTML directly (free mode - no Firecrawl)...')
    
    // User agent rotation for IP safety (avoids detection patterns)
    const userAgents = [
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:121.0) Gecko/20100101 Firefox/121.0',
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.1 Safari/605.1.15',
    ]
    const randomUserAgent = userAgents[Math.floor(Math.random() * userAgents.length)]
    
    // Random delay to appear more human (1-3 seconds)
    const humanDelay = Math.random() * 2000 + 1000
    await new Promise(resolve => setTimeout(resolve, humanDelay))
    
    let html = ''
    try {
      const response = await fetch(auctionUrlNorm, {
        headers: {
          'User-Agent': randomUserAgent,
          'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8',
          'Accept-Language': 'en-US,en;q=0.5',
          'Accept-Encoding': 'gzip, deflate, br',
          'Connection': 'keep-alive',
          'Upgrade-Insecure-Requests': '1',
          'Referer': 'https://www.google.com/', // Appear to come from search
        },
        signal: AbortSignal.timeout(30000)
      })
      
      if (!response.ok) {
        throw new Error(`HTTP ${response.status}: ${response.statusText}`)
      }
      
      html = await response.text()
      
      if (!html || html.length < 1000) {
        throw new Error(`Direct fetch returned insufficient HTML (${html?.length || 0} chars)`)
      }
      
      console.log(`Direct fetch returned ${html.length} characters of HTML`)

      // Evidence-first: store HTML snapshot so we can re-parse later without re-scraping.
      // This is especially useful in free mode to reduce repeated site hits.
      if (platformGuess === 'bat') {
        await trySaveHtmlSnapshot({
          supabase,
          platform: 'bat',
          listingUrl: auctionUrlNorm,
          fetchMethod: 'direct',
          httpStatus: response.status,
          success: true,
          errorMessage: null,
          html,
          metadata: {
            extractor: 'extract-auction-comments',
            mode: 'free',
            user_agent: randomUserAgent,
            vehicle_id: vehicleId,
            auction_event_id: eventId,
          },
        })
      }
    } catch (e: any) {
      console.error(`Direct fetch failed: ${e instanceof Error ? e.message : String(e)}`)

      if (platformGuess === 'bat') {
        await trySaveHtmlSnapshot({
          supabase,
          platform: 'bat',
          listingUrl: auctionUrlNorm,
          fetchMethod: 'direct',
          httpStatus: null,
          success: false,
          errorMessage: e?.message ? String(e.message) : 'Direct fetch failed',
          html: null,
          metadata: {
            extractor: 'extract-auction-comments',
            mode: 'free',
            user_agent: randomUserAgent,
            vehicle_id: vehicleId,
            auction_event_id: eventId,
          },
        })
      }

      throw new Error(`Direct HTML fetch failed: ${e instanceof Error ? e.message : String(e)}. BaT comments may require JavaScript rendering (Firecrawl needed).`)
    }
    
    // ⚠️ PRIORITY: Extract from embedded JSON comments array (BaT embeds comments as "comments":[{...}])
    // This is the FREE way to get comments without JavaScript rendering!
    let commentsFromJson: any[] = []
    try {
      // Pattern 1: Look for "comments":[{...},...,{...}] in HTML
      const commentsMatch = html.match(/"comments":\s*\[([\s\S]*?)\](?=,"[a-z])/)
      if (commentsMatch && commentsMatch[1]) {
        try {
          const arrayContent = '[' + commentsMatch[1] + ']'
          const parsed = JSON.parse(arrayContent)
          if (Array.isArray(parsed) && parsed.length > 0) {
            console.log(`Found ${parsed.length} comments in embedded JSON array`)
            commentsFromJson = parsed
          }
        } catch (parseErr: any) {
          console.warn(`Failed to parse comments JSON array: ${parseErr?.message}`)
        }
      }
      
      // Pattern 2: Try __NEXT_DATA__ (BaT might use Next.js for some pages)
      if (commentsFromJson.length === 0) {
        const nextDataPattern = /<script[^>]*id=["']__NEXT_DATA__["'][^>]*>([\s\S]*?)<\/script>/i
        const nextDataMatch = html.match(nextDataPattern)
        if (nextDataMatch && nextDataMatch[1]) {
          try {
            const nextData = JSON.parse(nextDataMatch[1])
            const pageData = nextData?.props?.pageProps?.pageData || nextData?.props?.pageProps || {}
            const listing = pageData.listing || pageData
            const rawComments = pageData.comments || listing?.comments || []
            
            if (Array.isArray(rawComments) && rawComments.length > 0) {
              console.log(`Found ${rawComments.length} comments in __NEXT_DATA__`)
              commentsFromJson = rawComments
            }
          } catch (e: any) {
            console.warn(`Failed to parse __NEXT_DATA__ for comments: ${e?.message}`)
          }
        }
      }
      
      // Pattern 3: Try individual comment objects (fallback for edge cases)
      if (commentsFromJson.length === 0) {
        const objectMatches = html.matchAll(/\{"channels":\[.*?"type":"(bat-bid|comment)".*?\}/g)
        const found: any[] = []
        for (const match of objectMatches) {
          try {
            const obj = JSON.parse(match[0])
            if (obj?.type && (obj.type === 'bat-bid' || obj.type === 'comment')) {
              found.push(obj)
            }
          } catch { /* skip malformed */ }
        }
        if (found.length > 0) {
          console.log(`Found ${found.length} comments from individual JSON objects`)
          commentsFromJson = found
        }
      }
    } catch (e: any) {
      console.warn(`Failed to extract comments from JSON: ${e?.message}`)
    }

    const doc = new DOMParser().parseFromString(html, 'text/html')
    if (!doc) throw new Error('Failed to parse HTML (DOMParser returned null)')

    // Extract auction metadata
    const auctionEndMatch = html.match(/Auction ended?[:\s]+([A-Za-z]+\s+\d{1,2},\s+\d{4})/i)
    const auctionEndDate = auctionEndMatch ? new Date(auctionEndMatch[1]) : new Date()

    const comments = []
    const authorSet = new Set<string>()
    const authorProfileUrls = new Map<string, string>() // Map author username to profile URL
    
    // Process comments from embedded JSON (preferred method - FREE, no JS needed!)
    if (commentsFromJson.length > 0) {
      console.log(`Processing ${commentsFromJson.length} comments from embedded JSON...`)
      for (let i = 0; i < commentsFromJson.length; i++) {
        const c = commentsFromJson[i]
        const authorRaw = String(c?.authorName || c?.author || '').trim()
        const author = authorRaw.replace(/\s*\(The\s+Seller\)/i, '').trim() || 'Unknown'
        const isSeller = authorRaw.toLowerCase().includes('(the seller)')
        
        // Parse timestamp (BaT uses Unix timestamp in seconds)
        const timestamp = c?.timestamp ? (typeof c.timestamp === 'number' ? new Date(c.timestamp * 1000) : new Date(c.timestamp)) : null
        const posted_at = timestamp || auctionEndDate
        
        // Extract text (may be HTML, strip tags)
        const rawText = String(c?.content || c?.comment || c?.text || '').replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim()
        if (!rawText || rawText.length < 3) continue
        
        // Detect comment type
        const isBid = c?.type === 'bat-bid' || /bid\s+placed\s+by/i.test(rawText)
        const bidAmount = (isBid && c?.bidAmount) ? (typeof c.bidAmount === 'number' ? c.bidAmount : parseFloat(String(c.bidAmount).replace(/,/g, ''))) : null
        
        const comment_type = 
          bidAmount ? 'bid' :
          isSeller ? 'seller_response' :
          looksLikeQuestion(rawText) ? 'question' :
          'observation'
        
        const hours_until_close = timestamp ? (auctionEndDate.getTime() - posted_at.getTime()) / (1000 * 60 * 60) : 0
        
        // Generate content hash for idempotency
        const content_hash = await sha256Hex([
          'bat',
          String(auctionUrlNorm),
          String(i + 1),
          String(posted_at.toISOString()),
          String(author),
          String(rawText),
        ].join('|'))
        
        // Extract profile URL if available
        if (c?.authorProfileUrl || (author && author !== 'Unknown')) {
          const profileUrl = c?.authorProfileUrl || `https://bringatrailer.com/member/${author.toLowerCase().replace(/\s+/g, '-')}`
          authorProfileUrls.set(author, profileUrl)
        }
        
        comments.push({
          auction_event_id: eventId,
          vehicle_id: vehicleId,
          // Canonical platform key used across the DB is 'bat' (matches vehicle_events.source_platform, auction_events.source).
          platform: platformGuess,
          source_url: String(auctionUrlNorm),
          content_hash,
          sequence_number: i + 1,
          posted_at: posted_at.toISOString(),
          hours_until_close: Math.max(0, hours_until_close),
          author_username: author,
          is_seller: isSeller,
          author_total_likes: typeof c?.likes === 'number' ? c.likes : 0,
          comment_type,
          comment_text: rawText,
          word_count: rawText.split(/\s+/).length,
          has_question: looksLikeQuestion(rawText),
          has_media: Boolean(c?.hasImage || c?.hasVideo || (c?.images && c.images.length > 0) || (c?.videos && c.videos.length > 0)),
          bid_amount: bidAmount,
          comment_likes: typeof c?.commentLikes === 'number' ? c.commentLikes : 0,
          // Bid intelligence fields from BAT_VMS.comments JSON
          bat_author_id: typeof c?.authorId === 'number' ? c.authorId : null,
          bat_comment_id: typeof c?.id === 'number' ? c.id : null,
          bat_author_likes: typeof c?.authorLikes === 'number' ? c.authorLikes : null,
          likers_count: Array.isArray(c?.likers) ? c.likers.length : null,
        })
        
        if (author && author !== 'Unknown') {
          authorSet.add(author)
        }
      }
      
      console.log(`Successfully processed ${comments.length} comments from embedded JSON (free mode)`)
    }
    
    // Fallback: Try DOM parsing if JSON extraction had no comments
    if (comments.length === 0) {
      console.log(`No comments found in embedded JSON, trying DOM fallback (may not work without JS rendering)...`)
      // Extract all comments - try multiple selectors for robustness
      let commentElements = doc.querySelectorAll('.comment')
      if (commentElements.length === 0) {
        // Fallback: look for comment-like structures in comments-javascript-enabled
        const commentsContainer = doc.querySelector('#comments-javascript-enabled')
        if (commentsContainer) {
          // Try to find individual comment blocks by looking for patterns
          commentElements = commentsContainer.querySelectorAll('[data-cursor-element-id]')
        }
      }
    
    for (let i = 0; i < commentElements.length; i++) {
      const el = commentElements[i] as Element
      
      // Extract fields - try multiple patterns
      let dateText = el.querySelector('.comment-datetime')?.textContent?.trim() || ''
      
      // Try to find author link first (most reliable)
      const authorLink = el.querySelector('a[href*="/member/"]')
      let authorRaw = authorLink?.textContent?.trim() || ''
      
      // If no author link, try other selectors
      if (!authorRaw) {
        const authorEl = el.querySelector('[data-bind*="authorName"]') || el.querySelector('.comment-user-name')
        authorRaw = authorEl?.textContent?.trim() || ''
      }
      
      // If still no author, try to extract from text content patterns
      const fullText = el.textContent || ''
      if (!authorRaw && fullText) {
        // Try patterns like "12/27/24 at 6:01 PM Username" or "Username This author's likes:"
        const authorMatch = fullText.match(/(\d{1,2}\/\d{1,2}\/\d{2,4}\s+at\s+\d{1,2}:\d{2}\s+[AP]M)\s+([A-Za-z0-9_]+)/i)
        if (authorMatch) {
          dateText = authorMatch[1]
          authorRaw = authorMatch[2]
        } else {
          // Fallback: look for username before "This author's likes:"
          const authorMatch2 = fullText.match(/([A-Za-z0-9_]+)\s+This author's likes:/i)
          if (authorMatch2) authorRaw = authorMatch2[1]
        }
      }
      
      // Clean up author name (remove "The Seller" suffix, etc) - but keep original for profile URL lookup
      const authorClean = authorRaw.replace(/\s*\(The\s+Seller\)/i, '').trim()
      
      // Normalize to a stable BaT handle key for attribution + future claiming.
      const author = String(authorClean).trim() || 'Unknown'
      
      // Extract profile URL from author link if available
      if (authorLink && author && author !== 'Unknown' && author.length > 0) {
        const href = authorLink.getAttribute('href') || ''
        if (href) {
          const profileUrl = href.startsWith('http') ? href : `https://bringatrailer.com${href}`
          authorProfileUrls.set(author, profileUrl)
          // Also map original if different and not empty
          const originalTrimmed = authorRaw.trim()
          if (originalTrimmed && originalTrimmed !== author) {
            authorProfileUrls.set(originalTrimmed, profileUrl)
          }
        }
      }
      
      // Extract text - try p tag first, then direct textContent
      let text = el.querySelector('p')?.textContent?.trim() || ''
      if (!text) {
        // Try to extract just the comment text, excluding metadata
        const textMatch = fullText.match(/This comment's likes:[\s\S]*?(.+?)(?:Flag as|$)/i)
        if (textMatch) {
          text = textMatch[1].trim()
        } else {
          // Last resort: use all text but remove common patterns
          text = fullText
            .replace(/\d{1,2}\/\d{1,2}\/\d{2,4}\s+at\s+\d{1,2}:\d{2}\s+[AP]M/gi, '')
            .replace(/This author's likes:\s*\d+/gi, '')
            .replace(/This comment's likes:\s*\d+/gi, '')
            .replace(/Flag as not constructive/gi, '')
            .replace(/Keep me in this conversation via email/gi, '')
            .trim()
        }
      }
      
      if (!text || text.length < 3) continue // Skip empty or too short
      
      // Parse date (format: "Nov 21 at 3:38 PM")
      const posted_at = parseBaTDate(dateText, auctionEndDate)
      const hours_until_close = (auctionEndDate.getTime() - posted_at.getTime()) / (1000 * 60 * 60)
      
      // Detect comment type
      const isSeller = el.classList.contains('bat_seller_comment')
      const isBid = text.includes('bid placed by')
      const isSold = isBatSystemSoldComment(text) // "sold for" in user prose is not the sale line
      
      const comment_type = 
        isSold ? 'sold' :
        isBid ? 'bid' :
        isSeller ? 'seller_response' :
        looksLikeQuestion(text) ? 'question' :
        'observation'
      
      // Extract bid amount
      const bidMatch = text.match(/\$([0-9,]+)\s+bid placed by/)
      const bid_amount = bidMatch ? parseFloat(bidMatch[1].replace(/,/g, '')) : null
      
      // Extract likes
      const authorLikesEl = el.querySelector('.total-likes')
      const authorLikes = extractNumber(authorLikesEl?.textContent)
      
      const commentLikesEl = el.querySelector('.comment-actions-approve')
      const commentLikes = extractNumber(commentLikesEl?.textContent)
      
      // Media detection
      const has_video = text.toLowerCase().includes('cold start') || text.toLowerCase().includes('video')
      const has_image = el.querySelector('img') !== null

      // Stable idempotency key (unique on (vehicle_id, content_hash) exists in DB).
      const content_hash = await sha256Hex(
        [
          'bat',
          String(auctionUrlNorm),
          String(i + 1),
          String(posted_at.toISOString()),
          String(author),
          String(text),
        ].join('|')
      )
      
      comments.push({
        auction_event_id: eventId,
        vehicle_id: vehicleId,
        platform: platformGuess,
        source_url: String(auctionUrlNorm),
        content_hash,
        sequence_number: i + 1,
        posted_at: posted_at.toISOString(),
        hours_until_close: Math.max(0, hours_until_close),
        author_username: author,
        is_seller: isSeller,
        author_total_likes: authorLikes,
        comment_type,
        comment_text: text,
        word_count: text.split(/\s+/).length,
        has_question: looksLikeQuestion(text),
        has_media: has_video || has_image,
        bid_amount,
        comment_likes: commentLikes
      })

      if (author && author !== 'Unknown') {
        authorSet.add(author)
      }
    }
    } // End of DOM fallback section
    
    console.log(`Extracted ${comments.length} comments`)

    // Upsert external identities (platform + handle) with profile URLs so later humans can claim/merge them.
    // NOTE: This function runs with service role key, so it can write to external_identities.
    const handleToExternalIdentityId = new Map<string, string>()
    let identityWriteError: string | null = null
    if (authorSet.size > 0) {
      const nowIso = new Date().toISOString()
      const rows = Array.from(authorSet).map((h) => {
        // Clean handle for URL lookup (remove "The Seller" suffix)
        const cleanHandle = h.replace(/\s*\(The\s+Seller\)/i, '').trim()
        // Try to find profile URL for this handle
        const profileUrl = authorProfileUrls.get(h) || 
                          authorProfileUrls.get(cleanHandle) ||
                          `https://bringatrailer.com/member/${encodeURIComponent(cleanHandle)}`
        
        return {
          platform: 'bat',
          // Use the handle as seen on BaT. (We keep it as-is for display; uniqueness is platform+handle.)
          handle: h,
          profile_url: profileUrl,
          last_seen_at: nowIso,
          updated_at: nowIso,
        }
      })

      // Idempotent upsert
      const { data: upserted, error: upsertErr } = await supabase
        .from('external_identities')
        .upsert(rows, { onConflict: 'platform,handle' })
        .select('id, handle')

      if (upsertErr) {
        console.warn('Failed to upsert external identities (non-fatal):', upsertErr)
        identityWriteError = `external_identities upsert: ${upsertErr.message}`
      } else {
        ;(upserted || []).forEach((r: any) => {
          if (r?.handle && r?.id) handleToExternalIdentityId.set(String(r.handle), String(r.id))
        })
      }
    }

    // Attach external identity IDs to comments when possible.
    const commentsWithIdentities = comments.map((c: any) => ({
      ...c,
      external_identity_id: handleToExternalIdentityId.get(String(c.author_username)) || null,
    }))

    // Store comments (canonical)
    // Do this BEFORE any legacy BaT table writes so we never end up with partial state
    // (e.g. bat_bids written but auction_comments missing).
    // A comment this vehicle already holds, by BaT's own comment id, is never written again. content_hash carries the
    // thread position, which shifts as a thread grows, so a re-read wrote the same comments again (36.5% duplicate rows
    // on the latest 150 settled lots, bat-data coverage audit 2026-09-29). Same rule as extract-bat-core v4.1.
    const { data: haveRows, error: haveError } = await supabase
      .from('auction_comments').select('bat_comment_id').eq('vehicle_id', vehicleId).not('bat_comment_id', 'is', null).limit(5000)
    // An unanswered lookup is not "none held": going on would write the whole thread again. Same stop as extract-bat-core.
    if (haveError) throw new Error(`Comment replay lookup failed: ${haveError.message}`)
    const haveIds = new Set((haveRows ?? []).map((x: any) => Number(x.bat_comment_id)).filter(Number.isFinite))
    const freshComments = haveIds.size
      ? commentsWithIdentities.filter((c: any) => c.bat_comment_id == null || !haveIds.has(Number(c.bat_comment_id)))
      : commentsWithIdentities
    if (haveIds.size) console.log(`${commentsWithIdentities.length - freshComments.length} comments already held by BaT id; writing ${freshComments.length}`)
    if (freshComments.length > 0) {
      console.log(`Attempting to upsert ${freshComments.length} comments...`)
      const { data: inserted, error } = await supabase
        .from('auction_comments')
        .upsert(freshComments, { onConflict: 'vehicle_id,content_hash' })
        .select('id')
      
      if (error) {
        const e: any = error
        console.error('Upsert error:', e)
        throw new Error(
          [
            'auction_comments upsert failed',
            e?.message ? `message=${String(e.message)}` : null,
            e?.code ? `code=${String(e.code)}` : null,
            e?.details ? `details=${String(e.details)}` : null,
            e?.hint ? `hint=${String(e.hint)}` : null,
          ]
            .filter(Boolean)
            .join(' | ')
        )
      }
      console.log(`Successfully saved ${inserted?.length || comments.length} comments`)
    } else {
      console.warn(comments.length ? 'No new comments to save (all already held by BaT id)' : 'No comments to save (comments array is empty)')
    }

    // Failed writes below are not fatal to the comment save, but they are counted and returned (non-2xx), not just warned.
    const writeErrors: string[] = identityWriteError ? [identityWriteError] : []
    let batListingId: string | null = null
    try {
      const nowIso = new Date().toISOString()
      const { data: extListing } = await supabase
        .from('vehicle_events')
        .select('id, final_price, current_price, event_status, ended_at, sold_at, source_listing_id, metadata, source_suspect')
        .eq('vehicle_id', vehicleId)
        .eq('source_platform', 'bat')
        // Only this listing's row: a relisted car has one event per listing, and the newest-updated row of a
        // different listing must never take this page's price (wrong-listing / relist mismatches).
        .in('source_url', urlCandidates)
        .order('updated_at', { ascending: false })
        .limit(1)
        .maybeSingle()

      const inferredHighBid = commentsWithIdentities
        .map((c: any) => (typeof c?.bid_amount === 'number' && Number.isFinite(c.bid_amount) ? c.bid_amount : null))
        .filter((n: any) => typeof n === 'number')
        .reduce((acc: number, n: number) => (n > acc ? n : acc), 0)

      // Safety net: If the core extractor didn't set final_price, infer it from the SOLD system comment.
      // CRITICAL: Only use system-generated "sold" comments, NOT user comments that happen to contain
      // "sold for" text. User comments like "should have sold for $160k" pollute price extraction.
      const soldComment =
        commentsWithIdentities.find((c: any) => String(c?.comment_type || '').toLowerCase() === 'sold') ||
        null
      const soldCommentText = soldComment?.comment_text || null

      const parseMoney = (raw: string | null): number | null => {
        const m = String(raw || '').match(/\$([0-9,]+)/)
        if (!m?.[1]) return null
        const n = Number(String(m[1]).replace(/,/g, ''))
        return Number.isFinite(n) && n > 0 ? Math.floor(n) : null
      }

      const inferredSoldPriceFromComment =
        soldCommentText
          ? (
              parseMoney(String(soldCommentText).match(/\bfor\s+(?:USD\s*)?\$[0-9,]+/i)?.[0] || soldCommentText) ||
              parseMoney(soldCommentText)
            )
          : null

      const inferredBuyerFromComment = (() => {
        if (!soldCommentText) return null
        const m = String(soldCommentText).match(/\bto\s+([A-Za-z0-9_]{2,})\b/i)
        return m?.[1] ? String(m[1]).trim() : null
      })()

      // The page's own result banner wins over comments: a "Bid to" listing did not sell, whatever a comment says.
      const pageResult = parseBatPageResult(html)
      // A stored price is never overwritten: when the page's sold amount differs, keep the stored value and
      // record the conflict as a cited observation (final_price is flagged suspect), so it is resolved by evidence.
      const storedFinal = plausibleBatSalePrice(extListing?.final_price)
      const pagePriceConflict = pageResult?.kind === 'sold' && storedFinal != null && storedFinal !== pageResult.amount
      const inferredFinalPrice =
        pageResult?.kind === 'bid_to' ? null
        : pagePriceConflict ? storedFinal
        : pageResult?.kind === 'sold' ? pageResult.amount
        : (storedFinal ?? plausibleBatSalePrice(inferredSoldPriceFromComment))
      if (pagePriceConflict && extListing?.id) {
        softWrite('price_basis_observation insert (page price conflict)', await supabase.from('price_basis_observation').upsert({
          tbl: 'vehicle_events', event_id: extListing.id, kind: 'observed_page_status', stored_price: storedFinal,
          observed_status: 'sold', observed_price: pageResult!.amount, observed_on: nowIso.slice(0, 10), source_url: String(auctionUrlNorm),
          evidence: `bat page banner says Sold for $${pageResult!.amount}; stored final_price ${storedFinal} kept; final_price flagged suspect`,
          rule: 'extractor_page_price_conflict_v1', run_id: 'extract-auction-comments',
        }, { onConflict: 'tbl,event_id,rule', ignoreDuplicates: true }), writeErrors)
        const suspect = Array.from(new Set([...((extListing as any)?.source_suspect || []), 'final_price']))
        softWrite('vehicle_events flag final_price', await supabase.from('vehicle_events')
          .update({ source_suspect: suspect, source_suspect_reason: 'page sold amount differs from stored final_price', source_suspect_run_id: 'extractor_page_price_conflict_v1', source_suspect_at: nowIso })
          .eq('id', extListing.id), writeErrors)
      }

      const inferredSaleDate = (() => {
        // Prefer an existing event date; else fall back to the SOLD system comment's
        // timestamp — on BaT that comment is posted at the auction-end/sale moment.
        const t = extListing?.sold_at || extListing?.ended_at || soldComment?.posted_at || null
        if (!t) return null
        const d = new Date(t)
        if (!Number.isFinite(d.getTime())) return null
        return d.toISOString().split('T')[0]
      })()

      const inferredStatus = (() => {
        const s = String(extListing?.event_status || '').toLowerCase()
        if (pageResult?.kind === 'bid_to') return 'ended'
        if (s === 'sold') return 'sold'
        if (s === 'active' || s === 'live') return 'active'
        if (s === 'ended' || s === 'complete' || s === 'completed') return 'ended'
        // If we inferred a sold price from comments, treat as sold.
        if (inferredFinalPrice && inferredFinalPrice > 0) return 'sold'
        return null
      })()

      // If we inferred SOLD (either from the system comment or from an existing vehicle_events.final_price),
      // persist it back into vehicle_events so the rest of the system (auctionPulse, header owner guess, etc.)
      // becomes consistent. Also ensure `current_price` matches `final_price` for sold listings.
      //
      // CRITICAL: Do NOT override extract-bat-core's determination. If the core extractor already
      // set the listing status (especially "ended" for Reserve Not Met), don't downgrade to "sold"
      // based on comment-inferred prices which can be polluted by user speculation.
      const coreExtractorAlreadyRan = (extListing as any)?.metadata?.source === 'extract-bat-core'
      const existingStatusFromCore = String(extListing?.event_status || '').toLowerCase()
      const coreSetEnded = coreExtractorAlreadyRan && existingStatusFromCore === 'ended'

      if (extListing?.id && inferredFinalPrice && inferredFinalPrice > 0 && !coreSetEnded) {
        const existingStatus = existingStatusFromCore
        const existingFinal =
          (typeof extListing?.final_price === 'number' && Number.isFinite(extListing.final_price) && extListing.final_price > 0)
            ? Math.floor(extListing.final_price)
            : null
        const existingCurrent =
          (typeof extListing?.current_price === 'number' && Number.isFinite(extListing.current_price) && extListing.current_price > 0)
            ? Math.floor(extListing.current_price)
            : null

        const needsSync =
          existingStatus !== 'sold' ||
          existingFinal !== inferredFinalPrice ||
          existingCurrent !== inferredFinalPrice

        if (needsSync) {
          const existingMeta = (extListing as any)?.metadata && typeof (extListing as any).metadata === 'object'
            ? (extListing as any).metadata
            : {}
          const reserveFromHtml =
            html.includes('no-reserve') || /\bNo Reserve\b/i.test(html) ? 'no_reserve' : null

          softWrite('vehicle_events update (sold sync)', await supabase
            .from('vehicle_events')
            .update({
              event_status: 'sold',
              final_price: inferredFinalPrice,
              current_price: inferredFinalPrice,
              sold_at: extListing?.sold_at || extListing?.ended_at || inferredSaleDate || nowIso,
              metadata: {
                ...existingMeta,
                ...(inferredBuyerFromComment ? { buyer_username: inferredBuyerFromComment } : {}),
                ...(reserveFromHtml ? { reserve_status: reserveFromHtml } : {}),
                source: existingMeta?.source || 'extract-auction-comments',
              },
              updated_at: nowIso,
            })
            .eq('id', extListing.id), writeErrors)
        }
      }

      const vehicleEventPayload: any = {
        vehicle_id: vehicleId,
        source_platform: 'bat',
        event_type: 'auction',
        source_url: String(auctionUrlNorm),
        source_listing_id: extListing?.source_listing_id ? String(extListing.source_listing_id) : null,
        event_status: inferredStatus || undefined,
        comment_count: commentsWithIdentities.length,
        bid_count: commentsWithIdentities.filter((c: any) => typeof c?.bid_amount === 'number' && Number.isFinite(c.bid_amount) && c.bid_amount > 0).length,
        // Never write null over a stored price or sale date; only a cited amount is written.
        final_price: inferredFinalPrice ?? undefined,
        current_price: inferredFinalPrice || (inferredHighBid > 0 ? Math.floor(inferredHighBid) : undefined),
        sold_at: inferredFinalPrice ? inferredSaleDate : undefined,
        ended_at: inferredSaleDate || undefined,
        extracted_at: nowIso,
        updated_at: nowIso,
        metadata: {
          source: 'extract-auction-comments',
          auction_event_id: eventId,
          last_extracted_at: nowIso,
        }
      }

      // vehicle_events has no unique key on source_url (its keys are partial indexes that include vehicle_id), so
      // .upsert({ onConflict: 'source_url' }) failed with 42P10 on every run. The row for this vehicle is the one read above.
      if (extListing?.id) {
        batListingId = String(extListing.id)
        softWrite('vehicle_events update', await supabase.from('vehicle_events').update(vehicleEventPayload).eq('id', extListing.id), writeErrors)
      } else {
        const { data: insertedEvent, error: insertEventErr } = await supabase
          .from('vehicle_events')
          .insert(vehicleEventPayload)
          .select('id')
          .maybeSingle()
        if (insertEventErr) softWrite('vehicle_events insert', { error: insertEventErr }, writeErrors)
        else if (insertedEvent?.id) batListingId = String(insertedEvent.id)
      }

      if (batListingId) {
        // NOTE: bat_comments upsert removed — auction_comments is the canonical store.
        // bat_comments is deprecated; reads go through vehicle_comments_unified VIEW.

        const bidRows = commentsWithIdentities
          .filter((c: any) => typeof c?.bid_amount === 'number' && Number.isFinite(c.bid_amount) && c.bid_amount > 0)
          .map((c: any) => ({
            bat_listing_id: batListingId,
            vehicle_id: vehicleId,
            bat_user_id: null,
            bat_username: String(c.author_username || 'Unknown'),
            external_identity_id: c.external_identity_id,
            bid_amount: c.bid_amount,
            bid_timestamp: c.posted_at,
            is_winning_bid: false,
            is_final_bid: false,
            source: 'comment',
            bat_comment_id: null, // UUID FK — bat_bids uses UUID, BaT integer ID is in auction_comments.bat_comment_id
            auction_event_id: eventId,
            metadata: {
              source_url: String(auctionUrlNorm),
              comment_content_hash: c.content_hash,
              sequence_number: c.sequence_number,
            },
            updated_at: nowIso,
          }))

        if (bidRows.length > 0) {
          softWrite('bat_bids upsert', await supabase
            .from('bat_bids')
            .upsert(bidRows, { onConflict: 'bat_listing_id,bat_username,bid_amount,bid_timestamp' }), writeErrors)
        }

        if (inferredStatus || inferredFinalPrice || inferredHighBid > 0) {
          const maxBid = bidRows
            .map((b: any) => (typeof b?.bid_amount === 'number' && Number.isFinite(b.bid_amount) ? b.bid_amount : null))
            .filter((n: any) => typeof n === 'number')
            .reduce((acc: number, n: number) => (n > acc ? n : acc), 0)

          softWrite('vehicle_events update (counts)', await supabase
            .from('vehicle_events')
            .update({
              comment_count: commentsWithIdentities.length,
              bid_count: bidRows.length,
              current_price: inferredFinalPrice || (maxBid > 0 ? Math.floor(maxBid) : undefined),
              final_price: inferredFinalPrice ?? undefined,
              sold_at: inferredFinalPrice ? inferredSaleDate : undefined,
              event_status: inferredStatus || undefined,
              extracted_at: nowIso,
              updated_at: nowIso,
            })
            .eq('id', batListingId), writeErrors)
        }
      }
    } catch (e: any) {
      console.warn('BaT table upserts failed (non-fatal):', e?.message || String(e))
      writeErrors.push(`BaT table upserts: ${e?.message || String(e)}`)
    }

    // No model call here. The profile's comment summary is written once per closed lot by the scheduled
    // batch-comment-discovery run (cron comment-summary-recent-closes), which reads auction_comments.

    return new Response(JSON.stringify({
      success: writeErrors.length === 0,
      comments_extracted: comments.length,
      auction_event_id: eventId,
      vehicle_id: vehicleId,
      write_errors: writeErrors,
    }), {
      status: writeErrors.length === 0 ? 200 : 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })

  } catch (error) {
    const e: any = error
    const message =
      e instanceof Error
        ? e.message
        : typeof e?.message === 'string'
          ? e.message
          : (() => {
              try {
                return JSON.stringify(e)
              } catch {
                return String(e)
              }
            })()

    const details =
      typeof e?.details === 'string'
        ? e.details
        : (() => {
            try {
              return e?.details ? JSON.stringify(e.details) : null
            } catch {
              return null
            }
          })()

    const hint =
      typeof e?.hint === 'string'
        ? e.hint
        : (() => {
            try {
              return e?.hint ? JSON.stringify(e.hint) : null
            } catch {
              return null
            }
          })()

    const code = typeof e?.code === 'string' ? e.code : null

    console.error('Error:', { message, code, details, hint, raw: e })

    return new Response(JSON.stringify({ error: message, code, details, hint }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    })
  }
})

function parseBaTDate(dateStr: string, referenceDate: Date): Date {
  // Try "12/27/24 at 6:01 PM" format first
  const dateTimeMatch = dateStr.match(/(\d{1,2})\/(\d{1,2})\/(\d{2,4})\s+at\s+(\d+):(\d+)\s+(AM|PM)/i)
  if (dateTimeMatch) {
    const [, month, day, year, hour, minute, ampm] = dateTimeMatch
    const fullYear = year.length === 2 ? 2000 + parseInt(year, 10) : parseInt(year, 10)
    const date = new Date(fullYear, parseInt(month, 10) - 1, parseInt(day, 10), 
      parseInt(hour, 10) + (ampm.toUpperCase() === 'PM' && hour !== '12' ? 12 : 0) + (ampm.toUpperCase() === 'AM' && hour === '12' ? -12 : 0), 
      parseInt(minute, 10))
    if (!isNaN(date.getTime())) return date
  }
  
  // Try "Nov 21 at 3:38 PM" format
  const match = dateStr.match(/([A-Za-z]+)\s+(\d+)\s+at\s+(\d+):(\d+)\s+(AM|PM)/)
  if (!match) return new Date()
  
  const [, month, day, hour, minute, ampm] = match
  const year = referenceDate.getFullYear()
  
  const date = new Date(`${month} ${day}, ${year}`)
  let hours = parseInt(hour, 10)
  if (ampm === 'PM' && hours !== 12) hours += 12
  if (ampm === 'AM' && hours === 12) hours = 0
  
  date.setHours(hours, parseInt(minute, 10))
  return date
}

function extractNumber(text: string | null | undefined): number {
  if (!text) return 0
  const match = text.match(/(\d+)/)
  return match ? parseInt(match[1], 10) : 0
}

