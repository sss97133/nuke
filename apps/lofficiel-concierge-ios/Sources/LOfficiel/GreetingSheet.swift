// GreetingSheet.swift — the house's first word.
//
// The onboarding is a greeting, not a gate: no account demanded, no form
// wall. One optional name so the house can address you; everything else the
// concierge learns by serving. (Identity proper arrives with SIWA at the
// promote step — the anon whale stays anon.)

import SwiftUI

struct GreetingSheet: View {
    @Binding var guestName: String
    var onEnter: () -> Void = {}
    var pinCount: Int = 0
    @FocusState private var nameFocused: Bool
    @State private var voiceLine: String?

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image("LOfficielWordmark")
                .resizable()
                .renderingMode(.template)
                .scaledToFit()
                .frame(height: 26)
                .foregroundStyle(Color.lofficielGold)
                .padding(.horizontal, 40)
            Text("The house, at your service")
                .font(.title3.weight(.light))
            Text(voiceLine ?? "Saint-Barthélemy, held to one standard: nothing shown that isn't real, nothing promised that isn't held.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .task {
                    voiceLine = await HouseVoice.line(for: "greeting",
                        context: .init(pinCount: pinCount, pulses: ConciergeService.livePulse, guestName: guestName))
                }
            TextField("How shall the house address you? (optional)", text: $guestName)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .padding(.horizontal, 28)
            Button {
                Haptics.commit()
                onEnter()
            } label: {
                Text(guestName.isEmpty ? "Enter the island" : "Welcome, \(guestName)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.lofficielGold)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .glassEffect(.regular.tint(Color.lofficielGold.opacity(0.28)).interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 28)
            Spacer()
        }
    }
}
