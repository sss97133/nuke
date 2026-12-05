// WorkMarbleMotionTests.swift — the Live Activity marble's motion and the tilt it is sent.
//
// The marble has one pose per update and eases between them, so the checks are on the poses: no step is
// larger than the part's own turn allows (nothing jumps back when a counter wraps), nothing leaves the
// marble's size, the tilt is rounded and gated, and a state from a build without tilt still decodes.
// Pure numbers; no ActivityKit.

import XCTest
@testable import NukeCapture

final class WorkMarbleMotionTests: XCTestCase {
    private typealias Motion = NukeMarbleMotion

    private func poses(_ beats: Range<Int>) -> [Motion.Pose] { beats.map { Motion.pose(beat: $0) } }

    /// The old marble ran its mesh point along a line by `beat % 8` and snapped back at the wrap. Now a
    /// part that swings `reach` at `step` radians a beat can move at most `reach * |step|` in one beat
    /// (a chord is never longer than its arc), at every beat including 7→8, 15→16 and 63→64.
    func testNoPartJumpsAtAnyBeat() {
        let all = poses(0..<130)
        for i in 1..<all.count {
            let a = all[i - 1], b = all[i]
            let slack = 1e-9
            XCTAssertLessThanOrEqual(abs(b.meshCentre.x - a.meshCentre.x), Motion.meshCentreReach * Motion.Step.centreX + slack, "beat \(i)")
            XCTAssertLessThanOrEqual(abs(b.meshCentre.y - a.meshCentre.y), Motion.meshCentreReach * Motion.Step.centreY + slack, "beat \(i)")
            XCTAssertLessThanOrEqual(abs(b.top - a.top), Motion.meshSideReach * Motion.Step.top + slack, "beat \(i)")
            XCTAssertLessThanOrEqual(abs(b.right - a.right), Motion.meshSideReach * Motion.Step.right + slack, "beat \(i)")
            XCTAssertLessThanOrEqual(abs(b.bottom - a.bottom), Motion.meshSideReach * Motion.Step.bottom + slack, "beat \(i)")
            XCTAssertLessThanOrEqual(abs(b.left - a.left), Motion.meshSideReach * Motion.Step.left + slack, "beat \(i)")
            XCTAssertLessThanOrEqual(hypot(b.massA.x - a.massA.x, b.massA.y - a.massA.y), Motion.massOrbitA * abs(Motion.Step.massA) + slack, "beat \(i)")
            XCTAssertLessThanOrEqual(hypot(b.massB.x - a.massB.x, b.massB.y - a.massB.y), Motion.massOrbitB * abs(Motion.Step.massB) + slack, "beat \(i)")
            XCTAssertLessThanOrEqual(hypot(b.highlight.x - a.highlight.x, b.highlight.y - a.highlight.y),
                                     Motion.highlightOrbit * abs(Motion.Step.massA) + slack, "beat \(i)")
        }
    }

    /// Every beat is a new pose: the marble never repeats the one before it.
    func testEveryBeatMoves() {
        let all = poses(0..<130)
        for i in 1..<all.count { XCTAssertNotEqual(all[i], all[i - 1], "beat \(i)") }
    }

    /// Whatever the beat and the tilt, the marble stays inside its size: each axis only shrinks, the masses'
    /// and the highlight's centres stay inside the circle, the mesh keeps its points on the square, and the
    /// mesh slides less than the 6% it is drawn oversize by.
    func testNothingLeavesTheMarble() {
        var tilts: [(Double?, Double?)] = [(nil, nil)]
        for x in stride(from: -1.0, through: 1.0, by: 0.5) {
            for y in stride(from: -1.0, through: 1.0, by: 0.5) { tilts.append((x, y)) }
        }
        for beat in 0..<200 {
            for (x, y) in tilts {
                let p = Motion.pose(beat: beat, tiltX: x, tiltY: y)
                let at = "beat \(beat) tilt \(String(describing: x)),\(String(describing: y))"
                XCTAssertLessThanOrEqual(p.squash.width, 1, at)
                XCTAssertLessThanOrEqual(p.squash.height, 1, at)
                XCTAssertGreaterThanOrEqual(min(p.squash.width, p.squash.height), 0.9, at)
                XCTAssertLessThan(hypot(p.massA.x, p.massA.y), 0.5, at)
                XCTAssertLessThan(hypot(p.massB.x, p.massB.y), 0.5, at)
                XCTAssertLessThan(hypot(p.highlight.x, p.highlight.y), 0.5, at)
                for v in [p.meshCentre.x, p.meshCentre.y, p.top, p.right, p.bottom, p.left] {
                    XCTAssertGreaterThan(v, 0.2, at)
                    XCTAssertLessThan(v, 0.8, at)
                }
                XCTAssertLessThan(max(abs(p.drift.width), abs(p.drift.height)), 0.06, at)
            }
        }
    }

    /// One axis gives on even beats, the other on odd ones.
    func testSquashAlternates() {
        let even = Motion.pose(beat: 4), odd = Motion.pose(beat: 5)
        XCTAssertEqual(even.squash.width, 1)
        XCTAssertEqual(even.squash.height, 1 - Motion.squashDepth, accuracy: 1e-9)
        XCTAssertEqual(odd.squash.width, 1 - Motion.squashDepth, accuracy: 1e-9)
        XCTAssertEqual(odd.squash.height, 1)
    }

    /// The masses and the highlight settle toward the low side: by 18% and 12% of the size at full tilt,
    /// in the tilt's direction, and not at all with no reading.
    func testMassesSettleToTheLowSide() {
        let level = Motion.pose(beat: 11)
        XCTAssertEqual(Motion.pose(beat: 11, tiltX: nil, tiltY: nil), level)
        XCTAssertEqual(Motion.pose(beat: 11, tiltX: 0, tiltY: 0), level)

        let upright = Motion.pose(beat: 11, tiltX: 0, tiltY: 1)
        XCTAssertEqual(upright.massA.y - level.massA.y, Motion.massLean, accuracy: 1e-9)
        XCTAssertEqual(upright.massB.y - level.massB.y, Motion.massLean, accuracy: 1e-9)
        XCTAssertEqual(upright.massA.x, level.massA.x, accuracy: 1e-9)
        XCTAssertEqual(upright.highlight.y - level.highlight.y, Motion.highlightLean, accuracy: 1e-9)

        let left = Motion.pose(beat: 11, tiltX: -0.5, tiltY: 0)
        XCTAssertEqual(left.massA.x - level.massA.x, -Motion.massLean * 0.5, accuracy: 1e-9)

        // A reading longer than 1 (both axes near full) leans no further than full tilt.
        let corner = Motion.pose(beat: 11, tiltX: 1, tiltY: 1)
        XCTAssertEqual(hypot(corner.massA.x - level.massA.x, corner.massA.y - level.massA.y), Motion.massLean, accuracy: 1e-9)
        // Only the masses and highlight lean; the mesh, squash and drift do not.
        XCTAssertEqual(upright.meshCentre, level.meshCentre)
        XCTAssertEqual(upright.squash, level.squash)
        XCTAssertEqual(upright.drift, level.drift)
    }

    /// The finished marble is at rest: the same pose at any beat and any tilt, unsquashed.
    func testFinishedMarbleIsStill() {
        let rest = Motion.pose(beat: 0, still: true)
        XCTAssertEqual(Motion.pose(beat: 37, tiltX: 0.7, tiltY: -0.4, still: true), rest)
        XCTAssertEqual(rest.squash, CGSize(width: 1, height: 1))
        XCTAssertEqual(rest.drift, .zero)
    }

    // MARK: Tilt

    func testTiltIsHeldToTheScaleAndRoundedToTenths() {
        XCTAssertEqual(NukeWorkTilt.reading(x: 0.3449, y: -0.96), .init(x: 0.3, y: -1))
        XCTAssertEqual(NukeWorkTilt.reading(x: 1.7, y: -3), .init(x: 1, y: -1))
        XCTAssertEqual(NukeWorkTilt.reading(x: 0.04, y: -0.04), .init(x: 0, y: 0))
        XCTAssertEqual(NukeWorkTilt.reading(x: .nan, y: .infinity), .init(x: 0, y: 0))
        // A steady hand: readings that wobble inside one tenth send the same value.
        XCTAssertEqual(NukeWorkTilt.reading(x: 0.512, y: 0.791), NukeWorkTilt.reading(x: 0.549, y: 0.752))
    }

    func testTiltUpdateNeedsAChangeAndASecond() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let held = NukeWorkTilt.Reading(x: 0, y: 0.9)
        // Nothing sent yet: the first reading goes.
        XCTAssertTrue(NukeWorkTilt.shouldSend(last: nil, lastAt: .distantPast, now: held, at: t0))
        // One tenth on one axis, or on both (0.14), is under the 0.15 threshold.
        XCTAssertFalse(NukeWorkTilt.shouldSend(last: held, lastAt: t0, now: .init(x: 0.1, y: 0.9), at: t0.addingTimeInterval(5)))
        XCTAssertFalse(NukeWorkTilt.shouldSend(last: held, lastAt: t0, now: .init(x: 0.1, y: 0.8), at: t0.addingTimeInterval(5)))
        // Two tenths is over it, once a second has passed since the last send.
        let tipped = NukeWorkTilt.Reading(x: 0.2, y: 0.9)
        XCTAssertFalse(NukeWorkTilt.shouldSend(last: held, lastAt: t0, now: tipped, at: t0.addingTimeInterval(0.6)))
        XCTAssertTrue(NukeWorkTilt.shouldSend(last: held, lastAt: t0, now: tipped, at: t0.addingTimeInterval(1)))
        XCTAssertEqual(NukeWorkTilt.change(held, tipped), 0.2, accuracy: 1e-9)
    }

    // MARK: The state on the wire

    /// An activity started by a build without tilt (or without beat) still decodes; the new fields are nil.
    func testStateFromAnOlderBuildDecodes() throws {
        let old = #"{"phase":"analyzing","completed":3,"total":17,"toUpload":0,"failed":0,"beat":5}"#
        let state = try JSONDecoder().decode(NukeWorkAttributes.ContentState.self, from: Data(old.utf8))
        XCTAssertEqual(state.beat, 5)
        XCTAssertNil(state.tiltX)
        XCTAssertNil(state.tiltY)
        let older = #"{"phase":"uploading","completed":0,"toUpload":4,"failed":0}"#
        XCTAssertNil(try JSONDecoder().decode(NukeWorkAttributes.ContentState.self, from: Data(older.utf8)).beat)
    }

    /// The tilt costs under 40 bytes of the state, and round-trips as the tenths it was sent as.
    func testTiltIsSmallOnTheWire() throws {
        var state = NukeWorkAttributes.ContentState(phase: .analyzing, completed: 3, total: 17, toUpload: 0,
                                                    failed: 0, etaMinutes: nil, detail: nil)
        state.beat = 99
        let without = try JSONEncoder().encode(state).count
        let reading = NukeWorkTilt.reading(x: -0.3449, y: 0.96)
        state.tiltX = reading.x
        state.tiltY = reading.y
        let data = try JSONEncoder().encode(state)
        XCTAssertLessThanOrEqual(data.count - without, 40)
        let back = try JSONDecoder().decode(NukeWorkAttributes.ContentState.self, from: data)
        XCTAssertEqual(back.tiltX, -0.3)
        XCTAssertEqual(back.tiltY, 1)
        XCTAssertEqual(back, state)
    }

    /// The fullest state the app sends (photo and marks at their cap) still fits ActivityKit's 4 KB with tilt.
    func testFullStateWithTiltFitsTheCap() throws {
        var state = NukeWorkAttributes.ContentState(phase: .analyzing, completed: 1_234, total: 12_345, toUpload: 999,
                                                    failed: 12, etaMinutes: 120, detail: "on 1977 Chevrolet K5 Blazer")
        state.photo = Data(count: NukeWorkAttributes.ContentState.inlineByteCap)
        state.year = 1977; state.makeName = "Chevrolet"; state.model = "K5 Blazer"; state.caption = "Engine bay"
        state.beat = 99_999
        state.tiltX = -0.7; state.tiltY = -0.7
        XCTAssertLessThan(try JSONEncoder().encode(state).count, 4_096)
    }
}
