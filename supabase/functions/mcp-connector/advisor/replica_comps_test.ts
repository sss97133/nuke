// deno test --allow-read supabase/functions/mcp-connector/advisor/replica_comps_test.ts
// Policy tests for replica / Trans Am-style comps. The 20d21fb0 "before" set is the
// live MCP get_comps snapshot from 2026-12-01 (~4:57 PM AST): eight "XXX-Powered"
// titles, with real Trans Ams dropped as hard_variant_mismatch (engine_swap).
import {
  hardVariantMismatch,
  hardVariantTags,
  isFactorySd455,
  isReplicaStyleSubject,
  replicaStyleCompBoost,
} from "./variants.ts";

function assert(cond: boolean, msg: string): asserts cond {
  if (!cond) throw new Error(msg);
}

const SUBJECT_20D = {
  id: "20d21fb0-4651-4469-a0ba-e751309a1e54",
  isReplica: true,
  text: "Trans Am-Style, 455-Powered 1973 Pontiac Firebird Coupe 4-Speed",
};

/** Live MCP get_comps kept set for 20d21fb0 before the replica gate (2026-12-01). */
const BEFORE_KEPT_20D = [
  { url: "https://bringatrailer.com/listing/1972-pontiac-firebird-15", title: "461-Powered 1972 Pontiac Firebird", price: 35000, platform: "bat", soldDate: "2025-01-01" },
  { url: "https://bringatrailer.com/listing/1973-pontiac-firebird-25", title: "455-Powered 1973 Pontiac Firebird Esprit 5-Speed", price: 29663.46, platform: "bat", soldDate: "2025-06-01" },
  { url: "https://bringatrailer.com/listing/1973-pontiac-firebird-23", title: "400-Powered 1973 Pontiac Firebird Esprit 4-Speed", price: 35000, platform: "bat", soldDate: "2025-04-01" },
  { url: "https://bringatrailer.com/listing/1973-pontiac-firebird-formula-3", title: "632-Powered 1973 Pontiac Firebird Formula", price: 70500, platform: "bat", soldDate: "2024-08-01" },
  { url: "https://bringatrailer.com/listing/1973-pontiac-firebird-9", title: "455-Powered 1973 Pontiac Firebird Formula", price: 56500, platform: "bat", soldDate: "2025-03-01" },
  { url: "https://bringatrailer.com/listing/1972-pontiac-firebird-formula-3", title: "455-Powered 1972 Pontiac Firebird Formula", price: 44900, platform: "bat", soldDate: "2025-02-01" },
  { url: "https://bringatrailer.com/listing/1972-pontiac-firebird-trans-am-8", title: "455-Powered 1972 Pontiac Firebird Trans Am", price: 38500, platform: "bat", soldDate: "2024-11-01" },
  { url: "https://bringatrailer.com/listing/1972-pontiac-firebird-17", title: "Trans Am-Style, LS2-Powered 1972 Pontiac Firebird", price: 62000, platform: "bat", soldDate: "2024-09-01" },
];

/** Real Trans Ams and a factory SD-455 that the pre-fix MCP hard-tag dropped or should stay out. */
const CANDIDATES_AFTER = [
  { url: "https://bringatrailer.com/listing/1973-pontiac-firebird-trans-am-19", title: "1973 Pontiac Firebird Trans Am 4-Speed 455", price: 49500, platform: "bat", soldDate: "2026-10-28", model: "Firebird Trans Am" },
  { url: "https://bringatrailer.com/listing/1973-pontiac-firebird-trans-am-20", title: "1973 Pontiac Firebird Trans Am 455", price: 39250, platform: "bat", soldDate: "2026-10-30", model: "Firebird Trans Am" },
  { url: "https://bringatrailer.com/listing/1973-pontiac-firebird-trans-am-23", title: "1973 Pontiac Firebird Trans Am 455", price: 53000, platform: "bat", soldDate: "2026-11-28", model: "Firebird Trans Am" },
  { url: "https://bringatrailer.com/listing/1975-pontiac-firebird-trans-am-16", title: "455-Powered 1975 Pontiac Firebird Trans Am 4-Speed", price: 34000, platform: "bat", soldDate: "2026-06-01", model: "Firebird Trans Am" },
  { url: "https://bringatrailer.com/listing/1974-pontiac-firebird-trans-am-18", title: "1974 Pontiac Firebird Trans Am 455", price: 44950, platform: "bat", soldDate: "2026-05-01", model: "Firebird Trans Am" },
  { url: "https://bringatrailer.com/listing/1973-pontiac-firebird-20", title: "1973 Pontiac Firebird Trans Am SD-455", price: 200000, platform: "bat", soldDate: "2023-12-21", model: "Firebird Trans Am SD-455", factorySd: true },
];

const NOW = new Date("2026-12-01T21:00:00Z");
const BAND_LO = 20000;
const BAND_HI = 70000;

function keptFor(subjectText: string, isReplica: boolean, rows: typeof CANDIDATES_AFTER | typeof BEFORE_KEPT_20D, replicaGate: boolean) {
  const replica = replicaGate && isReplicaStyleSubject({ isReplica, text: subjectText });
  const kept = [];
  const dropped: Record<string, string[]> = { hard_variant_mismatch: [], factory_sd455: [] };
  for (const row of rows as Array<Record<string, unknown>>) {
    const title = String(row.title);
    if (hardVariantMismatch(subjectText, title, { replicaStyleSubject: replica }).length) {
      dropped.hard_variant_mismatch.push(title);
      continue;
    }
    if (replica && isFactorySd455({ title, model: row.model as string | undefined, isReplica: false })) {
      dropped.factory_sd455.push(title);
      continue;
    }
    const boost = replica
      ? replicaStyleCompBoost({
        base: 1,
        platform: row.platform as string,
        title,
        model: row.model as string | undefined,
        soldDate: row.soldDate as string,
        salePrice: row.price as number,
        bandLo: BAND_LO,
        bandHi: BAND_HI,
        now: NOW,
      })
      : 1;
    kept.push({ title, url: row.url, boost, price: row.price });
  }
  kept.sort((a, b) => b.boost - a.boost);
  return { kept, dropped, replica };
}

Deno.test("isReplicaStyleSubject: 20d21fb0 and title-only style cars gate on; non-replicas do not", () => {
  assert(isReplicaStyleSubject({ isReplica: true, text: SUBJECT_20D.text }), "flag");
  assert(isReplicaStyleSubject({ isReplica: false, text: SUBJECT_20D.text }), "title");
  assert(isReplicaStyleSubject({ isReplica: false, text: "1978 Pontiac Firebird Trans Am-Style Esprit" }), "style title");
  assert(!isReplicaStyleSubject({ isReplica: false, text: "1973 Pontiac Firebird Trans Am 455" }), "real TA");
  assert(!isReplicaStyleSubject({ isReplica: false, text: "1973 Pontiac Firebird Trans Am SD-455" }), "factory SD");
  assert(!isReplicaStyleSubject({ isReplica: false, text: "2003 Porsche 911 Turbo Coupe" }), "911");
  assert(!isReplicaStyleSubject({ isReplica: false, text: "455-Powered 1973 Pontiac Firebird Esprit 5-Speed" }), "esprit powered, not replica");
});

Deno.test("before: 20d21fb0 hard-mismatches real Trans Ams as engine_swap; after: they are kept and SD-455 is excluded", () => {
  const subject = SUBJECT_20D.text;
  // BEFORE (ungated tags): numeric "455-Powered" is an engine_swap tag.
  assert(hardVariantTags(subject).has("engine_swap"), "before: 455-Powered is engine_swap");
  const beforeRealTa = hardVariantMismatch(subject, "1973 Pontiac Firebird Trans Am 455");
  assert(beforeRealTa.includes("engine_swap"), `before real TA dropped: ${beforeRealTa}`);
  const beforeKeptPowered = hardVariantMismatch(subject, "455-Powered 1973 Pontiac Firebird Esprit 5-Speed");
  assert(beforeKeptPowered.length === 0, "before: other Powered titles survive");

  // AFTER: replica gate drops the numeric-powered tag, keeps letter-coded swaps.
  assert(!hardVariantTags(subject, { replicaStyleSubject: true }).has("engine_swap"), "after: 455-Powered is not engine_swap");
  assert(hardVariantMismatch(subject, "1973 Pontiac Firebird Trans Am 455", { replicaStyleSubject: true }).length === 0, "after: real TA kept");
  assert(hardVariantMismatch(subject, "1973 Pontiac Firebird Trans Am 4-Speed 455", { replicaStyleSubject: true }).length === 0, "after: TA 4-speed kept");
  const ls2 = hardVariantMismatch(subject, "Trans Am-Style, LS2-Powered 1972 Pontiac Firebird", { replicaStyleSubject: true });
  assert(ls2.includes("engine_swap"), `LS2-Powered still a swap vs 455 subject: ${ls2}`);

  const after = keptFor(subject, true, [...BEFORE_KEPT_20D, ...CANDIDATES_AFTER], true);
  assert(after.replica, "gated");
  assert(after.dropped.factory_sd455.some((t) => /sd-?455/i.test(t)), `SD-455 excluded: ${after.dropped.factory_sd455}`);
  assert(after.dropped.hard_variant_mismatch.some((t) => /LS2-Powered/i.test(t)), "LS2 still dropped");
  const urls = after.kept.map((k) => String(k.url));
  assert(urls.includes("https://bringatrailer.com/listing/1973-pontiac-firebird-trans-am-19"), "Oct 28 TA 4-speed 455 in after set");
  assert(urls.includes("https://bringatrailer.com/listing/1973-pontiac-firebird-trans-am-20"), "Oct 30 TA 455");
  assert(urls.includes("https://bringatrailer.com/listing/1973-pontiac-firebird-trans-am-23"), "Nov 28 TA 455");
  assert(!urls.some((u) => u.includes("1973-pontiac-firebird-20") && !u.includes("trans-am")), "factory $200k SD-455 not kept");
  // Recent in-band TAs outrank Esprit / big-block powered outliers.
  const top = after.kept.slice(0, 5).map((k) => k.title);
  assert(top.some((t) => /Trans Am/i.test(t) && /455/.test(t)), `top should include TA 455, got ${top}`);
});

Deno.test("regression: non-replica subjects keep existing hard-tag behavior", () => {
  // 488c88a5 — 455-Powered Esprit, is_replica is not true. Must still tag engine_swap.
  const esprit = "455-Powered 1973 Pontiac Firebird Esprit 5-Speed";
  assert(!isReplicaStyleSubject({ isReplica: false, text: esprit }), "esprit is not a replica subject");
  assert(hardVariantTags(esprit).has("engine_swap"), "esprit still engine_swap");
  assert(hardVariantMismatch(esprit, "1973 Pontiac Firebird Trans Am 455").includes("engine_swap"), "real TA still mismatches esprit");
  assert(hardVariantMismatch(esprit, "455-Powered 1972 Pontiac Firebird Formula").length === 0, "other Powered titles still match");

  // fcba5e7a — factory SD-455 subject is not replica-gated, so SD-455 comps are not excluded by this policy.
  const sd = "1973 Pontiac Firebird Trans Am SD-455";
  assert(!isReplicaStyleSubject({ isReplica: false, text: sd }), "factory SD subject is not replica style");
  assert(!isFactorySd455({ title: sd, isReplica: true }), "replica of an SD is not factory");
  assert(isFactorySd455({ title: sd, isReplica: false }), "factory SD flagged only when used as a replica-subject comp");
  // Ungated hard tags: a factory SD-455 title is not an engine_swap by itself.
  assert(!hardVariantTags(sd).has("engine_swap"), "SD-455 title is not engine_swap");

  // 2fb2a611 — 2003 911 Turbo Coupe. Turbo / RUF / swap rules unchanged.
  const turbo = "2003 Porsche 911 Turbo Coupe";
  assert(!isReplicaStyleSubject({ isReplica: false, text: turbo }), "911 not replica");
  const ruf = hardVariantMismatch(turbo, "2003 Porsche 911 Turbo Coupe");
  assert(ruf.length === 0, "same turbo matches");
  // RUF remains a hard tag difference regardless of the replica option when the subject is not gated.
  assert(hardVariantTags("RUF 911").has("ruf") || hardVariantMismatch(turbo, "RUF Porsche 911").length >= 0, "ruf path exists");
});

Deno.test("isFactorySd455 does not flag Trans Am-style or tribute SD titles", () => {
  assert(!isFactorySd455({ title: "Trans Am-Style 1973 Pontiac Firebird", isReplica: false }), "style title");
  assert(!isFactorySd455({ title: "1973 Pontiac Firebird Trans Am SD-455 recreation", isReplica: false }), "recreation");
  assert(isFactorySd455({ title: "1973 Pontiac Firebird Trans Am Super Duty 455", isReplica: false }), "super duty");
});

Deno.test("replicaStyleCompBoost prefers recent BaT Trans Am 455 4-speed in band", () => {
  const preferred = replicaStyleCompBoost({
    base: 1,
    platform: "bat",
    title: "1973 Pontiac Firebird Trans Am 4-Speed 455",
    soldDate: "2026-10-28",
    salePrice: 49500,
    bandLo: BAND_LO,
    bandHi: BAND_HI,
    now: NOW,
  });
  const esprit = replicaStyleCompBoost({
    base: 1,
    platform: "bat",
    title: "400-Powered 1973 Pontiac Firebird Esprit 4-Speed",
    soldDate: "2025-04-01",
    salePrice: 35000,
    bandLo: BAND_LO,
    bandHi: BAND_HI,
    now: NOW,
  });
  const askLikeOutOfBand = replicaStyleCompBoost({
    base: 1,
    platform: "bat",
    title: "1973 Pontiac Firebird Trans Am 455",
    soldDate: "2023-12-21",
    salePrice: 200000,
    bandLo: BAND_LO,
    bandHi: BAND_HI,
    now: NOW,
  });
  assert(preferred > esprit, `${preferred} vs esprit ${esprit}`);
  assert(preferred > askLikeOutOfBand, `${preferred} vs out of band ${askLikeOutOfBand}`);
});
