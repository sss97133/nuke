// Config.swift — where the app reads. Both values are public by design: every browser on nuke.ag gets the same ones.

import Foundation

enum Config {
    static let supabaseURL = URL(string: "https://qkgaybvrernstplzjaam.supabase.co")!
    /// The project's PUBLISHABLE key (public by design, the same value nuke.ag ships).
    /// The legacy JWT anon key was disabled on 2026-10-14: every request signed with it
    /// answers 401 "Legacy API keys are disabled", which is why the August build went dark.
    static let supabaseAnonKey = "sb_publishable_jJ4IIdHqsgd7Gd5c55t-5g_SceqkkXU"
}
