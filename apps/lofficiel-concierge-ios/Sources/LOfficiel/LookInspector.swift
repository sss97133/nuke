import SwiftUI

struct PrintInspection: Identifiable {
    let id = UUID()
    let page:Int
    let point:CGPoint?
}

/// A subject can wear several pieces. Let the reader choose without losing
/// the outline, or follow a printed reference to a different page.
struct LookInspector: View {
    @ObservedObject var model:ReaderModel
    let target: PrintInspection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let look = MagazineService.look(at:target.point,page:target.page,pages:model.entities,vision:model.lifted?.frame)
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Eyebrow("The look  ·  p. \(target.page)")
                    Spacer()
                    Button { dismiss() } label: { Image(systemName:"xmark").frame(width:32,height:32) }
                        .buttonStyle(.glass).accessibilityLabel("Close look")
                }
                if model.notesUnavailable.contains(model.issue.slug) {
                    Text("The page credits couldn’t load.")
                    Button("Try again") { Task { await model.load() } }.buttonStyle(.bordered)
                } else if !model.notesLoaded {
                    ProgressView("Reading the credits…")
                } else {
                    if look.pieces.isEmpty && look.other.isEmpty {
                        Text("No clothing credit linked to this photograph.").font(.body)
                    }
                    ForEach(look.pieces) { piece in choice(piece) }
                    if !look.other.isEmpty {
                        Eyebrow(look.pieces.isEmpty ? "On this page" : "Other page credits")
                        ForEach(look.other) { piece in choice(piece) }
                    }
                    if let text = model.entities[target.page]?.printText?.trimmingCharacters(in:.whitespacesAndNewlines),
                       !text.isEmpty, text.count <= 480, look.pieces.isEmpty || look.pieces.contains(where: \.imageOnly) {
                        Eyebrow("Page text · p. \(target.page)")
                        Text(text).font(.subheadline).textSelection(.enabled).accessibilityIdentifier("look.text")
                    }
                    if let n = look.facing, n <= model.issue.pageCount {
                        Button {
                            dismiss()
                            model.jump(to:n,single:true)
                        } label: {
                            Label("Facing page · p. \(n)",systemImage:"book")
                                .font(.subheadline).frame(minHeight:44)
                        }
                    }
                }
            }.padding(.horizontal,20).padding(.top,18).frame(maxWidth:.infinity,alignment:.leading)
        }
        .accessibilityIdentifier("look.choices")
        .onChange(of:look.subject,initial:true) { _,box in
            if model.lifted == nil, let box { model.lifted = .init(id:-1,frame:box) }
        }
    }

    @ViewBuilder private func choice(_ piece:MagazineService.GarmentCredit) -> some View {
        Button {
            Haptics.select()
            dismiss()
            model.visit(.piece(piece))
        } label: {
            HStack(spacing:12) {
                if let ref = piece.reference {
                    CachedAsyncImage(url:ref.image) { image in image.resizable().scaledToFit() }
                        placeholder: { Color.roomHairline }
                        .frame(width:64,height:94)
                }
                VStack(alignment:.leading,spacing:4) {
                    Text(piece.creditName).font(Edition.title)
                    if let detail = piece.choiceDetail { Text(detail).font(.body) }
                    if let ref = piece.reference {
                        Text("\(ref.collection) · Look \(ref.look)").font(.subheadline.weight(.medium))
                        if ref.visual { Text("Visual match").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text(piece.imageOnly ? "Image annotation · p. \(piece.printedPage)" : "Credit · p. \(piece.printedPage)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.right").font(.footnote).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading).frame(minHeight:50).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("look.piece." + MagazineService.normalized(piece.category))
        Divider()
    }
}

struct RunwayComparison: View {
    let reference:RunwayReference
    let issue:MagazineService.Issue
    let page:Int
    let onRead:() -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            Divider()
            Eyebrow(reference.visual ? "Runway · Visual match" : "Runway · Named piece")
            Text("\(reference.collection) · Look \(reference.look)")
                .font(Edition.title).accessibilityIdentifier("piece.runway")
            HStack(alignment:.top,spacing:8) {
                Button(action:onRead) {
                    photo(MagazineService.pageURL(slug:issue.slug,page:page))
                }.buttonStyle(.plain).accessibilityLabel("Photograph · p. \(page)").accessibilityIdentifier("piece.photograph")
                Link(destination:reference.image) { photo(reference.image) }
                    .accessibilityLabel("Enlarge the runway photograph")
            }
            Link(destination:reference.source) {
                Label(reference.credit,systemImage:"arrow.up.right").font(.footnote)
                    .multilineTextAlignment(.leading).frame(minHeight:30)
            }
            if reference.visual {
                Text("The print credit names the house. The collection and look number are a visual match.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !reference.appearances.isEmpty {
                Eyebrow("Also worn by")
                ForEach(reference.appearances,id:\.source) { appearance in
                    Link(destination:appearance.source) {
                        Label(appearance.title,systemImage:"arrow.up.right")
                            .font(.subheadline).multilineTextAlignment(.leading)
                    }.accessibilityIdentifier("piece.appearance")
                }
            }
        }
    }

    private func photo(_ url:URL) -> some View {
        Color.roomInk.opacity(0.04).aspectRatio(0.70,contentMode:.fit)
            .overlay {
                CachedAsyncImage(url:url) { image in image.resizable().scaledToFit() }
                    placeholder: { ProgressView() }
            }
    }
}

struct OtherCredits: View {
    let credit:MagazineService.GarmentCredit
    let issue:MagazineService.Issue
    let open:(MagazineService.Appearance) -> Void
    @State private var found:MagazineService.Archive?
    @State private var attempt = 0

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            if let found {
                if found.incomplete {
                    Button("Check other issues again") { attempt += 1 }
                } else if found.pages.isEmpty {
                    Text("No matching credit found in other indexed issues.").font(.footnote).foregroundStyle(.secondary)
                }
                if !found.pages.isEmpty {
                    Eyebrow("Same credit in other issues")
                    Text("The brand and description match. The exact look may differ.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(found.pages) { hit in
                    Button { open(hit) } label: {
                        HStack(spacing:12) {
                            CachedAsyncImage(url:MagazineService.pageRenderURL(slug:hit.issue.slug,page:hit.page,width:240)) {
                                $0.resizable().scaledToFit()
                            } placeholder: { Color.roomHairline }
                            .frame(width:64,height:86)
                            Text([hit.issue.brandName,hit.issue.caption,"p. \(hit.page)"].joined(separator:" · "))
                                .font(.subheadline).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName:"arrow.up.right")
                        }
                    }.buttonStyle(.plain).accessibilityIdentifier("piece.other." + hit.id)
                }
            } else { ProgressView("Checking other issues…").font(.footnote) }
        }
        .task(id:attempt) {
            found = nil
            let result = try? await MagazineService.otherCredits(credit,in:issue)
            if !Task.isCancelled { found = result ?? .init(incomplete:true) }
        }
    }
}
