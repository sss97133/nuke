import SwiftUI

/// A page that is one long list on the guide's paper: headings, rows and notes under the same margins, drawn as they come into
/// view. Apple's own list, not a lazy stack in a scroll view. On iOS 26 such a stack never came to rest after its rows had
/// changed all at once (one tap on a night, 4 villas to 186), and it went on showing a row's old text after the row had moved to
/// another part of the page.
struct PaperList<Content: View>: View {
    var foot: CGFloat = 24
    @ViewBuilder let content: Content
    var body: some View {
        List {
            Group {
                content
                Color.clear.frame(height:foot).accessibilityHidden(true)
            }
            .listRowInsets(EdgeInsets(top:0,leading:Edition.margin,bottom:0,trailing:Edition.margin))
            .listRowSeparator(.hidden).listRowBackground(Color.clear)
        }
        .listStyle(.plain).listRowSpacing(0).environment(\.defaultMinListRowHeight,0)
        .scrollContentBackground(.hidden).background(Color.roomBackground)
    }
}

/// The heading of one part of a list, with its line.
struct PartHead: View {
    let title: String
    var top: CGFloat = 22
    init(_ title:String,top:CGFloat = 22) { self.title = title; self.top = top }
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            Eyebrow(title).padding(.top,top).padding(.bottom,8).accessibilityAddTraits(.isHeader)
            Divider()
        }
    }
}

/// One row that opens something, with the line under it.
struct PaperRow<Label: View>: View {
    let id: String
    let open: () -> Void
    @ViewBuilder let label: Label
    var body: some View {
        VStack(spacing:0) {
            Button(action:open) { label }.buttonStyle(.plain).accessibilityIdentifier(id)
            Divider()
        }
    }
}
