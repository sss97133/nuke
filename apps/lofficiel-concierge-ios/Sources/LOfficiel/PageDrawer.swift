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
    private var entities: MagazineService.PageEntities { model.spreadEntities }
    private var story: MagazineService.Story? { model.currentStory }

    /// Faces the vision model located IN the spread — deduped by name. Printed
    /// credit blocks are excluded here; they headline through the spine.
    private var faces: [MagazineService.PersonTag] {
        var seen = Set<String>()
        return entities.people.filter { p in
            guard p.isFace else { return false }
            return seen.insert(p.name.lowercased()).inserted
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                spineChips
                if !faces.isEmpty { facesStrip }
                if let credit = model.selectedCredit {
                    Divider().overlay(Color.lofficielInk.opacity(0.08)).padding(.vertical, 10)
                    ProductDetail(issue: issue, page: model.page, credit: credit)
                }
                list
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    // ─── Header: the story spine speaks for the spread ───────────────────────

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Eyebrow(headerEyebrow)
                Text(headerTitle)
                    .font(.didot(24)).foregroundStyle(Color.lofficielInk)
                    .fixedSize(horizontal: false, vertical: true)
                if model.lifted == nil, let credits = storyByline {
                    Text(credits)
                        .font(.avenir(11)).foregroundStyle(.secondary)
                        .padding(.top, 1)
                }
            }
            Spacer(minLength: 8)
            Text(countLine)
                .font(.avenir(11, .medium)).foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.bottom, 6)
    }

    private var headerEyebrow: String {
        if model.lifted != nil { return "Lifted subject" }
        return story?.kindLabel ?? "On this page"
    }

    private var headerTitle: String {
        if model.lifted != nil { return "This look" }
        if let t = story?.title, !t.isEmpty { return t }
        return issue.brandName
    }

    /// The spine's byline for this story — "Photographer Léon Prost · Stylist …".
    private var storyByline: String? {
        guard let credits = story?.credits, !credits.isEmpty else { return nil }
        return credits.prefix(3).map { "\($0.label) \($0.name)" }.joined(separator: " · ")
    }

    private var countLine: String {
        var parts: [String] = []
        if !entities.credits.isEmpty { parts.append("\(entities.credits.count) looks") }
        if !entities.brands.isEmpty { parts.append("\(entities.brands.count) brands") }
        return parts.isEmpty ? "no analysis yet" : parts.joined(separator: " · ")
    }

    // ─── Spine chips: the story's pages, tap to flip the book in place ───────

    @ViewBuilder
    private var spineChips: some View {
        if let s = story, s.pages.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(s.pages, id: \.self) { n in
                        let onSpread = model.spreadPages.contains(n)
                        Button {
                            Haptics.touch(); model.flip(to: n)
                        } label: {
                            Text("\(n)")
                                .font(.avenir(12, .semibold))
                                .foregroundStyle(onSpread ? Color.white : Color.lofficielInk)
                                .frame(minWidth: 30, minHeight: 30)
                                .background(
                                    Circle().fill(onSpread ? Color.lofficielRed : Color.clear))
                                .overlay(
                                    Circle().stroke(Color.lofficielInk.opacity(onSpread ? 0 : 0.18), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .padding(.top, 4)
        }
    }

    // ─── Faces on the spread — pills, not a table ────────────────────────────

    private var facesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(faces) { p in
                    HStack(spacing: 6) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 13)).foregroundStyle(Color.lofficielRed)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(p.name).font(.avenir(12, .semibold)).foregroundStyle(Color.lofficielInk)
                            if let role = p.role, role != "credit" {
                                Text(role.replacingOccurrences(of: "_", with: " "))
                                    .font(.avenir(9)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
                }
            }
            .padding(.vertical, 2)
        }
        .padding(.top, 10)
    }

    // ─── The commerce list: looks (drillable) + brands ───────────────────────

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
        if entities.credits.isEmpty && entities.brands.isEmpty && faces.isEmpty {
            Text(story == nil
                 ? "The analyst hasn’t read this page yet."
                 : "No looks or brands credited on this spread.")
                .font(.avenir(13)).foregroundStyle(.secondary)
                .padding(.top, 10)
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
