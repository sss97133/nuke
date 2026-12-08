import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

/// A design credit belongs to a particular revision of the frame. A physical copy
/// additionally belongs to one vehicle, frame and issuer receipt.
struct CardImprintRequest: Equatable {
    static let design = "nuke-frame-2026-v1"
    let frame: TradingCardFrame
    let vehicle: UUID
    let copy: UUID?

    func fetch() async -> CardPrintCredit? {
        var args = ["p_design_key": Self.design, "p_frame_key": frame.rawValue,
                    "p_vehicle_id": vehicle.uuidString.lowercased()]
        args["p_copy_id"] = copy?.uuidString.lowercased()
        let rows: [CardPrintCredit]? = try? await SupabaseService.client.rpc("card_print_credit", params: args).execute().value
        guard let rows, rows.count == 1, let row = rows.first,
              row.design_key == Self.design, row.frame_key == frame.rawValue else { return nil }
        return row
    }
}

struct CardPrintCredit: Decodable {
    let design_key, frame_key, issuer_mark, rights_holder: String
    let publication_year: Int
    let design_source_url, rights_url: URL
    let copy_id: UUID?
    let edition_name, edition_code, run_code: String?
    let first_edition: Bool?
    let serial_no, run_size: Int?
    let issued_on: String?
    let issue_source_url: URL?
    let artwork_url: URL?
    let artwork_sha256: String?
    let set_code: String?
    let edition_source_url, run_source_url: URL?

    var notice: String { "Card design © \(publication_year) \(rights_holder)" }
    static let installedNotice = "Card design © 2026 NUKE LTD"

    struct Issue {
        let name, code, run, serial, date: String
        let first: Bool
        let source: URL
        var stamp: String { first ? "First edition · \(serial)" : "\(name) · \(serial)" }
    }

    func issue(for request: CardImprintRequest) -> Issue? {
        guard design_key == CardImprintRequest.design, frame_key == request.frame.rawValue,
              let expected = request.copy, copy_id == expected,
              let name = NukeDisplay.text(edition_name), let code = NukeDisplay.text(edition_code),
              let run = NukeDisplay.text(run_code), let first = first_edition,
              let number = serial_no, number > 0, run_size.map({ $0 >= number }) ?? true,
              let date = issued_on, let source = issue_source_url, source.scheme == "https" else { return nil }
        let serial = run_size.map { "#\(number)/\($0)" } ?? "#\(number)"
        return Issue(name: name, code: code, run: run, serial: serial, date: date, first: first, source: source)
    }
}

/// The slab: a clear holder around the card, the publisher's label at its top (where a grader puts theirs), and the
/// 63 × 88 face drawing below it, which keeps its proportions in whatever room the glass leaves.
struct CardImprintLayout {
    let size: CGSize
    static func stripHeight(width: CGFloat) -> CGFloat { min(24, max(17, width * 0.051)) }
    var stripHeight: CGFloat { Self.stripHeight(width: size.width) }
    /// The glass around the card.
    var rim: CGFloat { size.width * 0.022 }
    /// Glass between the label and the card.
    var gap: CGFloat { rim * 0.6 }
    var labelWidth: CGFloat { max(0, size.width - 2 * rim) }
    var faceWidth: CGFloat {
        max(0, min(size.width - 2 * rim, (size.height - stripHeight - gap - 2 * rim) * 63 / 88))
    }
    /// Where the face's top edge sits in the slab.
    var faceTop: CGFloat { rim + stripHeight + gap }
    /// Concentric with the card's own 3.2 mm corner.
    var slabRadius: CGFloat { faceWidth * 3.2 / 63 + rim }

    func box(for layer: CardFrameLayer) -> CGRect {
        if layer.zone_key == "imprint" {
            // The registry's footer is the final 3.2 mm on the 88 mm sheet; the label now sits at the top of the slab.
            let x = labelWidth / 63, y = stripHeight / 3.2
            return CGRect(x: rim + layer.x_mm * x, y: rim + (layer.y_mm - 84.8) * y,
                          width: layer.w_mm * x, height: layer.h_mm * y)
        }
        let unit = faceWidth / 63
        return CGRect(x: (size.width - faceWidth) / 2 + layer.x_mm * unit, y: faceTop + layer.y_mm * unit,
                      width: layer.w_mm * unit, height: layer.h_mm * unit)
    }
}

/// The holder: a thick, rigid block of clear acrylic, not a soft case. The outer edge is bevelled (a bright facet, a dark
/// step, a second facet), the block lifts off the screen on a hard shadow, and its face is barely tinted so the card
/// reads through it. The glare across the face is drawn over the card by CardSlabGlare.
struct CardSlab: View {
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            // The block's body: what it does to the screen behind it, and the light it gathers at the top.
            shape.fill(Color.black.opacity(0.34))
                .shadow(color: .black.opacity(0.55), radius: 1.5, y: 2)  // native-first-allow: graded slab (acrylic block sits on the glass)
                .shadow(color: .black.opacity(0.5), radius: 12, y: 12)  // native-first-allow: graded slab (acrylic block sits on the glass)
            shape.fill(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.06), .white.opacity(0.035), .white.opacity(0.12)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            // The bevel: a dark outer hairline (it holds the edge on a light screen), the bright facet, a step, the second facet.
            shape.strokeBorder(Color.black.opacity(0.5), lineWidth: 0.5)
            shape.inset(by: 0.5).strokeBorder(LinearGradient(colors: [.white.opacity(0.92), .white.opacity(0.35), .white.opacity(0.62)],
                                                            startPoint: .top, endPoint: .bottom), lineWidth: 1.25)
            shape.inset(by: 1.75).strokeBorder(Color.black.opacity(0.32), lineWidth: 1)
            shape.inset(by: 2.75).strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The light on the acrylic's face, over everything it holds: one long diagonal streak and a fainter second one.
struct CardSlabGlare: View {
    let radius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(LinearGradient(stops: [
                .init(color: .clear, location: 0.24), .init(color: .white.opacity(0.13), location: 0.30),
                .init(color: .white.opacity(0.03), location: 0.38), .init(color: .clear, location: 0.45),
                .init(color: .clear, location: 0.70), .init(color: .white.opacity(0.07), location: 0.75),
                .init(color: .clear, location: 0.80)
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The graded slab's measures, in millimetres on the 63 x 88 box: the acrylic rim, the label insert across the top, the
/// acrylic between label and well, and the well the card sits in (its gap and the inner edge of the block).
enum GradedSlabLayout {
    static let rim: CGFloat = 1.3
    static let labelHeight: CGFloat = 12.5
    static let gap: CGFloat = 1.0
    static let wellPad: CGFloat = 1.0
    static let wellRadius: CGFloat = 1.9
    static let cardRadius: CGFloat = 1.6
    static let radius: CGFloat = 2.6
    /// The printed card's own foil border.
    static let cardBorder: CGFloat = 1.3
    /// The card's three zones: the name line and the stat row; the art window takes the rest of the face.
    static let nameHeight: CGFloat = 4.6
    static let statsHeight: CGFloat = 6.2
    /// The art window's fixed aspect (width over height): the gate's window, square on the portrait card.
    static var artAspect: CGFloat { CardArtGate.windowAspect }

    /// The card in the well, in millimetres.
    static var card: CGSize {
        CGSize(width: 63 - 2 * rim - 2 * wellPad, height: 88 - 2 * rim - labelHeight - gap - 2 * wellPad)
    }

    /// The art window's height on the face: the card less its border, the name line and the stat row.
    static var artHeight: CGFloat { card.height - 2 * cardBorder - nameHeight - statsHeight - 1 }
}

/// What the graded slab's label prints, kept pure so tests hold it to "no datum twice".
enum GradedSlab {
    static var gold: LinearGradient { LinearGradient(colors: [CardInk.goldHi, CardInk.gold, CardInk.goldLo], startPoint: .top, endPoint: .bottom) }
    static let labelTop = CardInk.night.mix(with: .white, by: 0.07)
    static let labelBottom = CardInk.night
    // The graded label insert (v3, slab-mockups/v3): ivory paper, black ink, a holographic strip.
    static let labelPaper = Color(red: 0.976, green: 0.969, blue: 0.949)  // native-first-allow: printed graded label (fixed ink)
    static let labelInk = Color(red: 0.067, green: 0.067, blue: 0.067)  // native-first-allow: printed graded label (fixed ink)
    static let labelMuted = Color(red: 0.42, green: 0.40, blue: 0.37)  // native-first-allow: printed graded label (fixed ink)
    static let labelRule = Color(red: 0.85, green: 0.83, blue: 0.78)  // native-first-allow: printed graded label (fixed ink)
    static let liveRed = Color(red: 0.816, green: 0.125, blue: 0.122)  // native-first-allow: printed graded label (fixed ink)
    static let holo = LinearGradient(colors: [Color(red: 0.85, green: 0.76, blue: 0.48), Color(red: 0.96, green: 0.93, blue: 0.78),
                                              Color(red: 0.62, green: 0.83, blue: 0.91), Color(red: 0.84, green: 0.72, blue: 0.94),
                                              Color(red: 0.95, green: 0.89, blue: 0.65), Color(red: 0.73, green: 0.60, blue: 0.27)],
                                     startPoint: .top, endPoint: .bottom)  // native-first-allow: printed security strip (fixed ink)
    /// The ungraded grade box: a fine diagonal hatch, so the empty slot reads as designed, not missing.
    static var ungradedHatch: some View {
        Canvas { ctx, size in
            var path = Path()
            var x: CGFloat = -size.height
            while x < size.width { path.move(to: CGPoint(x: x, y: size.height)); path.addLine(to: CGPoint(x: x + size.height, y: 0)); x += 4 }
            ctx.stroke(path, with: .color(.black.opacity(0.05)), lineWidth: 0.6)
        }
    }
    // The printed trading card in the well: a black face inside a gold foil border.
    static let foil = LinearGradient(colors: [Color(red: 0.48, green: 0.35, blue: 0.11), Color(red: 0.91, green: 0.83, blue: 0.56),
                                              Color(red: 0.71, green: 0.54, blue: 0.20), Color(red: 1.0, green: 0.95, blue: 0.75),
                                              Color(red: 0.66, green: 0.51, blue: 0.17), Color(red: 0.92, green: 0.83, blue: 0.60),
                                              Color(red: 0.49, green: 0.36, blue: 0.12)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)  // native-first-allow: printed card foil (fixed ink)
    static let face = Color(red: 0.059, green: 0.059, blue: 0.063)  // native-first-allow: printed card (fixed ink)
    static let goldHi = Color(red: 0.91, green: 0.79, blue: 0.47)  // native-first-allow: printed card (fixed ink)
    static let goldLine = Color(red: 0.722, green: 0.573, blue: 0.227)  // native-first-allow: printed card (fixed ink)
    static let goldInk = Color(red: 0.788, green: 0.647, blue: 0.306)  // native-first-allow: printed card (fixed ink)

    /// The grade as the label prints it: "9", "8.5"; nil outside 1…10 (no grade is printed rather than a wrong one).
    static func gradeText(_ grade: Double?) -> String? {
        guard let g = grade, g.isFinite, (1...10).contains(g) else { return nil }
        let half = (g * 2).rounded() / 2
        return half == half.rounded() ? String(Int(half)) : String(format: "%.1f", half)
    }

    /// Up to `limit` of the record's specs for the card's stat row: miles first, then the gearbox, the engine, the
    /// colour. A spec whose words the model line already prints ("7-Speed" in the name) is left off, never printed twice.
    static func specs(_ stats: [CardFace.Stat], name: String, limit: Int = 2) -> [CardFace.Stat] {
        let printed = name.lowercased()
        let order = ["Miles", "Trans", "Engine", "Color"]
        return order.compactMap { label in stats.first { $0.label == label } }
            .filter { s in
                guard !TradingCardPrint.placeholder(s.value) else { return false }
                let lead = s.value.split(separator: " ").first.map { $0.lowercased() } ?? ""
                return lead.count < 3 || !printed.contains(lead)
            }
            .prefix(limit).map { $0 }
    }

    /// A spec as the label prints it: miles carry their unit, everything else is the record's words.
    static func specText(_ s: CardFace.Stat) -> String {
        s.label == "Miles" ? "\(s.value) mi" : s.value
    }

    /// The certificate number: the vehicle id's first eight characters, as the slab prints it and its barcode carries it.
    static func cert(_ id: UUID?) -> String? {
        id.map { String($0.uuidString.prefix(8)).uppercased() }
    }

    private static let context = CIContext(options: [.useSoftwareRenderer: false])
    private static let cache = NSCache<NSString, UIImage>()

    /// A Code 128 barcode of `text`: the bars opaque, the space clear, so the label tints it.
    static func barcode(_ text: String) -> UIImage? {
        if let hit = cache.object(forKey: text as NSString) { return hit }
        let f = CIFilter.code128BarcodeGenerator()
        f.message = Data(text.utf8)
        f.quietSpace = 0
        guard let bars = f.outputImage?.applyingFilter("CIColorInvert").applyingFilter("CIMaskToAlpha"),
              let cg = context.createCGImage(bars, from: bars.extent) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: text as NSString)
        return image
    }
}

/// The well the card sits in: a recess cut into the block, dark where its top wall falls away and lit along its
/// bottom lip, with the block's inner edge visible all round.
struct GradedSlabWell: View {
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(Color.black.opacity(0.28))
            shape.strokeBorder(LinearGradient(colors: [.black.opacity(0.9), .white.opacity(0.12), .white.opacity(0.5)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
            shape.inset(by: 1).strokeBorder(LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .center),
                                            lineWidth: 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The publisher's label at the top of the slab: the die-struck mark and one short line, printed straight on the glass.
struct CardImprintStrip: View {
    let width: CGFloat
    let height: CGFloat
    let notice: String
    let hasPrintRecord: Bool

    var body: some View {
        let label = hasPrintRecord ? "Linked print" : "Digital design"
        let markHeight = height * 0.73
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                PublisherDie()
                    .frame(width: markHeight * 0.76, height: markHeight * 0.65)
                Text(verbatim: "NUKE")
                    .font(.system(size: markHeight * 0.71, weight: .black).width(.expanded).italic())
                    .tracking(-0.7)
            }
            .foregroundStyle(.primary)
            Text(label)
                .font(.system(size: max(9, height * 0.47), weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.horizontal, max(5, width * 0.03))
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("NUKE, \(label), \(notice)"))
    }
}

/// The original publisher die. Its two cut faces form an N against the silver stock.
private struct PublisherDie: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: 0, y: h))
        path.addLine(to: CGPoint(x: w * 0.18, y: 0))
        path.addLine(to: CGPoint(x: w * 0.40, y: 0))
        path.addLine(to: CGPoint(x: w * 0.73, y: h * 0.54))
        path.addLine(to: CGPoint(x: w * 0.63, y: h))
        path.addLine(to: CGPoint(x: w * 0.35, y: h * 0.47))
        path.addLine(to: CGPoint(x: w * 0.26, y: h))
        path.closeSubpath()
        path.move(to: CGPoint(x: w * 0.73, y: h))
        path.addLine(to: CGPoint(x: w * 0.91, y: 0))
        path.addLine(to: CGPoint(x: w, y: 0))
        path.addLine(to: CGPoint(x: w * 0.84, y: h))
        path.closeSubpath()
        return path
    }
}

struct CardImprintDetails: View {
    let credit: CardPrintCredit?
    let issue: CardPrintCredit.Issue?

    @State private var showingPrint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(credit?.notice ?? CardPrintCredit.installedNotice).font(.body.weight(.semibold))
            Text("Frame artwork and layout").font(.footnote).foregroundStyle(.secondary)
            if let issue {
                Divider()
                Text("Related physical copy").font(.caption).foregroundStyle(.secondary)
                Text(issue.stamp).font(.headline)
                if let url = credit?.artwork_url, url.scheme == "https", let digest = credit?.artwork_sha256 {
                    Button("View issued artwork") { showingPrint = true }
                        .buttonStyle(.bordered)
                        .sheet(isPresented: $showingPrint) {
                            CardPrintedFace(url: url, digest: digest, issue: issue)
                        }
                }
                if let set = credit?.set_code { Text("Set \(set) · Edition \(issue.code)") }
                Text("Run \(issue.run) · \(issue.serial)")
                Text("Issued \(issue.date)")
                recordLink("Issue receipt", issue.source)
                if let link = credit?.edition_source_url { recordLink("Edition record", link) }
                if let link = credit?.run_source_url { recordLink("Print run", link) }
            }
            if let credit {
                recordLink("Published design", credit.design_source_url)
                recordLink("Publisher terms", credit.rights_url)
            }
        }
        .font(.footnote)
        .tint(.primary)
    }

    private func recordLink(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            Label(title, systemImage: "arrow.up.right.square")
                .frame(minHeight: NukeSize.minTap, alignment: .leading)
                .contentShape(Rectangle())
        }
    }
}

/// The graded card's art: the photo the gate chose (CardArtGate.choose), drawn from its stored vehicle box.
///   fill → the crop fills the window; the whole vehicle plus margin is inside it by construction.
///   fit  → the crop (the photo's full height around the vehicle) is fitted whole over a blurred, scaled-up copy of
///          the same photo, feathered at the seam, so the window has no bars and nothing is cut off the car.
struct CardArtPhoto: View {
    let url: URL?
    let treatment: CardArtGate.Treatment
    /// Normalised to the photo, 0…1.
    let crop: CGRect
    var maxPixel: CGFloat = 1280
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color(.tertiarySystemFill)
                if let image {
                    drawn(image, in: g.size)
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark").font(.title2).foregroundStyle(.secondary)
                        .accessibilityLabel("Photo unavailable")
                } else {
                    Color(.tertiarySystemFill).nukeShimmer()
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .task(id: url) {
            failed = false
            guard let url else { image = nil; failed = true; return }
            if let hit = RemoteImageCache.shared.cached(url, maxPixel: maxPixel) { image = hit; return }
            image = nil
            let read = await RemoteImageCache.shared.image(url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            image = read; failed = read == nil
        }
        .accessibilityLabel("Photo")
        .accessibilityIdentifier("card-art-photo")
    }

    /// The photo placed so that `crop` lands centred in `box` at `scale` (points per photo point).
    private func placed(_ image: UIImage, box: CGSize, scale: CGFloat) -> some View {
        let w = image.size.width * scale, h = image.size.height * scale
        // centred by default; move the crop's centre onto the box's centre
        return Image(uiImage: image).resizable().frame(width: w, height: h)
            .offset(x: w / 2 - crop.midX * w, y: h / 2 - crop.midY * h)
            .frame(width: box.width, height: box.height)
    }

    @ViewBuilder private func drawn(_ image: UIImage, in box: CGSize) -> some View {
        let cw = max(crop.width * image.size.width, 1), ch = max(crop.height * image.size.height, 1)
        switch treatment {
        case .fill:
            placed(image, box: box, scale: max(box.width / cw, box.height / ch))
        case .fit:
            let fit = min(box.width / cw, box.height / ch)
            ZStack {
                placed(image, box: box, scale: max(box.width / cw, box.height / ch)).blur(radius: 14).brightness(-0.06)  // native-first-allow: the art fallback extends the photo with its own blur (printed art, not a material)
                placed(image, box: box, scale: fit)
                    .mask {
                        // the fitted crop, its long edges feathered into the blur
                        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                                               .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(width: cw * fit, height: ch * fit)
                    }
            }
        }
    }
}
