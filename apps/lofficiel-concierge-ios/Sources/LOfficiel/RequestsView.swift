// RequestsView.swift — the living thread.
//
// The power the booking flow lacked (operator, 2026-07-02): a request used to
// vanish the moment the sheet closed — a form that swallowed intent. This is
// the re-entry: every quote this device created, listed with the house's
// ACTUAL state read fresh from the ledger. No theater — the status ladder is
// the real one the bind gate enforces, and a price can be shown while stale
// but will never bind while stale.

import SwiftUI

struct RequestsView: View {
    @State private var statuses: [ConciergeService.RequestStatus] = []
    @State private var labels: [String: String] = [:]
    @State private var loading = true
    @State private var loadError: String?
    @State private var emptyLine: String?

    var body: some View {
        Group {
            if statuses.isEmpty && !loading && loadError != nil && !labels.isEmpty {
                // A held reservation must never masquerade as an empty ledger
                // (audit major #2): the ids exist locally — say the truth.
                ContentUnavailableView {
                    Label("Couldn't reach the house", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Your requests are safe — \(labels.count) on file. Pull down to retry.")
                }
            } else if statuses.isEmpty && !loading {
                ContentUnavailableView {
                    Label("Nothing with the house yet", systemImage: "tray")
                } description: {
                    Text(emptyLine ?? "Anything you choose on the island lands here.")
                        .task {
                            emptyLine = await HouseVoice.line(for: "requests_empty",
                                context: .init(pulses: ConciergeService.livePulse))
                        }
                }
            } else {
                List {
                    ForEach(statuses) { r in
                        Section {
                            RootedValueView(
                                label: labels[r.id] ?? (r.summary ?? "request"),
                                value: Self.ladder(r.status),
                                status: Self.rootStatus(r.status),
                                decay: String(r.created_at.prefix(10))
                            )
                            if r.lines > 0 {
                                RootedValueView(label: "lines", value: "\(r.lines)", status: .attributed)
                            }
                            if r.sourcing_open + r.sourcing_done > 0 {
                                RootedValueView(
                                    label: "confirmations",
                                    value: "\(r.sourcing_done) of \(r.sourcing_open + r.sourcing_done)",
                                    status: r.sourcing_open == 0 ? .attributed : .pending
                                )
                            }
                            if let a = r.arrival, let d = r.departure {
                                RootedValueView(label: "dates", value: "\(a) → \(d)", status: .attributed)
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.07))
                    }
                }
            }
        }
        .overlay { if loading { ProgressView() } }
        .scrollContentBackground(.hidden)
        .navigationTitle("With the house")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { HouseView() } label: {
                    Image(systemName: "building.columns").font(.footnote)
                }
            }
        }
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private func refresh() async {
        let local = LocalBriefStore.shared.requestIds()
        labels = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0.label) })
        guard !local.isEmpty else { loading = false; return }
        do {
            statuses = try await ConciergeService.requests(quoteIds: local.map(\.id))
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
        loading = false
    }

    /// The house's ledger states, in the client's language. Real states only.
    static func ladder(_ status: String) -> String {
        switch status {
        case "assembling":            return "in the darkroom"
        case "sourcing":              return "the house is confirming"
        case "proposed":              return "proposal ready"
        case "confirmed", "payable":  return "held — prices bound"
        case "booked", "executed":    return "arranged"
        case "cancelled":             return "withdrawn"
        default:                      return status.replacingOccurrences(of: "_", with: " ")
        }
    }

    static func rootStatus(_ status: String) -> RootStatus {
        switch status {
        case "assembling", "sourcing": return .pending
        case "proposed":               return .projected
        case "confirmed", "payable", "booked", "executed": return .attributed
        default:                       return .pending
        }
    }
}
