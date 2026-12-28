// Photos has a stable place even without full access. PhotoKit is used only inside
// the permitted surface. Reviewing uploaded sessions does not require the camera roll.
import Photos
import SwiftUI

struct PhotoHomeView: View {
    let fullAccess: Bool
    let hasAccess: Bool
    @State private var paperwork = false
    @State private var days = false
    @State private var albums = false
    @State private var selection: Date?
    @State private var all = false
    @State private var filing = false
    @AppStorage("personalMode.v2") private var visibility = PersonalMode.blur

    var body: some View {
        NavigationStack {
            List {
                if fullAccess {
                    DestinationRow {
                        DestinationButton("All photos", icon: "square.grid.3x3", id: "photos.all") { all = true }
                        DestinationButton("Albums", icon: "rectangle.stack", id: "photos.albums") { albums = true }
                        DestinationButton("Organize", icon: "tray.and.arrow.down", id: "photos.organize") { filing = true }
                    }
                    Section {
                        PhotoMonthView { selection = $0 }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 12, leading: 3, bottom: 10, trailing: 3))
                } else {
                    Section {
                        NavigationLink { PhotoDaysScreen() } label: {
                            Label(hasAccess ? "Dates of selected photos" : "Photo days", systemImage: "calendar")
                        }
                        .accessibilityIdentifier("photos.access")
                    } header: {
                        Text("On this phone")
                    } footer: {
                        Text(hasAccess ? "Dates cover only the photos you chose. Full access opens the library and albums."
                                       : "Open Photo days to check access. Your Nuke records are available independently.")
                    }
                }
                Section("Tools") {
                    if fullAccess {
                        Button { days = true } label: { Label("Recorded days", systemImage: "calendar.badge.checkmark") }
                            .accessibilityIdentifier("photos.records")
                    } else {
                        Button { filing = true } label: { Label("Organize photos", systemImage: "tray.and.arrow.down") }
                            .accessibilityIdentifier("photos.organize")
                    }
                    Button { paperwork = true } label: { Label("Scan paperwork", systemImage: "doc.viewfinder") }
                        .accessibilityIdentifier("photos.paperwork")
                    if hasAccess {
                        NavigationLink {
                            List { CaptureSections() }
                                .navigationTitle("Capture").navigationBarTitleDisplayMode(.inline)
                                .refreshable { await CaptureSections.syncNow() }
                        } label: { Label("Capture and sync", systemImage: "arrow.triangle.2.circlepath") }
                    }
                }
            }
            .navigationTitle("Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if fullAccess {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu { PhotoVisibilityChoices() } label: {
                            Label("Visibility", systemImage: visibility == .show ? "eye" : "eye.slash")
                        }
                            .accessibilityIdentifier("photos.visibility")
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink("Years") { PhotoDaysScreen() }
                            .accessibilityIdentifier("photos.years")
                    }
                }
            }
            .navigationDestination(item: $selection) { date in LibraryContents(openingDay: date) }
            .navigationDestination(isPresented: $all) { LibraryContents() }
            .navigationDestination(isPresented: $filing) { PhotoFilingView() }
            .fullScreenCover(isPresented: $paperwork) { PaperworkScanView().onAppear { PaperworkQueue.shared.kick() } }
            .sheet(isPresented: $days) { LibraryDaysView() }
            .sheet(isPresented: $albums) { LibraryAlbumsView(userId: SupabaseService.currentUserId) }
        }
    }
}

private struct PhotoFilingView: View {
    @State private var photos: JobLoad<UnorganizedPhotos> = .loading

    var body: some View {
        List {
            Section {
                UnorganizedPhotosRow(load: photos)
                NavigationLink { SessionConfirmView() } label: {
                    Label("Review sessions", systemImage: "checklist")
                }.accessibilityIdentifier("photos.sessions")
            } footer: { Text(GarageCopy.organizeScope) }
        }
        .navigationTitle("Organize photos")
        .navigationBarTitleDisplayMode(.inline)
        .task { photos = await GarageReaders.unorganizedPhotos() }
    }
}

/// A month only reads the date boundaries of the existing immutable Photos fetch.
/// Moving through the calendar skips empty months. Blank cells carry no events.
struct PhotoMonth {
    let start: Date
    let days: [Int: LibraryDates.Group]
    let indices: Range<Int>
    let offset: Int
    let count: Int
    let older, newer: Date?

    init?(_ source: LibraryDates, showing date: Date) {
        let calendar = source.calendar
        guard let group = source.group(.month, at: date),
              let range = calendar.range(of: .day, in: .month, for: group.start) else { return nil }
        start = group.start
        indices = group.indices
        offset = (calendar.component(.weekday, from: group.start) - calendar.firstWeekday + 7) % 7
        count = range.count
        let populated = source.groups(.day, in: group.indices)
        days = Dictionary(uniqueKeysWithValues: populated.map { (calendar.component(.day, from: $0.start), $0) })
        newer = group.indices.lowerBound > 0 ? source.dateAt(group.indices.lowerBound - 1) : nil
        older = group.indices.upperBound < source.count ? source.dateAt(group.indices.upperBound) : nil
    }
}

private struct PhotoMonthView: View {
    let select: (Date) -> Void
    @ObservedObject private var store = LibraryStore.shared
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var type
    @State private var month: PhotoMonth?
    @State private var target: Date?
    @State private var loaded: Period?
    @State private var jump = false

    private struct Period: Equatable {
        let source: ObjectIdentifier
        let calendar: Calendar
        let date: Date?
    }

    private var period: Period {
        Period(source: ObjectIdentifier(store.assets), calendar: calendar,
               date: target ?? store.asset(at: 0)?.creationDate)
    }

    var body: some View {
        let key = period
        VStack(alignment: .leading, spacing: 10) {
            if let month, loaded == key {
                selector(month)
                if type.isAccessibilitySize {
                    ForEach(month.days.values.sorted(by: { $0.start > $1.start })) { day in
                        dayButton(day)
                    }
                } else {
                    grid(month)
                    if let day = month.days.max(by: { $0.key < $1.key })?.value {
                        dayButton(day)
                        DayPreview(group: day, select: select)
                    }
                }
            } else if key.date == nil || loaded == key {
                Text(store.count > 0 ? "No dated photos" : "No photos on this phone")
                    .foregroundStyle(.secondary).padding(.vertical, 8)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 140)
            }
        }
        .onAppear { store.readIfAllowed() }
        .task(id: key) {
            guard let date = key.date else { return }
            let source = store.assets
            let worker = Task.detached(priority: .userInitiated) {
                PhotoMonth(LibraryDates(source, calendar: key.calendar), showing: date)
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, key == period else { return }
            if result == nil && target != nil { target = nil; return }
            month = result
            loaded = key
        }
        .sheet(isPresented: $jump) {
            LibraryDatePicker(assets: store.assets, current: period.date) { group in
                jump = false
                target = group.start
            }
        }
    }

    private func selector(_ month: PhotoMonth) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Button { jump = true } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(month.start.formatted(.dateTime.month(.wide).year())).font(.title2.bold())
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                    let n = month.indices.count, d = month.days.count
                    Text((n == 1 ? "1 photo" : "\(n.formatted()) photos") + " · " + (d == 1 ? "1 day" : "\(d) days"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }.frame(minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("photos.month")
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(spacing: 0) {
                Button { if let older = month.older { target = older } } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.disabled(month.older == nil).accessibilityLabel("Previous month with photos")
                    .accessibilityIdentifier("photos.previous")
                Button { if let newer = month.newer { target = newer } } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }.disabled(month.newer == nil).accessibilityLabel("Next month with photos")
                    .accessibilityIdentifier("photos.next")
            }.buttonStyle(.borderless)
        }
    }

    private func dayButton(_ group: LibraryDates.Group) -> some View {
        Button { select(group.start) } label: {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout())
            layout {
                Text(group.start.formatted(.dateTime.weekday(.abbreviated).month().day()))
                if !type.isAccessibilitySize { Spacer() }
                HStack(spacing: 5) {
                    Text(group.indices.count == 1 ? "1 photo" : "\(group.indices.count.formatted()) photos")
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }.font(.subheadline)

            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("photos.open.\(calendar.component(.day, from: group.start))")
    }

    private func grid(_ month: PhotoMonth) -> some View {
        let peak = max(1, month.days.values.map(\.indices.count).max() ?? 1)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        // A calendar has at most six weeks. Measure the complete grid once so a
        // self-sizing list row never alternates between two lazy height estimates.
        let weeks = (month.offset + month.count + 6) / 7
        return Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            GridRow {
                ForEach(0..<7, id: \.self) { index in
                    Text(symbols[(calendar.firstWeekday - 1 + index) % 7])
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            ForEach(0..<weeks, id: \.self) { week in
                GridRow {
                    ForEach(0..<7, id: \.self) { column in
                        let number = week * 7 + column - month.offset + 1
                        if number < 1 || number > month.count {
                            Color.clear.frame(height: 1).accessibilityHidden(true)
                        } else if let group = month.days[number] {
                            let strength = sqrt(Double(group.indices.count) / Double(peak))
                            Button { select(group.start) } label: {
                                VStack(spacing: 1) {
                                    Text(number.formatted()).font(.subheadline.weight(.semibold))
                                    Text(group.indices.count.formatted()).font(.caption2.weight(.medium))
                                        .lineLimit(1).minimumScaleFactor(0.65)
                                }
                                .foregroundStyle(strength > 0.6 ? Color.white : Color.primary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(Color.accentColor.opacity(0.13 + 0.87 * strength), in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("photos.day.\(number)")
                            .accessibilityLabel(group.start.formatted(date: .complete, time: .omitted))
                            .accessibilityValue(group.indices.count == 1 ? "1 photo" : "\(group.indices.count) photos")
                        } else {
                            Text(number.formatted()).font(.subheadline).foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity, minHeight: 44).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }
}

/// Sample the selected day's first few photographs, using the same library gate
/// and asset identity as the grid. A date by itself is never permission to reveal.
private struct DayPreview: View {
    let group: LibraryDates.Group
    let select: (Date) -> Void
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var overlay = LibraryOverlayStore.shared
    @ObservedObject private var server = LibraryServerPrivacy.shared
    @AppStorage("personalMode.v2") private var visibility = PersonalMode.blur
    @State private var opened: Preview?

    private struct Check: Hashable {
        let ids: [String]
        let covered: Bool
    }

    private struct Preview: Identifiable {
        let id: String
        let index: Int
    }

    var body: some View {
        let samples = group.indices.prefix(4).compactMap { index -> Preview? in
            guard let asset = store.asset(at: index) else { return nil }
            return Preview(id: asset.localIdentifier, index: index)
        }
        let visible = samples.filter {
            visibility == .show || (server.isCurrentAccount &&
                overlay.pixelVerdict($0.id, server: server.reason(for: $0.id)).paintsPixels)
        }
        Group {
            if visible.isEmpty {
                Button { select(group.start) } label: {
                    Label("Review covered photos", systemImage: "eye.slash")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("photos.covered")
            } else {
                HStack(spacing: 3) {
                    ForEach(visible) { sample in
                        LibraryCell(index: sample.index, expectedID: sample.id) { id in
                            if id == sample.id { opened = sample }
                        }.clipShape(RoundedRectangle(cornerRadius: 5))
                            .accessibilityIdentifier("photos.preview.\(sample.index)")
                    }
                    ForEach(0..<(4 - visible.count), id: \.self) { _ in
                        Color.clear.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
                    }
                }
            }
        }
        .task(id: Check(ids: samples.map(\.id), covered: visibility != .show)) {
            for sample in samples { overlay.note(sample.id, allowNetwork: false) }
            if visibility != .show { await server.refreshIfNeeded() }
        }
        .fullScreenCover(item: $opened) { sample in
            if store.asset(at: sample.index)?.localIdentifier == sample.id {
                LibraryDetailView(startIndex: sample.index, localOnly: true, bounds: group.indices)
            } else {
                ContentUnavailableView("Photo changed", systemImage: "photo")
                    .safeAreaInset(edge: .bottom) { Button("Close") { opened = nil } }
            }
        }
    }
}
