#!/usr/bin/env python3
"""Unit tests for scripts/aeo/match_business_listings.py. No network, no database."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from match_business_listings import (
    EXACT,
    RELATED,
    STATUS_CANDIDATE,
    STATUS_MATCH,
    STATUS_NO_MATCH,
    UNRELATED,
    apply_record,
    classify_hit,
    format_rates,
    location_matches,
    match_rates,
    name_correspondence,
    run,
)


def row(**overrides: str) -> dict[str, str]:
    base = {
        "handle": "example",
        "location": "VA, United States",
        "website": "",
        "email": "",
        "phone": "",
        "contact_status": "location_only",
        "contact_match_via": "bat_member_page_labeled_field",
        "website_source_url": "",
        "website_fetched_at": "",
        "website_match_method": "",
        "website_confidence": "",
        "email_source_url": "",
        "email_fetched_at": "",
        "email_match_method": "",
        "email_confidence": "",
        "phone_source_url": "",
        "phone_fetched_at": "",
        "phone_match_method": "",
        "phone_confidence": "",
        "location_source_url": "https://bringatrailer.com/member/example/",
        "location_fetched_at": "2026-12-01T11:36:02Z",
        "location_match_method": "bat_member_page_labeled_field",
        "location_confidence": "high",
        "reachable": "false",
    }
    base.update(overrides)
    return base


class NameCorrespondenceTests(unittest.TestCase):
    def test_exact_compact_name_and_domain(self):
        self.assertEqual(
            name_correspondence(
                "bentleywashingtondc",
                "Bentley Washington D.C.",
                official_site="https://www.bentleywashingtondc.com/",
            ),
            EXACT,
        )
        self.assertEqual(
            name_correspondence(
                "autobahn_south",
                "Autobahn South",
                official_site="https://www.autobahnsouth.com/",
            ),
            EXACT,
        )
        self.assertEqual(
            name_correspondence("automotivedepot", "Automotive Depot"),
            EXACT,
        )

    def test_related_partial_name_or_former_domain(self):
        self.assertEqual(
            name_correspondence(
                "68camarodeltoro",
                "Del Toro Auto Sales",
                official_site="https://www.deltoroautosales.com/",
            ),
            RELATED,
        )
        self.assertEqual(
            name_correspondence(
                "azdieseltruckstore",
                "Arizona Car and Truck Store",
                official_site="https://www.azcarandtruckstore.com/",
                also_known_domains=["https://www.azdieseltruckstore.com/"],
            ),
            RELATED,
        )
        self.assertEqual(
            name_correspondence("roverauto", "Rovera Andrea"),
            RELATED,
        )
        self.assertEqual(
            name_correspondence(
                "westminster",
                "Westminster Motors",
                official_site="https://www.westminstermotors.ca/",
            ),
            RELATED,
        )

    def test_brand_only_overlap_is_unrelated(self):
        self.assertEqual(
            name_correspondence(
                "mclarensforsale",
                "McLaren Philadelphia",
                official_site="https://philadelphia.mclaren.com/",
            ),
            UNRELATED,
        )
        self.assertEqual(
            name_correspondence("ldspower", "Lincoln Diesel Specialties"),
            UNRELATED,
        )
        self.assertEqual(
            name_correspondence("bfdspecialties", "BFP Specialty"),
            UNRELATED,
        )


class LocationMatchTests(unittest.TestCase):
    def test_us_state_abbreviation(self):
        self.assertTrue(location_matches("VA, United States", "45180 Russell Branch Parkway, Ashburn, VA 20147"))
        self.assertTrue(location_matches("TN, United States", "5648 Franklin Pike Circle, Brentwood, TN 37027"))
        self.assertTrue(location_matches("WA, United States", "415 Auburn Ave, Auburn, WA 98002"))
        self.assertFalse(location_matches("IN, United States", "Franklin, WI"))

    def test_canada_and_italy_regions(self):
        self.assertTrue(location_matches("ON, Canada", "4361 Chesswood Drive, North York, ON M3J 2C2"))
        self.assertTrue(location_matches("CN, Italy", "Via Oreste Badellino 11, 12062 Cherasco - Cuneo - Cn"))
        self.assertFalse(location_matches("CN, Italy", "Cuneo Street, Phoenix, AZ"))


class ClassifyAndApplyTests(unittest.TestCase):
    def test_exact_name_domain_and_state_is_match(self):
        hit = {
            "business_name": "Bentley Washington D.C.",
            "listing_location": "45180 Russell Branch Parkway, Ashburn, VA 20147",
            "official_site": "https://www.bentleywashingtondc.com/",
            "contact_page": "https://www.bentleywashingtondc.com/contact-us/",
            "source_url": "https://www.bentleywashingtondc.com/contact-us/",
            "published_website": "https://www.bentleywashingtondc.com/",
            "published_phone": "(703) 712-8324",
            "published_email": None,
            "fetched_at": "2026-12-01T11:58:00Z",
        }
        classified = classify_hit("bentleywashingtondc", "VA, United States", hit)
        self.assertEqual(classified["status"], STATUS_MATCH)
        self.assertEqual(classified["correspondence"], EXACT)
        out = apply_record(row(handle="bentleywashingtondc", location="VA, United States"), {"hits": [hit]})
        self.assertEqual(out["listing_status"], STATUS_MATCH)
        self.assertEqual(out["website"], "https://www.bentleywashingtondc.com/")
        self.assertEqual(out["phone"], "(703) 712-8324")
        self.assertEqual(out["email"], "")
        self.assertEqual(out["reachable"], "true")
        self.assertEqual(out["contact_status"], "matched")
        self.assertEqual(out["website_match_method"], "public_business_listing_exact_name")
        self.assertEqual(out["phone_match_method"], "dealer_own_site_contact_page")
        self.assertEqual(out["phone_source_url"], "https://www.bentleywashingtondc.com/contact-us/")
        self.assertEqual(out["listing_candidate_phone"], "")

    def test_exact_name_without_official_site_is_candidate(self):
        hit = {
            "business_name": "Automotive Depot",
            "listing_location": "4791 W Hallandale Beach Blvd, West Park, FL 33023",
            "official_site": "",
            "ambiguous": True,
            "notes": "Directory listings only; no official dealer site confirmed.",
        }
        classified = classify_hit("automotivedepot", "FL, United States", hit)
        self.assertEqual(classified["status"], STATUS_CANDIDATE)
        out = apply_record(row(handle="automotivedepot", location="FL, United States"), {"hits": [hit]})
        self.assertEqual(out["listing_status"], STATUS_CANDIDATE)
        self.assertEqual(out["website"], "")
        self.assertEqual(out["phone"], "")
        self.assertEqual(out["reachable"], "false")
        self.assertEqual(out["contact_status"], "location_only")

    def test_related_name_with_published_contact_stays_candidate(self):
        hit = {
            "business_name": "Westminster Motors",
            "listing_location": "4361 Chesswood Drive, North York, ON M3J 2C2",
            "official_site": "https://www.westminstermotors.ca/",
            "contact_page": "https://www.westminstermotors.ca/contact",
            "published_website": "https://www.westminstermotors.ca/",
            "published_phone": "(647) 317-0850",
            "published_email": "info@westminstermotors.ca",
            "fetched_at": "2026-12-01T12:00:00Z",
        }
        out = apply_record(row(handle="westminster", location="ON, Canada"), {"hits": [hit]})
        self.assertEqual(out["listing_status"], STATUS_CANDIDATE)
        self.assertEqual(out["website"], "")
        self.assertEqual(out["email"], "")
        self.assertEqual(out["phone"], "")
        self.assertEqual(out["reachable"], "false")
        self.assertEqual(out["listing_candidate_email"], "info@westminstermotors.ca")
        self.assertEqual(out["listing_candidate_phone"], "(647) 317-0850")
        self.assertEqual(out["listing_candidate_website"], "https://www.westminstermotors.ca/")

    def test_unrelated_name_in_same_state_is_no_match(self):
        hit = {
            "business_name": "McLaren Philadelphia",
            "listing_location": "West Chester, PA",
            "official_site": "https://philadelphia.mclaren.com/",
        }
        classified = classify_hit("mclarensforsale", "PA, United States", hit)
        self.assertEqual(classified["correspondence"], UNRELATED)
        self.assertEqual(classified["status"], STATUS_NO_MATCH)
        out = apply_record(
            row(handle="mclarensforsale", location="PA, United States"),
            {
                "hits": [],
                "rejected_hits": [
                    {
                        "business_name": "McLaren Philadelphia",
                        "reason": "business name does not clearly correspond to the handle",
                    }
                ],
            },
        )
        self.assertEqual(out["listing_status"], STATUS_NO_MATCH)
        self.assertEqual(out["website"], "")
        self.assertEqual(out["reachable"], "false")
        self.assertIn("McLaren Philadelphia", out["listing_why"])

    def test_wrong_state_is_no_match(self):
        hit = {
            "business_name": "Lincoln Diesel Specialties",
            "listing_location": "Franklin, WI",
            "official_site": "https://www.lincolndiesel.com/",
        }
        classified = classify_hit("ldspower", "IN, United States", hit)
        self.assertEqual(classified["status"], STATUS_NO_MATCH)
        self.assertFalse(classified["location_match"])

    def test_no_record_is_no_match(self):
        out = apply_record(row(handle="rbassam", location="VA, United States"), None)
        self.assertEqual(out["listing_status"], STATUS_NO_MATCH)
        self.assertEqual(out["reachable"], "false")

    def test_does_not_invent_contacts(self):
        hit = {
            "business_name": "Autobahn South",
            "listing_location": "5648 Franklin Pike Circle, Brentwood, TN 37027",
            "official_site": "https://www.autobahnsouth.com/",
            "contact_page": "https://www.autobahnsouth.com/contact-us/",
            "source_url": "https://www.autobahnsouth.com/contact-us/",
            "published_website": "https://www.autobahnsouth.com/",
            "published_phone": "865-310-0896",
            "published_email": None,
            "fetched_at": "2026-12-01T11:58:30Z",
            "notes": "Contact page has an Email Us Here form only; no published address.",
        }
        out = apply_record(row(handle="autobahn_south", location="TN, United States"), {"hits": [hit]})
        self.assertEqual(out["listing_status"], STATUS_MATCH)
        self.assertEqual(out["phone"], "865-310-0896")
        self.assertEqual(out["email"], "")
        self.assertIn("Email Us Here", out["listing_notes"])


class EndToEndRatesTests(unittest.TestCase):
    def test_run_writes_csv_and_rates(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            inp = tmp_path / "in.csv"
            listings = tmp_path / "listings.json"
            out = tmp_path / "out.csv"
            rates_path = tmp_path / "rates.json"
            inp.write_text(
                "handle,location,website,email,phone,contact_status,reachable\n"
                "bentleywashingtondc,\"VA, United States\",,,,location_only,false\n"
                "westminster,\"ON, Canada\",,,,location_only,false\n"
                "rbassam,\"VA, United States\",,,,location_only,false\n",
                encoding="utf-8",
            )
            listings.write_text(
                """
{
  "dealers": [
    {
      "handle": "bentleywashingtondc",
      "hits": [{
        "business_name": "Bentley Washington D.C.",
        "listing_location": "Ashburn, VA 20147",
        "official_site": "https://www.bentleywashingtondc.com/",
        "contact_page": "https://www.bentleywashingtondc.com/contact-us/",
        "source_url": "https://www.bentleywashingtondc.com/contact-us/",
        "published_website": "https://www.bentleywashingtondc.com/",
        "published_phone": "(703) 712-8324",
        "fetched_at": "2026-12-01T11:58:00Z"
      }]
    },
    {
      "handle": "westminster",
      "hits": [{
        "business_name": "Westminster Motors",
        "listing_location": "North York, ON M3J 2C2",
        "official_site": "https://www.westminstermotors.ca/",
        "contact_page": "https://www.westminstermotors.ca/contact",
        "published_website": "https://www.westminstermotors.ca/",
        "published_email": "info@westminstermotors.ca",
        "published_phone": "(647) 317-0850",
        "fetched_at": "2026-12-01T12:00:00Z"
      }]
    }
  ]
}
                """.strip(),
                encoding="utf-8",
            )
            rc = run(
                [
                    "--input",
                    str(inp),
                    "--listings",
                    str(listings),
                    "--output",
                    str(out),
                    "--rates-json",
                    str(rates_path),
                ]
            )
            self.assertEqual(rc, 0)
            text = out.read_text(encoding="utf-8")
            self.assertIn("listing_status", text)
            import csv, json

            with out.open(encoding="utf-8") as fh:
                rows = list(csv.DictReader(fh))
            self.assertEqual(len(rows), 3)
            rates = match_rates(rows)
            self.assertEqual(rates["listing_match"], 1)
            self.assertEqual(rates["listing_candidate"], 1)
            self.assertEqual(rates["listing_no_match"], 1)
            self.assertEqual(rates["website"], 1)
            self.assertEqual(rates["phone"], 1)
            self.assertEqual(rates["email"], 0)
            self.assertEqual(rates["reachable"], 1)
            self.assertIn("candidates", format_rates(rates))
            saved = json.loads(rates_path.read_text(encoding="utf-8"))
            self.assertEqual(saved["listing_candidate"], 1)


if __name__ == "__main__":
    unittest.main()
