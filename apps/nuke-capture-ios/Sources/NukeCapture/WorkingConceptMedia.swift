import CryptoKit
import PDFKit
import Supabase
import SwiftUI

struct WorkingConceptMedia: Decodable, Equatable {
    let role: String
    let sha256: String
    let byte_count: Int
    let content_type: String

    static func read(vehicle: UUID, revision: UUID) async throws -> [Self] {
        struct Params: Encodable { let p_vehicle_id: UUID; let p_revision_id: UUID }
        return try await SupabaseService.client.rpc("vehicle_working_concept_media",
            params: Params(p_vehicle_id: vehicle, p_revision_id: revision)).execute().value
    }

    func data(vehicle: UUID, revision: UUID) async throws -> Data {
        let expected = role == "booklet" ? "application/pdf" : "image/png"
        guard ["exterior", "diagram", "booklet"].contains(role), content_type == expected, byte_count > 0 else {
            throw URLError(.cannotParseResponse)
        }
        var path = URLComponents(string: "https://nuke.ag/api/working-concept-media")!
        path.queryItems = [URLQueryItem(name: "vehicle_id", value: vehicle.uuidString.lowercased()),
                           URLQueryItem(name: "revision_id", value: revision.uuidString.lowercased()),
                           URLQueryItem(name: "role", value: role)]
        let (data, response) = try await Self.session.data(from: path.url!)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.mimeType == content_type,
              matches(data) else { throw URLError(.cannotDecodeContentData) }
        return data
    }

    func matches(_ data: Data) -> Bool {
        data.count == byte_count && SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }

    private static let session: URLSession = {
        // The public byte reader rechecks the publication. Keep no persistent
        // copy that could serve a superseded or withdrawn revision.
        #if DEBUG
        if FixtureBackend.isActive { return FixtureBackend.session }
        #endif
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()
}

/// Kept on the revision route so returning from its details can revalidate
/// publication and resume the same printed page without retaining PDF bytes.
struct WorkingConceptReadingPosition {
    var digest: String?
    var page = 0
}

struct WorkingConceptPresentation: View {
    let vehicle: UUID
    let proposal: VehicleWorkingConceptView.Document.Proposal
    let manage: URL?
    @Binding var position: WorkingConceptReadingPosition
    @State private var media: [WorkingConceptMedia] = []
    @State private var document: PDFDocument?
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if loading {
                ProgressView("Opening concept…")
            } else if let document {
                ConceptBooklet(document: document, page: $position.page)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            NavigationLink {
                                details.navigationTitle("Concept details")
                            } label: {
                                Label("Concept details", systemImage: "info.circle")
                            }
                            .accessibilityIdentifier("workingConcept.details")
                        }
                    }
            } else {
                details
            }
        }
        .task(id: attempt) {
            loading = true
            failed = false
            do {
                let items = try await WorkingConceptMedia.read(vehicle: vehicle, revision: proposal.id)
                try Task.checkCancellation()
                media = items
                if let booklet = items.first(where: { $0.role == "booklet" }) {
                    let data = try await booklet.data(vehicle: vehicle, revision: proposal.id)
                    try Task.checkCancellation()
                    guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
                        throw URLError(.cannotDecodeContentData)
                    }
                    if position.digest != booklet.sha256 || position.page >= pdf.pageCount {
                        position = WorkingConceptReadingPosition(digest: booklet.sha256)
                    }
                    document = pdf
                }
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            loading = false
        }
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.lg) {
                Text(proposal.title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text(["Working proposal", proposal.public_author_name,
                      proposal.displayDate?.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary)
                if failed {
                    Button("Retry brochure", systemImage: "arrow.clockwise") { attempt += 1 }
                }
                WorkingConceptBrief(text: proposal.brief, title: proposal.title)
                ForEach(media.filter { $0.role == "exterior" || $0.role == "diagram" }, id: \.role) { illustration in
                    ConceptIllustration(vehicle: vehicle, revision: proposal.id, media: illustration,
                        title: illustration.role == "exterior" ? "Exterior concept" : "Design study")
                }
                if let manage { Link("Manage working concept", destination: manage) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }
}

private struct ConceptIllustration: View {
    let vehicle: UUID
    let revision: UUID
    let media: WorkingConceptMedia
    let title: String
    @State private var image: UIImage?
    @State private var enlarged = false
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image {
                Button { enlarged = true } label: {
                    Image(uiImage: image).resizable().scaledToFit()
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .padding(8).glassEffect().padding(8) // glass-control: enlarge-photo button
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Enlarge " + title.lowercased())
                .accessibilityIdentifier("workingConcept." + media.role)
                .fullScreenCover(isPresented: $enlarged) {
                    NavigationStack {
                        FittedZoomableImage(image: image)
                            .background(.black)
                            .accessibilityLabel(title)
                            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) { Button("Done") { enlarged = false } }
                            }
                    }
                }
            } else if failed {
                Button("Retry " + title.lowercased(), systemImage: "arrow.clockwise") { attempt += 1 }
            } else {
                Color(.tertiarySystemFill).aspectRatio(1.6, contentMode: .fit).overlay { ProgressView() }
                    .accessibilityLabel("Loading " + title.lowercased())
            }
        }
        .task(id: attempt) {
            image = nil
            failed = false
            do {
                let data = try await media.data(vehicle: vehicle, revision: revision)
                try Task.checkCancellation()
                guard let decoded = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
                image = decoded
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }
}

private struct ConceptBooklet: View {
    let document: PDFDocument
    @Binding var page: Int

    var body: some View {
        VStack(spacing: 0) {
            ConceptPDF(document: document, page: $page)
                .accessibilityIdentifier("workingConcept.pages")
            if document.pageCount > 1 {
                HStack {
                    Button("Previous page", systemImage: "chevron.backward") { page -= 1 }
                        .disabled(page == 0)
                    Spacer()
                    Text("Page \(page + 1) of \(document.pageCount)")
                        .font(.subheadline).monospacedDigit()
                    Spacer()
                    Button("Next page", systemImage: "chevron.forward") { page += 1 }
                        .disabled(page == document.pageCount - 1)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .controlSize(.large)
                .padding(.horizontal)
                .frame(minHeight: NukeSize.minTap)
            }
        }
    }
}

private struct ConceptPDF: UIViewRepresentable {
    let document: PDFDocument
    @Binding var page: Int

    func makeCoordinator() -> Coordinator { Coordinator(page: $page) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayBox = .trimBox
        view.displayMode = .singlePage
        view.displayDirection = .horizontal
        view.displaysPageBreaks = false
        view.usePageViewController(true)
        view.autoScales = true
        view.document = document
        context.coordinator.observe(view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        guard let target = document.page(at: page), view.currentPage !== target else { return }
        view.go(to: target)
    }

    final class Coordinator: NSObject {
        @Binding private var page: Int
        init(page: Binding<Int>) { _page = page }

        func observe(_ view: PDFView) {
            NotificationCenter.default.addObserver(self, selector: #selector(pageChanged),
                name: .PDFViewPageChanged, object: view)
        }

        @objc private func pageChanged(_ change: Notification) {
            guard let view = change.object as? PDFView, let document = view.document,
                  let visible = view.currentPage else { return }
            let index = document.index(for: visible)
            if index != NSNotFound && index != page { page = index }
        }
    }
}
