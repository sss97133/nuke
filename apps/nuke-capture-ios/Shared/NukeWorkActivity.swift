// NukeWorkActivity.swift — the Live Activity contract shared by the app and the widget extension.
//
// One activity: the photo work in motion (phone → server upload, then server analysis). The app
// starts, updates and ends it (WorkLiveActivityController); the extension only draws it
// (Widgets/NukeWorkLiveActivity.swift). Compiled into BOTH targets, so it carries no app types.
//
// Every number here is a count the app read from its own queue or from capture_upload_status rows.
// When the size of the job is unknown, `total` is nil and the views draw an indeterminate state;
// nothing is estimated to fill a gap.

import ActivityKit
import CoreGraphics
import Foundation

struct NukeWorkAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable {
            /// Photos are leaving the phone.
            case uploading
            /// Uploaded photos are being read on the server.
            case analyzing
            /// Finished; shown briefly before the activity dismisses itself.
            case done
        }

        var phase: Phase
        /// Photos finished in this run (analysis: settled rows; upload: none counted, 0).
        var completed: Int
        /// The run's size when it is known; nil = indeterminate.
        var total: Int?
        /// Photos still to leave the phone (0 when none are owed).
        var toUpload: Int
        var failed: Int
        /// Minutes left, only from a measured upload rate. nil = no honest estimate.
        var etaMinutes: Int?
        /// Optional plain-words context ("on 1973 Firebird").
        var detail: String?
        /// The photo the server read most recently in this run: a tiny JPEG (≤ `photoByteCap`) carried
        /// inline, because the extension has no network and no App Group. The widget puts it under
        /// system Liquid Glass. nil until a frame lands.
        var photo: Data? = nil
        /// What the server called that photo ("Engine bay"), from get_analysis_stream. nil = not read yet.
        var caption: String? = nil
        /// The vehicle the photo is on, as its row says (get_analysis_stream). All nil when the photo is
        /// not on a vehicle yet.
        var year: Int? = nil
        var makeName: String? = nil
        var model: String? = nil
        /// The vehicle's identity artwork as Postgres binds it (`vehicle_identity_artwork(vehicle_id)`,
        /// presentation roles with status "selected": period-sourced cuts, never bundled or drawn here).
        /// Each is the cut's coverage as a small gray PNG mask (white = ink), drawn white. Empty when the
        /// vehicle has no bound artwork; then the year and model show as type.
        var marks: [Mark]? = nil
        struct Mark: Codable, Hashable {
            /// "year", "make" or "model".
            var role: String
            var mask: Data
            /// Width ÷ height of the cut.
            var aspect: Double
        }
        /// Bumped by the app while it runs; the marble's highlight drifts one step per beat (Live
        /// Activities animate only between updates). nil on activities started by older builds.
        var beat: Int? = nil
        /// Which way is down across the screen, from the phone's gravity when this update was sent:
        /// x to the right, y toward the bottom edge, each -1...1 in steps of 0.1 (`NukeWorkTilt`).
        /// (0, 1) is the phone held upright, (0, 0) lying flat. nil when the phone gave no reading
        /// (older builds, Low Power Mode, the simulator); the marble then moves by `beat` alone.
        var tiltX: Double? = nil
        var tiltY: Double? = nil

        /// ActivityKit caps the whole encoded state near 4 KB; base64 inflates by 4/3. Photo and marks
        /// share `inlineByteCap` raw bytes; marks take at most `markByteBudget` and the photo the rest.
        static let photoByteCap = 2_300
        static let markByteBudget = 1_300
        static let inlineByteCap = 2_500

        var fraction: Double? {
            guard let total, total > 0 else { return nil }
            return min(1, max(0, Double(completed) / Double(total)))
        }

        /// "Analyzing 12 / 40 photos", "Uploading 37 photos", "Done · 40 photos read".
        var headline: String {
            switch phase {
            case .analyzing:
                if let total { return "Analyzing \(NukeWorkFormat.count(completed)) / \(NukeWorkFormat.count(total)) photos" }
                return "Analyzing photos"
            case .uploading:
                return toUpload > 0 ? "Uploading \(NukeWorkFormat.count(toUpload)) \(toUpload == 1 ? "photo" : "photos")" : "Uploading photos"
            case .done:
                let n = total ?? completed
                if n > 0 { return "Done · \(NukeWorkFormat.count(n)) \(n == 1 ? "photo" : "photos")" }
                return "Done"
            }
        }

        /// The secondary line under the headline: failures, owed uploads, ETA, context. nil when nothing to add.
        var subline: String? {
            var parts: [String] = []
            if phase == .analyzing, toUpload > 0 { parts.append("\(NukeWorkFormat.count(toUpload)) more to upload") }
            if let etaMinutes, phase == .uploading { parts.append(NukeWorkFormat.eta(etaMinutes)) }
            if failed > 0 { parts.append("\(NukeWorkFormat.count(failed)) failed") }
            if let detail, !detail.isEmpty { parts.append(detail) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }

        /// The compact trailing text: percent when the size is known, else the owed count, else nothing.
        var compactValue: String? {
            if phase == .done { return nil }
            if let fraction { return "\(Int((fraction * 100).rounded(.down)))%" }
            if toUpload > 0 { return NukeWorkFormat.short(toUpload) }
            return nil
        }
    }

    /// Fixed for the activity's life: what kind of work it follows.
    var kind: String = "photos"
}

enum NukeWorkFormat {
    /// The tap target: opens the app on the per-photo list (MainTabView handles the host).
    static let deepLink = URL(string: "ag.nuke.capture://work-progress")!
    static let deepLinkHost = "work-progress"

    static func count(_ n: Int) -> String { n.formatted(.number.grouping(.automatic)) }

    /// Compact-width count: 1240 → "1.2k".
    static func short(_ n: Int) -> String {
        if n < 1000 { return "\(n)" }
        if n < 10_000 { return String(format: "%.1fk", Double(n) / 1000) }
        return "\(n / 1000)k"
    }

    static func eta(_ minutes: Int) -> String {
        if minutes < 1 { return "under a minute left" }
        if minutes < 60 { return "about \(minutes) min left" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "about \(h) h left" : "about \(h) h \(m) min left"
    }
}

// MARK: - Tilt

/// The phone's gravity as the activity carries it. The widget cannot read motion, so the app sends the
/// reading with each update, and sends one extra update when the phone has been tipped far enough.
enum NukeWorkTilt {
    struct Reading: Equatable {
        var x: Double
        var y: Double
    }

    /// A tip of this much (on the -1...1 scale) since the reading last sent is worth an update of its own.
    static let minChange = 0.15
    /// Never more than one tilt update in this many seconds.
    static let minInterval: TimeInterval = 1

    /// Gravity across the screen, held to -1...1 and rounded to tenths, so a steady hand sends one value.
    static func reading(x: Double, y: Double) -> Reading {
        func tenth(_ v: Double) -> Double {
            guard v.isFinite else { return 0 }
            return (min(1, max(-1, v)) * 10).rounded() / 10
        }
        return Reading(x: tenth(x), y: tenth(y))
    }

    /// How far the phone has been tipped between two readings.
    static func change(_ a: Reading, _ b: Reading) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    /// True when `now` should go out on its own: nothing sent yet, or tipped `minChange` or more since the
    /// reading last sent, and `minInterval` has passed since that send.
    static func shouldSend(last: Reading?, lastAt: Date, now: Reading, at: Date) -> Bool {
        guard at.timeIntervalSince(lastAt) >= minInterval else { return false }
        guard let last else { return true }
        // The readings sit on a grid of tenths; a hair under the threshold from rounding still counts.
        return change(last, now) >= minChange - 1e-9
    }
}

// MARK: - The marble's motion

/// Where everything inside the marble sits at one update, as plain numbers so it can be checked. The
/// system draws a Live Activity from its last state and runs no code between updates, so the marble
/// moves only when `beat` or the tilt changes, easing from one pose to the next. Every term is a sine
/// or cosine of the beat times its own step: there is no point where a counter wraps and the picture
/// jumps back.
enum NukeMarbleMotion {
    struct Pose: Equatable {
        /// The colour mesh: its middle point, and where each side's midpoint sits along its side (0...1).
        var meshCentre: CGPoint
        var top: CGFloat
        var right: CGFloat
        var bottom: CGFloat
        var left: CGFloat
        /// The two soft colour masses and the highlight: centres measured from the marble's centre,
        /// as a share of its size (x right, y down).
        var massA: CGPoint
        var massB: CGPoint
        var highlight: CGPoint
        /// The squash: scale on each axis, never above 1, so the marble never draws outside its size.
        var squash: CGSize
        /// How far the mesh slides behind the cut-out, as a share of the size.
        var drift: CGSize
    }

    /// How far the masses lean to the low side at full tilt, as a share of the size.
    static let massLean = 0.18
    static let highlightLean = 0.12
    /// How far each mass circles, as a share of the size.
    static let massOrbitA = 0.16
    static let massOrbitB = 0.14
    /// How much one axis gives on a beat.
    static let squashDepth = 0.05
    static let meshCentreReach = 0.17
    static let meshSideReach = 0.14
    static let driftReach = 0.05
    /// Where the highlight rests: upper left.
    static let highlightRestX = -0.17
    static let highlightRestY = -0.19
    static let highlightOrbit = 0.04

    /// Radians each part turns per beat. None is a simple fraction of a turn, so the parts never fall
    /// back into step.
    enum Step {
        static let centreX = 0.91, centreY = 1.27
        static let top = 0.73, right = 1.13, bottom = 0.59, left = 1.41
        static let massA = 0.83, massB = -1.19
        static let drift = 2.399963
    }

    /// The low side as a vector no longer than 1; zero with no reading.
    static func lowSide(tiltX: Double?, tiltY: Double?) -> CGVector {
        guard let tiltX, let tiltY, tiltX.isFinite, tiltY.isFinite else { return .zero }
        let length = (tiltX * tiltX + tiltY * tiltY).squareRoot()
        let k = length > 1 ? 1 / length : 1
        return CGVector(dx: tiltX * k, dy: tiltY * k)
    }

    /// `still` is the finished marble: everything at rest, level, unsquashed.
    static func pose(beat: Int, tiltX: Double? = nil, tiltY: Double? = nil, still: Bool = false) -> Pose {
        let b = still ? 0 : Double(beat)
        let low = still ? CGVector.zero : lowSide(tiltX: tiltX, tiltY: tiltY)
        let lx = Double(low.dx), ly = Double(low.dy)
        let a = b * Step.massA + 0.6
        let c = b * Step.massB + 3.5
        let even = beat % 2 == 0
        let squash: CGSize = still ? CGSize(width: 1, height: 1)
            : CGSize(width: even ? 1 : 1 - squashDepth, height: even ? 1 - squashDepth : 1)
        let drift: CGSize = still ? .zero
            : CGSize(width: driftReach * cos(b * Step.drift), height: driftReach * sin(b * Step.drift))
        return Pose(
            meshCentre: CGPoint(x: 0.5 + meshCentreReach * cos(b * Step.centreX + 0.4),
                                y: 0.5 + meshCentreReach * sin(b * Step.centreY + 1.1)),
            top: CGFloat(0.5 + meshSideReach * sin(b * Step.top + 0.2)),
            right: CGFloat(0.5 + meshSideReach * sin(b * Step.right + 2.0)),
            bottom: CGFloat(0.5 + meshSideReach * sin(b * Step.bottom + 4.1)),
            left: CGFloat(0.5 + meshSideReach * sin(b * Step.left + 5.3)),
            massA: CGPoint(x: massOrbitA * cos(a) + massLean * lx, y: massOrbitA * sin(a) + massLean * ly),
            massB: CGPoint(x: massOrbitB * cos(c) + massLean * lx, y: massOrbitB * sin(c) + massLean * ly),
            highlight: CGPoint(x: highlightRestX + highlightOrbit * cos(a) + highlightLean * lx,
                               y: highlightRestY + highlightOrbit * sin(a) + highlightLean * ly),
            squash: squash,
            drift: drift)
    }
}
