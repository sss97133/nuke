// LibraryDates.swift — local navigation by Photos creation date in the phone's calendar.
// A date groups photographs. It does not assert a session, billable time, or a vehicle.
import SwiftUI
import Photos

/// LibraryStore already orders this fetch by creationDate descending. Search the
/// boundaries in that same immutable result. No second inventory, IDs or pixels.
struct LibraryDates {
    struct Group: Identifiable, Equatable {
        let start: Date
        let indices: Range<Int>
        var id: Date { start }
    }

    let count: Int
    let calendar: Calendar
    let dateAt: (Int) -> Date?

    init(count: Int, calendar: Calendar, dateAt: @escaping (Int) -> Date?) {
        self.count = count
        self.calendar = calendar
        self.dateAt = dateAt
    }

    init(_ assets: PHFetchResult<PHAsset>, calendar: Calendar) {
        self.init(count: assets.count, calendar: calendar) { assets.object(at: $0).creationDate }
    }

    /// Photos with an unknown date stay at the end of the full grid.
    fileprivate func firstBefore(_ boundary: Date, in range: Range<Int>) -> Int {
        var low = range.lowerBound, high = range.upperBound
        while low < high {
            let mid = low + (high - low) / 2
            if let date = dateAt(mid), date >= boundary { low = mid + 1 }
            else { high = mid }
        }
        return low
    }

    func group(_ unit: Calendar.Component, at date: Date) -> Group? {
        guard let interval = calendar.dateInterval(of: unit, for: date) else { return nil }
        let start = firstBefore(interval.end, in: 0..<count)
        let end = firstBefore(interval.start, in: start..<count)
        return start < end ? Group(start: interval.start, indices: start..<end) : nil
    }

    /// Only occupied buckets are needed. Skip directly to the next one, even across a gap of years.
    func groups(_ unit: Calendar.Component, in range: Range<Int>? = nil) -> [Group] {
        let scope = range ?? 0..<count
        var i = scope.lowerBound
        var result: [Group] = []
        while i < scope.upperBound, !Task.isCancelled, let date = dateAt(i),
              let first = calendar.dateInterval(of: unit, for: date)?.start {
            let end = firstBefore(first, in: (i + 1)..<scope.upperBound)
            result.append(Group(start: first, indices: i..<end))
            i = end
        }
        return result
    }
}

private struct LibraryPeriod: Equatable {
    let source: ObjectIdentifier
    let calendar: Calendar
    let start: Date?
}

/// The strip stays with the first photo on screen. Selecting a mark opens that
/// day in the original grid, so pinch, selection and the privacy gate still work.
struct LibraryDateStrip: View {
    let assets: PHFetchResult<PHAsset>
    let date: Date?
    let focused: LibraryDates.Group?
    let leading: Int?
    let jumpToIndex: (Int) -> Void
    let select: (LibraryDates.Group?) -> Void
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 14
    @State private var jump = false
    @State private var days = [LibraryDates.Group]()
    @State private var loaded: LibraryPeriod?

    private var period: LibraryPeriod {
        LibraryPeriod(source: ObjectIdentifier(assets), calendar: calendar,
                      start: date.flatMap { calendar.dateInterval(of: .month, for: $0)?.start })
    }

    var body: some View {
        let key = period
        let ready = key == loaded
        let day = date.flatMap { d in ready ? days.first { calendar.isDate($0.start, inSameDayAs: d) } : nil }
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
        VStack(alignment: .leading, spacing: 0) {
            layout {
                Button { jump = true } label: {
                    HStack(spacing: 5) {
                        Text(date?.formatted(.dateTime.month(.abbreviated).day().year()) ?? "No photo date")
                            .font(.title3.bold())
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }.frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("library.date")
                .accessibilityHint("Choose a year and month")
                if !type.isAccessibilitySize { Spacer(minLength: 4) }
                if focused != nil {
                    Button { select(nil) } label: {
                        Label("All photos", systemImage: "square.grid.3x3")
                            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }.accessibilityIdentifier("library.all")
                } else if let day {
                    Button { select(day) } label: {
                        HStack(spacing: 4) {
                            Text(day.indices.count == 1 ? "1 photo" : "\(day.indices.count.formatted()) photos")
                            Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                        }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("library.thisDay")
                    .accessibilityHint("Show just this day")
                }
            }
            if let focused {
                LibraryDayStrip(assets: assets, group: focused, leading: leading, jump: jumpToIndex)
            } else if let start = key.start, let range = calendar.range(of: .day, in: .month, for: start) {
                barcode(ready ? days : [], range: range, day: day)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 6)
        .task(id: key) {
            guard let start = key.start else { return }
            // Avoid work on intermediate months during a long flick.
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            let source = assets
            let worker = Task.detached(priority: .userInitiated) {
                let dates = LibraryDates(source, calendar: key.calendar)
                guard let month = dates.group(.month, at: start) else { return [LibraryDates.Group]() }
                return dates.groups(.day, in: month.indices)
            }
            let found = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, key == period else { return }
            days = found
            loaded = key
        }
        .sheet(isPresented: $jump) {
            LibraryDatePicker(assets: assets, current: date) { month in
                jump = false
                let source = LibraryDates(assets, calendar: calendar)
                if month.indices.lowerBound < source.count, let date = source.dateAt(month.indices.lowerBound),
                   let day = source.group(.day, at: date) { select(day) }
            }
        }
        .onChange(of: ObjectIdentifier(assets)) { _, _ in jump = false }
    }

    private func barcode(_ groups: [LibraryDates.Group], range: Range<Int>, day: LibraryDates.Group?) -> some View {
        let columns = Dictionary(uniqueKeysWithValues: groups.map { (calendar.component(.day, from: $0.start), $0) })
        let peak = max(1, groups.map { $0.indices.count }.max() ?? 1)
        return GeometryReader { geo in
            let stride = geo.size.width / CGFloat(range.count)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(range, id: \.self) { number in
                    let group = columns[number]
                    let current = group != nil && day == group
                    let fill = current ? Color.accentColor : Color.secondary.opacity(group == nil ? 0.22 : 0.8)
                    let height = CGFloat(group?.indices.count ?? 0) / CGFloat(peak) * 28
                    VStack(spacing: 2) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 1.5).fill(fill)
                            .frame(width: max(1, stride - 2), height: max(group == nil ? 2 : 5, height))
                        let tick = type.isAccessibilitySize ? number % 14 == 8 : number % 7 == 1
                        Text(tick ? "\(number)" : " ")
                            .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                            .fixedSize().frame(width: stride, height: labelHeight)
                    }.frame(width: stride)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                let number = range.lowerBound + Int(location.x / max(1, stride))
                if let group = columns[number] { select(group) }
            }
        }
        .frame(height: 32 + labelHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("library.month")
        .accessibilityLabel("Photos by day")
        .accessibilityValue(day.map { "\($0.indices.count) photos" } ?? "")
        .accessibilityAdjustableAction { direction in
            guard let day, let i = groups.firstIndex(of: day) else { return }
            let next = direction == .increment ? i - 1 : i + 1
            if groups.indices.contains(next) { select(groups[next]) }
        }
    }
}

/// Read the occupied years only on request, and the months in one year at a time.
struct LibraryDatePicker: View {
    let assets: PHFetchResult<PHAsset>
    let current: Date?
    let jump: (LibraryDates.Group) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var type
    @State private var years: [LibraryDates.Group]?
    @State private var year: LibraryDates.Group?
    @State private var months = [LibraryDates.Group]()

    var body: some View {
        NavigationStack {
            List {
                if let years {
                    if years.isEmpty {
                        Text("No dated photos").foregroundStyle(.secondary)
                    } else {
                        Section {
                            ForEach(years) { item in
                                Button {
                                    year = year == item ? nil : item
                                } label: {
                                    HStack {
                                        Text(item.start.formatted(.dateTime.year())).font(.headline)
                                        Spacer()
                                        Text(item.indices.count.formatted()).foregroundStyle(.secondary)
                                        Image(systemName: year == item ? "chevron.up" : "chevron.down")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }.contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("library.year." + String(calendar.component(.year, from: item.start)))
                                if item == year && months.allSatisfy({ item.indices.contains($0.indices.lowerBound) }) {
                                    let peak = max(1, months.map { $0.indices.count }.max() ?? 1)
                                    ForEach(months) { month in
                                        Button { jump(month) } label: {
                                            let stacked = type >= .xxLarge
                                            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout(spacing: 10))
                                            layout {
                                                HStack {
                                                    Text(month.start.formatted(.dateTime.month(.wide)))
                                                        .frame(minWidth: 96, alignment: .leading)
                                                        .layoutPriority(1)
                                                    if stacked {
                                                        Spacer(minLength: 4)
                                                        Text(month.indices.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                                                    }
                                                }
                                                GeometryReader { geo in
                                                    Capsule().fill(Color.accentColor.opacity(0.7))
                                                        .frame(width: max(2, geo.size.width * CGFloat(month.indices.count) / CGFloat(peak)))
                                                }.frame(height: 6)
                                                if !stacked {
                                                    Text(month.indices.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                                                }
                                            }
                                            .font(.subheadline).frame(minHeight: 34)
                                        }
                                        .accessibilityIdentifier("library.month." + String(calendar.component(.month, from: month.start)))
                                    }
                                }
                            }
                        } header: {
                            Text("Photos by year and month")
                        } footer: {
                            Text("Dates come from Photos in this phone’s time zone. Tap a month to open its most recent day.")
                        }
                    }
                } else { ProgressView() }
            }
            .navigationTitle("Jump to date").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: LibraryPeriod(source: ObjectIdentifier(assets), calendar: calendar, start: nil)) {
                let source = assets, cal = calendar
                let worker = Task.detached(priority: .userInitiated) { LibraryDates(source, calendar: cal).groups(.year) }
                let found = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
                guard !Task.isCancelled else { return }
                years = found
                year = found.first { item in current.map { cal.isDate($0, equalTo: item.start, toGranularity: .year) } ?? false } ?? found.first
            }
            .task(id: year) {
                months = []
                guard let year else { return }
                let source = assets, cal = calendar
                let worker = Task.detached(priority: .userInitiated) { LibraryDates(source, calendar: cal).groups(.month, in: year.indices) }
                let found = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
                if !Task.isCancelled { months = found }
            }
        }
    }
}

/// Equal intervals between the first and last capture in a single day. Photos are
/// newest first in storage, while the strip reads from earlier to later. The
/// intervening gaps are empty. Nothing here measures work or elapsed labor.
struct PhotoDaySeries: Equatable {
    let first, last: Date
    let buckets: [Range<Int>]
    let step: TimeInterval

    init?(_ source: LibraryDates, group: LibraryDates.Group) {
        let indices = group.indices
        guard !indices.isEmpty, indices.lowerBound >= 0, indices.upperBound <= source.count,
              let oldest = source.dateAt(indices.upperBound - 1), let newest = source.dateAt(indices.lowerBound),
              oldest <= newest, source.calendar.isDate(oldest, inSameDayAs: group.start),
              source.calendar.isDate(newest, inSameDayAs: group.start) else { return nil }
        first = oldest
        last = newest
        let span = newest.timeIntervalSince(oldest)
        let steps: [TimeInterval] = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600]
        let step = steps.first { span < $0 * 48 } ?? 3600
        self.step = step
        let n = 1 + Int(span / step)
        var upper = indices.upperBound
        var rows: [Range<Int>] = []
        for i in 0..<n {
            if Task.isCancelled { return nil }
            let end = oldest.addingTimeInterval(Double(i + 1) * step)
            let lower = i == n - 1 ? indices.lowerBound : source.firstBefore(end, in: indices.lowerBound..<upper)
            rows.append(lower..<upper)
            upper = lower
        }
        buckets = rows
    }

    var occupied: [Int] { buckets.indices.filter { !buckets[$0].isEmpty } }

    func nearest(to column: Int) -> Int? {
        occupied.min { abs(column - $0) < abs(column - $1) }
    }
}

private struct LibraryDayStrip: View {
    let assets: PHFetchResult<PHAsset>
    let group: LibraryDates.Group
    let leading: Int?
    let jump: (Int) -> Void
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var type
    @State private var series: PhotoDaySeries?
    @State private var loaded: LibraryPeriod?

    var body: some View {
        let key = LibraryPeriod(source: ObjectIdentifier(assets), calendar: calendar, start: group.start)
        VStack(spacing: 2) {
            if let series, key == loaded {
                let peak = max(1, series.buckets.map(\.count).max() ?? 1)
                let selected = series.buckets.firstIndex { $0.contains(leading ?? group.indices.lowerBound) }
                if series.buckets.count > 1 {
                    GeometryReader { geo in
                        let step = geo.size.width / CGFloat(series.buckets.count)
                        HStack(alignment: .bottom, spacing: 0) {
                            ForEach(series.buckets.indices, id: \.self) { i in
                                let count = series.buckets[i].count
                                let fill = selected == i ? Color.accentColor : Color.secondary.opacity(count == 0 ? 0.18 : 0.76)
                                let h = count == 0 ? 2 : 5 + 23 * sqrt(CGFloat(count) / CGFloat(peak))
                                RoundedRectangle(cornerRadius: 1.5).fill(fill)
                                    .frame(width: max(1, step - 2), height: h)
                                    .frame(width: step, height: 32, alignment: .bottom)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            if let i = series.nearest(to: Int(location.x / max(1, step))) {
                                jump(series.buckets[i].lowerBound)
                            }
                        }
                    }
                    .frame(height: 32)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Captures by time")
                    .accessibilityIdentifier("library.moments")
                    .accessibilityValue(selectionText(series, selected))
                    .accessibilityAdjustableAction { direction in
                        let entries = series.occupied
                        let current = selected.flatMap { entries.firstIndex(of: $0) } ?? entries.startIndex
                        let next = current + (direction == .increment ? 1 : -1)
                        if entries.indices.contains(next) { jump(series.buckets[entries[next]].lowerBound) }
                    }
                }
                let time: Date.FormatStyle.TimeStyle = series.step < 60 ? .standard : .shortened
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Text(series.first.formatted(date: .omitted, time: time))
                    if series.first != series.last {
                        if !type.isAccessibilitySize { Spacer() }
                        Text(series.last.formatted(date: .omitted, time: time))
                    }
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: key) {
            let source = assets
            let scope = group
            let worker = Task.detached(priority: .userInitiated) {
                PhotoDaySeries(LibraryDates(source, calendar: key.calendar), group: scope)
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled else { return }
            series = result
            loaded = key
        }
    }

    private func selectionText(_ series: PhotoDaySeries, _ index: Int?) -> String {
        guard let index else { return "Choose a time" }
        let range = series.buckets[index]
        let count = range.count
        let current = leading.flatMap { range.contains($0) ? $0 : nil } ?? range.lowerBound
        guard current < assets.count, let date = assets.object(at: current).creationDate else { return "Choose a time" }
        return date.formatted(date: .omitted, time: .standard) + (count == 1 ? ", 1 photo" : ", \(count) photos")
    }
}
