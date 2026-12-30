// VehicleWorkNow.swift — the top of the vehicle Work card: what the car needs from its owner now.
//
// One read, vehicle_work_now_read (migration 20261204201500), renders three things in order of the car's state:
//   1. The rep's work on a listing: an upcoming listing's venue and clock (a live lot's clock is the page's live strip),
//      and whether the buyer questions on a live lot are answered (owner only; the reader pairs each question with a
//      later seller reply one-to-one). Open ones open the existing CommentsToAnswerList, filtered to them.
//   2. Work days: work_sessions rows newest first (capture-derived from the owner's own camera frames, or hand-made),
//      each a tile of its latest frames, the day and the frame count (owner and access holders only).
//   3. The clocks the reader states, so a stale fold shows as stale.
// Nothing here computes a fact: the state word, counts and clocks are the reader's. The work-order list below it is
// VehicleWorkCard's, unchanged.

import SwiftUI

struct VehicleWorkNow: Decodable, Equatable {
    struct Listing: Decodable, Equatable, Identifiable {
        let eventId: String
        let platform: String?
        let url: String?
        let status: String?
        let bidCount: Int?
        let commentCount: Int?
        let startsAt: String?
        let endsAt: String?
        let asOf: String?
        var id: String { eventId }
        enum CodingKeys: String, CodingKey {
            case eventId = "event_id", platform, url, status, bidCount = "bid_count", commentCount = "comment_count"
            case startsAt = "starts_at", endsAt = "ends_at", asOf = "as_of"
        }
    }
    struct Questions: Decodable, Equatable {
        let total: Int
        let answered: Int
        /// The drafts reader's own items (lot_comment_answer_drafts_v1), unanswered ones only.
        let open: [CommentsToAnswer.Item]
        let lastSellerReplyAt: String?
        let newestCommentAt: String?
        enum CodingKeys: String, CodingKey {
            case total, answered, open, lastSellerReplyAt = "last_seller_reply_at", newestCommentAt = "newest_comment_at"
        }
    }
    struct WorkDay: Decodable, Equatable, Identifiable {
        let sessionId: String
        let date: String
        var startTime: String? = nil
        let imageCount: Int?
        let durationMinutes: Int?
        let title: String?
        let confirmedAt: String?
        let covers: [String]
        var id: String { sessionId }
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id", date, startTime = "start_time", imageCount = "image_count", durationMinutes = "duration_minutes"
            case title, confirmedAt = "confirmed_at", covers
        }
    }
    struct Clocks: Decodable, Equatable {
        let newestCaptureAt: String?
        enum CodingKeys: String, CodingKey { case newestCaptureAt = "newest_capture_at" }
    }

    let state: String
    let listings: [Listing]
    let questions: Questions?
    let workDays: [WorkDay]?
    let workDayTotal: Int?
    let clocks: Clocks?
    let asOf: String?

    enum CodingKeys: String, CodingKey {
        case state, listings, questions, workDays = "work_days", workDayTotal = "work_day_total", clocks, asOf = "as_of"
    }

    static let readerName = "vehicle_work_now_read"

    /// nil when the reader is not deployed yet or refuses; the card then shows only the work orders.
    static func load(vehicleId: String) async -> VehicleWorkNow? {
        do {
            let data = try await SupabaseService.client
                .rpc(readerName, params: ["p_vehicle_id": vehicleId])
                .execute().data
            return try JSONDecoder().decode(VehicleWorkNow.self, from: data)
        } catch {
            NSLog("NukeCapture %@ failed: %@", readerName, String(describing: error))
            return nil
        }
    }

    var liveListing: Listing? { listings.first { $0.status == "active" } ?? listings.first { $0.status == "upcoming" } }
}

/// The rendered top of the Work card. Sits inside VehicleWorkCard's surface (glass where the screen asks for it).
struct VehicleWorkNowBlock: View {
    let now: VehicleWorkNow
    var vehicleId: String? = nil
    var clock: Date = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            // A live lot's venue and clock are the page's live strip; only an upcoming listing is drawn here.
            if let lot = now.liveListing, lot.status == "upcoming" { lotRow(lot) }
            if let q = now.questions, q.total > 0 { questionsBlock(q) }
            if let days = now.workDays, !days.isEmpty { workDaysStrip(days) }
            if let line = clockLine { Text(line).font(.caption2).foregroundStyle(.tertiary) }
        }
        .padding(.bottom, NukeSpace.sm)
    }

    // MARK: Lot

    @ViewBuilder private func lotRow(_ lot: VehicleWorkNow.Listing) -> some View {
        let content = HStack(spacing: NukeSpace.sm) {
            VehicleSourceMark(label: lot.platform)
            Text(lot.status == "active" ? "Live" : "Upcoming")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(lot.status == "active" ? AnyShapeStyle(Color.red.opacity(0.25)) : AnyShapeStyle(.fill.tertiary), in: .capsule)
            if let ends = ProfileClock.date(lot.endsAt), lot.status == "active" {
                Text(Self.remaining(until: ends, now: clock))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if lot.url != nil { Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary) }
        }
        if let raw = lot.url, let url = URL(string: raw) {
            Link(destination: url) { content.contentShape(Rectangle()) }.buttonStyle(.plain)
        } else {
            content
        }
    }

    // MARK: Questions

    @ViewBuilder private func questionsBlock(_ q: VehicleWorkNow.Questions) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            HStack(alignment: .firstTextBaseline) {
                Label(q.open.isEmpty ? "Every lot question answered" : "\(q.open.count) lot question\(q.open.count == 1 ? "" : "s") to answer",
                      systemImage: q.open.isEmpty ? "checkmark.bubble" : "bubble.left.and.exclamationmark.bubble.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(q.open.isEmpty ? .secondary : .primary)
                Spacer()
                Text("\(q.answered) of \(q.total)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if !q.open.isEmpty {
                NavigationLink {
                    ScrollView {
                        CommentsToAnswerList(items: q.open, vehicleId: vehicleId).padding()
                    }
                    .navigationTitle("To answer")
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    VStack(alignment: .leading, spacing: NukeSpace.sm) {
                        ForEach(q.open.prefix(2)) { item in questionRow(item) }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func questionRow(_ item: CommentsToAnswer.Item) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("@\(item.author ?? "unknown")").font(.caption.weight(.semibold))
                if let d = ProfileClock.date(item.posted_at) {
                    Text(Self.ago(d, now: clock)).font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            Text(item.question ?? "").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
        }
        // A row of the Work card, flush with its heading: the card is the ground.
        .padding(.vertical, NukeSpace.sm)
        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: Work days

    private func workDaysStrip(_ days: [VehicleWorkNow.WorkDay]) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Work days").font(.subheadline.weight(.semibold))
                Spacer()
                if let total = now.workDayTotal {
                    Text("\(total) recorded").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: NukeSpace.sm) {
                    ForEach(days) { day in dayTile(day) }
                }
            }
            .scrollClipDisabled()
        }
    }

    private func dayTile(_ day: VehicleWorkNow.WorkDay) -> some View {
        let side: CGFloat = 104
        return VStack(alignment: .leading, spacing: 6) {
            mosaic(day.covers, side: side - 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.dayLabel(day, now: clock)).font(.caption.weight(.semibold)).lineLimit(1)
                Text(Self.frames(day)).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                if let span = Self.span(day) {
                    Text(span).font(.caption2).foregroundStyle(.tertiary).monospacedDigit().lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(6)
        .frame(width: side, alignment: .leading)
        // The tile sits on the Work card, so it takes the next grouped shade up.
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func mosaic(_ covers: [String], side: CGFloat) -> some View {
        let urls = covers.prefix(4).compactMap(URL.init(string:))
        let cell = (side - 2) / 2
        return Group {
            if urls.count >= 4 {
                Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                    GridRow { thumb(urls[0], cell); thumb(urls[1], cell) }
                    GridRow { thumb(urls[2], cell); thumb(urls[3], cell) }
                }
            } else if let first = urls.first {
                thumb(first, side)
            } else {
                Image(systemName: "wrench.and.screwdriver").font(.title3).foregroundStyle(.tertiary)
                    .frame(width: side, height: side)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func thumb(_ url: URL, _ side: CGFloat) -> some View {
        CachedAsyncImage(url: url, maxPixel: 240) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.secondary.opacity(0.12)
        }
        .frame(width: side, height: side)
        .clipped()
    }

    // MARK: Words (pure; tested)

    private var clockLine: String? {
        guard let d = ProfileClock.date(now.clocks?.newestCaptureAt) else { return nil }
        return "Last shot " + Self.ago(d, now: clock)
    }

    static func remaining(until end: Date, now: Date) -> String {
        let s = Int(end.timeIntervalSince(now))
        guard s > 0 else { return "ended" }
        let d = s / 86_400, h = (s % 86_400) / 3_600, m = (s % 3_600) / 60
        if d > 0 { return "\(d)d \(h)h left" }
        if h > 0 { return "\(h)h \(m)m left" }
        return "\(max(m, 1))m left"
    }

    static func ago(_ date: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        if s < 60 { return "just now" }
        if s < 3_600 { return "\(s / 60)m ago" }
        if s < 86_400 { return "\(s / 3_600)h ago" }
        return "\(s / 86_400)d ago"
    }

    /// The day's first frame on this phone's clock (session_date is a UTC day; an afternoon in Las Vegas is the next
    /// UTC date), else the stored day.
    static func dayLabel(_ day: VehicleWorkNow.WorkDay, now: Date, timeZone: TimeZone = .current) -> String {
        if let start = ProfileClock.date(day.startTime) { return dayLabel(start, now: now, timeZone: timeZone) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let f = DateFormatter()
        f.calendar = utc; f.timeZone = utc.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: String(day.date.prefix(10))) else { return day.date }
        return dayLabel(d, now: now, timeZone: utc.timeZone)
    }

    /// "Today", "Yesterday", else "Dec 2" (or "Dec 2, 2025" outside this year), in the given zone.
    static func dayLabel(_ d: Date, now: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let f = DateFormatter()
        f.calendar = cal; f.timeZone = timeZone
        if cal.isDate(d, inSameDayAs: now) { return "Today" }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(d, inSameDayAs: y) { return "Yesterday" }
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = cal.component(.year, from: d) == cal.component(.year, from: now) ? "MMM d" : "MMM d, yyyy"
        return f.string(from: d)
    }

    static func frames(_ day: VehicleWorkNow.WorkDay) -> String {
        let n = day.imageCount ?? day.covers.count
        return "\(n) frame\(n == 1 ? "" : "s")"
    }

    /// First to last frame of the day, when it spans 10 minutes or more.
    static func span(_ day: VehicleWorkNow.WorkDay) -> String? {
        guard let m = day.durationMinutes, m >= 10 else { return nil }
        return m >= 60 ? "\(m / 60)h\(m % 60 > 0 ? " \(m % 60)m" : "")" : "\(m)m"
    }
}
