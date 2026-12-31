// BeforeAfterPair.swift — one place of the car, or the whole of it, in two frames side by side.
//
// Each frame says what it shows and the day it was taken. Which two is never guessed here from the dates: that once paired an
// interior with a VIN plate. They come from the owner's own pick or from vehicle_place_states (VehiclePlaces.swift).

import SwiftUI

struct BeforeAfterPair: View {
    struct Side: Equatable {
        let url: String?
        let words: String
        let day: String?
    }
    let title: String
    let id: String
    let before: Side
    let after: Side
    var note = ""
    /// 0 the frame before, 1 the one after.
    let open: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            Text(title).font(.subheadline.weight(.semibold))
            HStack(alignment: .top, spacing: NukeSpace.sm) {
                frame(before, 0)
                frame(after, 1)
            }
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func frame(_ side: Side, _ index: Int) -> some View {
        Button { open(index) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Color(.secondarySystemFill)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        CachedAsyncImage(url: NukeImage.thumb(side.url, width: 600)) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: NukeRadius.small, style: .continuous))
                Text(side.words).font(.subheadline).padding(.top, NukeSpace.xs)
                if let day = side.day { Text(day).font(.caption).foregroundStyle(.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, index == 0 ? "before" : "after", side.words, side.day].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("vehicle.place.\(id).\(index == 0 ? "before" : "after")")
    }
}
