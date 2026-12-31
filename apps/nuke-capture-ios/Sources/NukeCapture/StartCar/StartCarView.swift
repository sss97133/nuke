// StartCarView.swift: a new owner's first page. One line starts the car; then they pick its photos. Apple's picker runs
// outside the app, so the app never asks for the photo library and sees only what was picked. Opened with a car they
// already have, it starts at the photos.

import PhotosUI
import SwiftUI

struct StartCarView: View {
    let userId: String
    /// Leaves the page: with the car to open, or nil to look around.
    let onDone: (String?) -> Void

    @State private var working = false
    @State private var car: Car?
    @State private var picks: [PhotosPickerItem] = []
    @State private var sent = 0
    /// Photos by id, so picking the same one twice is still one photo.
    @State private var landed: Set<String> = []
    private var onCar: Int { landed.count }
    @State private var notSent: [PhotosPickerItem] = []

    struct Car: Identifiable { let id: String; let title: String; var page: String? = nil }

    init(userId: String, car: Car? = nil, onDone: @escaping (String?) -> Void) {
        self.userId = userId
        self.onDone = onDone
        _car = State(initialValue: car)
    }

    var body: some View {
        Form {
            if let car { photos(car) } else { start }
        }
        .navigationTitle(car?.title ?? "Your car")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if car == nil { Button("View market") { onDone(nil) }.accessibilityIdentifier("startCar.skip") }
            }
            ToolbarItem(placement: .confirmationAction) {
                if let car { Button("Done") { onDone(car.id) }.disabled(working).accessibilityIdentifier("startCar.done") }
            }
        }
        .onChange(of: picks) { _, chosen in
            guard !chosen.isEmpty else { return }
            picks = []
            Task { await send(chosen) }
        }
        .interactiveDismissDisabled(working)
    }

    private var start: some View {
        Section {
            StartCarLine(openPage: { onDone($0) }) { car = $0 }
        } header: {
            Text("Year, make and model, or the VIN")
        } footer: {
            Text("Its page is private.")
        }
    }

    @ViewBuilder private func photos(_ car: Car) -> some View {
        Section {
            PhotosPicker(selection: $picks, maxSelectionCount: 100, matching: .images, preferredItemEncoding: .current) {
                Label(onCar == 0 ? "Choose photos" : "Choose more photos", systemImage: "photo.on.rectangle.angled")
            }
            .disabled(working)
            .accessibilityIdentifier("startCar.pick")
            if working { ProgressView(value: Double(sent), total: Double(max(total, 1))) { Text("\(sent) of \(total)") } }
            if onCar > 0 {
                Text("\(onCar) \(onCar == 1 ? "photo" : "photos") on this car").accessibilityIdentifier("startCar.count")
            }
        } footer: {
            Text((car.page.map { $0 + ". " } ?? "") + "Only the photos you choose leave your phone. We remove where they were taken.")
        }
        if onCar > 0 {
            Section {
                NavigationLink { PhotoDaysScreen() } label: { Text("See your photo days") }
                    .accessibilityIdentifier("startCar.photoDays")
            } footer: {
                Text("Read from your photos' dates and places on this phone. Nothing is sent.")
            }
        }
        if !notSent.isEmpty, !working {
            Section {
                Text("\(notSent.count) didn't go through.").accessibilityIdentifier("startCar.failed")
                Button("Try again") { let again = notSent; Task { await send(again) } }
                    .buttonStyle(NukePrimaryButtonStyle())
            }
        }
    }

    @State private var total = 0

    /// One at a time, filed in tens, so a stop part way keeps what already went.
    private func send(_ items: [PhotosPickerItem]) async {
        guard let car, !working else { return }
        working = true; sent = 0; total = items.count; notSent = []
        defer { working = false }
        var batch: [(item: PhotosPickerItem, id: String)] = []
        func fileBatch() async {
            guard !batch.isEmpty else { return }
            if let filed = try? await StartCar.file(batch.map(\.id), on: car.id) {
                landed.formUnion(filed.onCar)
                notSent += batch.filter { !filed.onCar.contains($0.id) }.map(\.item)
            } else { notSent += batch.map(\.item) }
            batch = []
        }
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw PickedPhoto.Failure.unreadable }
                let ready = try await Task.detached { try PickedPhoto.ready(data) }.value
                batch.append((item, try await StartCar.send(ready, userId: userId)))
            } catch { notSent.append(item) }
            sent += 1
            if batch.count == 10 { await fileBatch() }
        }
        await fileBatch()
    }
}

/// The line that starts a car, and what the server says when it can't.
struct StartCarLine: View {
    let openPage: (String) -> Void
    var typing: () -> Void = {}
    let onCar: (StartCarView.Car) -> Void

    @AppStorage(StartCar.pendingTextKey) private var pendingText = ""
    @State private var text = ""
    @State private var working = false
    @State private var message: String?
    @State private var onRecord: String?
    @FocusState private var focused: Bool

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        TextField("1995 Land Rover Defender 90", text: $text)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .focused($focused)
            .onChange(of: focused) { if focused { typing() } }
            .onSubmit { Task { await begin() } }
            .onAppear { if text.isEmpty { text = pendingText } }
            .accessibilityIdentifier("startCar.input")
        Button { Task { await begin() } } label: {
            HStack { Text("Add this car"); Spacer(); if working { ProgressView() } }
        }
        .disabled(typed.isEmpty || working)
        .accessibilityIdentifier("startCar.go")
        if let message { Text(message).foregroundStyle(.secondary).accessibilityIdentifier("startCar.message") }
        if let onRecord { Button("Open its page") { openPage(onRecord) } }
    }

    private func begin() async {
        guard !typed.isEmpty, !working else { return }
        working = true; message = nil; onRecord = nil
        defer { working = false }
        guard let reply = try? await StartCar.start(typed) else {
            message = "Couldn't reach Nuke. Try again."
            return
        }
        pendingText = ""
        guard let id = reply.mine else { message = reply.message; onRecord = reply.vehicle_id; return }
        focused = false
        let title = typed
        text = ""
        onCar(.init(id: id, title: title))
    }
}
