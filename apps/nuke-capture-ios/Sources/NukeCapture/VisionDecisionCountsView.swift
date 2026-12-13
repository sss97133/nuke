// VisionDecisionCountsView.swift: counts by filter reason from the on-device decision log.
// "Rejected as not work-related" and "Withheld as sensitive" are separate sections.

import SwiftUI

struct VisionDecisionCountsView: View {
    var log: VisionDecisionLog = .shared
    @State private var counts: [VisionDecisionCount] = []
    @State private var uploaded: Int?
    @EnvironmentObject private var session: SessionStore
    @State private var plans: [CaptureTransferPlan: Int]?
    @State private var loadedAccount: String?

    private func refresh() {
        counts = log.counts()
        loadedAccount = session.viewerId
        plans = log.transfers(account: loadedAccount, since: Date().addingTimeInterval(-7 * 86400))
    }
    @AppStorage(VisionRejectUpload.enabledKey) private var uploadEnabled = false

    private static let sections: [(String, String)] = [
        ("work", "Kept as work"),
        ("work_with_people", "Work with people in frame (metadata only, pixels stay on phone)"),
        ("not_work", "Rejected as not work-related"),
        ("sensitive", "Sensitive images kept on this phone"),
        ("gate", "Upload gates (location, site, camera)"),
    ]

    var body: some View {
        List {
            if let plans, loadedAccount == session.viewerId, loadedAccount == SupabaseService.currentUserId {
                let total = plans.values.reduce(0, +)
                Section {
                    if total == 0 {
                        Text("No recent sync decisions recorded with this version.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(plans[.photo, default: 0]) of \(total) eligible to send as photos")
                            .font(.headline.monospacedDigit())
                        ForEach(CaptureTransferPlan.allCases, id: \.self) { plan in
                            if plan != .photo, let n = plans[plan] {
                                LabeledContent(plan.explanation, value: "\(n)").monospacedDigit()
                            }
                        }
                    }
                } header: {
                    Text("Sync decisions · last 7 days")
                } footer: {
                    Text("Latest check per photo on this phone for your account. The other photos qualified for metadata only. Check Photo deliveries to see what arrived.")
                }
            }
            ForEach(Self.sections, id: \.0) { key, title in
                let rows = counts.filter { $0.category == key }
                Section("\(title): \(rows.reduce(0) { $0 + $1.count })") {
                    if rows.isEmpty { Text("None logged").foregroundStyle(.secondary) }
                    ForEach(rows) { r in
                        HStack { Text(r.reason.replacingOccurrences(of: "_", with: " ")); Spacer()
                            Text("\(r.count)").monospacedDigit() }
                    }
                }
            }
            Section {
                Toggle("Share reject metadata (ids and labels, no photos, no sensitive rows)", isOn: $uploadEnabled)
                Button("Send reject metadata now") {
                    Task { uploaded = await VisionRejectUpload.uploadIfEnabled(log: log) }
                }.disabled(!uploadEnabled)
                if let uploaded { Text("Sent \(uploaded) rows.").font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("Off by default. Counts come from this phone's log only.")
            }
        }
        .navigationTitle("Photo filter")
        .onAppear { refresh() }
        .onChange(of: session.viewerId) { refresh() }
        .refreshable { refresh() }
    }
}
