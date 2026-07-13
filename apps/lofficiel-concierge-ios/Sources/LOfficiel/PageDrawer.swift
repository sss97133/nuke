// PageDrawer.swift — the reader's data drawer (Apple-Maps multi-detent).
//
//   handle  → a slim glass grabber, the page stays clear for reading
//   peek    → the entity list for the page (people / brands / fashion credits)
//   expanded→ a lifted subject blown up to full detail: the look's name + brand
//             and — the moment commerce data lands — price / size / availability,
//             orderable straight through the concierge ("brought to me by my
//             concierge"). The order path is REAL now; price is gated on
//             RootStatus so an unpriced look shows honest absence, never a guess.

import SwiftUI

struct PageDrawer: View {
    @ObservedObject var model: ReaderModel
    let onExpand: () -> Void

    private var issue: MagazineService.Issue { model.issue }
    private var entities: MagazineService.PageEntities { model.current }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if let credit = model.selectedCredit {
                    ProductDetail(issue: issue, page: model.page, credit: credit)
                        .padding(.top, 4)
                    Divider().overlay(Color.lofficielInk.opacity(0.08)).padding(.vertical, 8)
                }
                list
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    // ─── Header ──────────────────────────────────────────────────────────────

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow(model.lifted != nil ? "Lifted subject" : "On this page")
                Text(model.lifted != nil ? "This look" : issue.brandName)
                    .font(.didot(24)).foregroundStyle(Color.lofficielInk)
            }
            Spacer()
            Text(countLine)
                .font(.avenir(11, .medium)).foregroundStyle(.secondary)
        }
        .padding(.bottom, 6)
    }

    private var countLine: String {
        var parts: [String] = []
        if !entities.brands.isEmpty { parts.append("\(entities.brands.count) brands") }
        if !entities.credits.isEmpty { parts.append("\(entities.credits.count) looks") }
        if !entities.people.isEmpty { parts.append("\(entities.people.count) people") }
        return parts.isEmpty ? "no analysis yet" : parts.joined(separator: " · ")
    }

    // ─── The entity list ─────────────────────────────────────────────────────

    @ViewBuilder
    private var list: some View {
        if !entities.credits.isEmpty {
            sectionLabel("Fashion credits")
            ForEach(entities.credits) { c in
                Button {
                    Haptics.touch(); model.selectedCredit = c; onExpand()
                } label: { creditRow(c) }
                .buttonStyle(.plain)
            }
        }
        if !entities.brands.isEmpty {
            sectionLabel("Brands")
            ForEach(entities.brands) { b in
                RootedValueView(label: b.name, value: b.category ?? "brand", status: .attributed)
            }
        }
        if !entities.people.isEmpty {
            sectionLabel("People")
            ForEach(entities.people) { p in
                RootedValueView(label: p.name,
                                value: (p.role ?? "in image").replacingOccurrences(of: "_", with: " "),
                                status: p.bbox != nil ? .attributed : .projected)
            }
        }
        if entities.isEmpty {
            Text("The analyst hasn’t read this page yet.")
                .font(.avenir(13)).foregroundStyle(.secondary)
                .padding(.top, 8)
        }
    }

    private func creditRow(_ c: MagazineService.GarmentCredit) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(c.product ?? c.category ?? "Look")
                    .font(.avenir(15, .medium)).foregroundStyle(Color.lofficielInk)
                if let brand = c.brand {
                    Text(brand.uppercased()).font(.avenir(10, .semibold)).kerning(1)
                        .foregroundStyle(Color.lofficielRed)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private func sectionLabel(_ text: String) -> some View {
        Eyebrow(text, color: .lofficielInk.opacity(0.5))
            .padding(.top, 14).padding(.bottom, 4)
    }
}

// ─── One look, blown up: name / brand / price(honest) + the order path ───────

private struct ProductDetail: View {
    let issue: MagazineService.Issue
    let page: Int
    let credit: MagazineService.GarmentCredit

    @State private var ordering = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if let brand = credit.brand {
                    Text(brand.uppercased()).font(.avenir(11, .semibold)).kerning(1.4)
                        .foregroundStyle(Color.lofficielRed)
                }
                Text(credit.product ?? credit.category ?? "Look")
                    .font(.didot(26)).foregroundStyle(Color.lofficielInk)
                if let cat = credit.category {
                    Text(cat.capitalized).font(.avenir(12)).foregroundStyle(.secondary)
                }
            }

            // Commerce facts land here when they exist; until then, honest absence.
            VStack(spacing: 0) {
                RootedValueView(label: "price", value: "on request", status: .facade)
                RootedValueView(label: "size", value: "on request", status: .facade)
                RootedValueView(label: "availability", value: "sourcing…", status: .pending)
            }

            // The order path is real: the house sources this look and brings it.
            Button { placeOrder() } label: {
                Group {
                    if ordering { ProgressView().tint(.white) }
                    else { Text(result ?? "Order — brought by your concierge") }
                }
                .font(.avenir(15, .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.lofficielRed, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(ordering || result != nil)

            HStack(spacing: 10) {
                secondary("Add to cart", "cart", disabled: true)
                secondary("Buy now", "bag", disabled: true)
                secondary("Save", "bookmark", disabled: false) {
                    Haptics.touch(); ClientComprehension.note("saved", credit.product ?? "look",
                                                              detail: credit.brand ?? "")
                }
                secondary("Closet", "square.grid.2x2", disabled: false) {
                    Haptics.commit(); ClientComprehension.note("closet", credit.product ?? "look",
                                                               detail: issue.title)
                }
            }
        }
    }

    @ViewBuilder
    private func secondary(_ title: String, _ icon: String, disabled: Bool, _ action: (() -> Void)? = nil) -> some View {
        Button { action?() } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 15))
                Text(title).font(.avenir(9, .medium))
            }
            .foregroundStyle(disabled ? Color.secondary : Color.lofficielInk)
            .frame(maxWidth: .infinity, minHeight: 48)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(disabled || action == nil)
    }

    private func placeOrder() {
        ordering = true
        let look = [credit.brand, credit.product].compactMap { $0 }.joined(separator: " ")
        let brief = ConciergeService.Brief(
            needs: ["shopping"], guests: nil, arrival: nil, departure: nil,
            budget_weekly: nil,
            notes: "MAGAZINE ORDER — \(issue.title) p.\(page): \(look)")
        Task {
            do {
                let res = try await ConciergeService.assemble(brief)
                LocalBriefStore.shared.rememberRequest(quoteId: res.quote.id,
                                                       label: "\(look) · \(issue.brandName)")
                ClientComprehension.note("ordered", look, detail: issue.title)
                result = "With the house — \(res.quote.id.prefix(8))"
                Haptics.commit()
            } catch {
                Haptics.reject()
                result = "Try again"
            }
            ordering = false
        }
    }
}
