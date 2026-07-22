// LoupeView.swift — the jeweler's glass over the island.
//
// Skylar, 2026-07-02: "the map needs a haptic magnifying glass. like into the
// data examining what's there." Press and hold anywhere on the map: the lens
// rises above the finger showing what's under it; dragging sweeps the island
// and each entity crossing the lens TICKS (selection haptic — the feel of
// data under glass). Release on an entity → its dossier: every claim and
// every Guest Book feature the substrate holds, menus with verbatim prices,
// page-cited. The dossier is exactly as deep as the testimony — nothing
// invented, honest absence rendered as absence.

import CoreLocation
import MapKit
import SwiftUI

// ─── The lens overlay ────────────────────────────────────────────────────────

struct LoupeOverlay: View {
    let pins: [ConciergeService.MapPin]
    let proxy: MapProxy
    /// Release over an entity opens its dossier.
    let onExamine: (ConciergeService.MapPin) -> Void

    @State private var fingerPoint: CGPoint?
    @State private var nearest: ConciergeService.MapPin?
    private let selectionTick = UISelectionFeedbackGenerator()

    var body: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    LongPressGesture(minimumDuration: 0.35)
                        .onEnded { _ in Haptics.press() }
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                        .onChanged { value in
                            guard case .second(true, let drag) = value, let drag else { return }
                            fingerPoint = drag.location
                            sweep(to: drag.location)
                        }
                        .onEnded { value in
                            if case .second(true, _) = value, let hit = nearest {
                                Haptics.commit()
                                onExamine(hit)
                            }
                            fingerPoint = nil
                            nearest = nil
                        }
                )
                .overlay {
                    if let p = fingerPoint {
                        lens(at: p, in: geo.size)
                    }
                }
        }
    }

    /// Track the entity under the glass; tick when it changes.
    private func sweep(to point: CGPoint) {
        guard let coord = proxy.convert(point, from: .local) else { return }
        let here = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        var best: (pin: ConciergeService.MapPin, meters: Double)?
        for pin in pins {
            let d = here.distance(from: CLLocation(latitude: pin.lat, longitude: pin.lon))
            if best == nil || d < best!.meters { best = (pin, d) }
        }
        // The lens "catches" within ~140 points of screen travel — approximate
        // via meters using the current span (good enough for the tick feel).
        let caught = best.flatMap { $0.meters < 400 ? $0.pin : nil }
        if caught?.id != nearest?.id {
            nearest = caught
            if caught != nil { selectionTick.selectionChanged() }
        }
    }

    @ViewBuilder
    private func lens(at point: CGPoint, in size: CGSize) -> some View {
        let lensY = max(70, point.y - 110)   // ride above the finger
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(.regularMaterial)
                    .frame(width: 120, height: 120)
                    .overlay(Circle().stroke(Color.lofficielGold, lineWidth: 2.5))
                    .shadow(radius: 6)
                if let n = nearest {
                    VStack(spacing: 3) {
                        Circle()
                            .fill(n.isFeatured ? Color.lofficielGold : IslandMapView.color(for: n.concierge_category))
                            .frame(width: 10, height: 10)
                        Text(n.name)
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 8)
                        Text(n.concierge_category.replacingOccurrences(of: "_", with: " "))
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 110)
                } else {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                }
            }
            if nearest != nil {
                Text("release to examine")
                    .font(.system(size: 9, weight: .medium))
                    .kerning(1)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .position(x: min(max(70, point.x), size.width - 70), y: lensY)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.12), value: nearest?.id)
    }
}

// ─── The dossier: what the substrate holds on one entity ────────────────────

struct DossierSheet: View {
    let pin: ConciergeService.MapPin

    @State private var dossier: ConciergeService.Dossier?
    @State private var loadError: String?
    /// The menu is PRODUCT (operator, 2026-07-02): items are selectable and a
    /// selection becomes a real order — an assembling quote the house executes.
    @State private var chosen: Set<String> = []
    @State private var ordering = false
    @State private var orderResult: String?
    @State private var provenanceURL: String?
    @State private var boutiqueOpen = false
    @State private var ig: BoutiqueInstagram?
    @State private var igOpen: IgFeedPost?
    /// The in-place magazine drill target — an issue's brand pages open in a
    /// sheet ON TOP of the dossier (never-navigate-away doctrine), not by
    /// dumping the guest onto the raw reader.
    @State private var pagerTarget: IssuePagerTarget?

    /// Identity resolved: the dossier's identity block outranks the pin's
    /// fields (a search-path pin fabricates phone:nil; a bare door has nothing).
    private var idn: ConciergeService.OrgIdentity? { dossier?.identity }

    var body: some View {
        NavigationStack {
            Form {
                // ── The identity header — every org page opens with WHO ──
                Section {
                    HStack(spacing: 12) {
                        if let logo = idn?.logo, let url = URL(string: logo) {
                            ZStack {
                                Circle().fill(Color(red: 0.98, green: 0.98, blue: 0.97))
                                CachedAsyncImage(url: url) { image in
                                    image.resizable().scaledToFit()
                                } placeholder: { Color.clear }
                                .frame(width: 34, height: 34)
                                .clipShape(Circle())
                                Circle().strokeBorder(Color.lofficielGold.opacity(0.6), lineWidth: 0.8)
                            }
                            .frame(width: 46, height: 46)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ConciergeService.MapPin.displayName(idn?.name ?? pin.name))
                                .font(.headline)
                            let cat = (idn?.category ?? pin.concierge_category).replacingOccurrences(of: "_", with: " ")
                            Text([cat, idn?.city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        // The authentication band — where this profile sits on
                        // the spectrum absent→embedded. The measure IS the app.
                        if let a = dossier?.authentication {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(a.band.uppercased())
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(bandColor(a.band))
                                Text("\(a.score)/\(a.of) authenticated")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // ── The record, measured: what's proven, and the gaps as the
                // production work order (operator: "gaps are the work order").
                if let a = dossier?.authentication {
                    Section {
                        ForEach(a.axes, id: \.key) { axis in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: axis.present ? "checkmark.seal.fill" : "circle.dotted")
                                    .font(.caption)
                                    .foregroundStyle(axis.present ? Color.lofficielGold : Color.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(axis.key)
                                        .font(.caption.weight(.medium))
                                    Text(axis.present ? axis.evidence : (axis.dispatch ?? axis.evidence))
                                        .font(.caption2)
                                        .foregroundStyle(axis.present ? .secondary : Color.lofficielGold.opacity(0.85))
                                }
                            }
                        }
                    } header: {
                        Text("THE RECORD")
                    } footer: {
                        if !a.gaps.isEmpty {
                            Text("\(a.gaps.count) service\(a.gaps.count == 1 ? "" : "s") would complete this profile — L'Officiel's production framework.")
                        }
                    }
                }

                // A villa's face comes from its welded property when the org
                // itself carries no image (most did — they were empty shells).
                if let url = NukeImage.thumb(idn?.lead_image ?? pin.lead_image ?? dossier?.villa?.lead_image, width: 640) {
                    Section {
                        CachedAsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: { Color(.secondarySystemBackground) }
                        .frame(maxWidth: .infinity, minHeight: 150, maxHeight: 150)
                        .clipped()
                        .listRowInsets(EdgeInsets())
                    }
                }

                // ── The villa — the property substrate behind the pin, reached
                // through the org's canonical_property_id weld (2026-07-20).
                // Beds, rate, agencies, place. The rate is REPORTED, never
                // bound: "from" + its observation's source DNA; no defensible
                // number → "on request", never a guess (the standing rule).
                if let villa = dossier?.villa {
                    villaSection(villa)
                }

                // ── The connected feed — mirrored posts, owner-connected only,
                // never faked for scraped handles (the IG Connect rule) ──
                if let ig {
                    Section {
                        HStack {
                            Text("@\(Self.instagramHandle(ig.handle) ?? ig.handle)")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(ig.syncedAgo ?? ig.status)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 3),
                                            GridItem(.flexible(), spacing: 3),
                                            GridItem(.flexible(), spacing: 3)], spacing: 3) {
                            ForEach(ig.posts.prefix(6)) { post in
                                CachedAsyncImage(url: URL(string: post.url)) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: { Color(.secondarySystemBackground) }
                                .frame(minWidth: 0, maxWidth: .infinity)
                                .aspectRatio(1, contentMode: .fill)
                                .clipped()
                                .contentShape(Rectangle())
                                .onTapGesture { Haptics.touch(); igOpen = post }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 8, trailing: 12))
                    }
                }

                // ── The carried record, declared. The stub holds org, products
                // and photos and NOTHING else — no measure, no magazine. Left
                // silent, a maison with 119 pages in L'Officiel renders as a
                // phone number, and the guest reads absence as fact. A page may
                // omit a layer it doesn't have; it may not omit a layer it
                // simply couldn't reach without saying which it was.
                if dossier?.carried == true {
                    Section {
                        Text("Carried record. The measure and the magazine live on the wire — they'll fill in when the signal does.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                // ── The magazine record — the brand's ACTUAL PAGES, as spreads.
                // Owner, 2026-07-21: "on the citations it's much nicer to show
                // the pages (spreads) directly rather than the mags that they
                // are in — so cite the covers separately." The pages lead; the
                // per-issue name rides as the caption under each spread; the
                // covers are their own secondary class below. Every spread
                // drills IN PLACE (never a boot-out to the raw reader).
                if let mag = dossier?.magazine, !mag.by_issue.isEmpty {
                    Section {
                        HStack(alignment: .firstTextBaseline) {
                            Text("IN L'OFFICIEL")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.lofficielGold)
                            Spacer()
                            Text("\(mag.total) pages · \(mag.issues) issues" +
                                 ((mag.ads ?? 0) > 0 ? " · \(mag.ads!) ads" : ""))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(magazineSpreads(mag)) { sp in
                                    Button {
                                        Haptics.touch()
                                        pagerTarget = IssuePagerTarget(brand: mag.name ?? pin.displayName,
                                                                       row: sp.row, startPage: sp.page)
                                    } label: {
                                        VStack(spacing: 4) {
                                            CachedAsyncImage(url: MagazineService.pageRenderURL(slug: sp.row.slug, page: sp.page, width: 420)) { image in
                                                image.resizable().scaledToFit()
                                            } placeholder: { Color(.secondarySystemBackground) }
                                            .frame(width: 116, height: 156)
                                            .clipShape(RoundedRectangle(cornerRadius: 5))
                                            .overlay(RoundedRectangle(cornerRadius: 5)
                                                .strokeBorder(Color.lofficielGold.opacity(0.2), lineWidth: 0.5))
                                            Text(sp.row.title ?? "")
                                                .font(.system(size: 9))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .frame(width: 116)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 8, trailing: 12))
                    }

                    // The covers, cited SEPARATELY — a distinct, smaller class,
                    // not blended into the page rail.
                    Section {
                        Text("COVERS")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .kerning(1)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(mag.by_issue, id: \.slug) { row in
                                    Button {
                                        Haptics.touch()
                                        pagerTarget = IssuePagerTarget(brand: mag.name ?? pin.displayName, row: row)
                                    } label: {
                                        VStack(spacing: 4) {
                                            CachedAsyncImage(url: row.cover.flatMap {
                                                URL(string: "\(Config.supabaseURL)/storage/v1/render/image/public/magazines/\($0)?width=200&resize=contain")
                                            }) { image in
                                                image.resizable().scaledToFit()
                                            } placeholder: { Color(.secondarySystemBackground) }
                                            .frame(width: 50, height: 68)
                                            .clipShape(RoundedRectangle(cornerRadius: 3))
                                            Text("\(row.count ?? 0)p")
                                                .font(.system(size: 8).monospacedDigit())
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 8, trailing: 12))
                    }
                }

                if let desc = dossier?.org?.description, !desc.isEmpty {
                    Section {
                        Text(desc)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    // Identity block outranks the pin: the search path used to
                    // fabricate phone:nil and the call affordance vanished.
                    if let phone = idn?.phone ?? pin.phone, !phone.isEmpty {
                        RootedValueView(label: "contact", value: phone, status: .attributed, onDrill: {
                            let digits = phone.filter { !$0.isWhitespace && $0 != "/" }
                            if let url = URL(string: "tel:\(digits.prefix(14))") { UIApplication.shared.open(url) }
                        })
                    }
                    if let site = idn?.website ?? dossier?.org?.website, !site.isEmpty {
                        RootedValueView(label: "site",
                                        value: site.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                                        status: .attributed, onDrill: {
                            if let url = URL(string: site) { UIApplication.shared.open(url) }
                        })
                    }
                    // The field holds a full URL for every St-Barth org (404/404
                    // measured 2026-07-21) — never a bare handle — so a naive
                    // "@\(field)" printed "@https://instagram.com/…". Derive the
                    // handle from whatever the field carries. And when no owner
                    // feed is connected, the row states the Meta gate honestly
                    // ("feed appears when…") instead of reading as broken.
                    if ig == nil, let raw = idn?.instagram ?? dossier?.org?.instagram,
                       let handle = Self.instagramHandle(raw) {
                        RootedValueView(label: "instagram", value: "@\(handle)",
                                        status: .attributed,
                                        decay: "feed appears when the boutique connects",
                                        onDrill: {
                            if let url = URL(string: "https://instagram.com/\(handle)") {
                                UIApplication.shared.open(url)
                            }
                        })
                    }
                }

                // The house's picture of them — their own imagery, swept from
                // their public surface; held since the site sweep, now shown.
                if let photos = dossier?.photos, !photos.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(photos, id: \.self) { u in
                                    if let url = URL(string: u) {
                                        CachedAsyncImage(url: url) { image in
                                            image.resizable().scaledToFill()
                                        } placeholder: { Color(.secondarySystemBackground) }
                                        .frame(width: 190, height: 130)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    }
                }

                // The record — the actual captured testimony (printed menu
                // pages, mirrored by the house). Nuke DNA: the entity's page
                // IS its evidence; every derived row drills back to these.
                if !evidenceImages.isEmpty {
                    Section("The record") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(evidenceImages, id: \.self) { u in
                                    if let url = URL(string: u) {
                                        CachedAsyncImage(url: url) { image in
                                            image.resizable().scaledToFill()
                                        } placeholder: { Color(.secondarySystemBackground) }
                                        .frame(width: 108, height: 148)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .contentShape(RoundedRectangle(cornerRadius: 8))
                                        .onTapGesture { Haptics.touch(); provenanceURL = u }
                                    }
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    }
                }

                // The bridge the map lacked (operator, 2026-07-18: integrations
                // invisible): a shop's pin opens its NATIVE storefront — the
                // same BoutiqueSheet the reader dock reaches — full catalog,
                // paging, IG feed. Menus and services stay inline below.
                if hasStorefront {
                    Section {
                        Button {
                            Haptics.touch(); boutiqueOpen = true
                        } label: {
                            HStack {
                                Image(systemName: "bag")
                                    .foregroundStyle(Color.lofficielGold)
                                Text("Enter the boutique")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let products = dossier?.products, !products.isEmpty {
                    productSections(products)
                } else if let detailFeatures = dossier?.features.filter(\.hasReadableDetail), !detailFeatures.isEmpty {
                    // Full-page detail sections are ONLY for rows carrying
                    // reader-visible content (a menu, chef, verbatim line) — a
                    // brand's page-image-only citations already live in the
                    // spread rail above; repeating them here was the wall of
                    // "Guest Book 2024 · p.X" the owner flagged.
                    ForEach(Array(detailFeatures.enumerated()), id: \.offset) { _, feature in
                        featureSection(feature)
                    }
                } else if dossier != nil && dossier?.magazine == nil && !(pin.isFeatured) {
                    // Honest absence: the substrate holds nothing deeper yet.
                    Section {
                        RootedValueView(label: "depth", value: "sourcing…", status: .pending,
                                        decay: "no house testimony on file yet")
                    }
                }

                // Third-party citations — competitors, handled factually and
                // kept SEPARATE (owner ruling, 2026-07-21). The server drops
                // suspect rows; a survivor renders as its ACTUAL PAGE — the page
                // image IS the evidence (the CH Guest Book row is a full-page
                // wordmark ad; the reader sees the ad itself). Small, secondary,
                // never the record's hero. Tap opens the full page.
                if let others = dossier?.other_citations, !others.isEmpty {
                    Section {
                        Text("ALSO ON THE ISLAND RECORD")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .kerning(1)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(Array(others.enumerated()), id: \.offset) { _, cite in
                                    Button {
                                        Haptics.touch()
                                        if let u = cite.page_image_url { provenanceURL = u }
                                    } label: {
                                        VStack(spacing: 4) {
                                            CachedAsyncImage(url: NukeImage.thumb(cite.page_image_url, width: 420)) { image in
                                                image.resizable().scaledToFit()
                                            } placeholder: { Color(.secondarySystemBackground) }
                                            .frame(width: 104, height: 140)
                                            .clipShape(RoundedRectangle(cornerRadius: 5))
                                            .overlay(RoundedRectangle(cornerRadius: 5)
                                                .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5))
                                            Text([cite.pub_label, "p.\(cite.printed_page ?? cite.page)"]
                                                .compactMap { $0 }.joined(separator: " · "))
                                                .font(.system(size: 9))
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.center)
                                                .frame(width: 104)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 8, trailing: 12))
                    }
                }

                // The story — the entity as the house has witnessed it: dated,
                // sourced events from the substrate. The Nuke backbone showing.
                if let story = dossier?.story, !story.isEmpty {
                    Section("Story") {
                        ForEach(story, id: \.self) { e in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(String(e.at.prefix(10)))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Color.lofficielGold)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(e.label).font(.footnote)
                                    Text(e.source).font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }

                if loadError != nil {
                    // One house line, never a server string (audit blocker #9:
                    // a raw Postgres error rendered verbatim to a guest).
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("The record didn't answer.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button {
                                Haptics.touch()
                                loadError = nil
                                Task {
                                    do { dossier = try await ConciergeService.dossier(orgId: pin.org_id) }
                                    catch { loadError = "retry" }
                                }
                            } label: {
                                Text("Try again").font(.footnote.weight(.semibold))
                                    .foregroundStyle(Color.lofficielGold)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle(ConciergeService.MapPin.displayName(idn?.name ?? pin.name))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: Binding(get: { provenanceURL != nil }, set: { if !$0 { provenanceURL = nil } })) {
                if let u = provenanceURL, let url = URL(string: u) {
                    ScrollView {
                        CachedAsyncImage(url: url) { image in
                            image.resizable().scaledToFit()
                        } placeholder: { ProgressView().padding(60) }
                    }
                    .presentationDetents([.large])
                }
            }
            .overlay {
                if dossier == nil && loadError == nil { ProgressView() }
            }
            .task {
                #if DEBUG
                // Screenshot loop: jump through to the native storefront.
                if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SHOP"] != nil { boutiqueOpen = true }
                #endif
                ClientComprehension.note("viewed", pin.name, detail: pin.concierge_category)
                // The connected feed rides the shop endpoint — parallel, best-
                // effort (an org with no connection simply has no feed section).
                async let feed = try? BoutiqueService.shop(orgId: pin.org_id).instagram
                do {
                    dossier = try await ConciergeService.dossier(orgId: pin.org_id) { net in
                        dossier = net       // the record answered late; complete in place
                    }
                }
                catch { loadError = "retry" }   // rendered as the house line, never the server string
                ig = await feed ?? nil
                #if DEBUG
                // Screenshot loop: auto-open the in-place magazine pager on the
                // first issue (simctl can't tap the horizontal rail reliably).
                if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_PAGER"] != nil,
                   let mag = dossier?.magazine, let first = mag.by_issue.first {
                    pagerTarget = IssuePagerTarget(brand: mag.name ?? pin.displayName, row: first)
                }
                #endif
            }
            .safeAreaInset(edge: .bottom) {
                if !chosen.isEmpty {
                    Button {
                        placeOrder()
                    } label: {
                        Group {
                            if ordering { ProgressView() }
                            else if let orderResult {
                                Text(orderResult).font(.subheadline.weight(.semibold))
                            } else {
                                Text("Request via the house · \(chosen.count)")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        .foregroundStyle(Color.lofficielGold)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .glassEffect(.regular.tint(Color.lofficielGold.opacity(0.28)).interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .disabled(ordering || orderResult != nil)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
                }
            }
        }
        // Attached to the stack, not the Form — the Form already owns the
        // provenance sheet (the two-`.sheet`-one-view pitfall, b17).
        .sheet(isPresented: $boutiqueOpen) {
            BoutiqueSheet(orgId: pin.org_id, fallbackName: pin.displayName) { boutiqueOpen = false }
                .presentationDetents([.large])
        }
        .fullScreenCover(item: $igOpen) { start in
            if let ig { IgFeedPager(feed: ig, start: start) { igOpen = nil } }
        }
        .sheet(item: $pagerTarget) { t in
            BrandIssuePager(brand: t.brand, row: t.row, startPage: t.startPage) { pagerTarget = nil }
                .presentationDetents([.large])
        }
    }

    /// The bare Instagram handle from whatever the field holds — a full URL
    /// (`https://instagram.com/<handle>`, the shape ALL 404 St-Barth orgs
    /// store), an `@handle`, or a bare handle. Returns nil when nothing usable
    /// remains, so the row stays absent rather than printing a broken line.
    static func instagramHandle(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = s.range(of: "instagram.com/", options: .caseInsensitive) {
            s = String(s[r.upperBound...])
        }
        // Strip scheme, leading @, and any trailing path/query the URL carried.
        for junk in ["https://", "http://", "www.", "@"] {
            s = s.replacingOccurrences(of: junk, with: "", options: .caseInsensitive)
        }
        s = s.split(whereSeparator: { $0 == "/" || $0 == "?" || $0 == "#" }).first.map(String.init) ?? s
        s = s.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }

    /// The spectrum colour: embedded glows gold, absent is quiet.
    private func bandColor(_ band: String) -> Color {
        switch band {
        case "embedded":    return Color.lofficielGold
        case "established": return Color.lofficielGold.opacity(0.75)
        case "emerging":    return .secondary
        default:            return Color.secondary.opacity(0.6)
        }
    }

    /// The villa block, rendered. One line for the shape of the house, the
    /// rate as a RootedValue (drills to the agency listing it was observed
    /// on), who lists it, and the place. Absent legs render nothing.
    @ViewBuilder
    private func villaSection(_ villa: ConciergeService.Villa) -> some View {
        Section {
            // The shape: "2 bedrooms · sleeps 4 · Anse des Cayes"
            let shape: [String?] = [
                (villa.bedrooms?.max ?? villa.bedrooms?.min).map { max in
                    let min = villa.bedrooms?.min ?? max
                    let range = min == max ? "\(Int(max))" : "\(Int(min))–\(Int(max))"
                    return "\(range) bedroom\(max == 1 && min == max ? "" : "s")"
                },
                villa.sleeps.map { "sleeps \(Int($0))" },
                villa.quartier ?? villa.region,
            ]
            let shapeLine = shape.compactMap { $0 }.joined(separator: " · ")
            if !shapeLine.isEmpty {
                Text(shapeLine).font(.subheadline)
            }

            // The rate. A number only when the substrate holds one in a single
            // unit; else "on request" as a facade — dim, undrillable.
            if let from = villa.price?.from, let unit = villa.price?.unit {
                let symbol = ["USD": "$", "EUR": "€"][villa.price?.currency ?? ""] ?? ((villa.price?.currency).map { "\($0) " } ?? "")
                let per = unit == "per_week" ? "week" : unit == "per_night" ? "night" : unit
                let seasonal = villa.price?.seasonal == true
                let obs = villa.seasons.first
                RootedValueView(
                    label: "rate",
                    value: "from \(symbol)\(Int(from).formatted()) / \(per)" + (seasonal ? " · seasonal" : ""),
                    status: .attributed,
                    decay: obs.flatMap { o in
                        [o.source, o.observed_at.map { "observed \($0.prefix(10))" }]
                            .compactMap { $0 }.joined(separator: " · ")
                    },
                    onDrill: villa.source_url.flatMap { s in
                        { if let url = URL(string: s) { UIApplication.shared.open(url) } }
                    }
                )
            } else {
                RootedValueView(label: "rate", value: "on request", status: .facade)
            }

            if !villa.agencies.isEmpty {
                RootedValueView(label: "listed by",
                                value: villa.agencies.joined(separator: " · "),
                                status: .attributed)
            }

            // The place, measured (metrics cluster): how far to a table, how
            // much within a walk.
            let place: [String?] = [
                villa.nearest_dining_m.map { "dining \(Int($0)) m" },
                villa.amenities_within_1km.map { "\(Int($0)) places within 1 km" },
            ]
            let placeLine = place.compactMap { $0 }.joined(separator: " · ")
            if !placeLine.isEmpty {
                Text(placeLine).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("THE VILLA")
        } footer: {
            if villa.price?.from != nil {
                Text("Rates are observed listings, confirmed exactly for your dates at booking.")
            }
        }
    }

    /// A shop with a real catalog gets the native storefront door; menus and
    /// services render inline and don't need one.
    private var hasStorefront: Bool {
        (dossier?.products ?? []).contains { $0.kind == "retail_item" || $0.kind == "artwork" }
    }

    /// Product provenance pages — the mirrored page a product's price/claim was
    /// read from. Magazine page citations are NOT here anymore: they render as
    /// the spread rail ("IN L'OFFICIEL") above, so this rail no longer repeats
    /// them (that duplication was part of the record's clutter).
    private var evidenceImages: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for u in (dossier?.products ?? []).compactMap({ $0.provenance?.page_image_url }) {
            if seen.insert(u).inserted { out.append(u) }
        }
        return out
    }

    /// The brand's pages flattened across issues — the primary citation object.
    /// Each spread carries its issue so a tap drills that exact page in place.
    struct MagSpread: Identifiable {
        let row: ConciergeService.MagazineFootprint.IssueRow
        let page: Int
        var id: String { "\(row.slug)-\(page)" }
    }
    private func magazineSpreads(_ mag: ConciergeService.MagazineFootprint) -> [MagSpread] {
        mag.by_issue.flatMap { row in
            (row.pages.isEmpty ? Array(1...max(1, row.count ?? 1)) : row.pages)
                .map { MagSpread(row: row, page: $0) }
        }
    }

    private static let kindTitles: [(String, String)] = [
        ("dish", "Menu"), ("drink", "Bar"), ("retail_item", "Boutique"),
        ("artwork", "Works"), ("treatment", "Spa"), ("experience", "Experiences"), ("other", "Offerings"),
    ]

    @ViewBuilder
    private func productSections(_ products: [ConciergeService.Product]) -> some View {
        ForEach(Self.kindTitles, id: \.0) { kind, title in
            let group = products.filter { $0.kind == kind }
            if !group.isEmpty {
                Section(title) {
                    ForEach(group) { product in
                        HStack {
                            Image(systemName: chosen.contains(product.name) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(chosen.contains(product.name) ? Color.lofficielGold : .secondary)
                                .font(.footnote)
                            RootedValueView(
                                label: product.name,
                                value: product.priceLabel,
                                status: product.price == nil ? .pending : .attributed,
                                decay: product.observed_at.map { String($0.prefix(10)) }
                            )
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Haptics.touch()
                            if chosen.contains(product.name) { chosen.remove(product.name) } else { chosen.insert(product.name) }
                        }
                    }
                }
            }
        }
    }

    /// The order: a real assembling quote pinned to THIS org, the chosen
    /// items verbatim in the brief. A sourcing task rings the house, which
    /// confirms and executes the delivery. Nothing invented, nothing bound.
    private func placeOrder() {
        ordering = true
        let items = chosen.sorted().joined(separator: "; ")
        let brief = ConciergeService.Brief(
            needs: ["dining"], guests: nil, arrival: nil, departure: nil,
            budget_weekly: nil,
            notes: "DELIVERY ORDER — \(pin.name): \(items)"
        )
        Task {
            do {
                let res = try await ConciergeService.assemble(brief, selections: ["dining": pin.org_id])
                LocalBriefStore.shared.rememberRequest(quoteId: res.quote.id, label: "\(pin.name) · \(chosen.count) items")
                ClientComprehension.note("chose", pin.name, detail: items)
                orderResult = "With the house — \(res.quote.id.prefix(8))"
                Haptics.commit()
            } catch {
                orderResult = nil
                loadError = error.localizedDescription
                Haptics.reject()
            }
            ordering = false
        }
    }

    @ViewBuilder
    private func featureSection(_ f: ConciergeService.DossierFeature) -> some View {
        Section {
            // The evidence terminal: the printed page itself, from our mirror.
            if let pageImg = f.page_image_url, let url = URL(string: pageImg) {
                CachedAsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Color(.secondarySystemBackground).frame(height: 180)
                }
                .listRowInsets(EdgeInsets())
            }
            if let items = f.details?.menu_items, !items.isEmpty {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    let name = item.item ?? "—"
                    HStack {
                        Image(systemName: chosen.contains(name) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(chosen.contains(name) ? Color.lofficielGold : .secondary)
                            .font(.footnote)
                        RootedValueView(
                            label: name,
                            value: item.price_eur.map { "\(Int($0))€" } ?? "",
                            status: .attributed
                        )
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        Haptics.touch()
                        if chosen.contains(name) { chosen.remove(name) } else { chosen.insert(name) }
                    }
                }
            }
            if let chef = f.details?.chef, !chef.isEmpty {
                RootedValueView(label: "chef", value: chef, status: .attributed)
            }
            if let quote = f.details?.description_verbatim, !quote.isEmpty {
                Text("“\(quote)”")
                    .font(.footnote.italic())
                    .foregroundStyle(.secondary)
            }
            if let src = f.source_url, let url = URL(string: src) {
                Link(destination: url) {
                    Label("Open the page", systemImage: "book")
                        .font(.footnote)
                }
            }
        } header: {
            // The label comes from the row's OWN publication, never a hard-coded
            // magazine name (the "Guest Book 2024" bug that mislabeled every
            // L'Officiel page as a competitor's).
            let cite = [f.pub_label, f.issue_label].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            Text("\(cite.isEmpty ? "In L'Officiel" : cite) · p.\(f.printed_page ?? f.page) · \(f.feature_kind)")
        }
    }
}

// ─── The in-place magazine drill ─────────────────────────────────────────────

/// A sheet-presentable target: one brand's footprint in one issue, optionally
/// opened at a specific tapped page.
struct IssuePagerTarget: Identifiable {
    let brand: String
    let row: ConciergeService.MagazineFootprint.IssueRow
    var startPage: Int? = nil
    var id: String { "\(row.slug)-\(startPage ?? 0)" }
}

/// The brand-pages drill, IN PLACE. Owner, 2026-07-21: tapping a cover used to
/// dump the guest onto the raw magazine viewer — "sketchy, bad ui". The
/// never-navigate-away doctrine says the drill happens on top of the dossier:
/// a pager over exactly THIS brand's tagged pages of THIS issue, sharp, page-
/// counted. The full reader stays reachable but as the SECONDARY, explicit
/// escape hatch ("open the issue ↗") — never the default a tap falls into.
struct BrandIssuePager: View {
    let brand: String
    let row: ConciergeService.MagazineFootprint.IssueRow
    var startPage: Int? = nil
    let onClose: () -> Void

    @State private var index: Int
    @State private var reader: MagazineService.Issue?
    @State private var opening = false

    init(brand: String, row: ConciergeService.MagazineFootprint.IssueRow,
         startPage: Int? = nil, onClose: @escaping () -> Void) {
        self.brand = brand; self.row = row; self.startPage = startPage; self.onClose = onClose
        let pgs = row.pages.isEmpty ? Array(1...max(1, row.count ?? 1)) : row.pages
        _index = State(initialValue: max(0, startPage.flatMap { pgs.firstIndex(of: $0) } ?? 0))
    }

    /// The brand's tagged pages of this issue. `pages` is the real array the
    /// footprint carries; fall back to a 1-based count only if it's empty so a
    /// tap always shows something rather than a dead sheet.
    private var pages: [Int] {
        row.pages.isEmpty ? Array(1...max(1, row.count ?? 1)) : row.pages
    }
    private var currentPage: Int {
        pages.indices.contains(index) ? pages[index] : (pages.first ?? 1)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $index) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, p in
                        ScrollView([.horizontal, .vertical]) {
                            CachedAsyncImage(url: MagazineService.pageRenderURL(slug: row.slug, page: p, width: 1400)) { image in
                                image.resizable().scaledToFit()
                            } placeholder: {
                                ProgressView().frame(maxWidth: .infinity, minHeight: 320)
                            }
                        }
                        .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: pages.count > 1 ? .automatic : .never))
                .indexViewStyle(.page(backgroundDisplayMode: .interactive))

                // The page ledger — never a silent image: which page of the
                // issue this is, and that these are the brand's OWN tagged pages.
                HStack {
                    Text("\(ConciergeService.MapPin.displayName(brand)) · in these pages")
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text("p.\(currentPage) · \(index + 1)/\(pages.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                }
                .padding(.horizontal).padding(.vertical, 10)
                .background(.regularMaterial)
            }
            .navigationTitle(row.title ?? "In L'Officiel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onClose() } label: {
                        Text("Done").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.lofficielGold)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // The secondary escape hatch — explicit, never the default.
                    Button { openFullIssue() } label: {
                        if opening { ProgressView() }
                        else { Label("open the issue", systemImage: "arrow.up.forward.square").font(.subheadline) }
                    }
                    .disabled(opening)
                }
            }
            .fullScreenCover(item: $reader) { issue in
                ReaderView(issue: issue, initialPage: currentPage)
            }
        }
    }

    /// Resolve the full issue by slug (cached shelf list) and open the reader at
    /// the page in view. Best-effort: if the lookup fails the pager simply stays.
    private func openFullIssue() {
        Haptics.touch()
        opening = true
        Task {
            let found = (try? await MagazineService.issues())?.first { $0.slug == row.slug }
            await MainActor.run {
                opening = false
                reader = found
            }
        }
    }
}
