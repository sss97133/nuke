import SwiftUI

/// The search screen and the brand page both lead back to the exact print.
struct ArchiveMatches: View {
    let archive: MagazineService.Archive
    let term: String
    let open: (MagazineService.Appearance) -> Void
    @State private var publisher = ""
    @Environment(\.dynamicTypeSize) private var type
    typealias Role = MagazineService.PrintName.Role
    @State private var role:Role?
    @State private var evidence:MagazineService.Appearance?
    @State private var sourceID = ""
    @State private var readCopy:MagazineService.Appearance?
    private var edition: [MagazineService.Appearance] {
        archive.pages.filter { publisher.isEmpty || $0.issue.publisher == publisher }
    }
    private var modes: [Role] {
        let present = Set(edition.flatMap(\.roles))
        return Role.allCases.filter { present.contains($0) }
    }
    private var pages: [MagazineService.Appearance] {
        let selected = role.flatMap { modes.contains($0) ? $0 : nil }
        return edition.compactMap { $0.matching(selected) }
    }

    private var filter: some View {
        Menu {
            Button("All references (\(edition.count))") { role = nil }
            ForEach(modes,id:\.self) { choice in
                let n = edition.filter { $0.roles.contains(choice) }.count
                Button("\(choice.rawValue) (\(n))") { role = choice }
                    .accessibilityIdentifier("archive.filter." + choice.rawValue)
            }
        } label: {
            Label(role?.rawValue ?? "All references",systemImage:"line.3.horizontal.decrease")
                .font(.subheadline.weight(.medium)).frame(minHeight:38)
        }
        .accessibilityIdentifier("archive.filter")
    }

    var body: some View {
        let groups = Dictionary(grouping:pages,by:\.issue.storyCanon)
        let order = pages.map(\.issue.storyCanon).reduce(into:[String]()) { keys,key in
            if keys.last != key && !keys.contains(key) { keys.append(key) }
        }
        LazyVStack(alignment:.leading,spacing:14) {
            HStack(alignment:.firstTextBaseline) {
                Eyebrow("In the magazine")
                Spacer()
                Text([pluralize(pages.count,"page"), pluralize(groups.count,"issue")].joined(separator:" · "))
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityIdentifier("archive.count")
            }
            if Set(archive.pages.map(\.issue.publisher)).count > 1 {
                Picker("Edition",selection:$publisher) {
                    Text("All").tag("")
                    Text("St Barth").tag("lofficiel_stbarth")
                    Text("Riviera").tag("lofficiel_riviera")
                }.pickerStyle(.segmented)
            }
            if let date = archive.savedOn {
                Text("Saved index · " + date + " · Context and uncached scans need a connection.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("archive.saved")
            }
            if archive.savedOn == nil && !modes.isEmpty {
                filter
                research
            }
            ForEach(order,id:\.self) { key in
                if let matches = groups[key], let book = matches.first?.issue {
                    VStack(alignment:.leading,spacing:10) {
                        Divider()
                        Text(label(book)).font(Edition.title)
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:type.isAccessibilitySize ? 142 : 92),spacing:10)],
                                  alignment:.leading,spacing:16) {
                            ForEach(matches) { hit in
                                VStack(alignment:.leading,spacing:0) {
                                    Button { Haptics.select(); open(hit) } label: {
                                        VStack(alignment:.leading,spacing:5) {
                                            Color.roomInk.opacity(0.04).aspectRatio(0.72,contentMode:.fit)
                                                .overlay {
                                                    CachedAsyncImage(url:MagazineService.pageRenderURL(
                                                        slug:hit.issue.slug,page:hit.page,width:240)) { image in
                                                        image.resizable().scaledToFit()
                                                    } placeholder: {
                                                        if archive.savedOn != nil {
                                                            Image(systemName:"doc.text").foregroundStyle(.secondary)
                                                        } else { ProgressView().controlSize(.small) }
                                                    }
                                                }
                                            Text("p. \(hit.page)").font(.subheadline.weight(.medium))
                                            if hit.placements.isEmpty {
                                                Text(hit.source).font(.caption).foregroundStyle(.secondary)
                                            }
                                        }
                                        .multilineTextAlignment(.leading).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(label(book)), page \(hit.page), \(hit.source)")
                                    .accessibilityIdentifier("archive.page."+hit.id)
                                    if let kind = hit.primaryRole {
                                        Button { sourceID = hit.issue.id; evidence = hit } label: {
                                            HStack(spacing:4) {
                                                Text(kind.rawValue + (hit.roles.count > 1 ? " +": ""))
                                                Image(systemName:"info.circle")
                                            }
                                            .font(.caption).multilineTextAlignment(.leading)
                                            .frame(minHeight:38).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Why this match, " + kind.rawValue)
                                        .accessibilityIdentifier("archive.why."+hit.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .sheet(item:$evidence,onDismiss:{
            if let copy = readCopy {
                readCopy = nil
                open(copy)
            }
        }) { group in
            let copies = group.copies
            let hit = copies.first { $0.issue.id == sourceID } ?? copies.first ?? group
            NavigationStack {
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        Text(label(hit.issue) + "  ·  p. \(hit.page)").font(Edition.title)
                        Text("Each occurrence is checked separately. A page may appear in several filters.")
                            .foregroundStyle(.secondary).font(.subheadline)
                        if copies.count > 1 {
                            Menu {
                                ForEach(copies) { copy in
                                    Button { sourceID = copy.issue.id } label: {
                                        Text(copyTitle(copy.issue))
                                    }.accessibilityIdentifier("archive.copy." + copy.issue.slug)
                                }
                            } label: {
                                Label(copyTitle(hit.issue),systemImage:"doc.on.doc")
                            }.accessibilityIdentifier("archive.copies")
                        }
                        let rows = hit.placements.sorted { ($0.slug,$0.occurrence) < ($1.slug,$1.occurrence) }
                        let readings = rows.map(\.reading).reduce(into:[MagazineService.PrintName.Reading]()) {
                            if !$0.contains($1) { $0.append($1) }
                        }
                        ForEach(readings,id:\.self) { item in
                            Divider()
                            let source = item.transcribed ? "Scan transcription" :
                                rows.contains { $0.reading == item && $0.printed } ? "Printed text" :
                                (item.excerpt.isEmpty ? "Index only" : "Garment credit")
                            Eyebrow(item.role.rawValue + " · " + source)
                            if !item.excerpt.isEmpty {
                                Text(item.excerpt).textSelection(.enabled).accessibilityIdentifier("archive.excerpt")
                            }
                            Text(item.reason).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let url = MagazineService.pageRenderURL(slug:hit.issue.slug,page:hit.page,width:1600) {
                            ScanTextCheck(url:url,term:term).id(url)
                        }
                        if copies.count > 1 {
                            Button("Read this copy") {
                                readCopy = hit
                                evidence = nil
                            }.accessibilityIdentifier("archive.read." + hit.id)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(Edition.margin)
                }
                .navigationTitle("Why this match").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { evidence = nil } }
            }.presentationDetents([.medium,.large])
        }
        .onChange(of:publisher) { _,_ in role = nil }
        .onChange(of:modes) { _,current in
            if let role, !current.contains(role) { self.role = nil }
        }
        .onChange(of:Set(archive.pages.map(\.issue.publisher))) { _,editions in
            if !editions.contains(publisher) { publisher = "" }
        }
    }

    @ViewBuilder private var research:some View {
        if !archive.incomplete && archive.savedOn == nil && pages.contains(where:{ $0.roles.contains(where:\.qualifies) }) {
            PrintResearch(term:term,pages:pages)
                .id(publisher + (role?.rawValue ?? ""))
        }
    }

    private func copyTitle(_ issue:MagazineService.Issue) -> String {
        let number = issue.slug.split(separator:"-").last.map(String.init) ?? issue.slug
        return "Copy " + number + " · " + issue.title
    }

    private func pluralize(_ count:Int,_ noun:String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    private func label(_ issue:MagazineService.Issue) -> String {
        let name = issue.publisher == "lofficiel_stbarth" ? "St Barth" : "Riviera"
        let number = issue.issueNumber?.replacingOccurrences(of:"#",with:"N°")
        let year = issue.year.map(String.init) ?? issue.date.map { String($0.prefix(4)) }
        return [name,number,year].compactMap { $0 }.joined(separator:"  ·  ")
    }
}

/// Open the full set of pages from a brand, including when a reader started
/// from the bundled shelf, which may contain just one publication.
struct BrandArchive: View {
    let name:String
    @ObservedObject var model:ReaderModel
    @State private var showing = false
    @State private var result:MagazineService.Archive?
    @State private var retry = 0
    var body: some View {
        Button { showing = true } label: {
            Label("Find every page · \(name)",systemImage:"text.magnifyingglass")
                .frame(minHeight:44).multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("reader.brand.search")
        .sheet(isPresented:$showing) {
            NavigationStack {
                ScrollView {
                    if let result {
                        if result.incomplete {
                            Text("Some archive results are unavailable.")
                            Button("Try again") { retry += 1 }
                        } else if result.pages.isEmpty {
                            ContentUnavailableView.search(text:name)
                        }
                        if !result.pages.isEmpty {
                            ArchiveMatches(archive:result,term:name) { match in
                                showing = false
                                model.jump(to:match.page,single:true,in:match.issue)
                            }.padding(Edition.margin)
                        }
                    } else { ProgressView("Searching the magazine…").padding() }
                }
                .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { showing = false } }
                .task(id:retry) {
                    let known = model.shelf.contains { $0.publisher == "lofficiel_riviera" }
                    var saved = MagazineService.BrandIndex.bundled?.find(name,allowed:known ? model.shelf : nil)
                    result = saved
                    do {
                        let books = try await MagazineService.issues()
                        try Task.checkCancellation()
                        saved = MagazineService.BrandIndex.bundled?.find(name,allowed:books)
                        result = saved
                        let archive = try await MagazineService.archive(name,shelf:books)
                        if !Task.isCancelled { result = archive.preferComplete(saved) }
                    } catch {
                        if !Task.isCancelled { result = MagazineService.Archive(incomplete:true).preferComplete(saved) }
                    }
                }
            }
        }
    }
}
