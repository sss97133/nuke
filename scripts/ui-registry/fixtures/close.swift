import SwiftUI

// Button("Done") { dismiss() }   <- a comment: must not produce a row
struct ClosingSheets: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sent = false
    let help = "Button(\"Done\") { dismiss() } in a string is not a control"

    var trailingDone: some View {
        NavigationStack {
            Text("a")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
                }
        }
    }
    var confirmationDone: some View {
        NavigationStack {
            Text("b").toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
    var leadingDone: some View {
        NavigationStack {
            Text("c").toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
            }
        }
    }
    var swapped: some View {
        NavigationStack {
            Text("d").toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(sent ? "Done" : "Cancel") { dismiss() } }
            }
        }
    }
    var viewerClose: some View {
        ZStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline)
                    .padding(10).background(.black.opacity(0.4), in: Circle())
            }
            .accessibilityLabel("Close")
        }
    }
    var trailingXmark: some View {
        NavigationStack {
            Text("e").toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
        }
    }
    var textClose: some View {
        Button("Close", systemImage: "xmark.circle.fill") { dismiss() }
    }
    var clearField: some View {
        // not a dismissal: it clears a selection
        Button { selectedZIP = nil } label: { Image(systemName: "xmark.circle.fill") }
    }
    @State private var selectedZIP: String?
}
