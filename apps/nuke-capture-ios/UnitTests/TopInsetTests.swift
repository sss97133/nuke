// TopInsetTests.swift: the upload bar coming and going never loads the tabs' screens again.

import SwiftUI
import XCTest
@testable import NukeCapture

@MainActor
final class TopInsetTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var bar = false
        var inner = 0, outer = 0
        var top: [CGFloat] = []
    }

    private struct Host: View {
        @ObservedObject var model: Model
        var body: some View {
            TabView {
                Tab("A", systemImage: "car") { Color.clear.task { model.inner += 1 }
                    .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { model.top.append($0) } }
            }
            .modifier(ConditionalTopInset(showBar: model.bar) { Color.red.frame(height: 40) })
            .task(id: "account") { model.outer += 1 }
        }
    }

    func testTheUploadBarDoesNotReloadTheTabs() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let model = Model()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(model.inner, 1)
        XCTAssertEqual(model.outer, 1)
        let plain = window.safeAreaInsets.top
        XCTAssertEqual(model.top.last ?? -1, plain, accuracy: 0.5, "a hidden bar takes no space")
        for shown in [true, false] {
            model.bar = shown
            try await Task.sleep(for: .milliseconds(800))
        }
        XCTAssertEqual(model.top.last ?? -1, plain, accuracy: 0.5, "a bar that has gone takes no space")
        XCTAssertEqual(model.inner, 1, "a tab's screen loaded again")
        XCTAssertEqual(model.outer, 1, "the shell's reads ran again")
    }
}
