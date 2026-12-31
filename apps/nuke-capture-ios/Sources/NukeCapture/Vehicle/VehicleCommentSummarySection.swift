import SwiftUI
import Supabase

/// The stored comment summary for a vehicle: its one `comment_discoveries` row, the row `popup_vehicle_intel` serves as
/// `comment_intel`, read without that function's comparable-sales work. One read feeds this section and the comment
/// compass. A quote opens its comment in place (author, date, stored text); the listing address is the small source
/// line. The model's sentiment and market labels are not shown as statuses.
struct CommentSummary: Decodable {
    struct Quote: Decodable, Identifiable {
        let quote: String
        let author: String?
        let is_seller: Bool?
        let posted_at: String?
        let url: String?
        let comment_text: String?
        var id: String { (url ?? "") + quote }

        private enum Keys: String, CodingKey { case quote, author, is_seller, posted_at, url, comment_text }
        init(from decoder: Decoder) throws {
            // Summaries written before 2026-11-13 hold a bare string or an object without the comment fields.
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                quote = text; author = nil; is_seller = nil; posted_at = nil; url = nil; comment_text = nil
                return
            }
            let c = try decoder.container(keyedBy: Keys.self)
            quote = (try? c.decode(String.self, forKey: .quote)) ?? ""
            author = try? c.decode(String.self, forKey: .author)
            is_seller = try? c.decode(Bool.self, forKey: .is_seller)
            posted_at = try? c.decode(String.self, forKey: .posted_at)
            url = try? c.decode(String.self, forKey: .url)
            comment_text = try? c.decode(String.self, forKey: .comment_text)
        }
    }

    struct Concern: Decodable {
        let text: String
        private enum Keys: String, CodingKey { case concern }
        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) { text = s; return }
            let c = try decoder.container(keyedBy: Keys.self)
            text = (try? c.decode(String.self, forKey: .concern)) ?? ""
        }
    }

    struct Insight: Decodable {
        let text: String
        private enum Keys: String, CodingKey { case insight }
        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) { text = s; return }
            let c = try decoder.container(keyedBy: Keys.self)
            text = (try? c.decode(String.self, forKey: .insight)) ?? ""
        }
    }

    struct PriceSentiment: Decodable {
        let community_view: String?
        let overall: String?
        private enum Keys: String, CodingKey { case community_view, overall }
        init(from decoder: Decoder) throws {
            // Older summaries hold other keys and types here; an odd one must not cost the page its quotes.
            let c = try? decoder.container(keyedBy: Keys.self)
            community_view = try? c?.decode(String.self, forKey: .community_view)
            overall = try? c?.decode(String.self, forKey: .overall)
        }
    }

    let comment_count: Int?
    let comments_analyzed: Int?
    let analyzed_at: String?
    let model_used: String?
    let key_quotes: [Quote]?
    let community_concerns: [Concern]?
    let expert_insights: [Insight]?
    let price_sentiment: PriceSentiment?

    var quotes: [Quote] { (key_quotes ?? []).filter { !$0.quote.isEmpty }.prefix(3).map { $0 } }
    var concerns: [String] { (community_concerns ?? []).map(\.text).filter { !$0.isEmpty }.prefix(3).map { $0 } }

    /// "claude-sonnet-5-5 · written Nov 12, 2026 · read 59 of 59 comments", from the stored fields only.
    var provenance: String? {
        guard let model = model_used, let day = CommentSummary.day(analyzed_at) else { return nil }
        var parts = ["Stored model interpretation", model, "written \(day)"]
        if let read = comments_analyzed, let total = comment_count { parts.append("read \(read) of \(total) comments") }
        return parts.joined(separator: " · ")
    }

    static func day(_ iso: String?) -> String? {
        guard let iso else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        guard let date = parser.date(from: iso) ?? plain.date(from: iso) else { return nil }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

extension CommentSummary {
    /// The function's own keys, so the row decodes as its `comment_intel` did. Only what the screen shows is asked for.
    static let columns = "comment_count,model_used,analyzed_at:discovered_at,"
        + ["key_quotes", "expert_insights", "community_concerns", "price_sentiment", "comments_analyzed"]
            .map { "\($0):raw_extraction->\($0)" }.joined(separator: ",")
        + ",vehicles!inner(id)"

    /// The row, or nil when the car has none. A missing row is an answer, not a failure: the function reads this same
    /// table, so there is nothing for a second call to find. The row policy decides who may read it; the deleted and
    /// non-vehicle tests are the function's own.
    static func load(vehicleId: String, client: SupabaseClient = SupabaseService.client) async throws -> CommentSummary? {
        let rows: [CommentSummary] = try await client
            .from("comment_discoveries")
            .select(columns)
            .eq("vehicle_id", value: vehicleId)
            .is("vehicles.deleted_at", value: nil)
            .or("listing_kind.is.null,listing_kind.neq.non_vehicle_item", referencedTable: "vehicles")
            .limit(1)
            .execute()
            .value
        return rows.first
    }
}

/// What one person who had the car says about it in a public auction comment: who and when in the server's words, then
/// their own sentence. A claim as said, not a proven owner. Reader: `vehicle_owner_words`, the one the web page reads.
struct OwnerWords: Decodable, Identifiable {
    let claim_id: String
    let who: String
    let years: String?
    let words: String
    let author: String?
    let said_at: String?
    let url: String?
    let comment_text: String?
    var id: String { claim_id }

    var heading: String { [who, years].compactMap { $0 }.joined(separator: ", ") }
    /// The whole comment, when it says more than the sentence.
    var whole: String? {
        guard let text = comment_text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              text != words.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return text
    }

    static func load(vehicleId: String, client: SupabaseClient = SupabaseService.client) async throws -> [OwnerWords] {
        try await client.rpc("vehicle_owner_words", params: ["p_vehicle_id": vehicleId]).execute().value
    }
}

struct VehicleCommentSummarySection: View {
    let summary: CommentSummary?
    var said: [OwnerWords] = []

    /// A summary with nothing to show is no summary.
    private var shown: CommentSummary? {
        guard let summary, !summary.quotes.isEmpty || !summary.concerns.isEmpty else { return nil }
        return summary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if shown != nil || !said.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Comment summary", systemImage: "text.bubble")
                        Spacer()
                        if let n = shown?.comment_count { Text("\(n) comments").foregroundStyle(.secondary) }
                    }.font(.caption)
                    if !said.isEmpty {
                        Text("People who had this car, in their words").font(.caption.weight(.semibold))
                        ForEach(said) { OwnerWordsRow(said: $0) }
                    }
                    if let summary = shown {
                        Text(summary.provenance ?? "Stored interpretation. Model, date and input count were not recorded.")
                            .font(.caption2).foregroundStyle(.secondary)
                        if !summary.quotes.isEmpty {
                            Text("What commenters wrote").font(.caption.weight(.semibold))
                            ForEach(summary.quotes) { quote in
                                if quote.author != nil { QuoteRow(quote: quote) } else { Text(quote.quote).font(.subheadline) }
                            }
                        }
                        if !summary.concerns.isEmpty {
                            Text("Concerns the model read in the comments · not verified").font(.caption.weight(.semibold))
                            ForEach(summary.concerns, id: \.self) { Text($0).font(.subheadline) }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }
}

/// One person's words: tap to read the whole comment, on this screen. The sentence gives way to it, so nothing is said twice.
private struct OwnerWordsRow: View {
    let said: OwnerWords
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                Text([said.author.map { "@\($0)" }, CommentSummary.day(said.said_at)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if let whole = said.whole { Text(whole).font(.footnote) }
                if let raw = said.url, raw.hasPrefix("https://"), let url = URL(string: raw) {
                    Link("Source: comment on the listing", destination: url).font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                // The label is a button's: without a color of its own its second line takes the tint.
                Text(said.heading).font(.caption).foregroundStyle(Color.secondary)
                if !open || said.whole == nil {
                    Text(said.words).font(.subheadline).multilineTextAlignment(.leading).foregroundStyle(Color.primary)
                }
            }
        }
    }
}

/// One quote: tap to read the comment it came from, on this screen.
private struct QuoteRow: View {
    let quote: CommentSummary.Quote
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                Text([quote.is_seller == true ? "Seller" : nil, quote.author.map { "@\($0)" }, CommentSummary.day(quote.posted_at)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if let text = quote.comment_text, !text.isEmpty { Text(text).font(.footnote) }
                if let raw = quote.url, raw.hasPrefix("https://"), let url = URL(string: raw) {
                    Link("Source: comment on the listing", destination: url).font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        } label: {
            Text(quote.quote).font(.subheadline).multilineTextAlignment(.leading).foregroundStyle(Color.primary)
        }
    }
}
