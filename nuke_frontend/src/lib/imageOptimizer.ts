/**
 * Image URL Optimizer
 *
 * Automatically resizes images from supported sources to reduce bandwidth:
 * - Bring a Trailer (BaT): Uses WordPress Photon CDN (?w=X parameter)
 * - Supabase Storage: Uses render API with width/quality
 * - Cars & Bids: width in the media path for listing thumbnails
 * - Basta (assets.basta.app): ?width=X
 * - Other sources: Returns original URL
 */

export type ImageSize = 'micro' | 'thumbnail' | 'small' | 'medium' | 'large' | 'full';

const SIZE_CONFIG: Record<ImageSize, { width: number; quality: number }> = {
  micro: { width: 80, quality: 60 },
  thumbnail: { width: 150, quality: 75 },
  small: { width: 300, quality: 80 },
  medium: { width: 600, quality: 85 },
  large: { width: 1200, quality: 90 },
  full: { width: 0, quality: 100 }, // No resize
};

function urlHasHost(url: string, domain: string): boolean {
  try {
    const host = new URL(url).hostname.toLowerCase();
    const target = domain.toLowerCase();
    return host === target || host.endsWith(`.${target}`);
  } catch {
    return false;
  }
}

/**
 * Optimize an image URL for the given display size
 *
 * @param url - Original image URL
 * @param size - Target display size
 * @returns Optimized URL with resize parameters
 */
export function optimizeImageUrl(url: string | null | undefined, size: ImageSize = 'medium'): string | null {
  if (!url) return null;

  // Normalize broken Mecum/Cloudinary double-v version segments (/image/upload/vv123/ -> /image/upload/v123/)
  // and strip trailing empty query markers that cause CDN 404s.
  const normalizedUrl = (urlHasHost(url, 'mecum.com') || urlHasHost(url, 'cloudinary.com'))
    ? url.replace(/(\/image\/upload\/(?:[^/]+\/)*)vv+(\d+\/)/i, '$1v$2').replace(/\?$/, '')
    : url;

  // Don't resize if full size requested
  if (size === 'full') return normalizedUrl;

  const { width, quality } = SIZE_CONFIG[size];

  try {
    // Bring a Trailer - uses WordPress Photon CDN
    if (urlHasHost(normalizedUrl, 'bringatrailer.com')) {
      // Remove any existing query params and add resize
      const baseUrl = normalizedUrl.split('?')[0];
      return `${baseUrl}?w=${width}`;
    }

    // Supabase Storage - use render API
    // resize=contain required — /render/image defaults to resize=cover, which
    // crops portrait iPhone photos (standing rule: feedback_supabase_render_default_crops).
    if (normalizedUrl.includes('/storage/v1/object/public/')) {
      return normalizedUrl
        .replace('/storage/v1/object/public/', '/storage/v1/render/image/public/')
        + `?width=${width}&quality=${quality}&resize=contain`;
    }

    // Already using Supabase render API - update params
    if (normalizedUrl.includes('/storage/v1/render/image/')) {
      const baseUrl = normalizedUrl.split('?')[0];
      return `${baseUrl}?width=${width}&quality=${quality}&resize=contain`;
    }

    // The full listing photo ignores ?w= and sends all 2,080 pixels even for a
    // small row. Only change the width on the observed, unsigned media path.
    const media = 'https://media.carsandbids.com/cdn-cgi/image/';
    if (normalizedUrl.startsWith(media)) {
      if (width <= 600 && normalizedUrl.startsWith(media + 'width=2080,quality=70/') && !/[?#]/.test(normalizedUrl)) {
        return normalizedUrl.replace('width=2080', 'width=' + (width <= 300 ? 300 : 600));
      }
      return normalizedUrl;
    }
    if (urlHasHost(normalizedUrl, 'carsandbids.com')) {
      const baseUrl = normalizedUrl.split('?')[0];
      return `${baseUrl}?w=${width}`;
    }

    // Basta (auction-house asset CDN) - originals run to 8,000px+; ?width= returns a proportional resize
    if (urlHasHost(normalizedUrl, 'assets.basta.app')) {
      const baseUrl = normalizedUrl.split('?')[0];
      return `${baseUrl}?width=${width}`;
    }

    // Craigslist - images are typically already small
    // Return as-is
    if (urlHasHost(normalizedUrl, 'craigslist.org')) {
      return normalizedUrl;
    }

    // Unknown source - return original
    return normalizedUrl;
  } catch (e) {
    console.warn('[imageOptimizer] Error processing URL:', e);
    return normalizedUrl;
  }
}

/** Only size unmodified public BaT uploads. Preserve existing variants and signed URLs. */
export function getBatPhotoPreviewUrl(url: string, size: 'medium' | 'large'): string | null {
  if (!/^https:\/\/bringatrailer\.com\/wp-content\/uploads\/\d{4}\/\d{2}\/[^/?#\\]+\.jpe?g$/i.test(url)) return null;
  return optimizeImageUrl(url, size);
}

/**
 * Get optimized URL for grid/card display (small)
 */
export function getGridImageUrl(url: string | null | undefined): string | null {
  return optimizeImageUrl(url, 'small');
}

/**
 * Get optimized URL for thumbnail display
 */
export function getThumbnailUrl(url: string | null | undefined): string | null {
  return optimizeImageUrl(url, 'thumbnail');
}

/**
 * Get optimized URL for detail/lightbox display (large but not full)
 */
export function getDetailImageUrl(url: string | null | undefined): string | null {
  return optimizeImageUrl(url, 'large');
}

/** Keep the source intact, but display stored HEIC/HEIF captures as browser images. */
export function getLightboxImageUrl(url: string): string {
  try {
    const parsed = new URL(url);
    if (parsed.protocol !== 'https:' || !parsed.hostname.endsWith('.supabase.co') ||
        !parsed.pathname.startsWith('/storage/v1/object/public/') ||
        !/\.(heic|heif)$/i.test(parsed.pathname)) return url;
    parsed.pathname = parsed.pathname.replace('/storage/v1/object/public/', '/storage/v1/render/image/public/');
    parsed.searchParams.set('width', '1800');
    parsed.searchParams.set('height', '1800');
    parsed.searchParams.set('quality', '90');
    parsed.searchParams.set('resize', 'contain');
    parsed.searchParams.set('format', 'origin');
    return parsed.toString();
  } catch {
    return url;
  }
}

/**
 * Check if a URL is from a supported CDN that can be optimized
 */
export function isOptimizableUrl(url: string | null | undefined): boolean {
  if (!url) return false;
  return (
    urlHasHost(url, 'bringatrailer.com') ||
    urlHasHost(url, 'carsandbids.com') ||
    urlHasHost(url, 'assets.basta.app') ||
    url.includes('/storage/v1/')
  );
}

// Preload cache to avoid duplicate preloads
const preloadCache = new Set<string>();
const activePreloads = new Map<string, HTMLImageElement>();

/**
 * Preload a single image URL into browser cache
 */
export function preloadImage(url: string | null | undefined, priority: 'high' | 'low' = 'low'): void {
  if (!url || preloadCache.has(url)) return;
  preloadCache.add(url);

  const img = new Image();
  // Use fetchpriority hint if available
  (img as any).fetchPriority = priority;
  img.decoding = 'async';
  img.src = url;
  activePreloads.set(url, img);

  img.onload = img.onerror = () => {
    activePreloads.delete(url);
  };
}

/**
 * Batch preload multiple images for smooth scrolling
 * Optimizes URLs before preloading
 *
 * @param urls - Array of image URLs to preload
 * @param size - Size to optimize to (default 'small' for grid)
 * @param batchSize - How many to load concurrently (default 10)
 */
export function preloadImageBatch(
  urls: Array<string | null | undefined>,
  size: ImageSize = 'small',
  batchSize: number = 10
): void {
  const optimizedUrls = urls
    .map(url => optimizeImageUrl(url, size))
    .filter((url): url is string => !!url && !preloadCache.has(url));

  // Limit concurrent preloads
  const toPreload = optimizedUrls.slice(0, batchSize);
  toPreload.forEach(url => preloadImage(url));
}

/**
 * Get the number of active preloads (for debugging/monitoring)
 */
export function getActivePreloadCount(): number {
  return activePreloads.size;
}

/**
 * Clear preload cache (useful for memory management on very long sessions)
 */
export function clearPreloadCache(): void {
  preloadCache.clear();
}
