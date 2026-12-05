import SwiftUI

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

/// The six 63 × 88 face drawings keep their proportions above the publisher strip.
struct CardImprintLayout {
    let size: CGSize
    static func stripHeight(width: CGFloat) -> CGFloat { min(24, max(17, width * 0.051)) }
    var stripHeight: CGFloat { Self.stripHeight(width: size.width) }
    var faceWidth: CGFloat { min(size.width, max(0, size.height - stripHeight) * 63 / 88) }

    func box(for layer: CardFrameLayer) -> CGRect {
        if layer.zone_key == "imprint" {
            // The registry's footer is the final 3.2 mm on the 88 mm sheet.
            let x = size.width / 63, y = stripHeight / 3.2
            return CGRect(x: layer.x_mm * x, y: size.height - stripHeight + (layer.y_mm - 84.8) * y,
                          width: layer.w_mm * x, height: layer.h_mm * y)
        }
        let unit = faceWidth / 63
        return CGRect(x: (size.width - faceWidth) / 2 + layer.x_mm * unit, y: layer.y_mm * unit,
                      width: layer.w_mm * unit, height: layer.h_mm * unit)
    }
}

/// The publisher's die-struck wordmark and its credit occupy their own strip of stock.
struct CardImprintStrip: View {
    let width: CGFloat
    let notice: String
    let hasPrintRecord: Bool

    var body: some View {
        let label = hasPrintRecord ? "Linked print" : "Digital design"
        let h = CardImprintLayout.stripHeight(width: width)
        let markHeight = h * 0.73
        HStack(spacing: 5) {
            HStack(spacing: 2) {
                PublisherDie().fill(CardInk.black)
                    .frame(width: markHeight * 0.76, height: markHeight * 0.65)
                Text(verbatim: "NUKE")
                    .font(.system(size: markHeight * 0.71, weight: .black).width(.expanded).italic())
                    .tracking(-0.7)
                    .foregroundStyle(CardInk.black)
            }
            .padding(.horizontal, 4)
            .frame(height: markHeight)
            .background(CardMetal.silver.sheen, in: ChamferShape(cut: 3))
            .overlay { ChamferShape(cut: 3).strokeBorder(CardInk.silverHi.opacity(0.9), lineWidth: 0.7) }
            Text(label)
                .font(.system(size: max(9, h * 0.47), weight: .semibold))
            Spacer(minLength: 0)
            if width >= 255 {
                Text(notice).font(.system(size: max(9, h * 0.47)))
            }
        }
        .lineLimit(1)
        .foregroundStyle(CardInk.silverHi)
        .padding(.horizontal, max(7, width * 0.035))
        .frame(width: width, height: h)
        .background(CardInk.black)
        .overlay(alignment: .top) { Rectangle().fill(CardInk.silverLo).frame(height: 0.6) }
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
