// Config.swift — public connection constants for L'Officiel Concierge.
//
// FORKED from the capture app's Config; the capture pipeline constants are
// dropped (no photos, no sites, no sync). The URL and anon key are PUBLIC BY
// DESIGN — same values every browser loading nuke.ag ships. Write authority
// comes from the signed-in user's JWT; the service-role key must NEVER
// appear in this app.

import Foundation

enum Config {
    // ─── Supabase project (the Nuke mainframe) ───────────────────────────────
    static let supabaseURL = URL(string: "https://qkgaybvrernstplzjaam.supabase.co")!
    static let supabaseAnonKey =
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9." +
        "eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InFrZ2F5YnZyZXJuc3RwbHpqYWFtIiwicm9sZSI6ImFub24iLCJpYXQiOjE3MzgzNjkwMjEsImV4cCI6MjA1Mzk0NTAyMX0." +
        "lw3dTV1mE1vf7OXDpBLCulj82SoqqXR2eAVLc4wfDlk"

    /// The grounding organ (P2). All fact reads go through here — the app
    /// never invents a price and never reads raw tables.
    static let groundFunctionURL = supabaseURL.appendingPathComponent("functions/v1/concierge-ground")

    // ─── OAuth (mirrors the capture app's gating contract) ───────────────────
    static let enableGoogleSignIn = false
    static let enableGithubSignIn = false
    /// Must be registered in project.yml CFBundleURLTypes AND the Supabase
    /// Auth redirect allow-list before the web-sheet providers go live.
    static let oauthRedirectURL = URL(string: "ag.nuke.lofficiel://login-callback")!

    // ─── Brief vocabulary (tenant-zero: St Barth) ────────────────────────────
    /// Need slugs the brief composer offers. Slugs match dependency_rules /
    /// concierge-ground's NEED_CATEGORY map; display names are form, not fact.
    static let needVocabulary: [(slug: String, label: String)] = [
        ("villa_stay", "Villa stay"),
        ("chef", "Private chef"),
        ("yacht_day", "Yacht day"),
        ("transport", "Transport"),
        ("provisioning", "Provisioning"),
        ("experience", "Experiences"),
        ("dining", "Dining"),
        ("shopping", "Shopping"),
    ]

    // ─── The house (tenant-zero: Saint Barth Media Group) ────────────────────
    /// The publisher's own org row — the app's "about the house" profile door.
    /// Real prod org (L'Officiel St Barth, lofficielstbarth.com); its IG feed
    /// appears here the day @lofficielstbarth connects its account.
    static let houseOrgId = "eeff72cc-f871-414d-923b-13bb053267e4"
    static let houseOrgName = "L'Officiel St Barth"
}
