#!/usr/bin/env python3
"""Unit tests for scripts/aeo/enrich_dealer_queue.py. No network, no database."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from enrich_dealer_queue import (
    enrich_row,
    format_rates,
    match_rates,
    parse_bat_member_html,
)

PROFILE_SHELL = """<!doctype html><html><head><title>{login} on BaT | Bring a Trailer</title></head>
<body>
<div class="profile-container">
  <div class="nav-and-info-container">
    <div class="nav-and-info">
      <h1 class="post-title" data-user-login="{login}">{login}</h1>
      <div class="user-info">
        <h4 class="member-since">Member since October 2026</h4>
        <div class="local-partner-mobile-badge-wrapper">
          <div>
            {fields}
          </div>
        </div>
        <nav class="profile-nav"><a href="#listings">Listings</a></nav>
      </div>
    </div>
  </div>
  <div class="profile-sections-container">
    <section class="section-all-commments">
      <p>Reach me at leaked@example.com or 555-0100 in a comment. https://evil.example</p>
    </section>
  </div>
</div>
</body></html>
"""


def page(login: str, fields_html: str) -> str:
    return PROFILE_SHELL.format(login=login, fields=fields_html)


class ParseMemberPageTests(unittest.TestCase):
    def test_location_from_labeled_field(self):
        html = page("Roverauto", "<strong>Location:</strong><br />\n<p>CN, Italy</p>")
        parsed = parse_bat_member_html(html, "roverauto", "https://bringatrailer.com/member/roverauto/", "2026-12-01T11:36:02Z")
        self.assertEqual(parsed["fetch_status"], "ok")
        loc = parsed["fields"]["location"]
        self.assertEqual(loc["value"], "CN, Italy")
        self.assertEqual(loc["match_method"], "bat_member_page_labeled_field")
        self.assertEqual(loc["confidence"], "high")
        self.assertEqual(loc["source_url"], "https://bringatrailer.com/member/roverauto/")
        self.assertEqual(loc["fetched_at"], "2026-12-01T11:36:02Z")
        self.assertNotIn("website", parsed["fields"])
        self.assertNotIn("email", parsed["fields"])
        self.assertNotIn("phone", parsed["fields"])

    def test_website_from_labeled_href(self):
        html = page(
            "DealerCo",
            '<strong>Website:</strong><br /><p><a href="https://dealer.example/about">dealer.example</a></p>',
        )
        parsed = parse_bat_member_html(html, "DealerCo", "https://bringatrailer.com/member/dealerco/", "2026-12-01T00:00:00Z")
        self.assertEqual(parsed["fields"]["website"]["value"], "https://dealer.example/about")

    def test_email_and_phone_only_from_labeled_profile_fields(self):
        html = page(
            "DealerCo",
            '<strong>Email:</strong><br /><p><a href="mailto:sales@dealer.example">sales@dealer.example</a></p>'
            "<strong>Phone:</strong><br /><p>+1 202-555-0100</p>",
        )
        parsed = parse_bat_member_html(html, "DealerCo", "https://bringatrailer.com/member/dealerco/", "2026-12-01T00:00:00Z")
        self.assertEqual(parsed["fields"]["email"]["value"], "sales@dealer.example")
        self.assertEqual(parsed["fields"]["phone"]["value"], "+1 202-555-0100")

    def test_does_not_take_email_or_phone_from_comments_or_invent_them(self):
        html = page("roverauto", "<strong>Location:</strong><br /><p>CN, Italy</p>")
        parsed = parse_bat_member_html(html, "roverauto", "https://bringatrailer.com/member/roverauto/", "2026-12-01T00:00:00Z")
        self.assertNotIn("email", parsed["fields"])
        self.assertNotIn("phone", parsed["fields"])
        self.assertNotIn("website", parsed["fields"])
        self.assertNotIn("roverauto@", str(parsed["fields"]))

    def test_ignores_bat_internal_website_and_mailto(self):
        html = page(
            "DealerCo",
            '<strong>Website:</strong><br /><p><a href="https://bringatrailer.com/listing/x/">BaT</a></p>'
            '<strong>Email:</strong><br /><p><a href="mailto:help@bringatrailer.com">help@bringatrailer.com</a></p>',
        )
        parsed = parse_bat_member_html(html, "DealerCo", "https://bringatrailer.com/member/dealerco/", "2026-12-01T00:00:00Z")
        self.assertNotIn("website", parsed["fields"])
        self.assertNotIn("email", parsed["fields"])

    def test_handle_mismatch_is_not_a_match(self):
        html = page("OtherUser", "<strong>Location:</strong><br /><p>CA, United States</p>")
        parsed = parse_bat_member_html(html, "roverauto", "https://bringatrailer.com/member/roverauto/", "2026-12-01T00:00:00Z")
        self.assertEqual(parsed["fetch_status"], "handle_mismatch")
        self.assertEqual(parsed["fields"], {})

    def test_missing_profile_is_not_found(self):
        parsed = parse_bat_member_html("<html><title>Not Found</title></html>", "roverauto", "https://bringatrailer.com/member/roverauto/", "2026-12-01T00:00:00Z")
        self.assertEqual(parsed["fetch_status"], "not_found")
        self.assertEqual(parsed["fields"], {})


class EnrichRowTests(unittest.TestCase):
    def test_preserves_exact_org_contact_and_adds_bat_location(self):
        html = page("Roverauto", "<strong>Location:</strong><br /><p>CN, Italy</p>")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "roverauto.html"
            path.write_text(html, encoding="utf-8")
            (Path(tmp) / "roverauto.hdr").write_text(
                "HTTP/2 200\nDate: Tue, 01 Dec 2026 11:36:02 GMT\n", encoding="utf-8"
            )
            row = {
                "handle": "roverauto",
                "display_name": "Roverauto",
                "source": "bat",
                "website": "https://org.example",
                "email": "desk@org.example",
                "phone": "",
                "contact_status": "matched",
                "contact_match_via": "organizations",
            }
            out, meta = enrich_row(
                row, html_dir=Path(tmp), user_agent="test", fetch_live=False, timeout=5
            )
            self.assertEqual(out["website"], "https://org.example")
            self.assertEqual(out["website_match_method"], "organizations_exact_name")
            self.assertEqual(out["email"], "desk@org.example")
            self.assertEqual(out["location"], "CN, Italy")
            self.assertEqual(out["location_match_method"], "bat_member_page_labeled_field")
            self.assertEqual(out["reachable"], "true")
            self.assertEqual(out["contact_status"], "matched")
            self.assertIn("organizations_exact_name", out["contact_match_via"])
            self.assertIn("bat_member_page_labeled_field", out["contact_match_via"])
            self.assertEqual(meta["member_page_fetch_status"], "ok")

    def test_location_only_is_not_reachable(self):
        html = page("westminster", "<strong>Location:</strong><br /><p>ON, Canada</p>")
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "westminster.html").write_text(html, encoding="utf-8")
            row = {
                "handle": "westminster",
                "source": "bat",
                "website": "",
                "email": "",
                "phone": "",
                "contact_status": "needs_enrichment",
                "contact_match_via": "",
            }
            out, _ = enrich_row(row, html_dir=Path(tmp), user_agent="test", fetch_live=False, timeout=5)
            self.assertEqual(out["location"], "ON, Canada")
            self.assertEqual(out["reachable"], "false")
            self.assertEqual(out["contact_status"], "location_only")
            self.assertEqual(out["email"], "")
            self.assertEqual(out["phone"], "")
            self.assertEqual(out["website"], "")


class RatesTests(unittest.TestCase):
    def test_rates(self):
        rows = [
            {"website": "https://a.example", "email": "", "phone": "", "location": "FL, United States", "reachable": "true", "member_page_fetch_status": "ok"},
            {"website": "", "email": "", "phone": "", "location": "CN, Italy", "reachable": "false", "member_page_fetch_status": "ok"},
        ]
        rates = match_rates(rows)
        self.assertEqual(rates["rows"], 2)
        self.assertEqual(rates["website"], 1)
        self.assertEqual(rates["location"], 2)
        self.assertEqual(rates["reachable"], 1)
        self.assertEqual(rates["website_rate"], 0.5)
        self.assertEqual(rates["location_rate"], 1.0)
        self.assertIn("enrichment rates on 2 rows", format_rates(rates))


if __name__ == "__main__":
    unittest.main()
