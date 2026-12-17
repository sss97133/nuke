import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { writeObservation } from "../_shared/observationWriter.ts";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

interface MarketplaceListing {
  id: string;
  facebook_id: string;
  title: string;
  price: number | null;
  location: string | null;
  url: string;
  image_url: string | null;
  description: string | null;
  seller_name: string | null;
  all_images: string[] | null;
  scraped_at: string;
  parsed_year: number | null;
  parsed_make: string | null;
  parsed_model: string | null;
  mileage: number | null;
  transmission: string | null;
  exterior_color: string | null;
  interior_color: string | null;
  fuel_type: string | null;
  listed_days_ago: number | null;
}

// ─── VEHICLE CLASSIFICATION ──────────────────────────────────────────
// Instead of blocking non-cars, we classify everything and set display_tier.
// Featured = cool 1955-1991 cars/trucks. Everything else = browse (accessible but not on display).

const MOTORCYCLE_MAKES = new Set([
  'harley-davidson', 'harley', 'indian', 'ducati', 'kawasaki',
  'yamaha', 'ktm', 'aprilia', 'husqvarna', 'moto guzzi',
]);

const RV_MAKES = new Set([
  'fleetwood', 'winnebago', 'coachmen', 'jayco', 'thor', 'tiffin',
  'newmar', 'holiday rambler', 'airstream', 'forest river', 'forest',
  'dutchmen', 'starcraft', 'palomino', 'monaco', 'holiday', 'chalet',
  'georgie', 'coleman',
]);

const BOAT_MAKES = new Set([
  'bayliner', 'sea', 'searay', 'sea ray', 'sea-ray', 'bass', 'tracker',
  'chaparral', 'chris', 'grumman', 'gulf', 'tee', 'lund', 'boston whaler', 'malibu',
]);

const COMMERCIAL_MAKES = new Set([
  'utility', 'wabash', 'great dane', 'great', 'hyundai translead', 'stoughton',
  'mack', 'kenworth', 'peterbilt', 'freightliner', 'western star',
]);

const FARM_MAKES = new Set([
  'john deere', 'john', 'caterpillar', 'cat', 'case', 'kubota', 'bobcat',
  'allis', 'cub', 'massey',
]);

const JUNK_MAKES = new Set([
  'traeger', 'craftsman', 'toro', 'cessna', 'circlj', 'columbia',
  'correct', 'cattle', 'homemade', 'más',
]);

const MOTORCYCLE_PATTERNS = [
  /\bsoftail\b/i, /\bsportster\b/i, /\bdyna\b/i,
  /\bmotorcycle\b/i, /\bsport\s*bike\b/i, /\bchopper\b/i, /\bbobber\b/i, /\bmoped\b/i,
  /\bhayabusa\b/i, /\bgsxr\b/i, /\bgsx-r\b/i, /\bgr650\b/i,
  /\b(xr|cr|crf|yz|kx|rm|klx|rmx|dr|vs|lt)\d{2,4}\b/i,
  /\bcb\d{2,4}\b/i, /\bcbr\d{0,4}\b/i, /\bshadow\b/i, /\bgoldwing\b/i,
  /\bgold\s*wing\b/i, /\bvtx\b/i, /\bmagna\b/i, /\bnighthawk\b/i,
  /\bruckus\b/i, /\bgrom\b/i, /\bct\s*70\b/i, /\bafrica\s*twin\b/i,
  /\br\d{2,4}\s*gs\b/i, /\br\s*nine\s*t\b/i, /\bg310\b/i, /\bs1000\b/i,
  /\bintruder\b/i, /\bkatana\b/i, /\bcavalcade\b/i, /\bsavage\b/i,
  /\bking\s*quad\b/i, /\bboulevard\b/i, /\bbandit\b/i,
  /\btriumph\b.*\bbonneville\b/i, /\bthruxton\b/i, /\bspeed\s*triple\b/i,
];

const RV_PATTERNS = [
  /\bsouthwind\b/i, /\bbounder\b/i, /\bmotorhome\b/i, /\bcamper\b/i,
  /\bmotor\s*coach\b/i, /\bmini\s*winnie\b/i, /\bland\s*yacht\b/i,
  /\bjay\s*flight\b/i, /\bsalem\b/i, /\bwilderness\b/i, /\brv\b/i,
];

const BOAT_PATTERNS = [
  /\bboat\b/i, /\bjet\s*ski\b/i, /\bpwc\b/i, /\bpontoon\b/i, /\bbassbuggy\b/i,
];

const ATV_PATTERNS = [
  /\batv\b/i, /\bquad\b/i, /\bdirt\s*bike\b/i, /\bscooter\b/i,
  /\bsnowmobile\b/i, /\bside.by.side\b/i, /\butv\b/i,
];

const COMMERCIAL_PATTERNS = [
  /\bbox\s*truck\b/i, /\btow\s*truck\b/i, /\bbus\b/i, /\bsemi\b/i,
  /\bskidder\b/i, /\bexcavator\b/i, /\bloader\b/i, /\bforklift\b/i,
];

// ─── IMAGE VALIDATION ─────────────────────────────────────────────────
// Pollution patterns - these are NOT vehicle photos
const IMAGE_POLLUTION_PATTERNS = [
  /profile/i, /avatar/i, /emoji/i, /static/i, /icon/i,
  /badge/i, /logo/i, /messenger/i, /rsrc\.php/i,
  /pixel/i, /tracking/i, /beacon/i, /blank\./i,
  /_s\.\w+$/, /_t\.\w+$/, /_q\.\w+$/, // tiny FB thumbnails
];

function isValidVehicleImage(url: string): boolean {
  if (!url) return false;
  // Must be from FB CDN
  if (!url.includes('scontent') && !url.includes('fbcdn')) return false;
  // Must not be pollution
  for (const pattern of IMAGE_POLLUTION_PATTERNS) {
    if (pattern.test(url)) return false;
  }
  return true;
}

// ─── IMAGE DOWNLOAD TO STORAGE ──────────────────────────────────────
// FB CDN URLs expire in 24-48h. Download to Supabase storage for permanence.
async function downloadAndStoreImage(
  supabase: any,
  sourceUrl: string,
  vehicleId: string,
  index: number,
): Promise<string | null> {
  try {
    const resp = await fetch(sourceUrl, {
      headers: { "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)" },
      signal: AbortSignal.timeout(10000),
    });
    if (!resp.ok) return null;
    const ct = resp.headers.get("content-type") || "image/jpeg";
    if (!ct.startsWith("image/")) return null;
    const ext = ct.includes("png") ? "png" : ct.includes("webp") ? "webp" : "jpg";
    const buf = new Uint8Array(await resp.arrayBuffer());
    if (buf.length < 5000) return null;
    const path = `${vehicleId}/fb-marketplace/${Date.now()}-${index}.${ext}`;
    const { error } = await supabase.storage
      .from("vehicle-photos")
      .upload(path, buf, { contentType: ct, upsert: false });
    if (error && !error.message?.includes("already exists")) return null;
    const { data } = supabase.storage.from("vehicle-photos").getPublicUrl(path);
    return data?.publicUrl || null;
  } catch {
    return null;
  }
}

// ─── PRICE VALIDATION ─────────────────────────────────────────────────
function isSuspiciousPrice(price: number | null, year?: number | null): boolean {
  if (price === null) return false;
  // Obvious placeholder prices
  if (price === 123456 || price === 1234567 || price === 12345) return true;
  // Repeating digit patterns like 111111, 999999
  const s = String(price);
  if (s.length >= 5 && new Set(s.split('')).size === 1) return true;
  // Sub-$1k is almost always a financing/down-payment/monthly artifact, not a sale price.
  // FB's listing_price.amount carries payment terms on dealer listings; this was the source
  // of ~14.5k contaminated sub-$1k asks. Null it → frontend shows "OBO", deal logic stays off.
  if (price < 1000) return true;
  // A 2015+ vehicle under $3k is implausible as a real ask — also a financing artifact.
  if (year && year >= 2015 && price < 3000) return true;
  // Absurdly expensive for what we're looking at
  if (price > 500000) return true;
  return false;
}

// ─── MODEL NAME CLEANUP ──────────────────────────────────────────────
function cleanModelName(model: string | null): string | null {
  if (!model) return null;
  let cleaned = model
    // Remove trailing special chars FB leaves behind: "gs ·", "F-150 ·"
    .replace(/\s*[·•▪]\s*$/g, '')
    // Remove location data jammed into model: "camryAurora, IL146K"
    .replace(/[A-Z][a-z]+,\s*[A-Z]{2}\d*[Kk]?\s*$/g, '')
    // Remove trailing commas and junk
    .replace(/[,\s]+$/, '')
    // Remove mileage appended to model: "WRXAlbuquerque, NM63K"
    .replace(/\d+[Kk]\s*$/, '')
    // Remove city names stuck to model (camelCase boundary: "civicLX" is fine, "camryAurora" is not)
    // Only remove if it looks like CityName (capital letter mid-word after lowercase)
    .replace(/([a-z])([A-Z][a-z]{3,}(?:,\s*[A-Z]{2})?)/, '$1')
    .trim();

  // Reject garbage models
  if (!cleaned) return null;
  if (cleaned.length <= 1) return null; // Single char like ":"
  if (/^[^a-zA-Z0-9]+$/.test(cleaned)) return null; // Only special chars
  if (cleaned.toLowerCase() === 'small') return null;
  if (cleaned.toLowerCase() === 'regular cab') return null;

  return cleaned;
}

/**
 * Parse year, make, model from FB Marketplace title
 * Examples: "1978 Ford F-150", "1987 Chevy C10", "$4,5001972 Chevrolet C10"
 */
function parseTitle(title: string | null | undefined): { year: number | null; make: string | null; model: string | null; cleanPrice: number | null } {
  if (!title) return { year: null, make: null, model: null, cleanPrice: null };

  // Extract price - look for year at END of price string (e.g., "$1,9502021" -> price=$1,950, year=2021)
  let cleanPrice: number | null = null;
  const priceMatch = title.match(/^\$?([\d,]+)/);
  if (priceMatch) {
    const priceStr = priceMatch[1].replace(/,/g, '');
    // Look for 4-digit year at the END of the price string
    const yearAtEnd = priceStr.match(/((?:19[2-9]\d|20[0-3]\d))$/);
    if (yearAtEnd && priceStr.length > 4) {
      // Year is at end - extract price from beginning
      const priceDigits = priceStr.slice(0, -4);
      cleanPrice = priceDigits.length > 0 ? parseInt(priceDigits, 10) : null;
    } else if (priceStr.length <= 7 && !priceStr.match(/^(19|20)\d{2}$/)) {
      // No year embedded, reasonable price length, not just a year
      cleanPrice = parseInt(priceStr, 10);
    }
  }

  // Clean up title - remove price prefixes like "$4,500" but keep year
  const cleaned = title.replace(/^\$[\d,]+(?=\d{4})/g, '').replace(/^\$[\d,]+\s*/g, '').trim();

  // Match year (1920-2030)
  const yearMatch = cleaned.match(/\b(19[2-9]\d|20[0-3]\d)\b/);
  const year = yearMatch ? parseInt(yearMatch[1], 10) : null;

  if (!year) return { year: null, make: null, model: null, cleanPrice };

  // Get text after year
  const afterYear = cleaned.split(String(year))[1]?.trim() || '';
  const words = afterYear.split(/\s+/).filter(w => w.length > 0);

  // Common make normalizations (also used by normalizeMake below)
  const makeMap: Record<string, string> = {
    'chevy': 'Chevrolet',
    'chevrolet': 'Chevrolet',
    'ford': 'Ford',
    'dodge': 'Dodge',
    'gmc': 'GMC',
    'toyota': 'Toyota',
    'jeep': 'Jeep',
    'plymouth': 'Plymouth',
    'pontiac': 'Pontiac',
    'buick': 'Buick',
    'oldsmobile': 'Oldsmobile',
    'cadillac': 'Cadillac',
    'lincoln': 'Lincoln',
    'mercury': 'Mercury',
    'amc': 'AMC',
    'international': 'International',
    'studebaker': 'Studebaker',
    'willys': 'Willys',
    'datsun': 'Datsun',
    'nissan': 'Nissan',
    'volkswagen': 'Volkswagen',
    'vw': 'Volkswagen',
    'porsche': 'Porsche',
    'mercedes': 'Mercedes-Benz',
    'mercedes-benz': 'Mercedes-Benz',
    'bmw': 'BMW',
    'jaguar': 'Jaguar',
    'mg': 'MG',
    'austin': 'Austin',
    'alfa': 'Alfa Romeo',
    'fiat': 'Fiat',
    'ferrari': 'Ferrari',
    'maserati': 'Maserati',
    'honda': 'Honda',
    'mazda': 'Mazda',
    'subaru': 'Subaru',
    'lexus': 'Lexus',
    'acura': 'Acura',
    'infiniti': 'Infiniti',
    'mitsubishi': 'Mitsubishi',
    'isuzu': 'Isuzu',
    'saturn': 'Saturn',
    'saab': 'Saab',
    'volvo': 'Volvo',
    'land rover': 'Land Rover',
    'rover': 'Rover',
    'lotus': 'Lotus',
    'aston martin': 'Aston Martin',
    'aston': 'Aston Martin',
    'delorean': 'DeLorean',
    'shelby': 'Shelby',
  };

  const rawMake = words[0]?.toLowerCase() || '';
  const make = makeMap[rawMake] || (words[0] ? words[0].charAt(0).toUpperCase() + words[0].slice(1).toLowerCase() : null);

  // Model is typically the next 1-3 words
  const modelWords = words.slice(1, 4);
  // Stop at common suffixes
  const stopWords = ['pickup', 'truck', 'sedan', 'coupe', 'wagon', 'van', 'suv', 'convertible', 'cab', 'bed', 'door'];
  const rawModel = modelWords
    .filter(w => !stopWords.includes(w.toLowerCase()))
    .slice(0, 2)
    .join(' ') || null;

  const model = cleanModelName(rawModel);

  return { year, make, model, cleanPrice };
}

// ─── MAKE NORMALIZATION ─────────────────────────────────────────────
// Facebook's parsed_make often comes as lowercase or inconsistent
const MAKE_CANONICAL: Record<string, string> = {
  'chevy': 'Chevrolet', 'chevrolet': 'Chevrolet', 'ford': 'Ford',
  'dodge': 'Dodge', 'gmc': 'GMC', 'toyota': 'Toyota', 'jeep': 'Jeep',
  'plymouth': 'Plymouth', 'pontiac': 'Pontiac', 'buick': 'Buick',
  'oldsmobile': 'Oldsmobile', 'cadillac': 'Cadillac', 'lincoln': 'Lincoln',
  'mercury': 'Mercury', 'amc': 'AMC', 'international': 'International',
  'studebaker': 'Studebaker', 'willys': 'Willys', 'datsun': 'Datsun',
  'nissan': 'Nissan', 'volkswagen': 'Volkswagen', 'vw': 'Volkswagen',
  'porsche': 'Porsche', 'mercedes': 'Mercedes-Benz', 'mercedes-benz': 'Mercedes-Benz',
  'bmw': 'BMW', 'jaguar': 'Jaguar', 'mg': 'MG', 'austin': 'Austin',
  'alfa': 'Alfa Romeo', 'alfa romeo': 'Alfa Romeo', 'fiat': 'Fiat',
  'ferrari': 'Ferrari', 'maserati': 'Maserati', 'honda': 'Honda',
  'mazda': 'Mazda', 'subaru': 'Subaru', 'lexus': 'Lexus', 'acura': 'Acura',
  'infiniti': 'Infiniti', 'mitsubishi': 'Mitsubishi', 'isuzu': 'Isuzu',
  'saturn': 'Saturn', 'saab': 'Saab', 'volvo': 'Volvo',
  'land rover': 'Land Rover', 'rover': 'Rover', 'lotus': 'Lotus',
  'aston martin': 'Aston Martin', 'aston': 'Aston Martin',
  'delorean': 'DeLorean', 'shelby': 'Shelby', 'ram': 'Ram',
  'chrysler': 'Chrysler', 'hyundai': 'Hyundai', 'kia': 'Kia',
  'suzuki': 'Suzuki', 'triumph': 'Triumph', 'hummer': 'Hummer',
  'mini': 'Mini', 'smart': 'Smart', 'genesis': 'Genesis',
  'tesla': 'Tesla', 'rivian': 'Rivian', 'lucid': 'Lucid',
};

function normalizeMake(make: string | null): string | null {
  if (!make) return null;
  const lower = make.toLowerCase().trim();
  return MAKE_CANONICAL[lower] || make;
}

/**
 * Extract location components
 */
function parseLocation(location: string | null): { city: string | null; state: string | null } {
  if (!location) return { city: null, state: null };

  // FB format: "City, ST" or just city name
  const parts = location.split(',').map(p => p.trim());
  const city = parts[0] || null;
  const state = parts[1]?.substring(0, 2).toUpperCase() || null;

  return { city, state };
}

/**
 * Classify a vehicle into a category. Returns category + display tier.
 * Everything gets imported — but only cool 1955-1991 cars/trucks are "featured".
 */
function classifyVehicle(make: string | null, model: string | null, title: string, year: number | null): {
  category: string;
  displayTier: 'featured' | 'browse' | 'hidden';
} {
  const makeLower = (make || '').toLowerCase().trim();
  const fullText = `${make || ''} ${model || ''} ${title}`.toLowerCase();

  // Classify by category
  let category = 'car'; // default

  if (MOTORCYCLE_MAKES.has(makeLower) || MOTORCYCLE_PATTERNS.some(p => p.test(fullText))) {
    category = 'motorcycle';
  } else if (RV_MAKES.has(makeLower) || RV_PATTERNS.some(p => p.test(fullText))) {
    category = 'rv';
  } else if (BOAT_MAKES.has(makeLower) || BOAT_PATTERNS.some(p => p.test(fullText))) {
    category = 'boat';
  } else if (FARM_MAKES.has(makeLower)) {
    category = 'farm';
  } else if (COMMERCIAL_MAKES.has(makeLower) || COMMERCIAL_PATTERNS.some(p => p.test(fullText))) {
    category = 'commercial';
  } else if (ATV_PATTERNS.some(p => p.test(fullText))) {
    category = 'motorcycle'; // ATVs grouped with motorcycles
  } else if (JUNK_MAKES.has(makeLower)) {
    category = 'other';
  }

  // Trucks/SUVs are cars for our purposes
  if (category === 'car' && /\b(truck|pickup|suv|4x4)\b/i.test(fullText)) {
    category = 'truck';
  }

  // Display tier: featured = cool 1955-1991 cars/trucks
  let displayTier: 'featured' | 'browse' | 'hidden' = 'browse';
  if ((category === 'car' || category === 'truck') && year && year >= 1955 && year <= 1991) {
    displayTier = 'featured';
  }
  if (category === 'other') {
    displayTier = 'hidden';
  }

  return { category, displayTier };
}

/**
 * Check for duplicate vehicles already in the DB
 */
async function isDuplicate(supabase: any, url: string, year: number, make: string | null, model: string | null): Promise<boolean> {
  // Check by discovery_url first (exact match)
  const { data: urlMatch } = await supabase
    .from('vehicles')
    .select('id')
    .eq('discovery_url', url)
    .limit(1)
    .maybeSingle();
  if (urlMatch) return true;

  // Check by year+make+model (fuzzy - could be re-scraped listing)
  if (make && model) {
    const { data: ymmMatch } = await supabase
      .from('vehicles')
      .select('id')
      .eq('year', year)
      .ilike('make', make)
      .ilike('model', model)
      .eq('discovery_source', 'facebook_marketplace')
      .limit(1)
      .maybeSingle();
    if (ymmMatch) return true;
  }

  return false;
}

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      projectSecretKey()!
    );

    const body = await req.json().catch(() => ({}));
    const batchSize = body.batch_size ?? 50;
    const dryRun = body.dry_run ?? false;

    // Get unlinked marketplace listings (only active — blocked ones are already processed)
    const { data: listings, error: fetchError } = await supabase
      .from('marketplace_listings')
      .select('*')
      .is('vehicle_id', null)
      .eq('status', 'active')
      .order('scraped_at', { ascending: false })
      .limit(batchSize);

    if (fetchError) throw fetchError;
    if (!listings || listings.length === 0) {
      return new Response(JSON.stringify({
        message: "No unlinked listings to import",
        imported: 0
      }), {
        headers: { ...corsHeaders, "Content-Type": "application/json" }
      });
    }

    const results = {
      processed: 0,
      created: 0,
      skipped_no_year: 0,
      skipped_no_make_model: 0,
      skipped_no_image: 0,
      skipped_blocked_type: 0,
      skipped_duplicate: 0,
      skipped_garbage_model: 0,
      errors: [] as string[],
      vehicles: [] as any[],
    };

    for (const listing of listings as MarketplaceListing[]) {
      try {
        results.processed++;

        // Use DB values - they're already parsed by the monitor
        let year = listing.parsed_year;
        let price = listing.price;

        // Parse make/model from title if not stored
        const parsed = parseTitle(listing.title);
        let make = normalizeMake(listing.parsed_make || parsed.make);
        let model = listing.parsed_model || parsed.model;

        // Use year from title parsing if not in DB
        if (!year && parsed.year) {
          year = parsed.year;
        }

        // Fix corrupted prices (when year got included in price)
        if (parsed.cleanPrice && (price === null || price > 500000)) {
          price = parsed.cleanPrice;
        }

        // ─── QUALITY GATE 1: Must have year ───────────────────────
        if (!year) {
          results.skipped_no_year++;
          if (!dryRun) await supabase.from('marketplace_listings').update({ status: 'blocked' }).eq('id', listing.id);
          continue;
        }

        // ─── QUALITY GATE 2: Must have make AND valid model ───────
        if (!make) {
          results.skipped_no_make_model++;
          if (!dryRun) await supabase.from('marketplace_listings').update({ status: 'blocked' }).eq('id', listing.id);
          continue;
        }

        // Clean model name (remove garbage chars, location data, etc.)
        model = cleanModelName(model);
        if (!model) {
          results.skipped_garbage_model++;
          if (!dryRun) await supabase.from('marketplace_listings').update({ status: 'blocked' }).eq('id', listing.id);
          continue;
        }

        // ─── QUALITY GATE 3: Block non-car vehicle types ──────────
        const classification = classifyVehicle(make, model, listing.title, year);
        if (classification.displayTier === 'hidden') {
          results.skipped_blocked_type++;
          if (!dryRun) await supabase.from('marketplace_listings').update({ status: 'blocked' }).eq('id', listing.id);
          continue;
        }

        // ─── QUALITY GATE 4: Must have at least one valid image ───
        // User-saved items (facebook_saved) bypass this gate — they're
        // explicitly curated and clearly real vehicles. Images will be
        // backfilled later by the refine/enrich pipeline.
        const validImages = (listing.all_images || []).filter(isValidVehicleImage);
        const primaryImage = listing.image_url && isValidVehicleImage(listing.image_url)
          ? listing.image_url
          : validImages[0] || null;

        const isSavedItem = (listing as any).raw_scrape_data?.agent_context?.session_type === 'facebook_saved';

        if (!primaryImage && validImages.length === 0 && !isSavedItem) {
          results.skipped_no_image++;
          const isRefined = !!(listing as any).refined_at;
          if (!dryRun && isRefined) {
            await supabase.from('marketplace_listings').update({ status: 'blocked' }).eq('id', listing.id);
          }
          continue;
        }

        // ─── QUALITY GATE 5: Duplicate detection ──────────────────
        if (!dryRun && await isDuplicate(supabase, listing.url, year, make, model)) {
          results.skipped_duplicate++;
          // Try to link by URL first, then by Y/M/M
          const { data: existing } = await supabase
            .from('vehicles')
            .select('id')
            .eq('discovery_url', listing.url)
            .limit(1)
            .maybeSingle();

          const linkId = existing?.id || (make && model ? (await supabase
            .from('vehicles')
            .select('id')
            .eq('year', year)
            .ilike('make', make)
            .ilike('model', model)
            .eq('discovery_source', 'facebook_marketplace')
            .limit(1)
            .maybeSingle()).data?.id : null);

          await supabase
            .from('marketplace_listings')
            .update(linkId ? { vehicle_id: linkId } : { status: 'duplicate' })
            .eq('id', listing.id);
          continue;
        }

        // ─── PRICE HANDLING ───────────────────────────────────────
        // If price looks suspicious, null it out (frontend can show "OBO")
        let askingPrice = price;
        let priceNote: string | null = null;
        if (isSuspiciousPrice(price, year)) {
          askingPrice = null;
          priceNote = 'Price implausible (likely financing/down-payment artifact), listed as OBO';
        }

        const { city, state } = parseLocation(listing.location);

        // Build vehicle record - only quality data goes in
        const vehicleData: Record<string, any> = {
          year,
          make,
          model,
          asking_price: askingPrice,
          sale_price: null,
          sale_status: 'for_sale',
          is_for_sale: true,
          status: 'active',
          is_public: true,
          discovery_url: listing.url,
          discovery_source: 'facebook_marketplace',
          profile_origin: 'facebook_marketplace',
          source: 'facebook_marketplace',
          description: listing.description,
          primary_image_url: null, // Set after download to storage (CDN URLs expire)
          city,
          state,
          origin_metadata: {
            facebook_id: listing.facebook_id,
            seller_name: listing.seller_name,
            location: listing.location,
            city,
            state,
            scraped_at: listing.scraped_at,
            image_count: validImages.length,
            listed_days_ago: listing.listed_days_ago,
            price_note: priceNote,
            original_price: price,
          },
        };

        // Add vehicle details if present
        if (listing.mileage) vehicleData.mileage = listing.mileage;
        if (listing.transmission) vehicleData.transmission = listing.transmission;
        if (listing.exterior_color) vehicleData.color = listing.exterior_color;
        if (listing.interior_color) vehicleData.interior_color = listing.interior_color;

        if (dryRun) {
          results.vehicles.push(vehicleData);
          continue;
        }

        // Create vehicle
        const { data: vehicle, error: insertError } = await supabase
          .from('vehicles')
          .insert(vehicleData)
          .select('id')
          .maybeSingle();

        if (insertError) {
          results.errors.push(`Insert error: ${insertError.message}`);
          continue;
        }

        // Link marketplace listing to vehicle
        await supabase
          .from('marketplace_listings')
          .update({
            vehicle_id: vehicle.id,
            parsed_year: year,
            parsed_make: make,
            parsed_model: model,
          })
          .eq('id', listing.id);

        // Fire-and-forget observation write
        if (vehicle?.id) {
          const obsFields: Record<string, any> = {};
          if (year) obsFields.year = year;
          if (make) obsFields.make = make;
          if (model) obsFields.model = model;
          if (askingPrice) obsFields.asking_price = askingPrice;
          if (listing.mileage) obsFields.mileage = listing.mileage;
          if (listing.exterior_color) obsFields.color = listing.exterior_color;
          if (listing.interior_color) obsFields.interior_color = listing.interior_color;
          if (listing.transmission) obsFields.transmission = listing.transmission;
          writeObservation(supabase, { writer: "import-fb-marketplace",
            vehicleId: vehicle.id,
            source: { platform: "facebook_marketplace", url: listing.url, trustScore: 0.6 },
            fields: obsFields,
            observationKind: "listing",
            extractionMethod: "graphql_scrape",
          }).catch((e: any) => console.warn(`[FB-IMPORT] observationWriter error for ${vehicle.id}: ${e?.message}`));
        }

        // Download images to Supabase storage (FB CDN URLs expire in 24-48h)
        if (validImages.length > 0) {
          const imageRecords = [];
          for (let i = 0; i < Math.min(validImages.length, 10); i++) {
            const storedUrl = await downloadAndStoreImage(supabase, validImages[i], vehicle.id, i);
            if (!storedUrl) continue; // Skip — never store expiring CDN URLs
            imageRecords.push({
              vehicle_id: vehicle.id,
              image_url: storedUrl,
              source_url: validImages[i],
              is_primary: i === 0,
              source: 'facebook_marketplace',
            });
          }

          if (imageRecords.length > 0) {
            await supabase.from('vehicle_images').insert(imageRecords);
            // Update primary_image_url to stored version
            await supabase.from('vehicles')
              .update({ primary_image_url: imageRecords[0].image_url })
              .eq('id', vehicle.id);
          } else {
            // All downloads failed — null out the CDN URL
            await supabase.from('vehicles')
              .update({ primary_image_url: null })
              .eq('id', vehicle.id);
          }
        }

        results.created++;
        results.vehicles.push({ id: vehicle.id, ...vehicleData });

      } catch (e: any) {
        results.errors.push(`Error processing ${listing.id}: ${e.message}`);
      }
    }

    return new Response(JSON.stringify({
      message: dryRun ? "Dry run complete" : "Import complete",
      ...results,
    }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" }
    });

  } catch (error: any) {
    return new Response(JSON.stringify({ error: error.message }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" }
    });
  }
});
