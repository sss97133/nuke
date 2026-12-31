// A source mark can appear in a list without loading the price popover or recording controls.
const SOURCE_LOGO_PATTERNS: Array<{ pattern: RegExp; logo: string }> = [
  { pattern: /\bmecum\b|mecum\.com/i, logo: '/source-logos/mecum.png' },
  { pattern: /\bbring\s*a\s*trailer\b|\bbat\b|bringatrailer\.com/i, logo: '/source-logos/bat.png' },
  { pattern: /\bbarrett[\s-]*jackson\b|barrett-jackson\.com/i, logo: '/source-logos/barrett-jackson.png' },
  { pattern: /\bcars\s*(?:&|and)\s*bids\b|cars_and_bids|carsandbids\.com/i, logo: '/source-logos/cars-and-bids.png' },
  { pattern: /\brm\s*sotheby|rm_sothebys|rmsothebys\.com/i, logo: '/source-logos/rm-sothebys.png' },
  { pattern: /\bgooding\b|goodingco\.com/i, logo: '/source-logos/gooding.png' },
  { pattern: /\bbonhams\b|bonhams\.com/i, logo: '/source-logos/bonhams.png' },
  { pattern: /\bbroad\s*arrow\b|broad_arrow|broadarrowauctions\.com/i, logo: '/source-logos/broad-arrow.png' },
  { pattern: /\bpcarmarket\b|pcarmarket\.com/i, logo: '/source-logos/pcarmarket.png' },
  { pattern: /\bcollecting\s*cars\b|collectingcars\.com/i, logo: '/source-logos/collecting-cars.png' },
  { pattern: /\bsbx\b|sbxcars\.com/i, logo: '/source-logos/sbx-cars.png' },
  { pattern: /\bclassiccars\b|classiccars\.com/i, logo: '/source-logos/classiccars-com.png' },
  { pattern: /\bclassic\.com\b|classic-com/i, logo: '/source-logos/classic-com.png' },
  { pattern: /\bebay\b|ebay\.com/i, logo: '/source-logos/ebay_motors.png' },
  { pattern: /\bfacebook\b|facebook\.com/i, logo: '/source-logos/facebook_marketplace.png' },
  { pattern: /\bcraigslist\b|craigslist\.org/i, logo: '/source-logos/craigslist.png' },
  { pattern: /\bksl\b|ksl\.com/i, logo: '/source-logos/ksl.png' },
  { pattern: /\bhemmings\b|hemmings\.com/i, logo: '/source-logos/hemmings.png' },
  { pattern: /\bhagerty\b|hagerty\.com/i, logo: '/source-logos/hagerty-marketplace.png' },
  { pattern: /\bjames\s*edition\b|jamesedition\.com/i, logo: '/source-logos/jamesedition.png' },
  { pattern: /\bbarn\s*finds?\b|barnfinds\.com/i, logo: '/source-logos/barnfinds.png' },
  { pattern: /\bbeverly\s*hills\s*car\s*club\b|beverlyhillscarclub\.com/i, logo: '/source-logos/beverlyhillscarclub.png' },
  { pattern: /\bmotorious\b|motorious\.com/i, logo: '/source-logos/motorious.png' },
  { pattern: /\bstreetside\s*classics\b|streetsideclassics\.com/i, logo: '/source-logos/streetside-classics.png' },
  { pattern: /\bgrand\s*prix\s*classics\b|grandprixclassics\.com/i, logo: '/source-logos/grand-prix-classics.png' },
  { pattern: /\bvelocity\s*restorations\b|velocityrestorations\.com/i, logo: '/source-logos/velocity-restorations.png' },
  { pattern: /\bvanguard\s*motor\s*sales\b|vanguardmotorsales\.com/i, logo: '/source-logos/vanguard-motor-sales.png' },
  { pattern: /\bgateway\s*classic\s*cars\b|gatewayclassiccars\.com/i, logo: '/source-logos/gateway-classic-cars.png' },
  { pattern: /\bcar\s*(?:&|and)\s*classic\b|carandclassic\.com/i, logo: '/source-logos/carandclassic.png' },
  { pattern: /\bclassic\s*driver\b|classicdriver\.com/i, logo: '/source-logos/classicdriver.png' },
  { pattern: /\bautotrader\s*classics\b|classics\.autotrader\.com/i, logo: '/source-logos/autotrader-classics.png' },
  { pattern: /\bconceptcarz\b|conceptcarz\.com/i, logo: '/source-logos/conceptcarz.png' },
  { pattern: /\bavant[\s-]*garde\s*collection\b|a-gc\.com/i, logo: '/source-logos/avant-garde-collection.png' },
  { pattern: /\b1600\s*veloce\b|1600veloce\.com/i, logo: '/source-logos/1600veloce.png' },
  { pattern: /\bfantasy\s*junction\b|fantasyjunction\.com/i, logo: '/source-logos/fantasy-junction.png' },
  { pattern: /\bgaa\s*classic\s*cars\b|gaaclassiccars\.com/i, logo: '/source-logos/gaa-classic-cars.png' },
];

export function resolveSourceLogo(label?: string | null, url?: string | null): string | null {
  const combined = `${label ?? ''} ${url ?? ''}`.trim();
  if (!combined) return null;
  for (const entry of SOURCE_LOGO_PATTERNS) {
    if (entry.pattern.test(combined)) return entry.logo;
  }
  return null;
}
