// Invented files for the tests of mode "place": no photograph and no real place. Not part of the function.
const enc = new TextEncoder();
export const cat = (...xs: (Uint8Array | string | number[])[]) => {
  const parts = xs.map((x) => typeof x === "string" ? Uint8Array.from(x, (c) => c.charCodeAt(0)) : Uint8Array.from(x));
  const out = new Uint8Array(parts.reduce((n, x) => n + x.length, 0));
  let p = 0;
  for (const x of parts) { out.set(x, p); p += x.length; }
  return out;
};

type Entry = [tag: number, type: number, value: string | number | number[] | Uint8Array | Entry[]];
/** A TIFF block. A text is ASCII, a number a LONG, a list RATIONALs over 100, entries a directory of its own. */
export function tiff(little: boolean, ifd0: Entry[], tail: Uint8Array = new Uint8Array()): Uint8Array {
  const out = new Uint8Array(4096), v = new DataView(out.buffer);
  let free = 8;
  out.set(enc.encode(little ? "II" : "MM")); v.setUint16(2, 42, little);
  const write = (entries: Entry[]): number => {
    const at = free;
    free += 2 + 12 * entries.length + 4;
    v.setUint16(at, entries.length, little);
    entries.forEach(([tag, type, value], i) => {
      const e = at + 2 + 12 * i;
      v.setUint16(e, tag, little); v.setUint16(e + 2, type, little);
      if (typeof value === "number") { v.setUint32(e + 4, 1, little); v.setUint32(e + 8, value, little); return; }
      if (Array.isArray(value) && Array.isArray(value[0])) { v.setUint32(e + 4, 1, little); v.setUint32(e + 8, write(value as Entry[]), little); return; }
      let bytes: Uint8Array;
      if (Array.isArray(value)) {
        bytes = new Uint8Array(8 * value.length); const d = new DataView(bytes.buffer);
        (value as number[]).forEach((x, k) => { d.setUint32(8 * k, Math.round(x * 100), little); d.setUint32(8 * k + 4, 100, little); });
      } else bytes = typeof value === "string" ? enc.encode(value + "\0") : value as Uint8Array;
      v.setUint32(e + 4, Array.isArray(value) ? value.length : bytes.length, little);
      if (bytes.length <= 4) out.set(bytes, e + 8);
      else { v.setUint32(e + 8, free, little); out.set(bytes, free); free += bytes.length + (bytes.length & 1); }
    });
    return at;
  };
  v.setUint32(4, write(ifd0), little);
  out.set(tail, free);
  return out.subarray(0, free + tail.length);
}
// 12 degrees 30 minutes north, 45 degrees 15 minutes 36 seconds west: open sea.
export const gps = (n = "N", w = "W"): Entry => [0x8825, 4, [
  [1, 2, n], [2, 5, [12, 30, 0]], [3, 2, w], [4, 5, [45, 15, 36]], [6, 5, [7]], [29, 2, "2020:01:02"]]];
export const exif: Entry = [0x8769, 4, [[0x9003, 2, "2020:01:02 03:04:05"]]];
export const camera: Entry[] = [[0x010f, 2, "Invented"], [0x0110, 2, "Camera One"]];
export const segment = (marker: number, body: Uint8Array) => cat([0xff, marker, (body.length + 2) >> 8, (body.length + 2) & 255], body);
export const PICTURE = cat([0xff, 0xda, 0, 8, 1, 1, 0, 0, 63, 0], Uint8Array.from({ length: 900 }, (_, i) => (i * 37) % 251), [0xff, 0xd9]);
export const jpeg = (...segments: Uint8Array[]) => cat([0xff, 0xd8], ...segments, PICTURE);
export const app1 = (t: Uint8Array) => segment(0xe1, cat("Exif\0\0", t));
const box = (type: string, body: Uint8Array) => cat([(body.length + 8) >> 24, ((body.length + 8) >> 16) & 255, ((body.length + 8) >> 8) & 255, (body.length + 8) & 255], type, body);
export function heic(t: Uint8Array): Uint8Array {
  const ftyp = box("ftyp", cat("heic\0\0\0\0mif1heic"));
  const iinf = box("iinf", cat([0, 0, 0, 0, 0, 1], box("infe", cat([2, 0, 0, 0, 0, 1, 0, 0], "Exif\0"))));
  const iloc = (off: number) => box("iloc", cat([0, 0, 0, 0, 0x44, 0, 0, 1, 0, 1, 0, 0, 0, 1, off >>> 24, (off >> 16) & 255, (off >> 8) & 255, off & 255, 0, 0, 0, 0]));
  const meta = (off: number) => box("meta", cat([0, 0, 0, 0], iinf, iloc(off)));
  const at = ftyp.length + meta(0).length + 8;
  return cat(ftyp, meta(at), box("mdat", cat([0, 0, 0, 0], t, PICTURE)));   // no "Exif\0\0" before the block: only iloc leads to it
}
