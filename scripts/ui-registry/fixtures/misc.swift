import SwiftUI
import UIKit

struct Misc: View {
    @State private var lens = 0
    @State private var showTune = false
    var body: some View {
        List {
            Picker("Lens", selection: $lens) { Text("A").tag(0); Text("B").tag(1) }
                .pickerStyle(.segmented)
            Picker("Name", selection: $name) { Text("A").tag("a") }
            Button { showTune = true } label: { Image(systemName: "slider.horizontal.3") }
                .buttonStyle(.plain)
            Menu { Button("Newest") { } } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
            Button("Retry") { load() }.buttonStyle(.borderedProminent)
            Button("Try again") { load() }.buttonStyle(NukePrimaryButtonStyle())
            Button("Retry photos") { load() }
            NukeLoadFailed { load() }
            Button("Sign In") { }.buttonStyle(.plain)
            Button { showAccount = true } label: { Image(systemName: "person.circle") }
            Button("Continue") { }
                .buttonStyle(.borderedProminent)
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            Button { share() } label: { Image(systemName: "square.and.arrow.up") }
            Button("Refresh") { load() }
            Button { stepBack() } label: { Image(systemName: "chevron.left") }
            Text("row")
                .swipeActions(edge: .trailing) { Button("Reject") { } }
                .contextMenu { Button("Copy link") { } }
        }
        .refreshable { await load() }
        .navigationBarBackButtonHidden(true)
        .alert("Delete?", isPresented: $showAlert) { Button("Delete", role: .destructive) { } }
        .gesture(DragGesture().onEnded { _ in })
    }
    func share() { let vc = UIActivityViewController(activityItems: [], applicationActivities: nil); _ = vc }
}

struct Pages: View {
    var body: some View {
        TabView { Text("1"); Text("2") }.tabViewStyle(.page)
        TabView { Text("1") }.tabViewStyle(.page(indexDisplayMode: .never))
        TabView { Text("tabs") }
    }
}
