import HomeKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: ControlModel
    @State private var pairing = false
    @State private var pairingResult: String?

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "lightbulb.2.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Theme.accent.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Glow Control").font(.headline)
                        Text("Local Wi-Fi control · no account").font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Connection") {
                LabeledContent("Light", value: model.selected == nil ? "Not connected" : model.deviceName)
                LabeledContent("IP address", value: model.selected?.ip ?? "–")
                LabeledContent("Status", value: model.statusSummary)
            }

            Section {
                Label("Turn on LAN Control for the light in Govee Home.", systemImage: "switch.2")
                Label("Keep the iPhone on the same Wi-Fi as the light.", systemImage: "wifi")
                Label("Allow Glow Control under Settings → Privacy & Security → Local Network.", systemImage: "lock.shield")
                Label("Reserve the light’s IP address in your router so it never changes.", systemImage: "network")
            } header: {
                Text("If the light stops responding")
            }

            Section {
                Button("Pair Matter in Apple Home", systemImage: "house") { pairMatter() }
                    .disabled(pairing)
                if let pairingResult {
                    Text(pairingResult).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
            } header: {
                Text("Apple Home")
            } footer: {
                Text("Use the light’s Matter setup code when iOS asks. Glow Control’s own controls work over LAN either way.")
            }

            Section("About") {
                LabeledContent("Version", value: version)
                Text("Glow Control is an independent app and is not made by or affiliated with Govee.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Me")
    }

    private func pairMatter() {
        pairing = true
        let request = HMAccessorySetupRequest()
        request.suggestedAccessoryName = model.deviceName
        HMAccessorySetupManager().performAccessorySetup(using: request) { result, error in
            let detail = error?.localizedDescription
            let added = result != nil
            Task { @MainActor in
                pairing = false
                pairingResult = detail ?? (added ? "Accessory added to Apple Home." : "Setup ended without adding an accessory.")
            }
        }
    }
}
