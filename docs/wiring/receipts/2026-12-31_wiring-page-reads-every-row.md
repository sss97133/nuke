---
change_type: reader_correction
scope: the wiring page and the shared 3D page (`nuke_frontend/src/components/wiring/map`, `ShareTruck3D.tsx`); no row and no design changes
unknowns: []
---

# The wiring page reads every row, and draws only what is live

**Measured on 2026-12-31, signed out, on nuke.ag.** The API answers one question with at most 1,000 rows, whatever `.limit()` asks, and does not say that
there were more (`supabase/config.toml`, `max_rows`). The K5's page asked for all decision links and got 1,000 of 1,841. Its wire ends stood at 999.

**What changes**

- Plugs, wires, wire ends, options, links and the cited facts (848 today) are read in pages of 1,000, ordered by id (`lib/fetchAllPages.ts`, moved out of
  `useDealRead.ts`).
- The position, route and part-model files are drawn from the twin now and then; the rows change in between. A plug, a wire inside a loom, or a loom with no
  live wire left is not drawn (`liveSite`). Today that is 3 of the 179 plugs in the files, so the first line of the page reads 160 of 176, not 161 of 179.
- The owner's count per section shows wires that no rule check has looked at as UNCHECKED, instead of leaving them out.

**Checks.** The branch against the live API, signed out: 1,000 + 841 links, 999 ends, 554 wires, 261 plugs. Tests: `useWiringMap.test.tsx`,
`useWiringFacts.test.tsx` and `ShareTruck3D.test.tsx`. Seventeen single faults were planted in the map reader and the two pages; sixteen were noticed and
the seventeenth, a larger page size, changes nothing while the API stops at 1,000.
