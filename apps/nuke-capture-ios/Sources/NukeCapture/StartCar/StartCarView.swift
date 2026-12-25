// StartCarView.swift: a new owner's first page. One line starts the car; then they pick its photos. Apple's picker runs
// outside the app, so the app never asks for the photo library and sees only what was picked.

import PhotosUI
import SwiftUI

struct StartCarView: View {
    let userId: String
    /// Leaves the page: with the car to open, or nil to look around.
    let onDone: (String?) -> Void

    @AppStorage(StartCar.pendingTextKey) private var pendingText = ""
    @State private var text = ""
    @State private var working = false
    @State private var message: String?
    @State private var onRecord: String?
    @State private var car: (id: String, title: String)?
    @State private var picks: [PhotosPickerItem] = []
    @State private var sent = 0
    /// Photos by id, so picking the same one twice is still one photo.
    @State private var landed: Set<String> = []
    private var onCar: Int { landed.count }
    @State private var notSent: [PhotosPickerItem] = []
    @FocusState private var focused: Bool

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            if let car { photos(car) } else { start }
        }
        .navigationTitle(car?.title ?? "Your car")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if car == nil { Button("Look around") { onDone(nil) }.accessibilityIdentifier("startCar.skip") }
            }
            ToolbarItem(placement: .confirmationAction) {
                if let car { Button("Done") { onDone(car.id) }.disabled(working).accessibilityIdentifier("startCar.done") }
            }
        }
        .onAppear { if text.isEmpty { text = StartCar.carried(pendingText) } }
        .onChange(of: picks) { _, chosen in
            guard !chosen.isEmpty else { return }
            picks = []
            Task { await send(chosen) }
        }
        .interactiveDismissDisabled(working)
    }

    @ViewBuilder private var start: some View {
        Section {
            TextField("1995 Land Rover Defender 90", text: $text)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($focused)
                .onSubmit { Task { await begin() } }
                .accessibilityIdentifier("startCar.input")
            Button { Task { await begin() } } label: {
                HStack { Text("Add this car"); Spacer(); if working { ProgressView() } }
            }
            .disabled(typed.isEmpty || working)
            .accessibilityIdentifier("startCar.go")
        } header: {
            Text("Year, make and model")
        } footer: {
            Text("Its page is private.")
        }
        if let message {
            Section {
                Text(message).accessibilityIdentifier("startCar.message")
                if let onRecord {
                    Button("Open its page") { onDone(onRecord) }
                    Button("This is my car") { Task { await claim(onRecord) } }
                        .disabled(working)
                        .accessibilityIdentifier("startCar.mine")
                }
            } footer: {
                if onRecord != nil { Text("If it's yours, it goes in your garage. Its page doesn't change.") }
            }
        }
    }

    @ViewBuilder private func photos(_ car: (id: String, title: String)) -> some View {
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
            Text("Only the photos you choose leave your phone. We remove where they were taken.")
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

    private func begin() async {
        guard !typed.isEmpty, !working else { return }
        working = true; message = nil; onRecord = nil
        defer { working = false }
        let reply: StartCarReply
        do { reply = try await StartCar.start(typed) } catch { message = ReadFailure.plain(error); return }
        pendingText = ""
        if let id = reply.mine { focused = false; car = (id, typed) } else { message = reply.message; onRecord = reply.vehicle_id }
    }

    private func claim(_ id: String) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            try await StartCar.claim(id, userId: userId)
            onDone(id)
        } catch { message = "We couldn't add it to your garage. " + ReadFailure.plain(error) }
    }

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
