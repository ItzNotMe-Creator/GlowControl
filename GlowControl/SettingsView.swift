import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: ControlModel
    @EnvironmentObject private var lock: AppLock
    @State private var passcodePurpose: PasscodeSheet.Purpose?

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
            .listRowBackground(Theme.card)

            Section("Connection") {
                LabeledContent("Light", value: model.selected == nil ? "Not connected" : model.deviceName)
                LabeledContent("IP address", value: model.selected?.ip ?? "–")
                LabeledContent("Status", value: model.statusSummary)
            }
            .listRowBackground(Theme.card)

            Section {
                NavigationLink {
                    SiriView(tint: model.liveColor)
                } label: {
                    Label("Siri & sunset", systemImage: "sunset.fill")
                }
            } footer: {
                Text("Use your voice, or let the lights turn on by themselves at sunset.")
            }
            .listRowBackground(Theme.card)

            Section {
                if lock.enabled {
                    if let name = lock.biometryName {
                        Toggle(isOn: $lock.biometricsEnabled) {
                            Label("Unlock with \(name)", systemImage: lock.biometrySymbol)
                        }
                        .tint(Theme.accent)
                    }
                    Button {
                        passcodePurpose = .change
                    } label: {
                        Label("Change passcode", systemImage: "key.fill")
                    }
                    Button {
                        lock.lock()
                    } label: {
                        Label("Lock now", systemImage: "lock.fill")
                    }
                    Button(role: .destructive) {
                        passcodePurpose = .turnOff
                    } label: {
                        Label("Turn off passcode", systemImage: "lock.open.fill")
                    }
                } else {
                    Button {
                        lock.turnOn()
                    } label: {
                        Label("Turn on passcode", systemImage: "lock.fill")
                    }
                }
            } header: {
                Text("App lock")
            } footer: {
                Text("Glow Control locks when you leave the app. The passcode is stored in this iPhone's Keychain. Forgot it? Delete and reinstall the app to reset it.")
            }
            .listRowBackground(Theme.card)

            Section {
                Label("Turn on LAN Control for the light in Govee Home.", systemImage: "switch.2")
                Label("Keep the iPhone on the same Wi-Fi as the light.", systemImage: "wifi")
                Label("Allow Glow Control under Settings → Privacy & Security → Local Network.", systemImage: "lock.shield")
                Label("Reserve the light’s IP address in your router so it never changes.", systemImage: "network")
            } header: {
                Text("If the light stops responding")
            }
            .listRowBackground(Theme.card)

            Section("About") {
                LabeledContent("Version", value: version)
                Text("Glow Control is an independent app and is not made by or affiliated with Govee.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(LiveBackground(tint: model.liveColor))
        .navigationTitle("Me")
        .fullScreenCover(item: $passcodePurpose) { purpose in
            PasscodeSheet(purpose: purpose, lock: lock)
        }
    }
}
