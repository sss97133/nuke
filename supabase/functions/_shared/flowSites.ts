/**
 * Sites read by flowParser.ts, one row each: who it is, where its cars are listed, and what its pages do differently. Each
 * site's robots.txt and terms were read on 2027-01-01 and do not refuse a reader; one that does gets no row here.
 */
import type { FlowSite } from "./flowParser.ts";

const slug = /^[A-Za-z0-9][A-Za-z0-9-]*$/, digits = /^\d{1,12}$/;
const site = <T extends { host: string; slug: string; event: string; stock: RegExp; flow: FlowSite }>(row: T) => ({ layout: "flow" as const, requestEveryMs: 2000, ...row });

export const FLOW_SITES = {
  // DealerFire. The list page holds 20 cars and loads the rest by script, so the zipped vehicle sitemap is the list.
  motorcars_111: site({ host: "www.111motorcars.com", slug: "111-motorcars", event: "111 Motorcars", stock: digits,
    current: "https://www.111motorcars.com/sitemap-vehicle.xml.gz",
    flow: { path: /^\/vehicle-details\/[a-z0-9-]*-id-(\d+)\/?$/i, slash: false, usDealer: true } }),
  cascio_motors: site({ host: "www.casciomotors.com", slug: "casciomotors", event: "Cascio Motors", stock: digits, requestEveryMs: 10_000, pagesPerPoll: 3,
    current: "https://www.casciomotors.com/sitemap-vehicle.xml.gz",
    flow: { path: /^\/vehicle-details\/[a-z0-9-]*-id-(\d+)\/?$/i, slash: false, usDealer: true, priceLine: /^(\$\d{1,3}(?:,\d{3})+)$/ } }),
  // Overfuel. The address ends in the VIN.
  city_of_cars: site({ host: "www.cityofcars.com", slug: "city-of-cars", event: "City of Cars", stock: /^[A-HJ-NPR-Z0-9]{5,17}$/i,
    current: "https://www.cityofcars.com/sitemap_inventory.xml",
    flow: { path: /^\/inventory\/[a-z0-9.-]+-([A-HJ-NPR-Z0-9]{5,17})\/?$/i, slash: false, usDealer: true } }),
  // All Auto Network. The plain page leaves its table empty and prints the car, price, stock number or "(Sold)" in the title.
  // Its sitemap opens with the 196 cars for sale in number order, then starts again at 1 with 3,200 sold ones (2027-01-02).
  garage_kept_motors: site({ host: "www.garagekeptmotors.com", slug: "garage-kept-motors", event: "Garage Kept Motors", stock: digits, forSaleFirst: true,
    flow: { path: /^\/used-vehicle-[a-z0-9-]+-c-(\d+)\/?$/i, slash: true, usDealer: true, title: /^used\s+(.+?)\s+for sale\b/i, live: /for sale \(\$[\d,]+\)/i } }),
  // The same provider. Its sitemap keeps some 400 pages, most of them sold, and the title says which.
  autosport_designs: site({ host: "www.autosportdesigns.com", slug: "autosport-designs", event: "Autosport Designs", stock: digits,
    flow: { path: /^\/(?:used|new)-vehicle-[a-z0-9-]+-c-(\d+)\/?$/i, slash: true, usDealer: true, title: /^(?:used|new)\s+(.+?)\s+for sale\b/i, live: /for sale \((?:\$[\d,]+|call for price)\)/i } }),
  // Squarespace. The home page also lists sold cars and motorhomes; only a page whose heading prices the car is for sale.
  motor_vault: site({ host: "www.motorvault.com", slug: "motor-vault", event: "Motor Vault", stock: /^(?:19|20)\d{2}-[a-z0-9/-]+$/i,
    flow: { path: /^\/((?:19|20)\d{2}-[a-z0-9-]+(?:\/[a-z0-9-]+)?)\/?$/i, slash: false, usDealer: true, title: /^(.+?)\s+—\s+MOTORVAULT$/i, labelsFrom: /^vehicle specifications$/i, ends: /^(?:factory options|exterior$|contact motorvault)/i,
      live: /^(?:19|20)\d{2}\s.+\s[-–]\s*(?:\$[\d,.]+k?|poa)$/i, priceLine: /^(?:19|20)\d{2}\s.+\s[-–]\s*(\$[\d,.]+k?|sold)$/i } }),
  // Its terms bar copying its content, so its words and photos stay there.
  blue_chip_fleet: site({ host: "www.bluechipfleet.com", slug: "blue-chip-fleet", event: "Blue Chip Fleet", stock: slug,
    flow: { path: /^\/inventory\/(v-[a-z0-9-]+)\/?$/i, slash: false, usDealer: true, factsOnly: true, live: /^(?:\$[\d,]+|inquire for price)/i } }),
  // AutoManager. robots.txt asks for thirty seconds between requests.
  motorcars_international: site({ host: "www.motorcars-intl.com", slug: "motorcars-international", event: "Motorcars International", stock: /^[0-9a-f]{32}$/, requestEveryMs: 30_000, pagesPerPoll: 1,
    flow: { path: /^\/vehicle-details\/[a-z0-9-]*-([0-9a-f]{32})\/?$/, slash: false, usDealer: true, live: /^(?:(?:internet|showroom) price|please call for (?:our )?price)/i, photos: /automanager/ } }),
  // DealerCenter.
  the_shop_clubs: site({ host: "autogroup.theshopclubs.com", slug: "the-shop-clubs", event: "The Shop Clubs", stock: slug,
    current: "https://autogroup.theshopclubs.com/inventory_usedcars-sitemap.xml",
    flow: { path: /^\/inventory\/[a-z0-9-]+\/[a-z0-9-]+\/([a-z0-9]+)\/?$/i, slash: true, usDealer: true, photos: /dealercenter\.net/ } }),
  // A sold car moves to /sold/, and the one inventory page holds only current ones.
  fantasy_junction: site({ host: "fantasyjunction.com", slug: "fantasy-junction", event: "Fantasy Junction", stock: slug, requestEveryMs: 10_000, pagesPerPoll: 3,
    current: "https://fantasyjunction.com/inventory/",
    flow: { path: /^\/inventory\/((?:18|19|20)\d{2}-[a-z0-9-]+)\/?$/i, slash: false, usDealer: true, title: /^(.+?)\s+\|\s+Fantasy Junction/i, priceLine: /^(\$[\d,]+)$/, photos: /fantasy-car-photos/ } }),
  // A sold car moves to /cars-sold/. No prices are shown.
  mohr_imports: site({ host: "www.mohrimports.com", slug: "mohr-imports", event: "Mohr Imports", stock: digits,
    flow: { path: /^\/for-sale\/[a-z0-9-]+\/[a-z0-9-]+\/(\d+)\.html$/i, slash: false, usDealer: true, live: /^offered at/i, photos: /\/thumb_cache\/725x475\// } }),
  grand_prix_classics: site({ host: "grandprixclassics.com", slug: "grand-prix-classics", event: "Grand Prix Classics", stock: slug,
    current: "https://grandprixclassics.com/inventory/cars",
    flow: { path: /^\/vehicle\/([a-z0-9-]+)\/?$/i, slash: false, usDealer: true, photos: /\/64c03f315f72ae2327890476\// } }),
  // Cars on Bring a Trailer sit in the same list; those are read there.
  wob_cars: site({ host: "wobcars.com", slug: "wob", event: "Wob", stock: slug,
    current: "https://wobcars.com/our-inventory/",
    flow: { path: /^\/product\/([a-z0-9-]+)\/?$/i, slash: true, usDealer: true, ends: /^(?:have a question\?|submit an offer or request a price|other vehicles in our inventory|more live auctions)$/i,
      photos: /\/wp-content\/uploads\/20\d{2}\/\d{2}\/[^/]+\.jpe?g$/i } }),
  // The price stands in the name line: "2017 Jeep Grand Cherokee - $18000", "$ SOLD" once sold.
  hartek: site({ host: "hartek.org", slug: "hartek", event: "Hartek", stock: slug,
    current: "https://hartek.org/inventory",
    flow: { path: /^\/((?:19|20)\d{2}-[a-z0-9-]+)\/?$/i, slash: false, usDealer: true } }),
  griots_motors: site({ host: "www.griotsmotors.com", slug: "griots-motors", event: "Griots Motors", stock: slug,
    flow: { path: /^\/inventory-cars\/([a-z0-9-]+)\/?$/i, slash: true, usDealer: true, live: /^(?:active|available)$/i, photos: /\/wp-content\/uploads\/20\d{2}\/\d{2}\/[^/]+(?<!-208x104)\.(?:png|jpe?g|webp)$/i } }),
  // Sellers everywhere post here and the page converts their price, so only a car in the US keeps a dollar price.
  jamesedition: site({ host: "www.jamesedition.com", slug: "jamesedition", event: "jamesedition", stock: digits, species: "aggregator" as const, preferredFirst: true,
    flow: { path: /^\/cars\/[a-z0-9-]+\/[a-z0-9-]+\/[a-z0-9-]*for-sale-(\d+)\/?$/i, slash: false, labelsFrom: /^car details$/i, ends: /^(?:for sale by|you might also like)$/i,
      live: /^ask a question$/i, photos: /^https:\/\/img\.jamesedition\.com\/listing_images\// } }),
};
