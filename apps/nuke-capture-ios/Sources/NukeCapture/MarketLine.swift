import Charts
import SwiftUI

// The market line, twin of nuke_frontend/src/pages/market/MarketLine.tsx (#4727, #4737). Owner, 2026-12-10: "follow the
// stand line graph method showing the immediate numbers". One line per drill scope; the range buttons zoom it, they never
// compare two windows. Every number comes from market_pace_series (migrations 20261210113300, 20261210114100): trailing
// 30-day sales and dollars per day at the measured houses, the settling days (lots ended and not all landed) and the change
// of pace from the start of the visible range to the last settled day. The phone computes no value; it picks and draws.

enum MarketRange: String, CaseIterable, Identifiable, Equatable {
    case w1 = "1w", m1 = "1m", m3 = "3m", y1 = "1y", y5 = "5y", all
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    /// Ranges under a year: the map shows plain figures for them, never a colored move (owner, 2026-12-10).
    var isShort: Bool { self == .w1 || self == .m1 || self == .m3 }
    /// 5Y and ALL draw the weekly points; the rest draw days.
    var isWeekly: Bool { self == .y5 || self == .all }
}

enum PaceMeasure: String, CaseIterable, Identifiable, Equatable {
    case sales, usd
    var id: String { rawValue }
    var label: String { self == .sales ? "Sales" : "Dollars" }
}

struct PaceSeries: Equatable {
    /// [day, sales, dollars, pace sales/day, pace $/day]; a settling day carries counts and no pace.
    struct Point: Equatable, Identifiable {
        let day: String
        let n: Double
        let usd: Double
        let paceN: Double?
        let paceUsd: Double?
        var id: String { day }
    }
    struct Sample: Decodable, Equatable {
        struct House: Decodable, Equatable {
            let house: String
            let recent, base: Int
        }
        let from, through, baseFrom: String
        let allSources: Int
        let byHouse: [House]
    }

    struct Range: Equatable {
        let n30Start, n30End: Double?
        let sample: Sample?
        let start: String
        let end: String
        let paceNStart: Double?, paceNEnd: Double?
        let paceUsdStart: Double?, paceUsdEnd: Double?
        let changeN: Double?, changeUsd: Double?
        let sold: Double, usd: Double
        let enough: Bool
    }

    let houses: [String]
    let asOf: String?
    let settlingFrom: String?
    let lastSettled: String?
    let windowDays: Int
    let days: [Point]
    let weeks: [Point]
    let ranges: [MarketRange: Range]

    private static func num(_ x: Any?) -> Double? {
        if let n = x as? NSNumber, !(n === kCFBooleanTrue || n === kCFBooleanFalse), n.doubleValue.isFinite { return n.doubleValue }
        if let s = x as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty, let d = Double(s), d.isFinite { return d }
        return nil
    }
    private static func str(_ x: Any?) -> String? {
        guard let s = x as? String, !s.isEmpty else { return nil }
        return s
    }
    private static func points(_ raw: Any?) -> [Point] {
        guard let rows = raw as? [Any] else { return [] }
        return rows.compactMap { r in
            guard let a = r as? [Any], let day = a.first as? String else { return nil }
            func at(_ i: Int) -> Any? { i < a.count ? a[i] : nil }
            return Point(day: day, n: num(at(1)) ?? 0, usd: num(at(2)) ?? 0, paceN: num(at(3)), paceUsd: num(at(4)))
        }
    }

    /// The reader's value as a typed series; anything else is nil (parsePaceSeries).
    static func parse(_ value: Any?) -> PaceSeries? {
        guard let v = value as? [String: Any] else { return nil }
        var ranges: [MarketRange: Range] = [:]
        let rr = v["ranges"] as? [String: Any] ?? [:]
        for key in MarketRange.allCases {
            guard let r = rr[key.rawValue] as? [String: Any], let start = str(r["start"]) else { continue }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let sample = (r["sample"] as? [String: Any])
                .flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                .flatMap { try? decoder.decode(Sample.self, from: $0) }
            ranges[key] = Range(
                n30Start: num(r["n30_start"]), n30End: num(r["n30_end"]),
                sample: sample?.through == str(r["end"]) ? sample : nil,
                start: start, end: str(r["end"]) ?? start,
                paceNStart: num(r["pace_n_start"]), paceNEnd: num(r["pace_n_end"]),
                paceUsdStart: num(r["pace_usd_start"]), paceUsdEnd: num(r["pace_usd_end"]),
                changeN: num(r["change_n"]), changeUsd: num(r["change_usd"]),
                sold: num(r["sold"]) ?? 0, usd: num(r["usd"]) ?? 0, enough: (r["enough"] as? Bool) == true)
        }
        return PaceSeries(
            houses: (v["houses"] as? [Any])?.compactMap { $0 as? String } ?? [],
            asOf: str(v["as_of"]), settlingFrom: str(v["settling_from"]), lastSettled: str(v["last_settled"]),
            windowDays: num(v["window_days"]).map { Int($0) } ?? 30,
            days: points(v["days"]), weeks: points(v["weeks"]), ranges: ranges)
    }

    static func parse(data: Data) -> PaceSeries? {
        parse(try? JSONSerialization.jsonObject(with: data))
    }

    /// The points a range draws: daily up to a year, weekly beyond; settling days included (shaded), before the start not.
    func visiblePoints(_ range: MarketRange) -> [Point] {
        let start = ranges[range]?.start
        let src = range.isWeekly ? weeks : days
        let tail = range.isWeekly ? days.filter { p in settlingFrom.map { p.day >= $0 } ?? false } : []
        return (src + tail).filter { p in start.map { p.day >= $0 } ?? true }
    }

    func isSettling(_ p: Point) -> Bool { settlingFrom.map { p.day >= $0 } ?? false }
}

/// The web's words and rounding (MarketLine.tsx money, paceText, changeText, dayLabel), so one scope reads the same on both.
enum MarketLineText {
    /// JavaScript's Number.prototype.toFixed: rounds the double's exact value, and an exact tie goes up (printf would
    /// round a tie to even: 0.25 → "0.2" where the web prints "0.3").
    static func fixed(_ x: Double, _ digits: Int) -> String {
        if isExactTie(x, digits) {
            let p = pow(10.0, Double(digits))
            return String(format: "%.\(digits)f", ((x * p).rounded(.down) + 1) / p)
        }
        return String(format: "%.\(digits)f", x)
    }

    /// Whether x × 10^digits is exactly k + ½, on the double's exact binary value (x = M / 2^k, so N = M × 10^digits is
    /// an exact integer for digits ≤ 2). Multiplying in floating point first would call 0.0455 × 100 = 4.55 a tie; the
    /// stored value is 4.5499…, which the web prints as 4.5.
    private static func isExactTie(_ x: Double, _ digits: Int) -> Bool {
        guard x.isNormal, x > 0, (0...2).contains(digits) else { return false }
        let m = x.significandBitPattern | (UInt64(1) << 52)
        let k = 52 - Int(x.exponent)
        guard k >= 1, k <= 60 else { return false }
        var p: UInt64 = 1
        for _ in 0..<digits { p *= 10 }
        let (n, overflow) = m.multipliedReportingOverflow(by: p)
        guard !overflow else { return false }
        let mask = (UInt64(1) << UInt64(k)) - 1
        return n & mask == UInt64(1) << UInt64(k - 1)
    }
    /// Math.round(x).toLocaleString('en-US').
    static func grouped(_ x: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        let r = (x + 0.5).rounded(.down)
        return f.string(from: NSNumber(value: r)) ?? String(Int(r))
    }
    static func money(_ n: Double) -> String {
        if n >= 1e9 { return "$" + fixed(n / 1e9, 1) + "B" }
        if n >= 1e6 { return "$" + fixed(n / 1e6, n >= 1e8 ? 0 : 1) + "M" }
        if n >= 1e3 { return "$\(Int((n / 1e3 + 0.5).rounded(.down)))K" }
        return "$\(Int((n + 0.5).rounded(.down)))"
    }
    static func pace(_ v: Double?, _ m: PaceMeasure) -> String {
        guard let v else { return "—" }
        if m == .usd { return "\(money(v))/day" }
        return "\(v >= 10 ? grouped(v) : fixed(v, 1)) sales/day"
    }
    static func change(_ c: Double?) -> String {
        guard let c else { return "" }
        if (c * 1000).rounded(.toNearestOrAwayFromZero) == 0 { return "0.0%" }
        return "\(c > 0 ? "▲" : "▼")\(fixed(abs(c * 100), abs(c) < 0.1 ? 1 : 0))%"
    }
    static func tick(_ v: Double, _ m: PaceMeasure) -> String {
        m == .usd ? money(v) : v >= 10 ? "\(Int((v + 0.5).rounded(.down)))" : fixed(v, 1)
    }
    /// What the face prints (MarketLine.tsx): the latest pace, then the change across the range (or "too few to tell")
    /// and "1Y · 30-day average to Dec 9"; with a finger on a day, that day's pace and its own sales.
    struct Face: Equatable {
        let value: String
        let lead: String?
        let sub: String
        /// The face as one line of text, the way the web's face reads.
        var text: String { [value, [lead, sub].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")].joined(separator: " ") }
    }
    static func face(_ s: PaceSeries, range: MarketRange, measure: PaceMeasure, pinned: PaceSeries.Point? = nil) -> Face {
        if let p = pinned {
            if s.isSettling(p) {
                return Face(value: "\(Int(p.n)) sold", lead: nil, sub: "\(day(p.day, withYear: true)) · settling: lots ended and not all landed")
            }
            let v = measure == .usd ? p.paceUsd : p.paceN
            let amount = measure == .usd ? money(p.usd) : grouped(p.n)
            return Face(value: pace(v, measure), lead: nil,
                        sub: "\(day(p.day, withYear: true)) · \(amount) \(measure == .usd ? "sold" : "sales") \(range.isWeekly ? "that week" : "that day")")
        }
        let r = s.ranges[range]
        let latest = r.flatMap { measure == .usd ? $0.paceUsdEnd : $0.paceNEnd }
        let ch = r.flatMap { measure == .usd ? $0.changeUsd : $0.changeN }
        let lead: String? = r.map { !$0.enough } == true ? "too few to tell" : ch.map(change)
        let sub = r.map { "\(range.label) · \(s.windowDays)-day average to \(day($0.end))" } ?? ""
        return Face(value: pace(latest, measure), lead: lead, sub: sub)
    }
    /// Decompose measured sales, never dollar volume. Count both windows before naming a house.
    static func houseMovement(_ r: PaceSeries.Range, _ range: MarketRange, _ measure: PaceMeasure) -> String? {
        guard range != .all, measure == .sales, r.enough, let sample = r.sample,
              let base = r.n30Start, let recent = r.n30End, base > 0, recent > 0,
              base != recent, Double(sample.allSources) >= recent, sample.byHouse.count >= 2 else { return nil }
        var houses = Set<String>()
        var before = 0.0, after = 0.0
        for row in sample.byHouse {
            guard !row.house.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  houses.insert(row.house).inserted, row.base >= 0, row.recent >= 0 else { return nil }
            before += Double(row.base)
            after += Double(row.recent)
        }
        guard before == base, after == recent, max(base, recent) <= 9_007_199_254_740_991 else { return nil }
        let net = recent - base
        let rows = sample.byHouse.map { (name: $0.house, delta: Double($0.recent - $0.base)) }
            .sorted { net > 0 ? $0.delta > $1.delta : $0.delta < $1.delta }
        let top = rows[0]
        guard top.delta != rows[1].delta else { return nil }
        func signed(_ n: Double) -> String { (n > 0 ? "+" : n < 0 ? "−" : "") + grouped(abs(n)) }
        return "\(top.name) \(signed(top.delta)) · Other houses \(signed(net - top.delta))"
    }

    static func sampleLabel(_ r: PaceSeries.Range, days: Int) -> String? {
        guard let n = r.n30End else { return nil }
        if let sample = r.sample {
            return "\(grouped(n)) of \(grouped(Double(sample.allSources))) priced sales · \(days) days"
        }
        return "\(grouped(n)) measured sales · \(days) days"
    }

    static func foot(_ s: PaceSeries) -> String {
        var t = s.houses.isEmpty ? "" : "measured at \(s.houses.joined(separator: ", "))"
        if let from = s.settlingFrom { t += " · settling from \(day(from))" }
        return t
    }

    private static let iso: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let short: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "MMM d"
        return f
    }()
    private static let long: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "MMM d, yyyy"
        return f
    }()
    /// "Dec 4" or "Dec 4, 2026", read in UTC as the reader's days are.
    static func day(_ d: String, withYear: Bool = false) -> String {
        guard let t = iso.date(from: String(d.prefix(10))) else { return d }
        return (withYear ? long : short).string(from: t)
    }
}

enum MarketPaceReader {
    private struct Params: Encodable {
        let p_brand: String?
        let p_family_key: String?
    }
    /// market_pace_series for a drill scope: all makes (nil, nil), a make, or a make's family. Nil when it could not be read.
    static func read(brand: String?, familyKey: String?) async -> PaceSeries? {
        guard let res = try? await SupabaseService.client
            .rpc("market_pace_series", params: Params(p_brand: brand, p_family_key: brand == nil ? nil : familyKey))
            .execute() else { return nil }
        return PaceSeries.parse(data: res.data)
    }
}

/// The line over the map: the face (latest pace and its change across the visible range, or the day a finger rests on),
/// Sales/Dollars, the range buttons, the line, daily volume bars and the settling days shaded.
struct MarketLineView: View {
    let brand: String?
    let familyKey: String?
    let scopeLabel: String
    @Binding var range: MarketRange

    @State private var series: PaceSeries?
    @State private var failed = false
    @State private var measure: PaceMeasure = .sales
    @State private var pin: Int?
    @State private var expanded = false

    private static let lineHeight: CGFloat = 96
    private static let volumeHeight: CGFloat = 24

    private var scopeKey: String { "\(brand ?? "")|\(familyKey ?? "")" }

    var body: some View {
        let pts = series?.visiblePoints(range) ?? []
        let r = series?.ranges[range]
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                face(pts: pts, r: r)
                Spacer(minLength: 4)
                pills(PaceMeasure.allCases, selection: $measure, label: \.label, id: "market-line.measure")
            }
            if let series, let r, let label = MarketLineText.sampleLabel(r, days: series.windowDays) {
                DisclosureGroup(isExpanded: $expanded) {
                    sampleDetail(r, days: series.windowDays)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(label).fontWeight(.medium)
                        if let mix = MarketLineText.houseMovement(r, range, measure) {
                            Text(mix).foregroundStyle(.primary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44, alignment: .leading)
                }
                .font(.caption.monospacedDigit())
                .accessibilityIdentifier("market-line.sample")
            }
            plot(pts)
            HStack {
                Text(pts.first.map { MarketLineText.day($0.day, withYear: true) } ?? "")
                Spacer(minLength: 4)
                Text(pts.last.map { MarketLineText.day($0.day, withYear: true) } ?? "")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            // The houses and the settling clock on their own line: beside the dates they truncated on a phone.
            Text(footText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .center)
            pills(MarketRange.allCases, selection: $range, label: \.label, id: "market-line.range")
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.horizontal, 4)
        .task(id: scopeKey) {
            let key = scopeKey
            series = nil
            failed = false
            let read = await MarketPaceReader.read(brand: brand, familyKey: familyKey)
            guard key == scopeKey, !Task.isCancelled else { return }
            if let read { series = read } else { failed = true }
        }
        .onChange(of: range) { _, _ in pin = nil }
        .onChange(of: measure) { _, _ in pin = nil }
        .onChange(of: scopeKey) { _, _ in pin = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("market-line")
    }

    @ViewBuilder
    private func sampleDetail(_ r: PaceSeries.Range, days: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Latest \(days)-day average through \(MarketLineText.day(r.end, withYear: true))")
            if let sample = r.sample {
                Text("Measured auction houses out of dated, priced vehicle records on this Nuke market chart. Total market share unknown.")
                    .foregroundStyle(.secondary)
                if range != .all, let base = r.n30Start {
                    Text("Compared with \(MarketLineText.grouped(base)) measured sales in the \(days) days through \(MarketLineText.day(r.start, withYear: true))")
                }
                if MarketLineText.houseMovement(r, range, measure) != nil {
                    Text("Change in recorded sales against the earlier window. A zero can mean missing coverage.")
                        .foregroundStyle(.secondary)
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    GridRow {
                        Text("House")
                        if range != .all { Text("Earlier").gridColumnAlignment(.trailing) }
                        Text("Latest").gridColumnAlignment(.trailing)
                    }.foregroundStyle(.secondary)
                    ForEach(sample.byHouse, id: \.house) { row in
                        GridRow {
                            Text(row.house)
                            if range != .all { Text(row.base.formatted()) }
                            Text(row.recent.formatted())
                        }
                    }
                }
            } else {
                Text("Wider sample unavailable").foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footText: String {
        guard let s = series else { return failed ? "the market line could not be read" : "" }
        return MarketLineText.foot(s)
    }

    private func value(_ p: PaceSeries.Point) -> Double? { measure == .usd ? p.paceUsd : p.paceN }
    private func volume(_ p: PaceSeries.Point) -> Double { measure == .usd ? p.usd : p.n }

    @ViewBuilder
    private func face(pts: [PaceSeries.Point], r: PaceSeries.Range?) -> some View {
        let pinned = pin.flatMap { $0 < pts.count ? pts[$0] : nil }
        let f = series.map { MarketLineText.face($0, range: range, measure: measure, pinned: pinned) }
        VStack(alignment: .leading, spacing: 1) {
            Text(f?.value ?? (failed ? "—" : "reading…"))
                .font(.title3.weight(.semibold).monospacedDigit())
            HStack(spacing: 4) {
                if let lead = f?.lead { Text(lead).fontWeight(.semibold) }
                if let sub = f?.sub, !sub.isEmpty { Text(sub).foregroundStyle(.secondary).lineLimit(3) }
            }
            .font(.caption.monospacedDigit())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("market-line.face")
    }

    private struct Geo {
        let lo: Double, hi: Double, vmax: Double, settleIdx: Int?
    }

    private func geometry(_ pts: [PaceSeries.Point]) -> Geo? {
        guard pts.count >= 2 else { return nil }
        let vals = pts.compactMap(value)
        guard var lo = vals.min(), var hi = vals.max() else { return nil }
        if hi == lo { hi += max(1, hi * 0.05); lo = max(0, lo - max(1, lo * 0.05)) }
        let pad = (hi - lo) * 0.08
        lo = max(0, lo - pad); hi += pad
        let vmax = max(1, pts.map(volume).max() ?? 1)
        let settle = series?.settlingFrom.flatMap { from in pts.firstIndex { $0.day >= from } }
        return Geo(lo: lo, hi: hi, vmax: vmax, settleIdx: settle)
    }

    @ViewBuilder
    private func plot(_ pts: [PaceSeries.Point]) -> some View {
        if let g = geometry(pts) {
            let last = Double(pts.count - 1)
            // A gutter on the right for the tick labels, so the line's latest days never run under them.
            let gutter = Double(pts.count) * 0.08
            let domain = -0.5...(last + 0.5 + gutter)
            VStack(spacing: 6) {
                Chart {
                    if let si = g.settleIdx {
                        RectangleMark(xStart: .value("i", max(0, Double(si) - 0.5)), xEnd: .value("i", last + 0.5),
                                      yStart: .value("v", g.lo), yEnd: .value("v", g.hi))
                            .foregroundStyle(Color.secondary.opacity(0.12))
                    }
                    ForEach([g.lo, (g.lo + g.hi) / 2, g.hi], id: \.self) { v in
                        RuleMark(y: .value("v", v))
                            .foregroundStyle(Color.primary.opacity(0.08))
                            .lineStyle(StrokeStyle(lineWidth: 0.5))
                            .annotation(position: .top, alignment: .trailing, spacing: 0) {
                                Text(MarketLineText.tick(v, measure)).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                            }
                    }
                    ForEach(Array(pts.enumerated()), id: \.offset) { i, p in
                        if let v = value(p) {
                            LineMark(x: .value("i", Double(i)), y: .value("v", v))
                                .foregroundStyle(Color.primary)
                                .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                        }
                    }
                    if let i = pin, i < pts.count {
                        RuleMark(x: .value("i", Double(i))).foregroundStyle(Color.primary.opacity(0.35))
                        if let v = value(pts[i]) {
                            PointMark(x: .value("i", Double(i)), y: .value("v", v)).symbolSize(30).foregroundStyle(Color.primary)
                        }
                    }
                }
                .chartXScale(domain: domain)
                .chartYScale(domain: g.lo...g.hi)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: Self.lineHeight)
                Chart {
                    if let si = g.settleIdx {
                        RectangleMark(xStart: .value("i", max(0, Double(si) - 0.5)), xEnd: .value("i", last + 0.5),
                                      yStart: .value("n", 0), yEnd: .value("n", g.vmax))
                            .foregroundStyle(Color.secondary.opacity(0.12))
                    }
                    ForEach(Array(pts.enumerated()), id: \.offset) { i, p in
                        let h = volume(p)
                        if h > 0 {
                            RectangleMark(xStart: .value("i", Double(i) - 0.42), xEnd: .value("i", Double(i) + 0.42),
                                          yStart: .value("n", 0), yEnd: .value("n", h))
                                .foregroundStyle(Color.secondary.opacity(pin == i ? 0.9 : 0.45))
                        }
                    }
                }
                .chartXScale(domain: domain)
                .chartYScale(domain: 0...g.vmax)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: Self.volumeHeight)
            }
            // Touch first: a finger on the line reads that day; lifting it returns the face to the latest.
            .overlay {
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                let span = domain.upperBound - domain.lowerBound
                                let x = Double(v.location.x / max(1, geo.size.width)) * span + domain.lowerBound
                                pin = max(0, min(pts.count - 1, Int(x.rounded())))
                            }
                            .onEnded { _ in pin = nil })
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityIdentifier("market-line.plot")
        } else {
            Text(series == nil && !failed ? "reading…" : failed ? "the market line could not be read" : "no measured sales in this range")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: Self.lineHeight + 6 + Self.volumeHeight)
        }
    }

    private var accessibilityText: String {
        let r = series?.ranges[range]
        let latest = r.flatMap { measure == .usd ? $0.paceUsdEnd : $0.paceNEnd }
        let change = r.flatMap { measure == .usd ? $0.changeUsd : $0.changeN }
        let moved = change != nil && r?.enough == true ? ", \(MarketLineText.change(change)) over \(range.label)" : ""
        return "\(scopeLabel): \(MarketLineText.pace(latest, measure))\(moved)"
    }

    private func pills<T: Hashable>(_ options: [T], selection: Binding<T>, label: KeyPath<T, String>, id: String) -> some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { opt in
                let active = selection.wrappedValue == opt
                Button { selection.wrappedValue = opt } label: {
                    Text(opt[keyPath: label])
                        .font(.system(.caption, design: .monospaced).weight(active ? .semibold : .regular))
                        .padding(.horizontal, 9)
                        .frame(minHeight: 28)
                        .background(active ? Color.primary.opacity(0.14) : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("\(id).\(opt[keyPath: label])")
            }
        }
        .padding(2)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }
}
