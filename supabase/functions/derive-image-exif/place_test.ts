import { readCamera } from "./camera.ts";
import { find, headSaysNone, putBack, readPlace, takeOut } from "./place.ts";
import { app1, camera, cat, exif, gps, heic, jpeg, PICTURE, segment, tiff } from "./place_fixtures.ts";

const enc = new TextEncoder();
function ok(cond: unknown, msg: string) { if (!cond) throw new Error(msg); }
function same(a: Uint8Array, b: Uint8Array) { return a.length === b.length && a.every((v, i) => v === b[i]); }
/** Takes the place out and holds the promises: same length, only the cuts changed, nothing left, and the way back. */
function clean(b: Uint8Array): Uint8Array {
  const before = b.slice(), read = readPlace(b);
  ok(!read.refused, `refused: ${read.refused}`);
  ok(read.cuts.length > 0 && takeOut(b, read), "taken out");
  const inside = new Set(read.cuts.flatMap((c) => Array.from(c.was, (_, i) => c.at + i)));
  ok(b.length === before.length && b.every((v, i) => v === before[i] || inside.has(i)), "nothing outside the cuts changed");
  ok(find(b, PICTURE) === find(before, PICTURE), "the picture stands where it stood");
  const again = readPlace(b);
  ok(!again.cuts.length && !again.refused && again.latitude === null, "a second reading finds no place");
  const back = b.slice();
  putBack(back, read.cuts);
  ok(same(back, before), "the way back gives the original, bit for bit");
  return b;
}

for (const little of [true, false]) {
  for (const [name, wrap] of [["jpeg", (t: Uint8Array) => jpeg(app1(t))], ["heic", heic]] as const) {
    Deno.test(`${name}, ${little ? "little" : "big"} endian: the place goes, the camera and the clock stay`, () => {
      const b = wrap(tiff(little, [...camera, exif, gps()])), read = readPlace(b);
      ok(read.latitude === 12.5 && Math.abs(read.longitude! + 45.26) < 1e-9, `read ${read.latitude} ${read.longitude}`);
      const c = readCamera(clean(b));
      ok(c?.fields.Make === "Invented" && c.fields.Model === "Camera One" && c.dateTimeOriginal === "2020:01:02 03:04:05", "camera fields stay");
    });
  }
}

Deno.test("a whole TIFF (DNG): the tags behind the pointer stay in order, with their values", () => {
  const b = clean(tiff(true, [...camera, gps(), [0xc612, 1, Uint8Array.of(1, 4, 0, 0)], [0xc614, 2, "Invented Raw"]], PICTURE));
  const v = new DataView(b.buffer, b.byteOffset), at = v.getUint32(4, true), n = v.getUint16(at, true);
  const tags = Array.from({ length: n }, (_, i) => v.getUint16(at + 2 + 12 * i, true));
  ok(n === 5 && tags.join() === [0x010f, 0x0110, 0xc612, 0xc614, 0xea1c].join(), `tags ${tags}`);
  ok(find(b, enc.encode("Invented Raw")) > 0, "a value behind it stays");
});

Deno.test("south and east; without a side nothing is claimed for the row, and the bytes still go", () => {
  const s = readPlace(jpeg(app1(tiff(false, [gps("S", "E")]))));
  ok(s.latitude === -12.5 && s.longitude! > 45, "signs");
  const b = jpeg(app1(tiff(false, [gps("?", "W")]))), read = readPlace(b);
  ok(read.latitude === null && read.longitude === null && read.cuts.length > 0, "no side, no claim");
  clean(b);
});

Deno.test("xmp: place attributes and everything inside a place element, nothing else", () => {
  const packet = `<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="r"><rdf:Description rdf:about="" photoshop:City="Nowhere" exif:GPSLatitude='12,30N' xmp:Rating="4">` +
    `<dc:title>City of glass</dc:title><Iptc4xmpExt:LocationShown><rdf:Bag><rdf:li rdf:parseType="Resource"><Iptc4xmpExt:Sublocation>Pier 0</Iptc4xmpExt:Sublocation>` +
    `<Iptc4xmpExt:CountryName>Atlantis</Iptc4xmpExt:CountryName></rdf:li></rdf:Bag></Iptc4xmpExt:LocationShown><photoshop:State>Void</photoshop:State></rdf:Description></rdf:RDF></x:xmpmeta>`;
  const text = new TextDecoder().decode(clean(jpeg(segment(0xe1, cat("http://ns.adobe.com/xap/1.0/\0", packet)))));
  for (const gone of ["Nowhere", "12,30N", "Pier 0", "Atlantis", "Void"]) ok(!text.includes(gone), `${gone} is still there`);
  for (const kept of ["City of glass", `xmp:Rating="4"`, `rdf:parseType="Resource"`, `photoshop:City="       "`]) ok(text.includes(kept), `${kept} is gone`);
});

Deno.test("iptc in a photoshop segment: city and country go, the headline stays", () => {
  const set = (id: number, s: string) => cat([0x1c, 2, id, 0, s.length], s);
  const iim = cat(set(105, "A headline"), set(90, "Nowhere"), set(101, "Atlantis"), set(120, "A caption!"));
  const b = clean(jpeg(segment(0xed, cat("Photoshop 3.0\0", "8BIM", [4, 4, 0, 0, 0, 0, 0, iim.length], iim, iim.length & 1 ? [0] : []))));
  ok(find(b, enc.encode("Nowhere")) < 0 && find(b, enc.encode("Atlantis")) < 0, "place words");
  ok(find(b, enc.encode("A headline")) > 0 && find(b, enc.encode("A caption!")) > 0, "other words stay");
});

Deno.test("a second Exif block behind the picture, and a WebP block without its prefix", () => {
  const b = cat(jpeg(app1(tiff(true, camera))), jpeg(app1(tiff(false, [gps()]))));
  ok(readPlace(b).latitude === 12.5, "the second block is found");
  clean(b);
  const t = tiff(true, [gps()]), chunk = cat("EXIF", [t.length & 255, t.length >> 8, 0, 0], t);
  clean(cat("RIFF", [0, 0, 0, 0], "WEBP", chunk, PICTURE));
});

Deno.test("what is not followed in full is refused and left as it was", () => {
  const shared = tiff(true, [...camera, gps()]);
  // the camera's name now points into the longitude
  const v = new DataView(shared.buffer, shared.byteOffset), lon = find(shared, cat([0x94, 0x11, 0, 0, 100, 0, 0, 0]));
  v.setUint32(8 + 2 + 8, lon, true);
  const cases: [string, Uint8Array][] = [
    ["values shared with another tag", jpeg(app1(shared))],
    ["a directory that runs out of its segment", jpeg(segment(0xe1, cat("Exif\0\0", tiff(true, [gps()]).subarray(0, 60))))],
    ["xmp that never closes", jpeg(segment(0xe1, cat("http://ns.adobe.com/xap/1.0/\0", `<rdf:RDF><photoshop:City>Nowhere</rdf:RDF>`)))],
    ["png, whose blocks carry a checksum", cat("\x89PNG\r\n\x1a\n", [0, 0, tiff(true, [gps()]).length >> 8, tiff(true, [gps()]).length & 255], "eXIf", tiff(true, [gps()]), [0, 0, 0, 0])],
    ["a video attached to the picture", cat(jpeg(app1(tiff(true, camera))), "\0\0\0\x20\xa9xyz", [0, 18, 0, 0], "+12.5000-045.2600/")],
  ];
  for (const [name, b] of cases) {
    const before = b.slice(), read = readPlace(b);
    ok(read.refused, `${name}: not refused`);
    ok(!takeOut(b, read) && same(b, before), `${name}: changed`);
  }
});

Deno.test("coordinates that also stand outside every known block stop it, and the file is as it was", () => {
  const t = tiff(false, [gps()]), read0 = readPlace(jpeg(app1(t)));
  const b = cat(jpeg(app1(t)), read0.coordinates[0]), before = b.slice();
  ok(!takeOut(b, readPlace(b)) && same(b, before), "left as it was");
});

Deno.test("the head alone settles only a JPEG that names no place, with nothing after it", () => {
  const none = jpeg(app1(tiff(true, camera)));
  ok(headSaysNone(none.subarray(0, none.length - 500)), "camera only");
  ok(!headSaysNone(jpeg(app1(tiff(true, [gps()])))), "a place");
  ok(!headSaysNone(jpeg(app1(tiff(true, camera)), segment(0xe2, cat("MPF\0", [0, 0, 0, 0])))), "a second picture is attached");
  ok(!headSaysNone(none.subarray(0, 60)), "the picture has not begun");
  ok(!headSaysNone(heic(tiff(true, camera))), "not a JPEG");
});
