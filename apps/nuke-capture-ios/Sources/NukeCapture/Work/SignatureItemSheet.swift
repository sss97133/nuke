// SignatureItemSheet.swift — one item from the signature queue that isn't a work day.
//
// Shows what the item is (job, vehicle, when, the server's summary) and, always, "Signing says /
// It does not say" from the item's sign block. The Sign itself happens on the screen that holds
// the full terms: the job (quotes, offers, completion, change orders, payments, inspection access,
// co-signs) or the contact request; a shop confirms a booking request right here, pinned to its hash.
// Unknown kinds never reach this sheet.

import SwiftUI

enum SignatureKinds {
    /// Kinds this build can open; anything else shows "Needs a newer app version".
    static let known: Set<String> = ["work_session", "quote_to_accept", "offer_to_accept", "completion_to_accept",
                                     "change_order_to_accept", "contact_request", "inspection_access_request",
                                     "invoice_payment_to_confirm", "cosign_request",
                                     "facility_reservation_to_confirm"]

    static func isKnown(_ kind: String) -> Bool { known.contains(kind) }
}

struct SignatureItemSheet: View {
    let item: SignatureItem
    var onChanged: (() -> Void)?
    @State private var checkingTerms = false
    @State private var accepted = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if item.kind == "facility_reservation_to_confirm" {
            ConfirmBookingSheet(item: item)
        } else if item.kind == "contact_request" {
            NavigationStack {
                ContactThreadView(requestId: item.refId, onChanged: onChanged)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            }
        } else {
            details
        }
    }

    private var details: some View {
        NavigationStack {
            List {
                Section {
                    if let t = item.displayTitle { RootedValueView(label: "Job", value: t, status: .attributed) }
                    if let v = item.vehicle?.text { RootedValueView(label: "Vehicle", value: v, status: .attributed) }
                    if let detail = item.contextSummary { Text(detail) }
                    if let when = item.reviewDate { RootedValueView(label: "When", value: when, status: .attributed) }
                    if let s = item.summary { Text(s).font(.footnote) }
                }
                if let sign = item.sign {
                    if !sign.bindsList.isEmpty {
                        Section("Signing says") {
                            ForEach(sign.bindsList, id: \.self) { Label(JobCopy.signBinds($0), systemImage: "checkmark.seal") }
                        }
                        .font(.footnote)
                    }
                    if !sign.doesNotBind.isEmpty {
                        Section("It does not say") {
                            ForEach(sign.doesNotBind, id: \.self) {
                                Label(JobCopy.signDoesNotBind($0), systemImage: "minus.circle").foregroundStyle(.secondary)
                            }
                        }
                        .font(.footnote)
                    }
                }
                Section {
                    if let wo = item.workOrderId {
                        if item.hasReviewTerms, !accepted {
                            Button { checkingTerms = true } label: { Label("View terms", systemImage: "doc.text") }
                                .accessibilityIdentifier("review.terms")
                        }
                        NavigationLink { JobView(workOrderId: wo, titleHint: item.displayTitle, vehicleHint: item.vehicle?.text, initialMode: .details) } label: {
                            Label("Job details", systemImage: "list.bullet.rectangle")
                        }
                        .accessibilityIdentifier("review.job")
                    } else {
                        Text("A job link is not available for this item.").font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("signature.missing-job")
                    }
                } footer: {
                    if item.workOrderId == nil {
                        Text("Close this item and pull down in Review to check for an updated record.")
                    }
                }
            }
            .sheet(isPresented: $checkingTerms, onDismiss: {
                if accepted { dismiss() }
            }) {
                ReviewTermsView(item: item) {
                    accepted = true
                    onChanged?()
                }
            }
            .navigationTitle(item.reviewTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } } }
        }
    }
}

extension SignatureItem {
    var reviewTitle: String {
        switch kind {
        case "work_session": "Review work day"
        case "quote_to_accept": "Review quote"
        case "change_order_to_accept": "Review change order"
        case "offer_to_accept": "Review offer"
        default: JobCopy.action(kind)
        }
    }

    var hasReviewTerms: Bool {
        kind == "quote_to_accept" || kind == "change_order_to_accept" || kind == "offer_to_accept"
    }
}
