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

struct WorkingConceptPresentation: View {
    let vehicle: UUID
    let proposal: VehicleWorkingConceptView.Document.Proposal
    @State private var media: [WorkingConceptMedia]?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.lg) {
            if let exterior = media?.first(where: { $0.role == "exterior" }) {
                ConceptIllustration(vehicle: vehicle, revision: proposal.id, media: exterior, title: "Exterior concept")
            }
            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                Text(proposal.title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text([ "Working proposal", proposal.public_author_name,
                       proposal.displayDate?.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let booklet = media?.first(where: { $0.role == "booklet" }) {
                NavigationLink {
                    ConceptBooklet(vehicle: vehicle, revision: proposal.id, media: booklet)
                } label: {
                    Label("Open pamphlet", systemImage: "book.pages")
                }
                .buttonStyle(.glass).controlSize(.large)
                .accessibilityIdentifier("workingConcept.pamphlet")
            }
            if let diagram = media?.first(where: { $0.role == "diagram" }) {
                ConceptIllustration(vehicle: vehicle, revision: proposal.id, media: diagram, title: "Design study")
            }
            if failed {
                Button("Retry concept artwork", systemImage: "arrow.clockwise") { attempt += 1 }
            }
            WorkingConceptBrief(text: proposal.brief, title: proposal.title)
        }
        .task(id: attempt) {
            failed = false
            do {
                let items = try await WorkingConceptMedia.read(vehicle: vehicle, revision: proposal.id)
                try Task.checkCancellation()
                media = items
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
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
                                .padding(8).glassEffect().padding(8)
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
    let vehicle: UUID
    let revision: UUID
    let media: WorkingConceptMedia
    @State private var document: PDFDocument?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let document {
                ConceptPDF(document: document).accessibilityIdentifier("workingConcept.pages")
            } else if failed {
                Button("Retry pamphlet", systemImage: "arrow.clockwise") { attempt += 1 }
            } else { ProgressView("Loading pamphlet…") }
        }
        .navigationTitle("Build pamphlet").navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            failed = false
            do {
                let data = try await media.data(vehicle: vehicle, revision: revision)
                try Task.checkCancellation()
                guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { throw URLError(.cannotDecodeContentData) }
                document = pdf
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }
}

private struct ConceptPDF: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}
