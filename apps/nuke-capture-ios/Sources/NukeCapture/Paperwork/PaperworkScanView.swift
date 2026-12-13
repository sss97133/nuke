// PaperworkScanView.swift — Paperwork scan mode: thousands of receipts, work orders and titles.
// One VisionKit document-camera session = one document (deskewed pages, order kept). The screen is
// deliberately bare: a running count, the open batch, the upload queue, and one big Scan button.

import SwiftUI
import VisionKit

struct PaperworkScanView: View {
    @ObservedObject private var queue = PaperworkQueue.shared
    @Environment(\.dismiss) private var dismiss
    private struct Scan: Identifiable {
        let id: UUID  // account that opened the camera
        let label: Bool
    }
    @State private var scan: Scan?
    /// The "why the camera" screen, shown before iOS asks, only while iOS has never asked.
    @State private var explainingCamera = false
    @State private var cameraExplained = false
    @State private var nextIsLabel = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        stat("\(queue.capturedCount)", "pages")
                        stat("\(queue.uploadedCount)", "uploaded")
                        stat("\(queue.pendingCount)", "queued")
                    }
                    if queue.held {
                        Label("Paused: phone is hot or in Low Power Mode. Scans are saved and resume on their own.", systemImage: "thermometer.sun")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    if let err = queue.lastError {
                        Text(err).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Section("Current batch") {
                    if let b = queue.tracker.current {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(batchTitle(b)).font(.headline)
                            Text("\"\(b.labelText)\"").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                            Text("\(queue.tracker.documentsInBatch) documents since this card · confidence \(Int(b.confidence * 100))%")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button("End batch", role: .destructive) { queue.closeBatch() }
                    } else {
                        Text("No batch. Scan a label card (e.g. \"Box 3, R3500 receipts 2017\") to start one.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Toggle("This is a label card", isOn: $nextIsLabel)
                }
                if let id = queue.incompleteScanID {
                    Section {
                        Button("Set aside incomplete scan and end batch") { queue.setAsideIncompleteScan(id) }
                    } footer: {
                        Text("Saved pages stay on this phone without uploading. Scan the entire document again.")
                    }
                } else if queue.lastError != nil {
                    Button("Retry saved pages") { queue.retryFailed() }
                }
                if queue.setAsidePageCount > 0 {
                    Text("Queued pages set aside on this phone · \(queue.setAsidePageCount)").font(.footnote)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    if PermissionPrimer.needsExplanation(.camera) { explainingCamera = true } else { beginScan() }
                } label: {
                    Label(nextIsLabel ? "Scan label card" : "Scan document", systemImage: "doc.viewfinder")
                        .font(.title3.bold()).frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .padding()
                .disabled(!VNDocumentCameraViewController.isSupported || !queue.canScan)
                .accessibilityIdentifier("paperwork.scan")
            }
            .navigationTitle("Paperwork")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $explainingCamera, onDismiss: {
                // Open the camera only after the explanation sheet is fully gone.
                if cameraExplained { cameraExplained = false; beginScan() }
            }) {
                PermissionPrimerView(kind: .camera) {
                    cameraExplained = true
                    explainingCamera = false
                } onNotNow: {
                    explainingCamera = false
                }
            }
            .fullScreenCover(item: $scan) { opened in
                DocumentCamera { images in
                    scan = nil
                    nextIsLabel = false
                    Task { await queue.enqueue(document: images, explicitLabel: opened.label, account: opened.id) }
                } onCancel: { scan = nil }
                .ignoresSafeArea()
            }
            .onChange(of: queue.accountID) { _, _ in
                scan = nil
                nextIsLabel = false
                cameraExplained = false
                explainingCamera = false
            }
            .onAppear { queue.kick() }
        }
    }

    private func beginScan() {
        guard queue.canScan, let owner = queue.accountID else { return }
        scan = Scan(id: owner, label: nextIsLabel)
    }

    private func stat(_ value: String, _ caption: String) -> some View {
        VStack {
            Text(value).font(.title2.monospacedDigit().bold())
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }

    private func batchTitle(_ b: PaperworkBatch) -> String {
        [b.box.map { "Box \($0)" }, b.vehicleHint, b.yearHint.map(String.init)].compactMap { $0 }.joined(separator: " · ")
            .nonEmpty ?? "Label card"
    }
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

/// VisionKit's document camera: auto-edge detection and deskewed pages, returned in order.
struct DocumentCamera: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentCamera
        init(_ parent: DocumentCamera) { self.parent = parent }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let images = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            parent.onFinish(images)
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { parent.onCancel() }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { parent.onCancel() }
    }
}
