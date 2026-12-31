// VehiclePlaces.swift — what happened to a place on the car, told by its photographs: rusted through until one day, a new
// panel in from another.
//
// One read, the web's: vehicle_place_states(p_vehicle_id), any viewer, null for a car the viewer may not open. The database
// says which places are followed, what their photographs show and on which days, and which two belong side by side (`pair`:
// the damage as the job began, the new part on a photograph that also answers for a bought one). The phone puts that in
// words and opens the photographs; a place where no new part has been seen says so.

import Supabase
import SwiftUI

struct VehiclePlaces: Decodable, Equatable {
    struct Photo: Decodable, Equatable { let image_id: UUID; let image_url: String }
    struct Day: Decodable, Equatable { let day: String; let sample: [Photo] }
    struct State: Decodable, Equatable {
        let state: String
        let fitted: Bool
        let first_day: String
        let last_day: String
        let photos: Int
        let days: [Day]
    }
    struct Part: Decodable, Equatable { let bought_on: String? }
    struct Shot: Decodable, Equatable { let image_id: UUID; let image_url: String; let day: String; let state: String; var part: Part? = nil }
    struct Pair: Decodable, Equatable { let before: Shot; let after: Shot }
    struct Place: Decodable, Equatable, Identifiable {
        let place_key: String
        let place: String
        let side: String?
        let replaced_on: String?
        let states: [State]
        var pair: Pair? = nil
        var id: String { [place_key, side].compactMap { $0 }.joined(separator: ".") }
    }
    let places: [Place]?

    static func read(_ vehicleId: String) async -> [Place]? {
        do {
            let read: VehiclePlaces? = try await SupabaseService.client
                .rpc("vehicle_place_states", params: ["p_vehicle_id": vehicleId]).execute().value
            return read?.places ?? []
        } catch {
            NSLog("NukeCapture place states failed: %@", String(describing: error))
            return nil
        }
    }

    /// The registry's label in its first wording, as the web prints it: "Rust-Through/Perforation" reads "Rust-through".
    static func words(_ label: String) -> String {
        let first = label.split(separator: "/").first.map(String.init) ?? label
        return first.prefix(1).uppercased() + first.dropFirst().lowercased()
    }
    /// "2021-07-18" is the day where the photograph was taken: printed as it stands, in no other time zone.
    static func day(_ iso: String) -> String { MarketWeekend.day(iso, "MMM d, yyyy") }
}

extension VehiclePlaces.State {
    var name: String { VehiclePlaces.words(state) }
}

extension VehiclePlaces.Place {
    /// "Rocker panel, driver side"
    var title: String { VehiclePlaces.words(place) + (side.map { ", \($0) side" } ?? "") }

    /// How the place was seen last: the newest day, and of two states on it the one in more photographs.
    var latest: VehiclePlaces.State? { states.max { ($0.last_day, $0.photos) < ($1.last_day, $1.photos) } }

    /// Damage photographed again after the last photograph of the new part. A pair alone would hide it.
    var returned: VehiclePlaces.State? {
        guard let fitted = states.filter(\.fitted).map(\.last_day).max() else { return nil }
        return states.filter { !$0.fitted && $0.last_day > fitted }.max { $0.last_day < $1.last_day }
    }

    /// Under a pair: when the part was bought, and damage seen again since.
    var pairNote: String {
        [pair?.after.part?.bought_on.map { "Part bought \(VehiclePlaces.day($0))" },
         returned.map { "\($0.name) seen again \(VehiclePlaces.day($0.last_day))" }].compactMap { $0 }.joined(separator: "\n")
    }

    /// Without a pair: what was seen last and when, and that no new part has been.
    var lastSeen: [String] {
        guard let latest else { return [] }
        if latest.fitted { return ["\(latest.name), \(VehiclePlaces.day(latest.first_day))"] }
        return ["\(latest.name), last seen \(VehiclePlaces.day(latest.last_day))", replaced_on == nil ? "Not seen replaced" : nil].compactMap { $0 }
    }
}

extension VehicleGalleryImage {
    /// A photograph a reader named, with the day it gives. The viewer needs no more; its analysis reads the whole row.
    init(id: UUID, url: String, day: String) {
        self.init(id: id, image_url: url, thumbnail_url: nil, is_primary: nil, taken_at: day, labels: nil, ai_processing_status: nil,
                  image_category: nil, created_at: nil, vision_gate_agent_reasoning: nil)
    }
}

/// The page's before and after: the pair the owner picked himself, when he has, then every place the photographs tell of.
struct VehicleBeforeAfterSection: View {
    let vehicleId: String
    let viewerId: String?
    let picked: [VehicleGalleryImage]
    /// Opens a photograph's analysis on the page.
    let analyze: (VehicleGalleryImage) -> Void

    private struct Shown: Identifiable { let id = UUID(); let photos: [VehicleGalleryImage]; let start: Int }
    @State private var places: [VehiclePlaces.Place] = []
    @State private var shown: Shown?
    @State private var asked: VehicleGalleryImage?

    var body: some View {
        VStack(spacing: 0) {
            if picked.count == 2 || !places.isEmpty {
                VehicleBeforeAfterCard(places: places, picked: picked) { shown = Shown(photos: $0, start: $1) }
            }
        }
        .task(id: "\(vehicleId)|\(viewerId ?? "")") {
            let read = await VehiclePlaces.read(vehicleId)
            if !Task.isCancelled { places = read ?? [] }
        }
        .fullScreenCover(item: $shown, onDismiss: openAnalysis) { shown in
            FullScreenGalleryView(photos: shown.photos, startIndex: shown.start) { photo in
                asked = photo
                self.shown = nil
            }
        }
    }

    private func openAnalysis() {
        guard let photo = asked else { return }
        asked = nil
        Task { analyze((try? await VehicleImageLoader.image(id: photo.id))?.first ?? photo) }
    }
}

/// The render, separate from the read so a fixture drives it directly.
struct VehicleBeforeAfterCard: View {
    let places: [VehiclePlaces.Place]
    let picked: [VehicleGalleryImage]
    let open: ([VehicleGalleryImage], Int) -> Void

    /// Without one pair there is no before and after, only how places were seen.
    static func title(_ places: [VehiclePlaces.Place], picked: Bool) -> String {
        picked || places.contains { $0.pair != nil } ? "Before and after" : "Condition in photos"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.lg) {
            Text(Self.title(places, picked: picked.count == 2)).font(.headline)
            if picked.count == 2 {
                BeforeAfterPair(title: "The build", id: "picked",
                                before: .init(url: picked[0].image_url, words: "Before", day: ProfileClock.day(picked[0].taken_at)),
                                after: .init(url: picked[1].image_url, words: "After", day: ProfileClock.day(picked[1].taken_at))) { open(picked, $0) }
            }
            ForEach(places) { place in
                if let pair = place.pair {
                    BeforeAfterPair(title: place.title, id: place.id, before: side(pair.before), after: side(pair.after), note: place.pairNote) {
                        open([pair.before, pair.after].map { VehicleGalleryImage(id: $0.image_id, url: $0.image_url, day: $0.day) }, $0)
                    }
                } else if let latest = place.latest {
                    let photos = latest.days.flatMap { day in day.sample.map { VehicleGalleryImage(id: $0.image_id, url: $0.image_url, day: day.day) } }
                    line(place, photo: photos.last) { open(photos, photos.count - 1) }.disabled(photos.isEmpty)
                }
            }
        }
        .nukeCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle.places")
    }

    private func side(_ shot: VehiclePlaces.Shot) -> BeforeAfterPair.Side {
        .init(url: shot.image_url, words: VehiclePlaces.words(shot.state), day: VehiclePlaces.day(shot.day))
    }

    private func line(_ place: VehiclePlaces.Place, photo: VehicleGalleryImage?, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: NukeSpace.md) {
                CachedAsyncImage(url: NukeImage.thumb(photo?.image_url, width: 240)) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: NukeRadius.small, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.title).font(.subheadline.weight(.semibold))
                    ForEach(place.lastSeen, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vehicle.place.\(place.id)")
    }
}
