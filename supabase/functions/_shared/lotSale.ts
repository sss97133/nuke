// The sale columns one auction lot may write onto a car that already exists. Price, day and status always come from the
// same lot: together or not at all. The lot keeps its own result on its episode (vehicle_events / auction_events) either way.
export interface CarSale {
  sale_price?: number | string | null;
  sale_date?: string | null;
  sale_status?: string | null;
  provenance_metadata?: unknown;
}
export interface LotSale {
  sold: boolean;
  amount: number | null; // the sold amount as the importer writes it to sale_price; null when it may not (a dollar-only importer, another currency)
  day: string | null; // the day this lot sold
  status: string; // the sale_status this lot says
  sameLot: boolean; // the car's own page is this lot
}
const SAME_SALE_DAYS = 3; // houses date one sale by the session, the hammer or the UTC day

const dayOf = (d: string | null | undefined) => (/^\d{4}-\d{2}-\d{2}/.test(d ?? "") ? Date.parse(d!.slice(0, 10)) / 86_400_000 : null);

export function hasCitedPrice(meta: unknown): boolean {
  const list = (meta as { sale_provenance_corrections?: unknown } | null)?.sale_provenance_corrections;
  // a cited currency cites its amount too: the source prints both
  return Array.isArray(list) && list.some((c) => c?.field === "sale_price" || (c?.field === "sale_price_currency" && c.corrected != null));
}

export function lotSaleForCar(car: CarSale | null | undefined, lot: LotSale): Record<string, unknown> {
  if (!car) return {}; // the car could not be read: nothing is known about its sale
  const holdsSale = Number(car.sale_price) > 0 || car.sale_status === "sold";
  if (!lot.sold) return holdsSale ? {} : { sale_status: lot.status };
  const lotDay = dayOf(lot.day);
  if (!(Number(lot.amount) > 0) || lotDay === null) return {};
  const all = { sale_price: lot.amount, sale_date: lot.day!.slice(0, 10), sale_status: "sold" };
  const cited = hasCitedPrice(car.provenance_metadata);
  if (!holdsSale) return cited ? {} : all; // a citation took a sale off this car: the carry job weighs it, not a re-read
  const carDay = dayOf(car.sale_date);
  if (carDay !== null && lotDay - carDay > SAME_SALE_DAYS) return all; // a newer sale
  const sameSale = carDay === null ? lot.sameLot : Math.abs(lotDay - carDay) <= SAME_SALE_DAYS;
  return sameSale && !cited ? all : {};
}
