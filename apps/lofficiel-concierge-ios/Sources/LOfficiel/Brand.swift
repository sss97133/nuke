// L’Officiel edition. Keep the unbranded operations and data browser available.
import Foundation

enum Brand {
    static let magazineEnabled = true
}

/// The device identity requests are keyed on. Same storage key as before, so existing
/// requests stay attached to this phone.
enum DeviceID {
    static var value: String {
        let key = "lofficiel.concierge.clientId"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }
}
