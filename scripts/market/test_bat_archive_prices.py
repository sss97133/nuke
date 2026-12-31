"""Offline DuckDB fixtures. Run python3 -m unittest scripts/market/test_bat_archive_prices.py."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


SQL, BAND = (Path(__file__).parents[1] / "bat-archive.sql").read_text().split("-- ── The comp band", 1)
COMP_BASE = "-- " + BAND.split("CREATE OR REPLACE MACRO comp_weight", 1)[0]
JAN_31 = 1738281600


def item(slug, label, bid=100, currency="USD", day=0, **extra):
    close = JAN_31 + day * 86400
    return dict(url=f"https://example.org/listing/{slug}/", id=day, title=slug, current_bid=bid,
                sold_text=label, currency=currency, timestamp_end=close, sold_text_timestamp=close,
                active=False, noreserve=False, premium=False, country_code="US") | extra


def query(items, sql, *, prior=None):
    """Run the actual descriptive tables/views, never the archive or forecast caches."""
    with tempfile.TemporaryDirectory() as home:
        data = Path(home) / "scripts/data"
        for n, (folder, rows) in enumerate([("y1", prior or items), ("cat-1", items), ("feed-1", items)]):
            path = data / "bat-catalog" / folder
            path.mkdir(parents=True)
            (path / "p1.json").write_text(json.dumps(dict(fetched_at=n, items=rows)))
        path = data / "bat-lots"
        path.mkdir()
        with (path / "lots.jsonl").open("w") as lots, (path / "taxonomy.jsonl").open("w") as taxonomy, \
                (path / "comments.jsonl").open("w") as events:
            for row in items:
                slug = row["title"]
                print(json.dumps(dict(slug=slug, bat_make="Fixture", bat_model_path="fixture/model",
                                      seller="seller", vin="TEST12345678")), file=lots)
                print(json.dumps(dict(slug=slug, bat_categories=["Cars"])), file=taxonomy)
                for i, (kind, author) in enumerate([("comment", "seller"), ("bat-bid", "buyer"),
                                                    ("bat-bid-reserve", "buyer")]):
                    # Even a page saying "Sold" must not create dollars on an unsold lot.
                    print(json.dumps(dict(url=row["url"], comment_id=i, author=author, type=kind,
                                          bid_amount=row["current_bid"] if i == 1 else None,
                                          text=row.get("page_record", "Sold for $777") if i == 2 else "fixture",
                                          posted_at="2025-01-30T23:00:00")), file=events)
        run = subprocess.run(["duckdb", "-init", "/dev/null", "-bail", "-json", ":memory:"],
                             input=SQL + sql + ";\n", text=True, capture_output=True, cwd=home, timeout=15)
        if run.returncode:
            raise AssertionError(run.stderr)
        return json.loads(run.stdout)


class ArchivePrices(unittest.TestCase):
    def test_publisher_amount_and_auction_clock_are_independent_of_bid_and_result_clock(self):
        rows = [item("accepted", " Sold for USD $1,200 <span> on 2/1/2025 </span>\n", 900,
                     sold_text_timestamp=JAN_31 + 86400),
                item("no-bid", "Sold for USD $500", None),
                item("euro", "Sold for EUR €4,000", 3900, "EUR"),
                item("reserve", "Bid to USD $400", 400),
                item("withdrawn", "Withdrawn"),
                item("open", "Sold for USD $999", active=True)]
        self.assertEqual(query(rows, """
            SELECT day, closed, sold, priced_usd, bid_to, sell_through, gross_usd::BIGINT AS gross_usd,
                   price_p10_p25_p50_p75_p90 AS prices, month, price_p25_p50_p75 AS quartiles,
                   (SELECT reported_bid_to_usd FROM lot WHERE slug='reserve') AS reserve_bid,
                   (SELECT reported_sale_amount FROM lot WHERE result_currency='EUR') AS euros,
                   (SELECT final_bid FROM sales WHERE slug='accepted') AS bid,
                   (SELECT epoch(end_ts) FROM sales WHERE slug='accepted') AS legacy_end,
                   (SELECT timestamp_end FROM lot WHERE slug='accepted') AS close,
                   (SELECT sold_text_timestamp FROM lot WHERE slug='accepted') AS stamp,
                   (SELECT fetched_at FROM lot WHERE slug='accepted') AS fetch
            FROM v_daily_pulse JOIN v_cohort_month USING (closed,sold,priced_usd,bid_to,sell_through)
        """, prior=[item("accepted", "Bid to USD $900", 900)]), [
            dict(day="2025-01-31", closed=5, sold=3, priced_usd=2, bid_to=1, sell_through=0.6,
                 gross_usd=1700, prices=[500, 500, 500, 1200, 1200], month="2025-01-01",
                 quartiles=[500, 500, 1200], reserve_bid=400, euros=4000, bid=900,
                 legacy_end=JAN_31+86400, close=JAN_31, stamp=JAN_31+86400, fetch=2)])

    def test_no_dollars_from_unqualified_labels_or_page_fallback(self):
        rows = [item(str(i), text) for i, text in enumerate([
            "Sold for $100", "Sold for USD $1,00", "Sold for USD $010", "Sold for USD $0",
            "Sold for USD $2147483648", "Sold for USD $100.00", "Sold for USD $100 plus fee",
            "Sold for USD £100", "Asking USD $100", "Bid to USD $100", None])]
        rows += [item("unknown", "Sold for USD $100", active=None),
                 item("missing", "Sold for USD $100", currency=None),
                 item("mismatch", "Sold for USD $100", currency="GBP"),
                 item("pounds", "Sold for GBP £100", currency="GBP")]
        self.assertEqual(query(rows, """
            SELECT priced_usd, gross_usd, price_p10_p25_p50_p75_p90 AS prices,
                   (SELECT sold_usd FROM users WHERE username='seller') AS sales,
                   (SELECT bought_usd FROM users WHERE username='buyer') AS purchases
            FROM v_daily_pulse
        """), [dict(priced_usd=0, gross_usd=None, prices=None, sales=None, purchases=None)])

    def test_result_clock_and_prefix_cannot_supply_a_close_or_replace_a_bid(self):
        rows = [item("undated", "Sold for USD $120", 90, timestamp_end=None),
                item("bad", "Sold for USD $200 extra", 80),
                item("unknown", "Sold for USD $500", active="false")]
        self.assertEqual(query(rows, """
            SELECT (SELECT count(*) FROM sales WHERE sold) AS legacy_sold,
                   (SELECT raw_current_bid FROM lot WHERE slug='undated') AS raw_bid,
                   (SELECT reported_sale_usd FROM lot WHERE slug='undated') AS published,
                   (SELECT count(*) FROM lot WHERE sold) AS qualified,
                   closed, priced_usd FROM v_daily_pulse
        """), [dict(legacy_sold=3, raw_bid=90, published=120, qualified=1, closed=1, priced_usd=0)])

    def test_bid_activity_page_records_and_catalog_dollars(self):
        rows = [item("accepted", "Sold for USD $120", 90), item("reserve", "Bid to USD $70", 70),
                item("pounds", "Sold for GBP £800", 800, "GBP")]
        self.assertEqual(query(rows, """
            SELECT total_bids, total_wins, wins_priced_usd, bought_usd::BIGINT AS bought_usd, avg_bid_amount, max_bid_amount,
                   price_band_p25_p50_p75 AS band, reported_sale_differs_from_bid, sale_record_price_mismatch,
                   unsold_with_sale_record, (SELECT sales_priced_usd FROM users WHERE username='seller') AS n,
                   (SELECT sold_usd::BIGINT FROM users WHERE username='seller') AS volume
            FROM users CROSS JOIN v_integrity WHERE username='buyer'
        """), [dict(total_bids=3, total_wins=3, wins_priced_usd=1, bought_usd=120, avg_bid_amount=80,
                    max_bid_amount=90, band=[70, 70, 90], reported_sale_differs_from_bid=1,
                    sale_record_price_mismatch=1, unsold_with_sale_record=1, n=1, volume=120)])

    def test_a_comparable_is_priced_at_the_recorded_sale_or_left_out(self):
        rows = [item("1990-sold-later", "Sold for USD $1,200", 900, page_record="Reserve not met"),
                item("1990-page-record", "Sold for USD $1,200", 900),
                item("1990-euro", "Sold for EUR €4,000", 3900, "EUR", page_record="Reserve not met"),
                item("1990-unsold", "Bid to USD $400", 400, page_record="Reserve not met")]
        self.assertEqual(query(rows, COMP_BASE + "SELECT slug, price FROM comp_base ORDER BY slug"),
                         [dict(slug="1990-page-record", price=777.0), dict(slug="1990-sold-later", price=1200.0)])

    def test_resale_reversal_and_no_bridge_across_foreign_or_unpriced_sales(self):
        rows = [item("first", "Sold for USD $120", 90), item("second", "Sold for USD $100", day=1),
                item("foreign", "Sold for EUR €900", 900, "EUR", 2),
                item("third", "Sold for USD $300", day=3), item("unknown", "Sold for $400", day=4),
                item("last", "Sold for USD $500", day=5)]
        self.assertEqual(query(rows, "SELECT prev_slug, slug, turn_days, prev_price, resale_price, change_pct FROM v_resales"),
                         [dict(prev_slug="first", slug="second", turn_days=1, prev_price=120,
                               resale_price=100, change_pct=-16.7)])

    def test_ambiguous_sale_order_blocks_adjacent_pairs(self):
        for end in [None, JAN_31]:
            with self.subTest(timestamp_end=end):
                rows = [item("first", "Sold for USD $120"), item("second", "Sold for USD $100", day=1),
                        item("uncertain", "Sold for USD $130", timestamp_end=end)]
                self.assertEqual(query(rows, "SELECT count(*) AS n FROM v_resales"), [dict(n=0)])

    def test_cohort_support_requires_twenty_priced_usd_sales(self):
        rows = [item(str(i), "Sold for USD $100") for i in range(19)]
        rows.append(item("foreign", "Sold for EUR €400", 400, "EUR"))
        sql = """SELECT (SELECT sum(n)::BIGINT FROM v_test_comments) AS comments,
                        (SELECT sum(n)::BIGINT FROM v_test_cbt) AS cbt, (SELECT avg_dev_pct FROM v_test_cbt) AS dev"""
        self.assertEqual(query(rows, sql), [dict(comments=None, cbt=None, dev=None)])
        self.assertEqual(query(rows + [item("accepted", "Sold for USD $200")], sql),
                         [dict(comments=20, cbt=20, dev=5)])


if __name__ == "__main__":
    unittest.main()
