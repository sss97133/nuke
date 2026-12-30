// One page of stock iOS 27 controls: the benchmark Nuke's screens are built from.
// Every control here is Apple's own. Nothing custom is drawn; captions carry the Nuke job and the rule.
import SwiftUI
import Charts

struct Piece<V: View>: View {
    let job: String, api: String, rule: String
    @ViewBuilder var view: () -> V
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            view()
            Text(job).font(.footnote.weight(.semibold))
            Text(rule).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(api).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct Group8<V: View>: View {
    let title: String
    @ViewBuilder var view: () -> V
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.weight(.bold)); view()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct Phone: View {
    var body: some View {
        TabView {
            Tab("Market", systemImage: "chart.line.uptrend.xyaxis") {
                NavigationStack {
                    List {
                        Section("Specifications") {
                            LabeledContent("Engine", value: "Recorded value")
                            LabeledContent("Mileage", value: "Recorded value")
                            NavigationLink("Sale history") { Text("") }
                        }
                        Section("Work") { Label("Next job", systemImage: "wrench.and.screwdriver"); DisclosureGroup("Sources") { Text("") } }
                    }
                    .navigationTitle("Vehicle").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("Back", systemImage: "chevron.left") {} }
                        ToolbarItemGroup(placement: .topBarTrailing) { Button("Save", systemImage: "bookmark") {}; Button("Share", systemImage: "square.and.arrow.up") {} }
                    }
                }
            }
            Tab("Garage", systemImage: "car") { Text("") }
            Tab("Photos", systemImage: "photo.on.rectangle") { Text("") }
            Tab("Inbox", systemImage: "tray") { Text("") }
            Tab(role: .search) { Text("") }
        }.environment(\.horizontalSizeClass, .compact)
    }
}
struct Sheet: View {
    @State private var seg = 0; @State private var on = true; @State private var v = 0.6
    @State private var n = 1; @State private var t = ""; @State private var d = Date()
    var body: some View {
        HStack(alignment: .top, spacing: 26) {
            VStack(spacing: 22) {
                Group8(title: "Buttons") {
                    Piece(job: "The main action", api: ".glassProminent", rule: "One per screen. Never a delete.") { Button("Arrange Transport") {}.buttonStyle(.glassProminent).controlSize(.large) }
                    Piece(job: "Every other action", api: ".glass", rule: "Same size as its neighbors. Style shows rank, not size.") { HStack { Button("Hire an Appraiser") {}; Button("Follow") {} }.buttonStyle(.glass).controlSize(.large) }
                    Piece(job: "Icon actions", api: ".glass + .circle", rule: "44 pt touch area. Known symbols only.") { HStack(spacing: 12) { ForEach(["bookmark", "square.and.arrow.up", "bubble.left", "ellipsis"], id: \.self) { s in Button {} label: { Image(systemName: s).frame(width: 22, height: 22) } } }.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large) }
                    Piece(job: "On a photo", api: ".glassEffect(.clear)", rule: "Clear glass over photos only.") {
                        LinearGradient(colors: [.orange, .pink, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing).frame(height: 74).clipShape(.rect(cornerRadius: 16))
                            .overlay { Label("All Photos", systemImage: "photo.stack").padding(.horizontal, 16).padding(.vertical, 10).glassEffect(.clear.interactive()) } }
                    Piece(job: "Delete", api: "role: .destructive", rule: "Always red, always confirmed.") { Button("Delete", role: .destructive) {}.buttonStyle(.glass).tint(.red).controlSize(.large) }
                    Piece(job: "Working", api: "ProgressView in Button", rule: "The button says what it is doing.") { Button {} label: { HStack { ProgressView(); Text("Sending…") } }.buttonStyle(.glass).controlSize(.large) }
                }
            }
            VStack(spacing: 22) {
                Group8(title: "Choosing") {
                    Piece(job: "Switch the view", api: "Picker .segmented", rule: "Two to four choices, same screen.") { Picker("", selection: $seg) { Text("Live").tag(0); Text("Sold").tag(1); Text("Asking").tag(2) }.pickerStyle(.segmented) }
                    Piece(job: "Pick one of many", api: "Picker .menu", rule: "Year, make, model and sort.") { Picker("Sort", selection: $n) { Text("Ending Soon").tag(1) }.pickerStyle(.menu).buttonStyle(.glass) }
                    Piece(job: "On or off", api: "Toggle", rule: "Takes effect at once. No save button.") { Toggle("Alert me before it ends", isOn: $on) }
                    Piece(job: "Set a range", api: "Slider", rule: "Rough values. Exact ones are typed.") { Slider(value: $v) }
                    Piece(job: "Count", api: "Stepper", rule: "Small whole numbers.") { Stepper("Quantity  \(n)", value: $n) }
                    Piece(job: "Date", api: "DatePicker .compact", rule: "Never a typed date.") { DatePicker("Pickup", selection: $d, displayedComponents: .date) }
                    Piece(job: "Type", api: "TextField", rule: "Only what the record cannot answer.") { TextField("Add a note", text: $t).padding(.horizontal, 14).frame(height: 44).background(.fill.tertiary, in: .capsule) }
                }
                Group8(title: "Status") {
                    Piece(job: "Time left", api: "Gauge", rule: "Runs on the lot's own clock.") { Gauge(value: v) { Text("Time left") }.gaugeStyle(.accessoryLinearCapacity) }
                    Piece(job: "Progress", api: "ProgressView(value:)", rule: "Long jobs go to a Live Activity.") { ProgressView(value: v) }
                }
            }
            VStack(spacing: 10) {
                Text("Navigation, lists and bars").font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
                Phone().frame(height: 690).clipShape(.rect(cornerRadius: 44))
                Text("Glass: tab bar, toolbar, search.  Not glass: rows and facts.").font(.footnote.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                Text("A fact is a LabeledContent row, a set of facts is a Section, a hidden set is a DisclosureGroup. No hand-made cards.").font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                Text("TabView  .toolbar  List  LabeledContent").font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(width: 372)
            VStack(spacing: 22) {
                Group8(title: "Content") {
                    Piece(job: "Any market figure", api: "Swift Charts", rule: "One color, one meaning. Shape shown here is not data.") {
                        Chart(Array([3, 5, 4, 7, 6, 8, 9].enumerated()), id: \.offset) { LineMark(x: .value("", $0.offset), y: .value("", $0.element)); AreaMark(x: .value("", $0.offset), y: .value("", $0.element)).opacity(0.15) }.chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 84) }
                    Piece(job: "Nothing here", api: "ContentUnavailableView", rule: "Says what is missing and what fixes it.") { ContentUnavailableView("No Sales Recorded", systemImage: "tray", description: Text("Sales appear when one is recorded.")).frame(height: 190) }
                }
                Group8(title: "Text") {
                    VStack(alignment: .leading, spacing: 3) { Text("Large Title").font(.largeTitle); Text("Title").font(.title); Text("Headline").font(.headline); Text("Body").font(.body); Text("Subheadline").font(.subheadline); Text("Footnote").font(.footnote); Text("Caption").font(.caption) }
                    Text("Apple's styles only, so text follows the reader's size setting. No fixed sizes.").font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Group8(title: "Color") {
                    HStack(spacing: 8) { ForEach([Color.accentColor, .green, .red, .orange, .primary, .secondary], id: \.self) { Circle().fill($0).frame(width: 30) } }
                    Text("Action, up, down, warning, text, detail. System colors only.").font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Group8(title: "Opens on tap") {
                    Text("Sheet: one task, then back.\nMenu: more actions on this item.\nAlert: a choice that cannot be undone.\nShare: ShareLink.\nLive Activity: uploads and live lots.").font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 30).padding(.top, 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(LinearGradient(colors: [Color(uiColor: .systemBackground), Color(uiColor: .secondarySystemBackground)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .statusBarHidden()
    }
}
@main struct BenchmarkApp: App { var body: some Scene { WindowGroup { Sheet().preferredColorScheme(ProcessInfo.processInfo.arguments.contains("light") ? .light : .dark) } } }
