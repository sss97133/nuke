import { mecumLotKey, mecumUrlSpellings } from "./lotUrl.ts";

const STORED = [
  "https://www.mecum.com/lots/1139314/1975-ford-f100-pickup",
  "https://www.mecum.com/lots/1139314/1975-ford-f100-pickup/",
  "https://mecum.com/lots/1139314/1975-ford-f100-pickup",
  "https://mecum.com/lots/1139314/1975-ford-f100-pickup/",
  "https://www.mecum.com/lots/1139314/1975-ford-f100-pickup/sitemap.xml",
];

Deno.test("a stored page is found from any spelling of its lot", () => {
  for (const asked of STORED) {
    const spellings = mecumUrlSpellings(asked);
    for (const stored of STORED) if (!spellings.includes(stored)) throw new Error(`${asked} misses ${stored}`);
  }
});

Deno.test("spellings never reach another lot", () => {
  for (const url of STORED) {
    const keys = new Set(mecumUrlSpellings(url).map(mecumLotKey));
    if (keys.size !== 1) throw new Error(`${url} spans ${[...keys].join(", ")}`);
  }
});

Deno.test("a mixed-case lot path also asks for its lowercased spelling", () => {
  const spellings = mecumUrlSpellings("https://www.mecum.com/lots/FL15-204118/1969-chevrolet-camaro/");
  if (!spellings.includes("https://www.mecum.com/lots/fl15-204118/1969-chevrolet-camaro")) throw new Error(spellings.join("\n"));
});

Deno.test("the archived page lookup asks for every spelling", async () => {
  const src = await Deno.readTextFile(new URL("./index.ts", import.meta.url));
  const body = src.slice(src.indexOf("async function fetchAndParse"), src.indexOf("// Step 1: Try direct HTTP fetch"));
  if (!body.includes('.in("listing_url", mecumUrlSpellings(url))')) throw new Error("fetchAndParse looks up one spelling only");
});
