/**
 * Alert-email source registry for process-alert-email.
 *
 * Each source says (a) how to recognise its mail (sender patterns, +tag slug on the
 * receiving address) and (b) which links in that mail are *listing* pages
 * (urlPatterns, tested against a resolved, tracking-stripped URL).
 *
 * Every urlPattern below was checked against a real public listing page or a real
 * alert email on 2026-12-14; the evidence is in the comment above each source.
 */

export interface DetectContext {
  from: string;
  to: string;
  subject: string;
  tag: string | null;
}

export interface SourceConfig {
  slug: string;
  displayName: string;
  /** Tested against the From header only (address and display name). */
  senderPatterns: RegExp[];
  /** Extra +tag slugs (user+<tag>@...) that identify this source, besides slug itself. */
  tagSlugs?: string[];
  /** Non-global, tested against the full resolved URL. Match = listing page. */
  urlPatterns: RegExp[];
  /** Drop the whole query string from matched URLs (it never identifies the listing). */
  dropQuery?: boolean;
  /**
   * Opt-in: pages of this source that are not listings themselves but link the listing
   * (e.g. a ClassicCars.com "Pick of the Day" journal article). When a resolved link lands on
   * such a page, the page is fetched once and its links are matched against urlPatterns.
   */
  articlePatterns?: RegExp[];
  /** Extra gate for sources whose lot URLs mix vehicles with other departments. */
  contextGate?: (url: string, ctx: DetectContext) => boolean;
  /**
   * Opt-in, for mail that names listings only by id behind a redirector that is never followed
   * (Beverly Hills Car Club sends Pardot links). idOf reads a listing id from any link or image URL
   * in the mail; each id is turned into its canonical listing URL through the source's public
   * sitemap, so an id the sitemap does not list is never queued and no tracking link is requested.
   */
  idResolver?: {
    idOf: (url: string) => string | null;
    sitemapUrl: string;
  };
  /** Optional: extract year/make/model/price from subject or body (single-listing mail only). */
  parseHints?: (
    subject: string,
    text: string,
  ) => Partial<{
    year: number;
    make: string;
    model: string;
    price: number;
    title: string;
  }>;
}

const DUPONT_LISTING_PATTERNS: RegExp[] = [
  // dR LIVE auction lot: live.dupontregistry.com/auction/2015-ferrari-458speciale...-5209
  /^https?:\/\/live\.dupontregistry\.com\/auction\/[a-z0-9][a-z0-9-]*-\d+(?:[/?#]|$)/i,
  // duPont REGISTRY marketplace listing: www.dupontregistry.com/autos/listing/2024/porsche/911/4016155
  /^https?:\/\/(?:www\.)?dupontregistry\.com\/autos\/listing\/\d{4}\/[^/\s?#]+\/[^/\s?#]+\/\d+/i,
];

/** Beverly Hills Car Club listing page: /<slug>-c-<id>.htm */
const BHCC_LISTING_RE = /^https?:\/\/(?:www\.)?beverlyhillscarclub\.com\/[\w.-]+-c-\d+\.htm(?:[?#]|$)/i;

/** The BHCC listing id named by a listing URL, a Pardot link to one, or a gallery image. */
export function bhccListingId(url: string): string | null {
  let u: URL;
  try {
    u = new URL(url);
  } catch (_) {
    return null;
  }
  const host = u.hostname.toLowerCase().replace(/^www\./, "");
  if (host === "beverlyhillscarclub.com") {
    const page = u.pathname.match(/^\/[\w.-]+-c-(\d+)\.htm$/i);
    if (page) return page[1];
    const img = u.pathname.match(/^\/galleria_images\/(\d+)\/\1_(?:main|p\d+)(?:_[a-z]+)?\.jpe?g$/i);
    return img ? img[1] : null;
  }
  // Pardot email link: the second path segment is the tail of the target path, "." written as "-".
  if (host === "go.pardot.com") {
    const tail = u.pathname.match(/^\/e\/\d+\/[\w.-]*-c-(\d+)-htm\/?(?:\/|$)/i);
    return tail ? tail[1] : null;
  }
  return null;
}

/** Sender-domain matcher: "@domain" or ".domain" in the From header, so "allcollectorcars.com" never matches cars.com. */
const dom = (domain: string): RegExp => new RegExp("(?:@|\\.)" + domain.replace(/\./g, "\\.") + "(?![a-z0-9-])", "i");

export const SOURCES: SourceConfig[] = [
  {
    slug: "ksl",
    displayName: "KSL Classifieds",
    senderPatterns: [dom("ksl.com"), /ksl classifieds/i],
    urlPatterns: [
      /^https?:\/\/(?:www\.)?ksl\.com\/(?:auto|cars)\/listing\/\d+/i,
      /^https?:\/\/(?:www\.)?ksl\.com\/[^\s"'<>]*?listing[^\s"'<>]*/i,
    ],
    parseHints: (subject, text) => {
      const m = (subject + " " + text).match(/(\d{4})\s+([A-Za-z]+)\s+([A-Za-z0-9]+)/);
      if (m) return { year: parseInt(m[1], 10), make: m[2], model: m[3], title: m[0] };
      return {};
    },
  },
  {
    slug: "craigslist",
    displayName: "Craigslist",
    senderPatterns: [dom("craigslist.org"), /robot@craigslist/i],
    urlPatterns: [
      /^https?:\/\/[a-z0-9-]+\.craigslist\.org\/(?:[a-z0-9]+\/)*d\/[^\s"'<>]+\.html/i,
      /^https?:\/\/[a-z0-9-]+\.craigslist\.org\/(?:[a-z0-9]+\/)+\d+\.html/i,
    ],
  },
  {
    // Real alert mail: dailymail@bringatrailer.com, direct links bringatrailer.com/listing/<slug>/
    slug: "bat",
    displayName: "Bring a Trailer",
    senderPatterns: [dom("bringatrailer.com"), /\bbring a trailer\b/i],
    tagSlugs: ["bringatrailer"],
    urlPatterns: [
      /^https?:\/\/(?:www\.)?bringatrailer\.com\/listing\/[^\s"'<>]+/i,
      /^https?:\/\/(?:www\.)?bringatrailer\.com\/auction\/[^\s"'<>]+/i,
    ],
    dropQuery: true,
    parseHints: (subject) => {
      // BaT subjects: "New Listing: 1967 Chevrolet Chevelle SS 396"
      const m = subject.match(/(\d{4})\s+(.+?)(?:\s*[-–|]|$)/);
      if (m) {
        const parts = m[2].trim().split(/\s+/);
        return {
          year: parseInt(m[1], 10),
          make: parts[0],
          model: parts.slice(1).join(" "),
          title: m[1] + " " + m[2].trim(),
        };
      }
      return {};
    },
  },
  {
    slug: "hemmings",
    displayName: "Hemmings",
    senderPatterns: [dom("hemmings.com")],
    urlPatterns: [
      /^https?:\/\/(?:www\.)?hemmings\.com\/classifieds\/[^\s"'<>]+/i,
      /^https?:\/\/(?:www\.)?hemmings\.com\/stories\/[^\s"'<>]+/i,
    ],
  },
  {
    slug: "ebay",
    displayName: "eBay Motors",
    senderPatterns: [dom("ebay.com"), /ebay@/i],
    urlPatterns: [/^https?:\/\/(?:www\.)?ebay\.com\/itm\/[^\s"'<>]+/i],
  },
  {
    slug: "carscom",
    displayName: "Cars.com",
    senderPatterns: [dom("cars.com")],
    urlPatterns: [
      /^https?:\/\/(?:www\.)?cars\.com\/vehicledetail\/[^\s"'<>]+/i,
      /^https?:\/\/(?:www\.)?cars\.com\/[^\s"'<>]*?detail[^\s"'<>]*/i,
    ],
  },
  {
    slug: "autotrader",
    displayName: "AutoTrader",
    senderPatterns: [dom("autotrader.com")],
    urlPatterns: [
      /^https?:\/\/(?:www\.)?autotrader\.com\/cars-for-sale\/vehicledetails[^\s"'<>]+/i,
      /^https?:\/\/(?:www\.)?autotrader\.com\/[^\s"'<>]*?listing[^\s"'<>]*/i,
    ],
  },
  {
    // Real alert mail: marketplace@member.hagerty.com via click.member.hagerty.com (Salesforce MC),
    // resolves to hagerty.com/marketplace/auction/1955-Ford-Thunderbird/<uuid> (200 on fetch).
    // /marketplace/search and /marketplace/sell are not listings.
    slug: "hagerty",
    displayName: "Hagerty Marketplace",
    senderPatterns: [dom("hagerty.com")],
    // Lot ids are UUIDs or short base62 ids (e.g. 1969-Plymouth-GTX/2JsEplHYF3eXUcctyFlP3q, 21-22 chars).
    urlPatterns: [/^https?:\/\/(?:www\.)?hagerty\.com\/marketplace\/auction\/[^/\s?#]+\/(?:[0-9a-f-]{36}|[0-9A-Za-z]{16,28})(?:[/?#]|$)/i],
    dropQuery: true,
  },
  {
    slug: "cargurus",
    displayName: "CarGurus",
    senderPatterns: [dom("cargurus.com")],
    urlPatterns: [
      /^https?:\/\/(?:www\.)?cargurus\.com\/Cars\/[^\s"'<>]+/i,
      /^https?:\/\/(?:www\.)?cargurus\.com\/[^\s"'<>]*?listing[^\s"'<>]*/i,
    ],
  },
  {
    // classiccars.com/listings/view/2136755/1954-international-s-series-for-sale-in-... (200)
    // Subscription mail goes out via Emma (t.e2ma.net click tracking).
    slug: "classiccars",
    displayName: "ClassicCars.com",
    senderPatterns: [dom("classiccars.com")],
    urlPatterns: [/^https?:\/\/(?:www\.)?classiccars\.com\/listings\/view\/\d+/i],
    dropQuery: true,
    // "Pick of the Day" mail links the journal article (journal.classiccars.com/YYYY/MM/DD/<slug>/),
    // and the article links exactly one listing (checked on the 2026-12-12..14 articles).
    articlePatterns: [/^https?:\/\/journal\.classiccars\.com\/\d{4}\/\d{2}\/\d{2}\/[^/?#\s]+\/?(?:[?#]|$)/i],
  },
  {
    slug: "facebook",
    displayName: "Facebook Marketplace",
    senderPatterns: [dom("facebook.com"), dom("facebookmail.com")],
    urlPatterns: [/^https?:\/\/(?:www\.)?facebook\.com\/marketplace\/item\/\d+/i],
  },
  {
    slug: "pcarmarket",
    displayName: "PCAR Market",
    senderPatterns: [dom("pcarmarket.com")],
    urlPatterns: [/^https?:\/\/(?:www\.)?pcarmarket\.com\/auction\/[^\s"'<>]+/i],
  },
  {
    // Real alert mail: cab@carsandbids.com, direct links carsandbids.com/auctions/3LaeGY40/2016-lamborghini-...
    slug: "carsandbids",
    displayName: "Cars & Bids",
    senderPatterns: [dom("carsandbids.com"), dom("crsnbds.com")],
    tagSlugs: ["cab"],
    urlPatterns: [/^https?:\/\/(?:www\.)?carsandbids\.com\/auctions\/[A-Za-z0-9]{6,10}\/[^\s"'<>?#]+/i],
    dropQuery: true,
  },
  {
    // duPont REGISTRY Live (dR LIVE) mail: From "duPont REGISTRY Live <no-reply@web.dupontregistry.com>",
    // Klaviyo click tracking (ctrk.klclick1.com/l/<id>) -> live.dupontregistry.com/auction/<slug>-<id>?utm...
    // Fetched live.dupontregistry.com/auction/2004-dodge-ramsrt101owneruntil202618289miles-5111 -> 200.
    slug: "dupontlive",
    displayName: "duPont REGISTRY Live",
    senderPatterns: [/duPont REGISTRY Live/i, dom("live.dupontregistry.com")],
    tagSlugs: ["drlive", "dupontregistrylive"],
    urlPatterns: DUPONT_LISTING_PATTERNS,
    dropQuery: true,
  },
  {
    // duPont REGISTRY daily newsletter (also embeds dR LIVE lots). Marketplace listings:
    // www.dupontregistry.com/autos/listing/<year>/<make>/<model>/<id>.
    // news.dupontregistry.com/blogs/... are articles, not listings, and are deliberately excluded.
    slug: "dupont",
    displayName: "duPont REGISTRY",
    senderPatterns: [dom("dupontregistry.com"), /duPont REGISTRY/i],
    tagSlugs: ["dupontregistry"],
    urlPatterns: DUPONT_LISTING_PATTERNS,
    dropQuery: true,
  },
  {
    // Real alert mail via click.em.bonhams.com (Salesforce MC). Lot pages are
    // bonhams.com/auction/<auction id>/lot/<n>/<slug>/ (200). bonhams.com spans every department
    // (handbags, wine, ...), so www.bonhams.com lots are only taken from mail that says it is
    // about cars/motoring; cars.bonhams.com lots are always vehicles.
    slug: "bonhams",
    displayName: "Bonhams Cars",
    senderPatterns: [dom("bonhams.com"), /\bbonhams\b/i],
    tagSlugs: ["bonhamscars"],
    urlPatterns: [/^https?:\/\/(?:www\.|cars\.)?bonhams\.com\/auction\/\d+\/lot\/[^\s"'<>?#]+/i],
    dropQuery: true,
    contextGate: (url, ctx) =>
      /^https?:\/\/cars\.bonhams\.com\//i.test(url) ||
      /\b(cars?|motor(?:ing|cars?|sport)?|automobil\w*|collector)\b/i.test(ctx.from + " " + ctx.subject) ||
      ctx.tag === "bonhamscars",
  },
  {
    // Real alert mail: info@rmsothebys.com via elink.rmsothebys.com (+ Moda Miami mail from
    // info@modaevents.com, caught by the +rmsothebys tag). Lot pages: rmsothebys.com/auctions/pa25/lots/b0066-2004-porsche-911-gt3-rs (200).
    // rmsothebys.com/auctions/mi27/ (auction index) is not a lot.
    slug: "rmsothebys",
    displayName: "RM Sotheby's",
    senderPatterns: [dom("rmsothebys.com"), /RM Sotheby/i],
    tagSlugs: ["rm"],
    urlPatterns: [/^https?:\/\/(?:www\.)?rmsothebys\.com\/(?:en\/)?auctions\/[a-z0-9]+\/lots\/[^/\s?#]+/i],
    dropQuery: true,
  },
  {
    // goodingco.com/lot/1955-fiat-1100-industriale (200; every lot is in the sitemap as /lot/<slug>)
    slug: "gooding",
    displayName: "Gooding & Company",
    senderPatterns: [dom("goodingco.com"), /\bgooding\b/i],
    urlPatterns: [/^https?:\/\/(?:www\.)?goodingco\.com\/lot\/[^/\s?#]+/i],
    dropQuery: true,
  },
  {
    // Real alert mail: auctions@broadarrowgroup.com via elink.clickdimensions.com (the "_cldee" param).
    // Resolves to broadarrowauctions.com/vehicles/am27_r0001/am27_email (200). /vehicles/sold is an index.
    slug: "broadarrow",
    displayName: "Broad Arrow Auctions",
    senderPatterns: [dom("broadarrowauctions.com"), dom("broadarrowgroup.com"), /Broad Arrow/i],
    tagSlugs: ["broadarrowauctions"],
    urlPatterns: [/^https?:\/\/(?:www\.)?broadarrowauctions\.com\/vehicles\/[^/\s?#]+\/[^/\s?#]+/i],
    dropQuery: true,
  },
  {
    // Real alert mail: auctions@allcollectorcars.com via Mailchimp (us.list-manage.com/<code>?e=..).
    // Resolves to allcollectorcars.com/classic-car-auctions/vehicles/1989-ford-bronco-custom-2dr-4wd-suv/.
    slug: "allcollectorcars",
    displayName: "AllCollectorCars",
    senderPatterns: [dom("allcollectorcars.com"), dom("accauctions.com"), /ACC Auctions/i],
    tagSlugs: ["acc"],
    urlPatterns: [/^https?:\/\/(?:www\.)?allcollectorcars\.com\/classic-car-auctions\/vehicles\/[^/\s?#]+/i],
    dropQuery: true,
  },
  {
    // wearecurated.com/inventory/1959-mercedes-benz-300sl-roadster (200; in sitemap). Mail via SendGrid
    // (url5778.wearecurated.com/ls/click).
    slug: "curated",
    displayName: "Curated",
    senderPatterns: [dom("wearecurated.com"), /We Are Curated/i],
    urlPatterns: [/^https?:\/\/(?:www\.)?wearecurated\.com\/inventory\/[^/\s?#]+/i],
    dropQuery: true,
  },
  {
    // gaaclassiccars.com/vehicles/46361/1970-chevrolet-chevelle (200). /vehicles/results is an index.
    slug: "gaa",
    displayName: "GAA Classic Cars",
    senderPatterns: [dom("gaaclassiccars.com"), /\bGAA\b/],
    urlPatterns: [/^https?:\/\/(?:www\.)?gaaclassiccars\.com\/vehicles\/\d+\/[^/\s?#]+/i],
    dropQuery: true,
  },
  {
    // Lots in the iconicauctioneers.com sitemap are /<auction-slug>/<yyyy-mm-dd>/<lot-slug>
    // (fetched .../the-classic-sale-at-the-practical-classics-classic-car-and-restoration-show-2026/2026-03-21/ipp-50 -> 200).
    // /cars/..., /motorcycles/..., /auction/... are catalogue indexes.
    slug: "iconic",
    displayName: "Iconic Auctioneers",
    senderPatterns: [dom("iconicauctioneers.com"), /Iconic Auctioneers/i, /silverstone ?auctions/i],
    urlPatterns: [
      /^https?:\/\/(?:www\.)?iconicauctioneers\.com\/(?!cars\/|motorcycles\/|auction\/|index\.php)[a-z0-9-]+\/\d{4}-\d{2}-\d{2}\/[a-z0-9-]+/i,
    ],
    dropQuery: true,
  },
  {
    // artcurial.com/en/sales/6040/lots/329-a (200; in sitemaps/sales-*-en.xml)
    slug: "artcurial",
    displayName: "Artcurial Motorcars",
    senderPatterns: [dom("artcurial.com"), /Artcurial/i],
    urlPatterns: [/^https?:\/\/(?:www\.)?artcurial\.com\/en\/sales\/\d+\/lots\/[^/\s?#]+/i],
    dropQuery: true,
  },
  {
    // classic-trader.com/uk/cars/listing/audi/tt/tt-1-8-t-quattro/2000/470161 (200; locale segment varies)
    slug: "classictrader",
    displayName: "Classic Trader",
    senderPatterns: [dom("classic-trader.com"), /Classic Trader/i],
    tagSlugs: ["classic-trader"],
    urlPatterns: [/^https?:\/\/(?:www\.)?classic-trader\.com\/[a-z]{2}\/cars\/listing\/[^\s"'<>?#]+/i],
    dropQuery: true,
  },
  {
    // gatewayclassiccars.com/vehicles/hou/3324/1947-diamond-t-201-pickup (listing JSON-LD; same shape
    // _shared/gatewayParser.ts accepts). /vehicles/filters/<make> is an index.
    slug: "gateway",
    displayName: "Gateway Classic Cars",
    senderPatterns: [dom("gatewayclassiccars.com"), /Gateway Classic/i],
    urlPatterns: [/^https?:\/\/(?:www\.)?gatewayclassiccars\.com\/vehicles\/[a-z]+\/\d+\/[^/\s?#]+/i],
    dropQuery: true,
  },
  {
    // streetsideclassics.com/vehicles/10608-cha/1966-chevrolet-corvette-coupe (200)
    slug: "streetside",
    displayName: "Streetside Classics",
    senderPatterns: [dom("streetsideclassics.com"), /Streetside Classics/i],
    urlPatterns: [/^https?:\/\/(?:www\.)?streetsideclassics\.com\/vehicles\/\d+-[a-z]+\/[^/\s?#]+/i],
    dropQuery: true,
  },
  {
    // bidgarage.com/auctions/500-30-mile-1978-honda-gold-wing-gl1000 (200). The fixed
    // sub-pages (/auctions/results, coming-soon, brand, region, premium, style) are indexes.
    slug: "bidgarage",
    displayName: "Bid Garage",
    senderPatterns: [dom("bidgarage.com"), /Bid Garage/i],
    urlPatterns: [
      /^https?:\/\/(?:www\.)?bidgarage\.com\/auctions\/(?!(?:results|coming-soon|brand|region|premium|style|live|no-reserve)(?:[/?#]|$))[a-z0-9][a-z0-9-]*(?:[?#]|$)/i,
    ],
    dropQuery: true,
  },
  {
    // themarket.co.uk/listings/mg/td-1250/000cdb63-fbfc-468d-925f-6f31cb01dbf7 (200; live.xml / finished.xml sitemaps)
    slug: "themarket",
    displayName: "The Market by Bonhams",
    senderPatterns: [dom("themarket.co.uk"), /The MARKET/],
    tagSlugs: ["the-market"],
    urlPatterns: [/^https?:\/\/(?:www\.)?themarket\.co\.uk\/listings\/[^/\s?#]+\/[^/\s?#]+\/[0-9a-f-]{36}/i],
    dropQuery: true,
  },
  {
    // jamesedition.com/cars/brabus/turbo-s-800/2027-brabus-turbo-s-800-awd-for-sale-19284669 (200)
    slug: "jamesedition",
    displayName: "JamesEdition",
    senderPatterns: [dom("jamesedition.com"), /JamesEdition/i],
    urlPatterns: [/^https?:\/\/(?:www\.)?jamesedition\.com\/cars\/(?:[a-z0-9_-]+\/){1,2}[a-z0-9_-]*for-sale-\d+/i],
    dropQuery: true,
  },
  {
    // Beverly Hills Car Club: sales@beverlyhillscarclub.com via Pardot (go.pardot.com/e/<account>/<tail of the
    // target path>/...). Listing pages: www.beverlyhillscarclub.com/1966-mercedes-benz-230sl-c-18727.htm, the
    // number after "-c-" being the gallery/listing id (scrape_sources and 274 retained email observations,
    // 2026-10-02). Pardot links are never followed (owner rule from the 2026-10-02 BHCC repair, SETUP.md):
    // the id comes from the Pardot path tail ("...-cabriolet-c-16259-htm") or the gallery image
    // (/galleria_images/<id>/<id>_main_l.jpg) and is resolved through the public sitemap.
    slug: "beverlyhillscarclub",
    displayName: "Beverly Hills Car Club",
    senderPatterns: [dom("beverlyhillscarclub.com"), /Beverly Hills Car Club/i],
    tagSlugs: ["bhcc"],
    urlPatterns: [BHCC_LISTING_RE],
    dropQuery: true,
    idResolver: { idOf: bhccListingId, sitemapUrl: "https://www.beverlyhillscarclub.com/sitemap.xml" },
  },
];

// ─── Source detection ─────────────────────────────────────────────

/** The +tag of the receiving address: "me+dupont@mail.example.com" -> "dupont". */
export function toTagSlug(to: string): string | null {
  const m = (to || "").match(/\+([a-z0-9][a-z0-9._-]*)@/i);
  return m ? m[1].toLowerCase() : null;
}

export interface Detection {
  source: SourceConfig | null;
  by: "sender" | "tag" | "subject" | null;
  tag: string | null;
}

/**
 * Detection order: (1) the From header, (2) the To +tag slug (covers mail sent through a
 * third party, e.g. Moda Miami mail for the RM Sotheby's list), (3) the source's display name in the subject.
 */
export function detectSource(from: string, subject: string, to = ""): Detection {
  const tag = toTagSlug(to);
  for (const source of SOURCES) {
    if (source.senderPatterns.some((p) => p.test(from))) return { source, by: "sender", tag };
  }
  if (tag) {
    for (const source of SOURCES) {
      if (source.slug === tag || source.tagSlugs?.includes(tag)) return { source, by: "tag", tag };
    }
  }
  // Last resort: the subject names the sender ("New at Hagerty Marketplace").
  const subj = subject.toLowerCase();
  for (const source of SOURCES) {
    if (subj.includes(source.displayName.toLowerCase())) return { source, by: "subject", tag };
  }
  return { source: null, by: null, tag };
}
