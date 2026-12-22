// Read only the original ended-auction frame emitted by cab-api-sync:v2.
// Callers independently check the expected native auction and vehicle.
export async function readCabApiFrame(s: {
  listing_url: string; metadata: { auction_id?: string; extractor?: string };
  html: string; html_sha256: string;
}) {
  const url = s.listing_url;
  const id = url?.match(/^https:\/\/carsandbids\.com\/auctions\/([a-zA-Z0-9]+)\/[^/?#]+$/)?.[1];
  if (!id || s.metadata?.auction_id !== id || s.metadata?.extractor !== "cab-api-sync:v2" || !s.html) {
    throw new Error("Archive source mismatch");
  }
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s.html)));
  const sha = Array.from(digest, b => b.toString(16).padStart(2, "0")).join("");
  const prefix = `<!-- cab-v2-api-json:${id} class="bid-bar ended" -->\n<script id="cab-v2-json" type="application/json">`;
  if (s.html_sha256 !== sha || !s.html.startsWith(prefix) || !s.html.endsWith("</script>")) throw new Error("Archive integrity");
  let d;
  try { d = JSON.parse(s.html.slice(prefix.length, -9)).detail; }
  catch { throw new Error("Invalid archive JSON"); }
  return { id, url, sha, d };
}
