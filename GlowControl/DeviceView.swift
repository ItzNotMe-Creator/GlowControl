import SwiftUI

struct DeviceView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case color = "Color", white = "White", scenes = "Scenes", wand = "Wand", more = "More"
        var id: String { rawValue }
    }

    @ObservedObject var model: ControlModel
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.color
    @State private var hue = 0.08
    @State private var saturation = 0.8
    @State private var brightness = 75.0
    @State private var kelvin = 2700.0
    @State private var editingColor = false
    @State private var editingBrightness = false
    @State private var editingKelvin = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var savingFavorite = false
    @State private var favoriteName = ""

    private var connected: Bool { model.state != nil }
    private var liveTint: Color { model.state.map { $0.displayColor.swiftUIColor } ?? Theme.accent }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                hero
                tabPicker
                switch tab {
                case .color: colorTab
                case .white: whiteTab
                case .scenes: scenesTab
                case .wand:
                    WandTab(model: model)
                        .disabled(!connected)
                        .opacity(connected ? 1 : 0.5)
                case .more: moreTab
                }
                Label(model.message, systemImage: connected ? "wifi" : "info.circle")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(model.deviceName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await model.refresh() }
                } label: {
                    if model.busy { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .accessibilityLabel("Refresh live status")
                .disabled(model.busy)
            }
        }
        .onAppear { sync(initial: true) }
        .onChange(of: model.state) { _, _ in sync(initial: false) }
        .alert("Rename light", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { model.deviceName = name }
            }
        }
        .alert("Save favorite", isPresented: $savingFavorite) {
            TextField("Name", text: $favoriteName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.saveFavorite(name: favoriteName) }
        } message: {
            Text("Saves the light’s current color and brightness.")
        }
    }

    // MARK: Header

    private var hero: some View {
        let status = model.state
        let isOn = status?.isOn == true
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.deviceName).font(.title2.bold())
                    HStack(spacing: 6) {
                        Circle().fill(connected ? Theme.online : Color.orange).frame(width: 8, height: 8)
                        Text(connected ? "H7025 · Wi-Fi · \(model.selected?.ip ?? "")" : model.statusSummary)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                Spacer()
                PowerToggle(isOn: isOn, tint: liveTint, size: 56) {
                    Task { await model.setPower(!isOn) }
                }
                .disabled(!connected || model.busy)
                .opacity(connected ? 1 : 0.4)
            }
            StringLightsPreview(color: liveTint, isOn: isOn, bulbs: 11)
                .frame(height: 86)
                .animation(.easeInOut(duration: 0.35), value: status?.displayColor)
                .animation(.easeInOut(duration: 0.35), value: isOn)
            Text(model.statusSummary)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isOn ? liveTint : Theme.secondaryText)
        }
        .card(padding: 18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(liveTint.opacity(status?.isOn == true ? 0.25 : 0))
                .blur(radius: 30)
        )
    }

    private var tabPicker: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases) { item in
                Button {
                    withAnimation(.snappy) { tab = item }
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(tab == item ? Theme.cardRaised : Color.clear, in: Capsule())
                        .foregroundStyle(tab == item ? Color.white : Theme.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.card, in: Capsule())
    }

    // MARK: Tabs

    private var colorTab: some View {
        VStack(spacing: 16) {
            VStack(spacing: 20) {
                ColorWheel(hue: $hue, saturation: $saturation, editing: $editingColor) {
                    Task { await model.apply([.color(RGB.hsv(hue, saturation))]) }
                }
                .frame(maxWidth: 290)
                .frame(maxWidth: .infinity)
                HStack(spacing: 0) {
                    ForEach(NamedColor.palette) { swatch in
                        Button { pick(swatch.rgb) } label: {
                            Circle()
                                .fill(swatch.rgb.swiftUIColor)
                                .frame(width: 30, height: 30)
                                .padding(3)
                                .overlay(Circle().stroke(Color.white, lineWidth: isShowing(swatch.rgb) ? 2 : 0))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Set lights to \(swatch.name)")
                    }
                }
            }
            .card(padding: 18)
            brightnessCard
        }
        .disabled(!connected)
        .opacity(connected ? 1 : 0.5)
    }

    private var whiteTab: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("White").font(.headline)
                    Spacer()
                    Text("\(Int(kelvin))K").monospacedDigit().foregroundStyle(Theme.secondaryText)
                }
                TemperatureBar(kelvin: $kelvin) { editing in
                    editingKelvin = editing
                    if !editing { Task { await model.apply([.white(Int(kelvin))]) } }
                }
                HStack(spacing: 8) {
                    ForEach(WhitePreset.all) { preset in
                        Button {
                            kelvin = Double(preset.kelvin)
                            Task { await model.apply([.white(preset.kelvin)]) }
                        } label: {
                            VStack(spacing: 6) {
                                Circle().fill(RGB.kelvin(preset.kelvin).swiftUIColor).frame(width: 26, height: 26)
                                Text(preset.name).font(.caption2.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                model.state?.colorTemInKelvin == preset.kelvin ? Theme.cardRaised : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(preset.name) white, \(preset.kelvin) kelvin")
                    }
                }
            }
            .card(padding: 18)
            brightnessCard
        }
        .disabled(!connected)
        .opacity(connected ? 1 : 0.5)
    }

    private var brightnessCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Brightness").font(.headline)
            BrightnessBar(value: $brightness, tint: liveTint) { editing in
                editingBrightness = editing
                if !editing { Task { await model.apply([.brightness(Int(brightness))]) } }
            }
        }
        .card(padding: 18)
    }

    private var scenesTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(LightScene.all) { scene in
                    Button {
                        Task { await model.play(scene) }
                    } label: {
                        SceneTile(scene: scene, active: scene.isShowing(on: model.state, running: model.runningScene))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Animated scenes change the whole string every two seconds and run while Glow Control is open. Tap again to stop.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
        .disabled(!connected)
        .opacity(connected ? 1 : 0.5)
    }

    private var moreTab: some View {
        VStack(spacing: 16) {
            timerCard
            favoritesCard
            infoCard
            Button(role: .destructive) {
                model.forget()
                dismiss()
            } label: {
                Text("Remove light from this iPhone").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(model.busy)
        }
    }

    private var timerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Off timer", systemImage: "timer").font(.headline)
            if let timer = model.timer {
                HStack {
                    Text("Turns off in")
                    Text(timer, style: .timer).monospacedDigit().foregroundStyle(Theme.accent)
                    Spacer()
                    Button("Cancel") { model.cancelTimer() }
                }
            } else {
                HStack(spacing: 8) {
                    ForEach([5, 15, 30, 60], id: \.self) { minutes in
                        Button("\(minutes) min") { model.setTimer(minutes: minutes) }
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(!connected)
            }
            Text("Keep Glow Control open for the timer to work.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
        .card(padding: 18)
    }

    private var favoritesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Favorites", systemImage: "heart.fill").font(.headline)
                Spacer()
                Button("Save current") {
                    favoriteName = ""
                    savingFavorite = true
                }
                .disabled(!connected)
            }
            if model.favorites.isEmpty {
                Text("Save a color you like to bring it back with one tap.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(model.favorites) { favorite in
                HStack {
                    Button {
                        Task { await model.apply(favorite.commands) }
                    } label: {
                        HStack {
                            Circle().fill(favorite.previewColor.swiftUIColor).frame(width: 18, height: 18)
                            Text(favorite.name).foregroundStyle(.white)
                            Spacer()
                            Text("\(favorite.brightness)%")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!connected)
                    Button(role: .destructive) { model.removeFavorite(favorite) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Delete \(favorite.name)")
                }
                .padding(.vertical, 4)
            }
        }
        .card(padding: 18)
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Device", systemImage: "info.circle").font(.headline)
            row("Name", model.deviceName)
            row("Model", "Govee H7025")
            row("Connection", "Wi-Fi (LAN)")
            row("IP address", model.selected?.ip ?? "–")
            if let updated = model.lastUpdate {
                HStack {
                    Text("Last status").foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Text(updated, style: .relative)
                }
                .font(.subheadline)
            }
            Button("Rename") {
                newName = model.deviceName
                renaming = true
            }
            .padding(.top, 4)
        }
        .card(padding: 18)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.secondaryText)
            Spacer()
            Text(value)
        }
        .font(.subheadline)
    }

    // MARK: Helpers

    private func pick(_ rgb: RGB) {
        let hsv = rgb.hsv
        hue = hsv.h
        saturation = hsv.s
        Task { await model.apply([.color(rgb)]) }
    }

    private func isShowing(_ rgb: RGB) -> Bool {
        guard let status = model.state, status.isOn, !status.isWhite else { return false }
        return status.color == rgb
    }

    /// Editors follow the light's live status unless the user is dragging them.
    private func sync(initial: Bool) {
        guard let status = model.state else { return }
        if !editingBrightness { brightness = Double(max(1, status.brightness)) }
        if status.isWhite {
            if !editingKelvin, let value = status.colorTemInKelvin { kelvin = Double(value) }
            if initial { tab = .white }
        } else if !editingColor {
            let hsv = status.color.hsv
            hue = hsv.h
            saturation = hsv.s
        }
    }
}
