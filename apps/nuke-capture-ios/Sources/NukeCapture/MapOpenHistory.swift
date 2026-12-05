import Foundation

/// Local explicit profile and source opens on Explore Map. Each account opts in on this device.
struct MapOpenHistory {
    enum Kind: String, Codable { case profile, originalListing }
    struct Open: Codable {
        let at: Date
        let vehicle: UUID
        let kind: Kind
    }

    static let standard = MapOpenHistory(defaults: .standard)
    let defaults: UserDefaults
    private let lifetime: TimeInterval = 30 * 86400
    private let maximum = 2_000

    private func key(_ owner: UUID) -> String { "explore.map.opens." + owner.uuidString.lowercased() }
    private func owner(_ viewer: String?, authenticated: String?) -> UUID? {
        guard let viewer, let id = UUID(uuidString: viewer), authenticated.flatMap(UUID.init(uuidString:)) == id else { return nil }
        return id
    }

    func enabled(viewer: String?, authenticated: String?) -> Bool {
        guard let owner = owner(viewer, authenticated: authenticated) else { return false }
        return defaults.bool(forKey: key(owner) + ".enabled")
    }

    func setEnabled(_ enabled: Bool, viewer: String?, authenticated: String?) {
        guard let owner = owner(viewer, authenticated: authenticated) else { return }
        defaults.set(enabled, forKey: key(owner) + ".enabled")
        if !enabled { defaults.removeObject(forKey: key(owner)) }
    }

    private func recent(_ owner: UUID, now: Date) -> [Open] {
        guard let data = defaults.data(forKey: key(owner)),
              let opens = try? JSONDecoder().decode([Open].self, from: data) else { return [] }
        let oldest = now.addingTimeInterval(-lifetime)
        let kept = opens.filter { $0.at >= oldest && $0.at <= now }
        if kept.count != opens.count, let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: key(owner)) }
        return kept
    }

    func record(_ kind: Kind, vehicle: UUID, viewer: String?, authenticated: String?, sharing: Bool, at: Date? = nil, now: Date = Date()) {
        guard sharing, let owner = owner(viewer, authenticated: authenticated),
              defaults.bool(forKey: key(owner) + ".enabled") else { return }
        var opens = recent(owner, now: now)
        opens.append(Open(at: at ?? now, vehicle: vehicle, kind: kind))
        if let data = try? JSONEncoder().encode(opens.suffix(maximum)) { defaults.set(data, forKey: key(owner)) }
    }

    func opens(viewer: String?, authenticated: String?, sharing: Bool, from: Date, before: Date, now: Date = Date()) -> [Open]? {
        guard sharing, let owner = owner(viewer, authenticated: authenticated),
              defaults.bool(forKey: key(owner) + ".enabled") else { return nil }
        return recent(owner, now: now).filter { $0.at >= from && $0.at < before }
    }
}
