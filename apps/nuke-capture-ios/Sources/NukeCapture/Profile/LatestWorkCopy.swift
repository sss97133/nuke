// LatestWorkCopy.swift — the Latest work rows on the profile are titled by the vehicle
// (year make model). get_user_understanding's latest rows carry make and model but no year,
// and a classification that is often just "work session". The year comes from the profile's
// garage read when that read has the vehicle; a missing year is left out, never guessed.

import Foundation

enum LatestWorkCopy {
    /// "1973 Pontiac Firebird". Falls back to make model, then to the reader's own title.
    static func vehicleTitle(year: Int?, make: String?, model: String?, fallback: String) -> String {
        let parts = [year.map(String.init), make, model]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? fallback : parts.joined(separator: " ")
    }

    /// The day's classification, unless it is the generic "work session" (says nothing about the work).
    static func classification(_ title: String?) -> String? {
        guard let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t.lowercased() == "work session" ? nil : t
    }
}
