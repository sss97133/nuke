# Inspect one retained villa rate schedule

A weekly rate export can give several native offers the same label, start, end and amount. An early departure date can also change while the amount stays fixed. Check a whole listing capture before attributing a row to a bedroom configuration.

Run the existing island loader in inspection mode. Use the exact source URL in the local listing register.

```sh
python3 -I scripts/island/land_stbarth_island.py "$archive" \
  --dry-run --snapshot "$day" --inspect-sibarth "$listing_url"
```

Inspection reads local files and writes JSON to standard output. It cannot reach the landing branches. Keep results and source extracts private.

| Exit | Result | Operator action |
| --- | --- | --- |
| 0 | All native terms have unique matches in one rate export | Inspect each native ID, its source node, its dates and the matched CSV record. |
| 1 | The page was readable, but the comparison failed | Read `problems`. All `matched_row` values are null, including otherwise unique seasons. |
| 2 | The inputs cannot support a comparison | Check the capture index, listing key, ledger, source schema and files before retrying. |

## Read the evidence

- The register in `villas/villa_listings.csv` must have a unique SiBarth URL and key. The read ledger and export must agree with it. The page's canonical URL and native slug must also agree.
- The raw index is in `availability/raw_cal/<day>/sibarth/index.tsv`. A single successful GET identifies a cached page. The producer counts decoded characters. The result carries the body digest and the digests of the four supporting files for later comparison. A digest computed today cannot establish prior custody.
- The daily `_calendar_reads.csv` record supplies the export clock, number of booked ranges and end of the published schedule. The rate and booked records in `sibarth_availability.csv` must share that clock. The booked count is a consistency check. It cannot establish any particular booking.
- The capture clock and export clock remain separate. The producer writes UTC seconds. The conservative comparison window accepts an export from zero to less than sixty seconds after the page capture. This rule can reject valid cached data. A small delay alone cannot establish that two records came from one request.
- Compare schedules as multisets using the exported label, date pair and weekly dollar amount. Retain the native bedroom token, minimum, promotion fields, holiday indicator and both monetary values. The native dates stay as served. The comparison chooses no boundary convention, precedence, conversion rate or guest price.

The normal `--snapshot` writer sends calendar observations. This inspection neither refreshes `island.rate_period` nor authorizes a quote. Use `public.v_unit_rates` to verify what a permitted guest actually receives.

## Exercise the contract

```sh
python3 -B -m unittest discover -s scripts/island -p 'test_sibarth_schedule.py'
```

The synthetic fixtures cover a changed end date, indistinguishable room options, a partial season, a different canonical listing, key collisions, duplicate captures, inconsistent clocks and read-only invocation.
