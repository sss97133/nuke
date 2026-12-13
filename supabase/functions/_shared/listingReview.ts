// Cheap navigation hints for a reviewer. Offsets refer to the extractor's
// description (UTF-16), never caller notes. A mention can be negated or
// describe a different vehicle. Never use these as observation fields.
const cues = {
  engine:
    /\b(?:\d{1,2}(?:\.\d)?\s*(?:l(?:iters?|itres?)?|ci[d]?)\s*(?:[vi]-?\d{1,2})?|[vi]-?[468]|diesel)\b/gi,
  transmission: /\b(?:automatic|manual|stick shift|\d[- ]speed)\b/gi,
  drive: /\b(?:[24]x[24]|[24]wd|awd|rwd|fwd|four[- ]wheel drive)\b/gi,
  paint: /\b(?:original paint|repaint(?:ed)?|paint(?:ed)?)\b/gi,
  condition:
    /\b(?:rust(?:y|ed)?|corrosion|accident|damage[d]?|salvage|rebuilt)\b/gi,
  mileage:
    /\b(?:[0-9][0-9,]{0,10}k?\s*(?:mi|miles|km)|odometer|rolled over|rollover|tmu)\b/gi,
  title: /\b(?:clean title|title|pink slip)\b/gi,
};

export function listingReview(description: unknown, images: unknown) {
  const text = typeof description === "string"
    ? description.slice(0, 32000)
    : "";
  const mentions: Record<string, { offset: number; token: string }[]> = {};
  for (const [field, re] of Object.entries(cues)) {
    for (const match of text.matchAll(re)) {
      const hits = mentions[field] ??= [];
      hits.push({ offset: match.index!, token: match[0].slice(0, 40) });
      if (hits.length === 3) break;
    }
  }
  return {
    description_mentions: mentions,
    ...(Array.isArray(images) ? { gallery_count: images.length } : {}),
    description_truncated: typeof description === "string" &&
      description.length > text.length,
  };
}
