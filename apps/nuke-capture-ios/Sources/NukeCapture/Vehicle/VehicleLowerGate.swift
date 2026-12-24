// VehicleLowerGate.swift: when the vehicle screen's lower sections may start. The first screen's reads and the
// sections under it shared one burst of requests, and the header's document (vehicle_profile_read) lost the race.
// The lower sections now wait for that read to return or fail, and never longer than `cap`.

import Foundation
import Observation

@MainActor @Observable
final class VehicleLowerGate {
    /// The longest the lower sections wait. Measured 2026-12-24, signed in, sections held back: the database answered
    /// the read in 0.7 to 2.1 s in 10 of 12 runs, 3.3 and 5.4 s in the others. 3 s leaves a normal read about a second
    /// of network and stops a slow one from holding the page.
    nonisolated static let cap: Duration = .seconds(3)

    private var current: String?
    private var openCar: String?

    func isOpen(_ car: String) -> Bool { openCar == car }

    /// Makes `car` the screen's car. True when it is a different one, so the caller drops what the last one left.
    /// Coming back to the same car keeps its sections open: they are not unloaded and not started a second time.
    @discardableResult
    func begin(_ car: String) -> Bool {
        guard current != car else { return false }
        current = car
        openCar = nil
        return true
    }

    /// Runs the header read and opens the car's sections when it ends, however it ends, or at the cap if it has not.
    func run(_ car: String, cap: Duration = VehicleLowerGate.cap, read: () async -> Void) async {
        begin(car)
        let timer = Task { [weak self] in
            guard (try? await Task.sleep(for: cap)) != nil else { return }
            self?.open(car)
        }
        await read()
        timer.cancel()
        // Cancelled means the screen went away or moved on: the next run opens the sections.
        if !Task.isCancelled { open(car) }
    }

    /// A late read or timer of a car the screen has left opens nothing.
    private func open(_ car: String) {
        if current == car, openCar != car { openCar = car }
    }
}

/// The gallery's exact count is its own request: the photos never wait for it. Paging and "no photos" are decided
/// from the pages alone.
enum VehicleGalleryCount: Equatable {
    /// The first page was short, so it is the whole gallery.
    case known(Int)
    /// More may follow: ask the database.
    case ask

    static func afterFirstPage(_ rows: Int, pageSize: Int) -> VehicleGalleryCount {
        rows < pageSize ? .known(rows) : .ask
    }
}
