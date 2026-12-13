// TitleBackedOwnership.swift — one ownership definition for the profile's Builder history,
// the Garage tab's counts line and a visitor's fleet: a vehicle is owned only when an approved
// title verification backs it (ownership_verifications, status approved). A purchase document,
// an account statement or a garage relationship of "owner" without a title is not counted as owned.
//
// Why three numbers differed for Skylar (read 2026-12-09):
//   Builder history said 4 owned: 1973 GMC K5 and 1977 Blazer (title) plus 1983 GMC K2500 and
//     1995 Suburban 2500 (purchase document only; the garage lists both as previously owned).
//   The garage said 5 owned: K5, Blazer, 1984 K10 SWB, 1971 GMC Suburban, 1973 Chevrolet K20.
//   The visitor fleet showed 3: K5, Blazer, 1984 K10 SWB (approved titles, public).
//   Title-backed owned = 3: 1973 GMC K5, 1977 Blazer, 1984 Chevrolet K10 SWB.
//
// ownership_verifications is readable only by the account itself (RLS: auth.uid() = user_id), so a
// visitor cannot read the title rows directly. The visitor's count comes from
// profile_vehicle_relationships_read_v1, which already shows owner to a visitor only when a title backs it.

import Foundation
import Supabase

enum TitleBackedOwnership {
    /// Approved title verifications for the signed-in account. Nil when the read failed: unknown, not zero.
    static func approvedTitleVehicleIds(userId: String) async -> Set<String>? {
        struct Row: Decodable { let vehicle_id: String }
        do {
            let rows: [Row] = try await SupabaseService.client.from("ownership_verifications")
                .select("vehicle_id")
                .eq("user_id", value: userId)
                .eq("status", value: "approved")
                .execute().value
            return Set(rows.map { $0.vehicle_id.lowercased() })
        } catch {
            NSLog("NukeCapture title verifications read failed: %@", String(describing: error))
            return nil
        }
    }

    /// Re-labels ownership classes so "owned" is the title-backed set.
    /// A vehicle the reader called owner without a title becomes unresolved; a vehicle with a title
    /// becomes owner even if the reader left it ambiguous. Nil titles leaves the reader's classes.
    static func classes(vehicles: [VehicleRelationshipsRead.Vehicle],
                        counts: [String: Int],
                        titleIds: Set<String>?) -> [String: Int] {
        guard let titleIds else { return counts }
        guard !vehicles.isEmpty else { return counts }
        var out: [String: Int] = [:]
        for v in vehicles {
            let cls = (v.ownership_class ?? "").lowercased()
            let titled = titleIds.contains(v.vehicle_id.lowercased())
            let key: String
            if titled {
                key = "owner"
            } else if cls == "owner" {
                key = "ambiguous"
            } else {
                key = cls.isEmpty ? "no_evidence" : cls
            }
            out[key, default: 0] += 1
        }
        return out
    }
}
