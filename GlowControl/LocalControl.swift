import HomeKit
import SwiftUI
import UIKit

struct LocalControlView: View {
    @StateObject private var model = ControlModel()
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var address = ""
    @State private var ownerApproved = false
    @State private var brightness = 75.0
    @State private var color = RGB(r: 255, g: 163, b: 92).swiftUIColor
    @State private var favoriteName = ""
    @State private var namingFavorite = false
    @State private var pairing = false
    @State private var pairingResult: String?
    @State private var showSetup = false
    @State private var draggingBrightness = false

    private let tint = Color(red: 0.39, green: 0.94, blue: 0.83)
    // Commands wait for a running status poll, so controls stay enabled whenever live status is known.
    private var editable: Bool { model.state != nil }

    private static let swatches = [
        Swatch(name: "Red", rgb: RGB(r: 255, g: 0, b: 0)),
        Swatch(name: "Green", rgb: RGB(r: 0, g: 255, b: 0)),
        Swatch(name: "Blue", rgb: RGB(r: 0, g: 0, b: 255)),
        Swatch(name: "White", rgb: RGB(r: 255, g: 255, b: 255)),
        Swatch(name: "Warm", rgb: RGB(r: 255, g: 141, b: 52))
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hero
                    if model.selected != nil {
                        controls
                        presets
                        automation
                    }
                    if model.selected == nil || showSetup { setup }
                    Label(model.message, systemImage: model.state == nil ? "info.circle" : "wifi")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Connection status, " + model.message)
                }
                .padding(20)
            }
            .background {
                LinearGradient(colors: [Color(red: 0.07, green: 0.12, blue: 0.17), Color(red: 0.03, green: 0.05, blue: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
            }
            .navigationTitle("Glow Control")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.selected != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(showSetup ? "Done" : "Devices") { showSetup.toggle() }
                    }
                }
            }
        }
        .tint(tint)
        .task(id: phase) {
            if phase == .active { await model.run() }
            if phase == .background { model.pause() }
        }
        .onChange(of: model.selected?.id) { _, _ in
            if let status = model.state {
                brightness = Double(max(1, status.brightness))
                color = status.color.swiftUIColor
            }
        }
        .onChange(of: model.state) { old, new in
            guard let new else { return }
            // The slider mirrors the light's live brightness; the color editor syncs when status first arrives.
            if !draggingBrightness { brightness = Double(max(1, new.brightness)) }
            if old == nil { color = new.color.swiftUIColor }
        }
        .alert("Save favorite", isPresented: $namingFavorite) {
            TextField("Name", text: $favoriteName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let rgb = color.rgb {
                    model.addFavorite(name: favoriteName, color: rgb, brightness: Int(brightness))
                }
            }
        } message: {
            Text("Save the color and brightness from the editors.")
        }
    }

    private var hero: some View {
        let active = model.state?.isOn == true
        let accent = active ? (model.state?.color.swiftUIColor ?? tint) : tint
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Outdoor lights").font(.largeTitle.bold())
                    Text(model.selected.map { "H7025  ·  \($0.ip)" } ?? "Govee H7025")
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.busy { ProgressView() }
            }
            Canvas { context, size in
                var wire = Path()
                wire.move(to: CGPoint(x: 0, y: 8))
                wire.addQuadCurve(to: CGPoint(x: size.width, y: 8), control: CGPoint(x: size.width / 2, y: 87))
                context.stroke(wire, with: .color(.white.opacity(0.35)), lineWidth: 1.5)
                for index in 1...8 {
                    let t = CGFloat(index) / 9
                    let x = size.width * t
                    let y = 8 + 158 * t * (1 - t)
                    let bulb = CGRect(x: x - 5, y: y + 3, width: 10, height: 18)
                    if active {
                        let halo = bulb.insetBy(dx: -12, dy: -9)
                        context.fill(Path(ellipseIn: halo), with: .radialGradient(
                            Gradient(colors: [accent.opacity(0.62), accent.opacity(0)]),
                            center: CGPoint(x: bulb.midX, y: bulb.midY), startRadius: 2, endRadius: 18
                        ))
                    }
                    context.fill(Path(roundedRect: bulb, cornerRadius: 6), with: .color(active ? accent : .gray.opacity(0.65)))
                }
            }
            .frame(height: 76)
            .accessibilityHidden(true)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: model.state?.color)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: model.state?.isOn)
            Text(model.state.map { "\($0.isOn ? "On" : "Off") · Brightness \($0.brightness)%" } ?? (model.selected == nil ? "Ready to connect" : "Awaiting live status"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    private var controls: some View {
        panel("Controls") {
            HStack {
                Button {
                    if let state = model.state { send([.power(!state.isOn)]) }
                } label: {
                    Label(model.state?.isOn == true ? "Turn off" : "Turn on", systemImage: "power")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!editable || model.busy)
                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise").padding(4)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Refresh live status")
                .disabled(model.busy)
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("Quick colors").font(.subheadline)
                HStack(spacing: 8) {
                    ForEach(Self.swatches) { swatch in
                        Button {
                            color = swatch.rgb.swiftUIColor
                            apply([.color(swatch.rgb)])
                        } label: {
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(swatch.rgb.swiftUIColor)
                                    .frame(width: 36, height: 36)
                                    .overlay(Circle().stroke(model.state?.color == swatch.rgb ? Color.white : Color.white.opacity(0.25), lineWidth: 2))
                                Text(swatch.name).font(.caption2)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Set lights to \(swatch.name)")
                    }
                }
                LabeledContent("Brightness", value: "\(Int(brightness))%")
                Slider(value: $brightness, in: 1...100, step: 1, onEditingChanged: { editing in
                    draggingBrightness = editing
                    if !editing { apply([.brightness(Int(brightness))]) }
                })
                .accessibilityLabel("Brightness")
                ColorPicker("Custom color", selection: $color, supportsOpacity: false)
                Button("Apply custom color") {
                    if let rgb = color.rgb { apply([.color(rgb)]) }
                }
                if let status = model.state {
                    Button("Copy live color and brightness") {
                        color = status.color.swiftUIColor
                        brightness = Double(max(1, status.brightness))
                    }
                    .font(.footnote)
                }
            }
            .disabled(!editable)
        }
    }

    private var presets: some View {
        panel("Favorites") {
            ForEach(model.favorites) { favorite in
                HStack {
                    Circle().fill(favorite.color.swiftUIColor).frame(width: 14, height: 14)
                    Button(favorite.name) { apply([.color(favorite.color), .brightness(favorite.brightness)]) }
                        .disabled(!editable)
                    Spacer()
                    Text("\(favorite.brightness)%").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    Button(role: .destructive) { model.removeFavorite(favorite) } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Delete \(favorite.name)")
                }
            }
            Button { favoriteName = ""; namingFavorite = true } label: {
                Label("Save editor settings", systemImage: "heart")
            }
        }
    }

    private var automation: some View {
        panel("Effects & timer") {
            Button(model.ambient ? "Stop Aurora" : "Start Aurora", systemImage: "waveform.path") {
                model.toggleAmbient()
            }
            .disabled(!model.ambient && (!editable || model.state?.isOn != true))
            if let timer = model.timer {
                HStack {
                    Text("Turn off in")
                    Text(timer, style: .timer).monospacedDigit()
                    Spacer()
                    Button("Cancel") { model.cancelTimer() }
                }
            } else {
                Menu("Set off timer") {
                    ForEach([5, 15, 30, 60], id: \.self) { minutes in
                        Button("\(minutes) minutes") { model.setTimer(minutes: minutes) }
                    }
                }
                .disabled(model.state == nil)
            }
            Text("Aurora changes the whole string. Keep Glow Control open for effects and timers.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var setup: some View {
        panel("Connections") {
            Text("Enable LAN Control in Govee Home and join the same Wi-Fi network.")
                .font(.subheadline).foregroundStyle(.secondary)
            Toggle("I have permission to control this light", isOn: $ownerApproved)
            Button("Find nearby H7025 lights", systemImage: "wifi") {
                Task { await model.discover() }
            }
            .disabled(!ownerApproved || model.busy)
            ForEach(model.nearby) { device in
                Button("Connect to H7025 · \(device.ip)") { connect(device) }
                    .disabled(!ownerApproved || model.busy)
            }
            TextField("Light IP address, e.g. 192.168.1.50", text: $address)
                .textContentType(.none)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .textFieldStyle(.roundedBorder)
            Button("Connect by IP") { connect(LANDevice(ip: enteredIP, device: nil)) }
                .buttonStyle(.borderedProminent)
                .disabled(!ownerApproved || !LAN.isPrivateAddress(enteredIP) || model.busy)
            ForEach(model.devices.filter { $0.id != model.selected?.id }) { device in
                Button("Reconnect · \(device.ip)") { connect(device) }.disabled(model.busy)
            }
            if model.selected != nil {
                Button("Forget this light", role: .destructive) { model.forget() }
                    .disabled(model.busy)
            }
            Divider()
            Button("Pair Matter in Apple Home", systemImage: "house") { pairMatter() }
                .disabled(!ownerApproved || pairing)
            Text("Use the light’s Matter setup code when iOS asks. Apple Home controls accessories paired through this flow.")
                .font(.footnote).foregroundStyle(.secondary)
            if let pairingResult { Text(pairingResult).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private var enteredIP: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func send(_ commands: [LANCommand]) {
        Task { await model.send(commands) }
    }

    /// Color and brightness changes switch the string on first, so picking a color on an off light is visible.
    private func apply(_ commands: [LANCommand]) {
        send(model.state?.isOn == false ? [.power(true)] + commands : commands)
    }

    private func connect(_ device: LANDevice) {
        Task {
            await model.connect(device)
            if model.selected?.id == device.id && model.state != nil {
                showSetup = false
            }
        }
    }

    private func pairMatter() {
        pairing = true
        let request = HMAccessorySetupRequest()
        request.suggestedAccessoryName = "Outdoor lights"
        HMAccessorySetupManager().performAccessorySetup(using: request) { result, error in
            let detail = error?.localizedDescription
            let added = result != nil
            Task { @MainActor in
                pairing = false
                pairingResult = detail ?? (added ? "Accessory added to Apple Home." : "Setup ended without adding an accessory.")
            }
        }
    }

    private func panel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20))
    }
}

private struct Swatch: Identifiable {
    let name: String
    let rgb: RGB
    var id: String { name }
}

private extension RGB {
    var swiftUIColor: Color {
        Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }
}

private extension Color {
    var rgb: RGB? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        func byte(_ value: CGFloat) -> UInt8 {
            UInt8((max(0, min(1, value)) * 255).rounded())
        }
        return RGB(r: byte(red), g: byte(green), b: byte(blue))
    }
}
