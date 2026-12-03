/**
 * extract-facebook-marketplace/priceLanding.ts — the asking-price landing for a Facebook Marketplace
 * listing whose vehicle now exists, mirroring ingest/craigslistCapture.ts's landAskingPrice.
 *
 * vehicle_price_history is the change log of vehicles.asking_price: a trigger writes a row on every
 * UPDATE of the column, but nothing writes the first reading on INSERT, and the observation writer
 * quarantines a different price instead of applying it. Craigslist's capture closes that gap for its
 * posts; the Facebook path never did — live check 2026-12-02: 23,358 price-history rows carry
 * source='craigslist', exactly 1 carries source='facebook_marketplace' (and that one was written by
 * an external pipeline, not by this function). So here, the same two moves:
 *   - a vehicle this landing just created: log the first reading, with the source, the capture's own
 *     observed_at and the listing URL;
 *   - a vehicle already holding a different price (or none): apply the new price; the trigger logs
 *     the change.
 * A page read is newer than every earlier read of the same listing, so the later reading is the
 * current claim; the earlier ones stay in the observations and the log. Never throws.
 */

export type FacebookPriceLanding = "logged" | "changed" | "unchanged" | "error";

export async function landFacebookAskingPrice(
  supabase: any,
  args: {
    vehicleId: string;
    listingUrl: string;
    price: number;
    observedAt: string;
    facebookId: string | null;
    isNewVehicle: boolean;
  },
): Promise<FacebookPriceLanding> {
  try {
    if (args.isNewVehicle) {
      const { error } = await supabase.from("vehicle_price_history").insert({
        vehicle_id: args.vehicleId, price_type: "asking", value: args.price, source: "facebook_marketplace", as_of: args.observedAt,
        confidence: 80, proof_type: "listing", proof_url: args.listingUrl,
        notes: args.facebookId ? `facebook marketplace item ${args.facebookId}` : null,
      });
      return error ? "error" : "logged";
    }
    const { data, error } = await supabase.from("vehicles").select("asking_price").eq("id", args.vehicleId).maybeSingle();
    if (error || !data) return "error";
    if (data.asking_price !== null && Number(data.asking_price) === args.price) return "unchanged";
    const { error: upErr } = await supabase.from("vehicles").update({ asking_price: args.price, price: Math.round(args.price) })
      .eq("id", args.vehicleId);
    return upErr ? "error" : "changed";
  } catch {
    return "error";
  }
}
