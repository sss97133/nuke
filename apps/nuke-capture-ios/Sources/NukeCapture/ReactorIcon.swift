// ReactorIcon.swift — the Home Screen icon is the user's activity.
//
// The icon is a glass marble with one bent line of light (Icons/Reactor*.icon, Icon Composer),
// in four states: molten, lit, dim, unlit. The state comes from the database, never from the phone:
//
//   get_my_reaction_state()  → { state, active_days_7, last_active_day, days_since_active, as_of }
//   reaction_state_rule      → the thresholds (goated / active / dormant / chopped), as rule rows
//
// ReactorActive is the primary icon (first launch, the App Store); signing out leaves the last state. The others are
// alternates (project.yml ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES). iOS only lets a foreground
// app change its icon and shows a one-line system notice each time, so the swap runs on
// foreground and only when the state actually changes; a user who stops opening the app sees the
// decay the next time they open it.

import SwiftUI
import UIKit
import Supabase

enum ReactorState: String, Decodable, CaseIterable {
    case goated, active, dormant, chopped

    /// The compiled icon name; nil = the primary icon (ReactorActive).
    var iconName: String? {
        switch self {
        case .active:  return nil
        case .goated:  return "ReactorGoated"
        case .dormant: return "ReactorDormant"
        case .chopped: return "ReactorChopped"
        }
    }
}

/// One get_my_reaction_state() answer (exact jsonb keys).
struct ReactorReading: Decodable {
    let state: ReactorState
    let active_days_7: Int
    let last_active_day: String?
    let days_since_active: Int?
    let as_of: String
}

@MainActor
enum ReactorIcon {
    /// Reads the caller's state and swaps the icon if it changed. Signed out → leave the icon as it is:
    /// on a cold launch the session can restore after the first call, and a swap to primary and back
    /// would show the system notice twice.
    static func refresh(signedIn: Bool) async {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        let target: ReactorState
        #if DEBUG
        if let forced = ProcessInfo.processInfo.environment["NUKE_DEBUG_REACTOR"].flatMap(ReactorState.init(rawValue:)) {
            await apply(forced.iconName)
            return
        }
        #endif
        guard signedIn else { return }
        do {
            let reading: ReactorReading? = try await SupabaseService.client
                .rpc("get_my_reaction_state")
                .execute()
                .value
            guard let reading else { return }
            target = reading.state
        } catch {
            // Keep whatever icon is showing; a failed read is not a state.
            NSLog("ReactorIcon: get_my_reaction_state failed: %@", String(describing: error))
            return
        }
        await apply(target.iconName)
    }

    private static func apply(_ name: String?) async {
        guard UIApplication.shared.applicationState == .active,
              UIApplication.shared.alternateIconName != name else { return }
        do {
            try await UIApplication.shared.setAlternateIconName(name)
        } catch {
            NSLog("ReactorIcon: setAlternateIconName(%@) failed: %@", name ?? "primary", String(describing: error))
        }
    }
}
