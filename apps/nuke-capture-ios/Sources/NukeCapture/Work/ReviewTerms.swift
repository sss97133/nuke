import SwiftUI

/// A queue entry identifies a request at one point in time. Reuse the job
/// reader's current actions and existing confirmation screens. Never promote
/// a queue hint to an action, or substitute a different version from the job.
enum ReviewTerms {
    case quote(Quote, JobAction)
    case offer(JobOffer, JobAction, RequirementOffers)

    static func resolve(_ item: SignatureItem, quotes: JobQuotes) -> Self? {
        guard item.kind == "quote_to_accept" || item.kind == "change_order_to_accept",
              let order = item.workOrderId, order == quotes.workOrderId,
              let quote = quotes.currentQuote, !quote.expired, quote.quoteId == item.refId,
              quote.isChangeOrder == (item.kind == "change_order_to_accept"),
              let action = quotes.acceptAction,
              let args = JobReaders.acceptArguments(action, quote: quote), !args.hash.isEmpty,
              let sign = item.sign, sign.rpc == "accept_work_order_quote",
              sign.argsHint["p_quote_id"]?.stringValue == args.id,
              sign.argsHint["p_quote_hash"]?.stringValue == args.hash else { return nil }
        return .quote(quote, action)
    }

    static func resolve(_ item: SignatureItem, offers: WorkOrderOffers) -> Self? {
        guard item.kind == "offer_to_accept", let order = item.workOrderId, order == offers.workOrderId,
              let sign = item.sign, sign.rpc == "accept_offer" else { return nil }
        for request in offers.requirements {
            guard let offer = request.offers.first(where: { $0.offerId == item.refId }),
                  let action = offers.acceptAction(for: offer),
                  let args = OfferDrafting.acceptArguments(action, offer: offer), !args.hash.isEmpty,
                  sign.argsHint["p_offer_id"]?.stringValue == args.id,
                  sign.argsHint["p_offer_hash"]?.stringValue == args.hash else { continue }
            return .offer(offer, action, request)
        }
        return nil
    }

    static func read(_ item: SignatureItem) async -> JobLoad<ReviewTerms?> {
        guard let order = item.workOrderId, UUID(uuidString: order) != nil,
              UUID(uuidString: item.refId) != nil else { return .loaded(nil) }
        switch item.kind {
        case "quote_to_accept", "change_order_to_accept":
            switch await JobReaders.quotes(workOrderId: order) {
            case .loaded(let terms): return .loaded(resolve(item, quotes: terms))
            case .refused(let error): return .refused(error)
            case .loading: return .loading
            }
        case "offer_to_accept":
            switch await OfferReaders.offers(workOrderId: order) {
            case .loaded(let terms): return .loaded(resolve(item, offers: terms))
            case .refused(let error): return .refused(error)
            case .loading: return .loading
            }
        default: return .loaded(nil)
        }
    }
}

struct ReviewTermsView: View {
    let item: SignatureItem
    let onAccepted: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var read: JobLoad<ReviewTerms?> = .loading

    var body: some View {
        Group {
            switch read {
            case .loaded(.quote(let quote, let action)):
                AcceptQuoteSheet(quote: quote, action: action, onAccepted: onAccepted)
            case .loaded(.offer(let offer, let action, let request)):
                AcceptOfferSheet(action: action, offer: offer, requirementTitle: JobOffersSection.title(request),
                                 onAccepted: onAccepted)
            default:
                NavigationStack {
                    List {
                        switch read {
                        case .loading:
                            ProgressView("Checking current terms…")
                        case .refused(let refusal):
                            JobRefusalRow(refusal: refusal)
                        case .loaded:
                            Text("The job no longer offers this exact version for acceptance. Check the latest job details before deciding.")
                                .accessibilityIdentifier("review.changed")
                        }
                    }
                    .navigationTitle("Review terms")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
                }
            }
        }
        .task(id: item.id) {
            let owner = SupabaseService.currentUserId
            let result = await ReviewTerms.read(item)
            guard !Task.isCancelled, owner == SupabaseService.currentUserId else { return }
            read = result
        }
    }
}
