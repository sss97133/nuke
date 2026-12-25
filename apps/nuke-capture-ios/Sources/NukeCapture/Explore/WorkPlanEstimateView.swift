// WorkPlanEstimateView.swift — "Plan the work" for a listed vehicle (listing_work_plan_read).
//
// What checking this car would cover, not a restoration price: identity checks first, the
// listing's claims as quoted testimony with their source and clocks, likely work with rough
// uncalibrated hours (no dollar figure unless a shop reported a rate), only text-matched parts
// (unverified fit), and the pre-purchase checklist an inspection would answer. Ordering the
// inspection is a signed-in Sign step (OrderInspectionSheet).

import SwiftUI

struct WorkPlanEstimateView: View {
    let vehicleId: String

    @EnvironmentObject private var session: SessionStore
    @State private var plan: JobLoad<WorkPlan>
    @State private var ordering = false
    @State private var signingIn = false
    @State private var orderedJobId: String?
    private let loadOnAppear: Bool

    init(vehicleId: String, plan: JobLoad<WorkPlan> = .loading, loadOnAppear: Bool = true) {
        self.vehicleId = vehicleId
        _plan = State(initialValue: plan)
        self.loadOnAppear = loadOnAppear
    }

    var body: some View {
        List {
            switch plan {
            case .loading:
                Section { HStack(spacing: 8) { ProgressView(); Text("Reading the listing…").font(.footnote).foregroundStyle(.secondary) } }
            case .refused(let refusal):
                Section { JobRefusalRow(refusal: refusal) }
            case .loaded(let p):
                headerSection(p)
                if Self.checksIdentity(p) { identitySection(p) }
                if !p.claims.isEmpty { claimsSection(p) }
                if !p.operations.isEmpty { workSection(p).id("plan-work") }
                if !p.pricedParts.isEmpty { partsSection(p) }
                if !p.checklist.isEmpty { checklistSection(p).id("plan-checklist") }
                orderSection(p)
            }
        }
        .navigationTitle("Plan the work")
        .navigationBarTitleDisplayMode(.inline)
        .task { if loadOnAppear { plan = await PlanReaders.plan(vehicleId: vehicleId) } }
        .refreshable { plan = await PlanReaders.plan(vehicleId: vehicleId) }
        .navigationDestination(item: $orderedJobId) { id in
            JobView(workOrderId: id, titleHint: "Pre-purchase inspection")
        }
        .sheet(isPresented: $signingIn) { SignInView(onBrowse: { signingIn = false }) }
        .onChange(of: session.viewerId) { _, account in if account != nil { signingIn = false } }
    }

    /// Something to say about the car's identity: sources that differ or agree, or a VIN that didn't decode. Most listed
    /// cars have one source for each detail and no VIN, and then there is nothing to compare.
    static func checksIdentity(_ p: WorkPlan) -> Bool {
        !p.identityChecks.isEmpty || p.agreeingFields > 0 || vinFailed(p)
    }

    /// The other states are a VIN that decoded, one nobody has decoded yet, and a car with no 17-character VIN.
    private static func vinFailed(_ p: WorkPlan) -> Bool { p.vinDecodeState == "error_code_not_success" }

    // MARK: Sections

    @ViewBuilder private func headerSection(_ p: WorkPlan) -> some View {
        Section {
            RootedValueView(label: "Vehicle", value: p.vehicleLabel?.text ?? p.recordLabel ?? "Vehicle not named", status: .attributed)
            if let url = p.listingURL, let link = URL(string: url) {
                Link(destination: link) {
                    LabeledContent("Listing") {
                        Text(link.host?.replacingOccurrences(of: "www.", with: "") ?? "Open").font(.footnote)
                    }
                }
            }
        } footer: {
            if !p.checklist.isEmpty { Text(PlanCopy.headline) }
        }
    }

    @ViewBuilder private func identitySection(_ p: WorkPlan) -> some View {
        Section {
            let checks = p.identityChecks
            if checks.isEmpty, p.agreeingFields > 0 {
                Text("The details agree across sources (\(p.agreeingFields) checked).").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(checks, id: \.field) { c in
                RootedValueView(label: PlanCopy.field(c.field), value: c.line,
                                status: c.status == "conflict" ? .conflicting : .pending,
                                decay: PlanCopy.identityStatus(c.status))
            }
            if Self.vinFailed(p) {
                Text("The VIN couldn't be decoded.").font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Check the identity first")
        } footer: {
            Text("A difference doesn't say which source is right. The inspection does.")
        }
    }

    @ViewBuilder private func claimsSection(_ p: WorkPlan) -> some View {
        Section {
            ForEach(p.claims.prefix(6)) { c in claimRow(c) }
            if p.claims.count > 6 {
                DisclosureGroup("\(p.claims.count - 6) more claims") {
                    ForEach(p.claims.dropFirst(6)) { c in claimRow(c) }
                }
                .font(.footnote)
            }
        } header: {
            Text("What the listing claims")
        } footer: {
            Text(Self.claimsFooter(p))
        }
    }

    static func claimsFooter(_ p: WorkPlan) -> String {
        var parts = ["\(p.claims.count) claim\(p.claims.count == 1 ? "" : "s") read"]
        if p.paraphrasedCount > 0 { parts.append("\(p.paraphrasedCount) paraphrased (no exact quote)") }
        if p.excludedCount > 0 { parts.append("\(p.excludedCount) left out or couldn't be read") }
        return parts.joined(separator: " · ") + ". What the seller says, not checked."
    }

    private func claimRow(_ c: WorkPlan.Claim) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(PlanCopy.claimKind(c.kind)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(c.isExactQuote ? "“\(c.quote!)”" : c.text).font(.footnote)
            Text(PlanCopy.claimSource(c)).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private func workSection(_ p: WorkPlan) -> some View {
        Section {
            ForEach(p.operations) { op in
                VStack(alignment: .leading, spacing: 2) {
                    Text(PlanCopy.system(op.system)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(JobCopy.sentence(op.keywordEntryId ?? op.operationId.replacingOccurrences(of: "op:", with: ""))).font(.footnote)
                }
                ForEach(op.targets) { t in
                    RootedValueView(label: t.name ?? "Operation", value: PlanCopy.hours(t), status: .projected, decay: PlanCopy.roughGuide)
                }
            }
            if let rate = p.reportedRate {
                RootedValueView(label: "Labor rate", value: "\(JobMoney.format(rate, "USD")) / hour", status: .attributed,
                                decay: "a reported rate")
            } else {
                Text(PlanCopy.noShopRate).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Likely work")
        } footer: {
            if let m = p.matchedClaims, let e = p.eligibleClaims {
                Text("\(m) of \(e) claims matched a known operation. Hours aren't multiplied into a price.")
            }
        }
    }

    @ViewBuilder private func partsSection(_ p: WorkPlan) -> some View {
        Section {
            ForEach(Array(p.pricedParts.enumerated()), id: \.offset) { _, r in
                RootedValueView(label: r.name ?? "Part", value: r.price_current.map { JobMoney.format($0, r.currency ?? "USD") } ?? "Not priced",
                                status: .projected, decay: "unverified fit")
            }
        } header: {
            Text("Parts")
        } footer: {
            Text("Matched by name only. Fit isn't checked.")
        }
    }

    @ViewBuilder private func checklistSection(_ p: WorkPlan) -> some View {
        Section {
            ForEach(Array(p.checklist.enumerated()), id: \.element.id) { i, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1).").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.question ?? "Checklist item").font(.footnote)
                        if let s = item.system { Text(PlanCopy.system(s)).font(.caption2).foregroundStyle(.tertiary) }
                    }
                }
            }
        } header: {
            Text("Inspection checklist · \(p.checklist.count)")
        } footer: {
            Text("An inspection answers each item with what it found.")
        }
    }

    @ViewBuilder private func orderSection(_ p: WorkPlan) -> some View {
        Section {
            if let params = PlanReaders.orderParams(vehicleId: vehicleId, plan: p) {
                if session.viewerId == nil {
                    Button { signingIn = true } label: {
                        Label("Sign in to order an inspection", systemImage: "person.crop.circle")
                    }
                } else {
                    Button {
                        ordering = true
                    } label: {
                        Label("Order inspection", systemImage: "checklist")
                    }
                    .sheet(isPresented: $ordering) {
                        OrderInspectionSheet(params: params, plan: p) { id in
                            ordering = false
                            orderedJobId = id
                        }
                    }
                }
            } else if p.claims.isEmpty {
                Text("The listing doesn't say enough to plan from.").font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            Text("Read from the listing and Nuke's records. Nothing was saved and no AI was used to make this page.")
        }
    }
}
