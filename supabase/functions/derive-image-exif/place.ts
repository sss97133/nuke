// The place a photo file names, and the same file without it.
//
// Where a photo was taken belongs on the person's own row, not in the file that is served. This finds the bytes that
// say where and blanks them where they stand. The length never changes, so every other offset in the file stays true
// and the picture data is not touched; writing the old bytes back gives the old file, bit for bit.
//
// Read: the GPS block of every Exif block in the file (JPEG, HEIC, WebP, TIFF and DNG), and the place words of XMP and
// IPTC. A layout this does not fully follow is refused and the file left alone, never guessed at. Pure functions over
// bytes: no network, no model, no credential.

import { heicExifOffset } from "./camera.ts";

export interface Cut {
  at: number;
  was: Uint8Array;
  now: Uint8Array;
}

export interface PlaceRead {
  cuts: Cut[];
  /** Where the camera says it was, for a row that has no place yet. Null when the file does not say it in full. */
  latitude: number | null;
  longitude: number | null;
  /** The coordinate bytes as they stood. None may be left anywhere in the finished file. */
  coordinates: Uint8Array[];
  refused: string | null;
}

const T_GPS = 0x8825, T_EXIF = 0x8769, T_INTEROP = 0xa005, T_SUB_IFDS = 0x014a, T_IPTC = 0x83bb, T_PHOTOSHOP = 0x8649;
const T_PADDING = 0xea1c;
const TYPE_BYTES = [0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4];
/** IPTC record 2: content location code and name, city, sublocation, province or state, country code, country name. */
const IPTC_PLACE = new Set([26, 27, 90, 92, 95, 100, 101]);
const XMP_PLACE = /^(gps.*|lat|long?|latitude|longitude|city|sublocation|location.*|state|province.*|country.*|worldregion)$/i;
const LATIN1 = new TextDecoder("latin1");

const ascii = (s: string) => Uint8Array.from(s, (c) => c.charCodeAt(0));
const EXIF = ascii("Exif\0\0"), PHOTOSHOP = ascii("Photoshop 3.0\0"), RDF = ascii("<rdf:RDF"), RDF_END = ascii("</rdf:RDF>");
const VIDEO_PLACE = [ascii("\xa9xyz"), ascii("com.apple.quicktime.location.ISO6709")];
const be16 = (b: Uint8Array, o: number) => (b[o] << 8) | b[o + 1];
const be32 = (b: Uint8Array, o: number) => ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) >>> 0;
const word = (b: Uint8Array, o: number) => String.fromCharCode(b[o], b[o + 1], b[o + 2], b[o + 3]);
const isTiff = (b: Uint8Array, o: number) => o >= 0 && o + 8 <= b.length && ["II*\0", "MM\0*"].includes(word(b, o));

/** First place at or after `from` where `what` stands. Steps on its first byte that is not zero: zeros are common. */
export function find(b: Uint8Array, what: Uint8Array, from = 0): number {
  const k = Math.max(what.findIndex((v) => v !== 0), 0);
  for (let i = b.indexOf(what[k], from + k); i >= 0; i = b.indexOf(what[k], i + 1)) {
    const at = i - k;
    if (at + what.length > b.length) return -1;
    let j = 0;
    while (j < what.length && b[at + j] === what[j]) j++;
    if (j === what.length) return at;
  }
  return -1;
}

export function readPlace(b: Uint8Array): PlaceRead {
  const out: PlaceRead = { cuts: [], latitude: null, longitude: null, coordinates: [], refused: null };
  const refuse = (why: string) => { out.refused ??= why; };
  const cut = (from: number, to: number, fill: number) => {
    const was = b.slice(from, to);
    if (was.some((v) => v !== fill)) out.cuts.push({ at: from, was, now: new Uint8Array(to - from).fill(fill) });
  };

  const iptc = (from: number, to: number) => {
    let p = from;
    while (p + 5 <= to && b[p] === 0x1c) {
      const size = be16(b, p + 3);
      if (size > 0x7fff || p + 5 + size > to) return refuse("iptc");
      if (b[p + 1] === 2 && IPTC_PLACE.has(b[p + 2])) cut(p + 5, p + 5 + size, 0x20);
      p += 5 + size;
    }
  };
  const photoshop = (from: number, to: number) => {
    let p = from;
    while (p + 12 <= to && word(b, p) === "8BIM") {
      const id = be16(b, p + 4), name = b[p + 6] + 1, sizeAt = p + 6 + name + (name & 1), size = be32(b, sizeAt);
      if (sizeAt + 4 + size > to) return refuse("photoshop");
      if (id === 0x0404) iptc(sizeAt + 4, sizeAt + 4 + size);
      p = sizeAt + 4 + size + (size & 1);
    }
  };

  /** One Exif block (or a whole TIFF or DNG file): follow every directory, take out each GPS directory it names. */
  const tiff = (at: number, end: number) => {
    const v = new DataView(b.buffer, b.byteOffset, b.byteLength), little = b[at] === 0x49;
    const u16 = (o: number) => v.getUint16(o, little), u32 = (o: number) => v.getUint32(o, little);
    const kept: [number, number][] = [], gone: [number, number][] = [], seen = new Set<number>();
    const todo = [{ off: u32(at + 4), chain: true }];
    const directory = (off: number) => {
      const from = at + off, n = from + 2 <= end ? u16(from) : -1;
      if (n < 0 || n > 1024 || from + 2 + 12 * n > end) return null;
      return { from, to: from + 2 + 12 * n, tags: Array.from({ length: n }, (_, i) => {
        const e = from + 2 + 12 * i, bytes = (TYPE_BYTES[u16(e + 2)] ?? 0) * u32(e + 4);
        return { e, tag: u16(e), bytes, value: bytes > 4 ? at + u32(e + 8) : e + 8 };
      }) };
    };
    while (todo.length) {
      const { off, chain } = todo.pop()!;
      if (!off || seen.has(off)) continue;
      seen.add(off);
      const dir = directory(off);
      if (!dir) return refuse("exif directory");
      kept.push([dir.from, dir.to]);
      for (const { e, tag, bytes, value } of dir.tags) {
        if (tag === T_GPS) {
          const gps = directory(u32(e + 8));
          if (!gps || gps.tags.some((t) => t.bytes > 4 && t.value + t.bytes > end)) return refuse("gps directory");
          gone.push([gps.from, gps.to], ...gps.tags.filter((t) => t.bytes > 4).map((t): [number, number] => [t.value, t.value + t.bytes]));
          const [lat, lon] = [2, 4].map((id) => {
            const ref = gps.tags.find((t) => t.tag === id - 1), num = gps.tags.find((t) => t.tag === id && t.bytes === 24);
            if (!num) return null;
            const raw = b.slice(num.value, num.value + 24);
            if (raw.some((x) => x !== 0)) out.coordinates.push(raw);
            const part = (i: number) => u32(num.value + 8 * i) / (u32(num.value + 8 * i + 4) || NaN);
            const degrees = part(0) + part(1) / 60 + part(2) / 3600;
            const side = ref ? "NSEW".indexOf(String.fromCharCode(b[ref.value])) : -1;
            return side < 0 || !(degrees <= (id === 2 ? 90 : 180)) ? null : side % 2 ? -degrees : degrees;
          });
          if (lat != null && lon != null && (lat || lon)) { out.latitude ??= lat; out.longitude ??= lon; }
          // The pointer goes too. Its slot becomes an empty Padding tag, in the order the format asks for.
          const rest = dir.tags.filter((t) => t.e > e), slot = rest.findIndex((t) => t.tag > T_PADDING);
          const now = new Uint8Array(dir.to - e), empty = new DataView(new ArrayBuffer(12));
          empty.setUint16(0, T_PADDING, little); empty.setUint16(2, 7, little); empty.setUint32(4, 4, little);
          const lines = rest.map((t) => b.slice(t.e, t.e + 12));
          lines.splice(slot < 0 ? lines.length : slot, 0, new Uint8Array(empty.buffer));
          lines.forEach((line, i) => now.set(line, 12 * i));
          out.cuts.push({ at: e, was: b.slice(e, dir.to), now });
        } else {
          if (bytes > 4) kept.push([value, value + bytes]);
          if (tag === T_EXIF || tag === T_INTEROP) todo.push({ off: u32(e + 8), chain: false });
          else if (tag === T_SUB_IFDS && bytes >= 4 && value + bytes <= end) {
            for (let i = 0; i < bytes; i += 4) todo.push({ off: u32(value + i), chain: false });
          } else if (tag === T_IPTC && value + bytes <= end) iptc(value, value + bytes);
          else if (tag === T_PHOTOSHOP && value + bytes <= end) photoshop(value, value + bytes);
        }
      }
      if (chain && dir.to + 4 <= end) todo.push({ off: u32(dir.to), chain: true });
    }
    if (gone.some(([a, z]) => kept.some(([x, y]) => a < y && x < z))) return refuse("gps values shared with other tags");
    for (const [a, z] of gone) cut(a, z, 0);
  };

  /** One XMP packet: blank the value of every place attribute, and all text inside every place element. */
  const xmp = (from: number, to: number) => {
    const s = LATIN1.decode(b.subarray(from, to)), open: boolean[] = [];
    const blank = (i: number, j: number) => { if (s.slice(i, j).trim()) cut(from + i, from + j, 0x20); };
    let last = 0;
    for (const m of s.matchAll(/<(\/?)([\w.-]+:)?([\w.-]+)((?:\s+[\w.:-]+\s*=\s*(?:"[^"]*"|'[^']*'))*)\s*(\/?)>/g)) {
      const inside = open.at(-1) ?? false;
      if (inside && s.slice(last, m.index).includes("<")) return refuse("xmp");
      if (inside) blank(last, m.index);
      last = m.index + m[0].length;
      if (m[1]) { open.pop(); continue; }
      const place = inside || XMP_PLACE.test(m[3]), attributes = m.index + 1 + (m[2] ?? "").length + m[3].length;
      for (const a of m[4].matchAll(/([\w.-]+:)?([\w.-]+)\s*=\s*("[^"]*"|'[^']*')/g)) {
        if (["xmlns:", "rdf:", "xml:"].includes(a[1] ?? "") || a[2] === "xmlns") continue;
        const end = attributes + a.index + a[0].length;
        if (place || XMP_PLACE.test(a[2])) blank(end - a[3].length + 1, end - 1);
      }
      if (!m[5]) open.push(place);
    }
    if (open.length) refuse("xmp");
  };

  const blocks = new Map<number, number>();
  /** The end of the JPEG segment whose contents start at p, or the end of the file. */
  const segment = (p: number, marker: number) => b[p - 4] === 0xff && b[p - 3] === marker ? Math.min(p - 2 + be16(b, p - 2), b.length) : b.length;
  for (let p = find(b, EXIF); p >= 0; p = find(b, EXIF, p + 6)) if (isTiff(b, p + 6)) blocks.set(p + 6, segment(p, 0xe1));
  if (isTiff(b, 0)) blocks.set(0, b.length);
  const heic = heicExifOffset(b);
  if (heic != null && isTiff(b, heic)) blocks.set(heic, b.length);
  if (word(b, 0) === "RIFF" && word(b, 8) === "WEBP") {
    for (let p = 12, n = 0; p + 8 <= b.length; p += 8 + n + (n & 1)) {
      n = new DataView(b.buffer, b.byteOffset + p + 4, 4).getUint32(0, true);
      if (word(b, p) === "EXIF" && isTiff(b, p + 8)) blocks.set(p + 8, Math.min(p + 8 + n, b.length));
    }
  }
  const png = word(b, 0) === "\x89PNG";
  for (let p = 8, n = 0; png && p + 12 <= b.length; p += 12 + n) {
    n = be32(b, p);
    if (word(b, p + 4) === "eXIf" && isTiff(b, p + 8)) blocks.set(p + 8, Math.min(p + 8 + n, b.length));
  }
  for (const [at, end] of blocks) tiff(at, end);
  for (let p = find(b, PHOTOSHOP); p >= 0; p = find(b, PHOTOSHOP, p + 14)) photoshop(p + 14, segment(p, 0xed));
  for (let p = find(b, RDF); p >= 0; p = find(b, RDF, p + 8)) {
    const end = find(b, RDF_END, p);
    if (end < 0) { refuse("xmp"); break; }
    xmp(p, end + RDF_END.length);
  }
  if (VIDEO_PLACE.some((mark) => find(b, mark) >= 0)) refuse("video inside");
  if (png && out.cuts.length) refuse("png");   // each PNG block carries a checksum this does not rewrite
  return out;
}

/** For the head of a JPEG alone: true when it already holds every block that could name a place, and none does. The picture
 *  data has begun, so no further block follows, and no second picture is attached. Any other file has to be read whole. */
export function headSaysNone(b: Uint8Array): boolean {
  if (b[0] !== 0xff || b[1] !== 0xd8) return false;
  let p = 2;
  while (p + 4 <= b.length && b[p] === 0xff && b[p + 1] !== 0xda) {
    if (b[p + 1] === 0xe2 && word(b, p + 4) === "MPF\0") return false;
    p += 2 + be16(b, p + 2);
  }
  if (b[p] !== 0xff || b[p + 1] !== 0xda) return false;
  const read = readPlace(b);
  return !read.cuts.length && !read.refused;
}

/** Puts the blanks in, on `b` itself. True only when no place is left: read again, and none of the coordinate bytes
 *  stands anywhere in the file. Otherwise `b` is as it was. */
export function takeOut(b: Uint8Array, read: PlaceRead): boolean {
  if (read.refused || !read.cuts.length) return false;
  for (const c of read.cuts) b.set(c.now, c.at);
  const again = readPlace(b);
  if (!again.cuts.length && !again.refused && read.coordinates.every((raw) => find(b, raw) < 0)) return true;
  putBack(b, read.cuts);
  return false;
}

/** Writes the old bytes back on `b` itself. */
export function putBack(b: Uint8Array, cuts: { at: number; was: Uint8Array }[]): void {
  for (const c of [...cuts].reverse()) b.set(c.was, c.at);
}
