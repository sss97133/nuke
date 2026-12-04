// ExploreCardSize.swift — Browse's trading card starts at the size of a real one (63 × 88 mm, 1:1 on the glass)
// and only shrinks when the screen can't hold that whole; it is never cropped. Owner, 2026-12-04: "the starting
// size should be 1:1 card size"; "never crop cards". The card sits top-leading; what the screen has beyond it is
// the perimeter.

import UIKit

enum ExploreCardSize {
    /// The printed card, in millimetres (the frames draw in these units: TradingCard's `u = width / 63`).
    static let mm = CGSize(width: 63, height: 88)

    /// Pixels per inch of the panel. iOS exposes no PPI, so this is the published density by class: every iPhone at
    /// 3× is 460 ppi (iPhone 12 onward; the Xcode iPhone Duo profile also declares 460 for both screens), iPhones at
    /// 2× are 326 ppi, iPads 264 ppi (the mini's 326 ppi panel reads 19% small).
    static func ppi(idiom: UIUserInterfaceIdiom, nativeScale: CGFloat) -> CGFloat {
        switch idiom {
        case .pad: return 264
        case .phone: return nativeScale >= 3 ? 460 : 326
        default: return 460
        }
    }

    /// Points per millimetre on this screen.
    static func pointsPerMM(idiom: UIUserInterfaceIdiom, nativeScale: CGFloat) -> CGFloat {
        ppi(idiom: idiom, nativeScale: nativeScale) / max(nativeScale, 1) / 25.4
    }

    /// The least room beside the card for the actions' glass capsule (50 pt and its gap); narrower, they go beneath it.
    static let perimeterColumn: CGFloat = 64
    /// The action row beneath the card (44 pt buttons and the gap above them), when there is no room beside it.
    static let actionRow: CGFloat = 52
    /// The least further room for the card's back (its price analysis) beside the capsule.
    static let perimeterTiles: CGFloat = 240

    /// The card's width in points inside `box` (the visible space between the bars, less the row's margins):
    /// life size when the box holds it, otherwise the largest whole card that fits. Height is width × 88/63.
    static func width(box: CGSize, pointsPerMM: CGFloat) -> CGFloat {
        let life = mm.width * pointsPerMM
        guard box.width > 0, box.height > 0 else { return life }
        return max(0, min(life, box.width, box.height * mm.width / mm.height))
    }
}

/// Screenshot loop and UI tests: NUKE_DEBUG_ORIENTATION=landscape|portrait turns the scene, so a headless
/// simulator (which XCUIDevice can't rotate) still shows the landscape layout. DEBUG only, never ships.
enum ExploreDebugOrientation {
    @MainActor static func apply() {
        #if DEBUG
        let asked = ProcessInfo.processInfo.environment["NUKE_DEBUG_ORIENTATION"]
        guard asked == "landscape" || asked == "portrait",
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: asked == "landscape" ? .landscapeRight : .portrait)) { _ in }
        #endif
    }
}
